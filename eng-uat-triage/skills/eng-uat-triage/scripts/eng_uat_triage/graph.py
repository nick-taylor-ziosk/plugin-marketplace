"""Link graph over snapshot issues with merged duplicate edges and cycle-safe paths."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Callable, Mapping

from .keys import natural_key
from .models import IssueRecord, LinkRef


@dataclass(frozen=True, order=True)
class Edge:
    type_name: str
    direction: str


class LinkGraph:
    """Undirected adjacency with direction-tagged edges seen from each endpoint."""

    def __init__(self, issues: Mapping[str, IssueRecord]):
        self._adjacency: dict[str, dict[str, set[Edge]]] = {}
        self._stubs: dict[str, LinkRef] = {}
        for issue in issues.values():
            for link in issue.links:
                self._add(issue.key, link.key, Edge(link.type_name, link.direction))
                reverse = "inward" if link.direction == "outward" else "outward"
                self._add(link.key, issue.key, Edge(link.type_name, reverse))
                self._stubs.setdefault(link.key, link)

    def _add(self, source: str, target: str, edge: Edge) -> None:
        self._adjacency.setdefault(source, {}).setdefault(target, set()).add(edge)

    def neighbors(self, key: str) -> list[tuple[str, tuple[Edge, ...]]]:
        adjacent = self._adjacency.get(key, {})
        return [
            (other, tuple(sorted(adjacent[other])))
            for other in sorted(adjacent, key=natural_key)
        ]

    def edges_between(self, source: str, target: str) -> tuple[Edge, ...]:
        return tuple(sorted(self._adjacency.get(source, {}).get(target, set())))

    def stub(self, key: str) -> LinkRef | None:
        return self._stubs.get(key)

    def simple_paths(
        self,
        start: str,
        *,
        max_depth: int,
        can_expand: Callable[[str, int], bool] = lambda key, depth: True,
    ) -> list[tuple[str, ...]]:
        """Every path from start up to max_depth hops that never revisits a node."""

        found: list[tuple[str, ...]] = []
        stack: list[tuple[str, ...]] = [(start,)]
        while stack:
            path = stack.pop()
            depth = len(path) - 1
            if depth >= max_depth:
                continue
            if depth > 0 and not can_expand(path[-1], depth):
                continue
            for other, _ in self.neighbors(path[-1]):
                if other in path:
                    continue
                extended = path + (other,)
                found.append(extended)
                stack.append(extended)
        return sorted(found, key=lambda p: (len(p), [natural_key(key) for key in p]))
