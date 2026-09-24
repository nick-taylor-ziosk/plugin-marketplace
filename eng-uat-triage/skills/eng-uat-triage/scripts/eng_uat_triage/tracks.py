"""Two-Track Rule: global code health per fix, customer rollout gate per escalation."""

from __future__ import annotations

from datetime import datetime
from typing import Iterable, Mapping, Sequence

from .config import DELIVERY_ROLES, Config
from .graph import LinkGraph
from .keys import find_keys, mentions_key, version_matcher
from .models import Candidate, Evidence, IssueRecord, Scope, Track1Result
from .scope import ScopeMatch, delivery_scope, match_scope


def delivery_state(issue: IssueRecord, config: Config) -> str:
    if not issue.readable:
        return "unknown"
    stage, _ = config.delivery_stage(issue.status, issue.status_category)
    if stage == "open":
        return "open"
    return config.resolution_class(issue.resolution) or config.status_outcome(issue.status) or "unknown"


def dev_outcome(issue: IssueRecord, config: Config) -> tuple[str, str]:
    if not issue.readable:
        return "unknown", "unknown"
    stage, _ = config.dev_stage(issue.status, issue.status_category)
    if stage in ("not-started", "in-flight"):
        return stage, "open"
    if stage == "code-complete":
        return stage, "success"
    outcome = config.resolution_class(issue.resolution) or config.status_outcome(issue.status) or "unknown"
    return stage, outcome


def completion_time(issue: IssueRecord) -> datetime | None:
    return issue.resolved_at or issue.status_since


def qa_shape(issue: IssueRecord, config: Config) -> str:
    if any(pattern.search(issue.summary) for pattern in config.umbrella_activity_res):
        return "umbrella-activity"
    if find_keys(issue.summary):
        return "per-bug"
    blockers = [
        link for link in issue.links
        if link.direction == "inward" and link.type_name.casefold() == "blocks"
    ]
    if len(blockers) >= config.release_train_min_blockers or any(
        pattern.search(issue.summary) for pattern in config.release_train_res
    ):
        return "release-train"
    return "per-bug"


def evidence_shape(issue: IssueRecord, role: str, config: Config) -> str:
    if role == "qa":
        return qa_shape(issue, config)
    if role in ("deployment", "implementation"):
        text = issue.summary.casefold()
        if any(pattern in text for pattern in config.text_signals.get("rollback_patterns", ())):
            return "rollback"
        return role
    return role


def open_blockers(issue: IssueRecord) -> tuple[str, ...]:
    return tuple(
        link.key
        for link in issue.links
        if link.direction == "inward"
        and link.type_name.casefold() == "blocks"
        and link.status_category not in (None, "done")
    )


def is_stalled(issue: IssueRecord, state: str, as_of: datetime, stale_days: int) -> bool:
    if state != "open" or issue.updated_at is None:
        return False
    return (as_of - issue.updated_at).days >= stale_days


def track1(
    fix: IssueRecord,
    *,
    issues: Mapping[str, IssueRecord],
    graph: LinkGraph,
    config: Config,
    bug_keys: Iterable[str],
    qa_index: Sequence[IssueRecord],
) -> Track1Result:
    """Global code health: any brand's evidence that the shared fix is defective."""

    signals: list[str] = []
    defects: list[str] = []
    if config.is_reopened(fix.status) or (fix.resolution is not None and fix.status_category != "done"):
        signals.append(f"reopened:{fix.key}")
    completed = completion_time(fix)
    defect_patterns = config.text_signals.get("defect_link_patterns", ())

    def consider_bug(bug: IssueRecord, linked_as_defect: bool) -> None:
        if not bug.readable or bug.key == fix.key or bug.is_done:
            return
        if bug.issue_type.casefold() != "bug" or config.project_role(bug.project) == "escalation":
            return
        if not (linked_as_defect or mentions_key(bug.headline_text, fix.key)):
            return
        if completed is None or bug.created_at is None or bug.created_at <= completed:
            return
        if bug.key not in defects:
            defects.append(bug.key)
            signals.append(f"open-defect:{bug.key}")

    for other, edges in graph.neighbors(fix.key):
        bug = issues.get(other)
        if bug is None:
            continue
        linked_as_defect = any(
            pattern in edge.type_name.casefold() for edge in edges for pattern in defect_patterns
        )
        consider_bug(bug, linked_as_defect)
    for key in bug_keys:
        bug = issues.get(key)
        if bug is not None:
            consider_bug(bug, False)
    for ticket in qa_index:
        if delivery_state(ticket, config) == "negative" and mentions_key(ticket.searchable_text, fix.key):
            signals.append(f"failed-qa:{ticket.key}")
    return Track1Result(clean=not signals, signals=tuple(sorted(set(signals))), defect_keys=tuple(defects))


