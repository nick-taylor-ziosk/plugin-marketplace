"""Evidence discovery: links, dev-fix hops, exact key text, version text, delivery hops."""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from typing import Callable, Iterable, Mapping

from .config import DELIVERY_ROLES, Config
from .graph import LinkGraph
from .keys import key_pattern, natural_key, project_of, sort_keys, version_matcher
from .models import Candidate, IssueRecord

DISCOVERY_ORDER = ("direct-link", "dev-link", "key-text", "version-text", "delivery-link")
STRUCTURED_DISCOVERY = frozenset({"direct-link", "dev-link"})
PIPELINE_RANK = {"qa": 0, "deployment": 1, "implementation": 2}


@dataclass(frozen=True)
class Resolution:
    escalation: str
    fixes: tuple[str, ...]
    candidates: tuple[Candidate, ...]
    children: tuple[str, ...]
    unreadable: tuple[str, ...]
    unknown_projects: tuple[str, ...]
    version_hits: Mapping[str, tuple[str, ...]]


def _ordered_methods(methods: Iterable[str]) -> tuple[str, ...]:
    return tuple(method for method in DISCOVERY_ORDER if method in set(methods))


class Resolver:
    """Finds every ticket that could gate or explain one escalation."""

    def __init__(
        self,
        issues: Mapping[str, IssueRecord],
        config: Config,
        *,
        delivery_index: Iterable[str] = (),
    ):
        self.issues = issues
        self.config = config
        self.graph = LinkGraph(issues)
        self.delivery_index = [
            issues[key]
            for key in sort_keys(delivery_index)
            if key in issues and issues[key].readable
        ]
        children: dict[str, set[str]] = defaultdict(set)
        for issue in issues.values():
            if issue.parent_key:
                children[issue.parent_key].add(issue.key)
            for subtask in issue.subtask_keys:
                children[issue.key].add(subtask)
        self._children = {parent: tuple(sort_keys(keys)) for parent, keys in children.items()}

    def role(self, key: str) -> str:
        issue = self.issues.get(key)
        issue_type = issue.issue_type if issue is not None and issue.readable else None
        if issue_type is None:
            stub = self.graph.stub(key)
            issue_type = stub.issue_type if stub is not None else None
        return self.config.project_role(project_of(key), issue_type)

    def readable(self, key: str) -> bool:
        issue = self.issues.get(key)
        return issue is not None and issue.readable

    def children_of(self, key: str) -> tuple[str, ...]:
        return self._children.get(key, ())

    def direct_neighbors(self, key: str, role: str | None = None) -> list[str]:
        return [
            other
            for other, _ in self.graph.neighbors(key)
            if role is None or self.role(other) == role
        ]

    def resolve(
        self,
        escalation: IssueRecord,
        *,
        ignored: frozenset[str] = frozenset(),
        hop_from: Callable[[str, bool], bool] = lambda key, directly_linked: True,
    ) -> Resolution:
        methods: dict[str, set[str]] = defaultdict(set)
        via: dict[str, set[str]] = defaultdict(set)
        trail: dict[str, set[tuple[str, str]]] = defaultdict(set)
        fixes: list[str] = []
        referenced: set[str] = set()

        def note(key: str, method: str, through: str | None = None) -> None:
            methods[key].add(method)
            if through:
                via[key].add(through)
            trail[key].add((method, through or ""))

        paths = self.graph.simple_paths(
            escalation.key,
            max_depth=2,
            can_expand=lambda key, depth: depth == 1 and self.role(key) == "dev" and key not in ignored,
        )
        for path in paths:
            target = path[-1]
            if target in ignored:
                continue
            referenced.add(target)
            if len(path) == 2:
                if self.role(target) == "dev":
                    fixes.append(target)
                else:
                    note(target, "direct-link")
            elif self.role(target) != "escalation":
                note(target, "dev-link", path[1])

        fix_keys = tuple(sort_keys(fixes))
        patterns = {term: key_pattern(term) for term in (escalation.key, *fix_keys)}
        for ticket in self.delivery_index:
            if ticket.key in ignored or ticket.key == escalation.key or ticket.key in fix_keys:
                continue
            for term, pattern in patterns.items():
                if pattern.search(ticket.searchable_text):
                    note(ticket.key, "key-text", term)

        version_hits: dict[str, tuple[str, ...]] = {}
        for fix_key in fix_keys:
            fix = self.issues.get(fix_key)
            if fix is None or not fix.readable:
                continue
            for version in fix.fix_versions:
                if self.config.is_placeholder_version(version.name) or version.name in version_hits:
                    continue
                matcher = version_matcher(version.name)
                if not matcher.enabled:
                    continue
                hits = tuple(
                    ticket.key
                    for ticket in self.delivery_index
                    if ticket.key not in ignored and matcher.search(ticket.headline_text)
                )
                version_hits[version.name] = hits
                for key in hits:
                    note(key, "version-text", version.name)

        first_level = sort_keys(
            key
            for key in methods
            if self.role(key) in DELIVERY_ROLES and hop_from(key, "direct-link" in methods[key])
        )
        for source in first_level:
            source_rank = PIPELINE_RANK[self.role(source)]
            for other, _ in self.graph.neighbors(source):
                if other in ignored or other == escalation.key or other in fix_keys:
                    continue
                other_role = self.role(other)
                if other_role in DELIVERY_ROLES and PIPELINE_RANK[other_role] >= source_rank:
                    referenced.add(other)
                    note(other, "delivery-link", source)

        candidates = tuple(
            Candidate(
                key=key,
                discovered_by=_ordered_methods(methods[key]),
                via=tuple(sorted(via[key], key=natural_key)),
                trail=tuple(
                    f"{method}:{through}" if through else method
                    for method, through in sorted(
                        trail[key], key=lambda item: (DISCOVERY_ORDER.index(item[0]), natural_key(item[1]))
                    )
                ),
            )
            for key in sorted(methods, key=natural_key)
        )
        unreadable = tuple(sort_keys(key for key in referenced | set(fix_keys) if not self.readable(key)))
        unknown = tuple(
            sort_keys(key for key in referenced | set(fix_keys) if not self.config.is_known_project(project_of(key)))
        )
        return Resolution(
            escalation=escalation.key,
            fixes=fix_keys,
            candidates=candidates,
            children=self.children_of(escalation.key),
            unreadable=unreadable,
            unknown_projects=unknown,
            version_hits=version_hits,
        )