def is_saas_global_candidate(
    ticket: IssueRecord,
    ticket_scope: Scope,
    candidate: Candidate,
    saas_fixes: Sequence[IssueRecord],
    config: Config,
) -> bool:
    if ticket_scope.codes or not saas_fixes:
        return False
    for fix in saas_fixes:
        if fix.key in candidate.via:
            return True
        for version in fix.fix_versions:
            matcher = version_matcher(version.name)
            if not config.is_placeholder_version(version.name) and matcher.search(ticket.headline_text):
                return True
    return False


def classify_candidate(
    candidate: Candidate,
    *,
    issues: Mapping[str, IssueRecord],
    role: str,
    escalation_scope: Scope,
    saas_fixes: Sequence[IssueRecord],
    config: Config,
    as_of: datetime,
) -> Evidence:
    """Track 2: decide whether one ticket is part of this customer's rollout gate."""

    ticket = issues.get(candidate.key)
    directly_linked = "direct-link" in candidate.discovered_by
    if ticket is None or not ticket.readable:
        return Evidence(
            key=candidate.key,
            summary="",
            role=role,
            shape="unknown",
            scope_match="unreadable",
            discovered_by=candidate.discovered_by,
            via=candidate.via,
            trail=candidate.trail,
            state="unknown",
            status="Unreadable",
            assignee=None,
            created_at=None,
            updated_at=None,
            resolved_at=None,
            environment=None,
            stalled=False,
            gates=role in DELIVERY_ROLES and directly_linked,
            excluded_reason=None if directly_linked else "unreadable",
        )
    state = delivery_state(ticket, config) if role != "dev" else dev_outcome(ticket, config)[1]
    shape = evidence_shape(ticket, role, config)
    ticket_scope = delivery_scope(ticket, config)
    notes: list[str] = []
    if role in DELIVERY_ROLES:
        saas_global = role == "qa" and is_saas_global_candidate(
            ticket, ticket_scope, candidate, saas_fixes, config
        )
        match = match_scope(
            escalation_scope, ticket_scope, config, directly_linked=directly_linked, saas_global=saas_global
        )
        if shape == "umbrella-activity":
            match = ScopeMatch(match.kind, False, "umbrella QA activity never gates")
        if candidate.discovered_by == ("version-text",) and match.kind not in (
            "exact-site",
            "exact-code",
            "brand-only",
            "global-saas",
        ):
            match = ScopeMatch(match.kind, False, match.reason or "version mention without customer match")
        text = ticket.searchable_text.casefold()
        if any(pattern in text for pattern in config.text_signals.get("setting_change_patterns", ())):
            notes.append("setting-change")
        if role == "qa" and shape == "release-train":
            blockers = open_blockers(ticket)
            if blockers:
                notes.append(f"open-blockers:{len(blockers)}")
    elif role == "incident":
        match = match_scope(escalation_scope, ticket_scope, config, directly_linked=False, saas_global=False)
        match = ScopeMatch(match.kind, False, "incident context")
    else:
        match = ScopeMatch("context", False, f"{role} context")
    return Evidence(
        key=ticket.key,
        summary=ticket.summary,
        role=role,
        shape=shape,
        scope_match=match.kind,
        discovered_by=candidate.discovered_by,
        via=candidate.via,
        trail=candidate.trail,
        state=state,
        status=ticket.status,
        assignee=ticket.assignee,
        created_at=ticket.created_at,
        updated_at=ticket.updated_at,
        resolved_at=ticket.resolved_at,
        environment=ticket_scope.environment,
        stalled=is_stalled(ticket, state, as_of, int(config.policy["stale_days"])),
        gates=match.gates,
        excluded_reason=None if match.gates else match.reason,
        notes=tuple(notes),
    )

