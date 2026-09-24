"""Immutable records shared by the resolver, classifier, and renderers."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Mapping


@dataclass(frozen=True)
class VersionRef:
    name: str
    released: bool | None
    release_date: date | None
    archived: bool = False


@dataclass(frozen=True)
class LinkRef:
    key: str
    type_name: str
    direction: str
    phrase: str
    status: str | None = None
    status_category: str | None = None
    summary: str | None = None
    issue_type: str | None = None


@dataclass(frozen=True)
class CommentRef:
    author: str | None
    created: datetime | None
    body: str


@dataclass(frozen=True)
class IssueRecord:
    key: str
    project: str
    issue_type: str
    is_subtask: bool
    summary: str
    status: str
    status_id: str | None
    status_category: str
    status_since: datetime | None
    resolution: str | None
    resolved_at: datetime | None
    created_at: datetime | None
    updated_at: datetime | None
    assignee: str | None
    priority: str | None
    fix_versions: tuple[VersionRef, ...]
    links: tuple[LinkRef, ...]
    parent_key: str | None
    subtask_keys: tuple[str, ...]
    labels: tuple[str, ...]
    description: str
    comments: tuple[CommentRef, ...]
    fields: Mapping[str, str] = field(default_factory=dict)
    readable: bool = True

    @property
    def is_done(self) -> bool:
        return self.status_category == "done"

    @property
    def searchable_text(self) -> str:
        parts = [self.summary, self.description, *(comment.body for comment in self.comments)]
        return "\n".join(part for part in parts if part)

    @property
    def headline_text(self) -> str:
        return "\n".join(part for part in (self.summary, self.description) if part)


@dataclass(frozen=True)
class Scope:
    codes: tuple[str, ...]
    sites: tuple[str, ...]
    brands: tuple[str, ...]
    parents: tuple[str, ...]
    environment: str | None
    brand_wide: bool
    sources: tuple[str, ...]

    @property
    def empty(self) -> bool:
        return not (self.codes or self.sites or self.brands or self.parents)


@dataclass(frozen=True)
class Candidate:
    key: str
    discovered_by: tuple[str, ...]
    via: tuple[str, ...]
    trail: tuple[str, ...] = ()


@dataclass(frozen=True)
class Evidence:
    key: str
    summary: str
    role: str
    shape: str
    scope_match: str
    discovered_by: tuple[str, ...]
    via: tuple[str, ...]
    trail: tuple[str, ...]
    state: str
    status: str
    assignee: str | None
    created_at: datetime | None
    updated_at: datetime | None
    resolved_at: datetime | None
    environment: str | None
    stalled: bool
    gates: bool
    excluded_reason: str | None
    notes: tuple[str, ...] = ()


@dataclass(frozen=True)
class Track1Result:
    clean: bool
    signals: tuple[str, ...]
    defect_keys: tuple[str, ...]


@dataclass(frozen=True)
class FixAssessment:
    key: str
    summary: str
    project: str
    team: str
    channel: str
    status: str
    resolution: str | None
    stage: str
    outcome: str
    rung: str
    blocked: bool
    declined: bool
    version: str | None
    version_released: bool | None
    version_release_date: date | None
    version_doubt: tuple[str, ...]
    slipped: bool
    resolved_at: datetime | None
    assignee: str | None
    priority: str | None
    track1: Track1Result
    notes: tuple[str, ...] = ()


@dataclass(frozen=True)
class Gate:
    key: str | None
    role: str
    status: str | None
    assignee: str | None
    owner: str
    unassigned: bool
    stalled: bool
    last_activity: date | None
    missing: bool
    description: str
    critical_path: tuple[str, ...] = ()


@dataclass(frozen=True)
class ChainStep:
    key: str
    role: str
    status: str
    note: str


@dataclass(frozen=True)
class LinkProposal:
    source: str
    target: str
    reason: str


@dataclass(frozen=True)
class CommentSignal:
    key: str
    kind: str
    phrase: str
    created: datetime | None
    author: str | None
    after_resolution: bool


@dataclass(frozen=True)
class VersionMention:
    version: str
    keys: tuple[str, ...]


@dataclass(frozen=True)
class DecisionRef:
    decision: str
    by: str
    at: date
    rationale: str
    stale: bool
    effect: str


@dataclass(frozen=True)
class UmbrellaRollup:
    total: int
    closed: int
    open: int
    declined: tuple[str, ...]
    open_children: tuple[str, ...]
    linked_dev: tuple[str, ...]


@dataclass(frozen=True)
class Verdict:
    key: str
    summary: str
    project: str
    issue_type: str
    assignee: str | None
    priority: str | None
    sensitive: bool
    reported: bool
    nested_under: str | None
    current_status: str
    current_stage: str
    tier: int
    sub_state: str
    rung: str
    confidence: str
    recommended_status: str
    keeps_status: bool
    owner: str
    scope: Scope
    fixes: tuple[FixAssessment, ...]
    next_gate: Gate | None
    gate_chain: tuple[str, ...]
    chain: tuple[ChainStep, ...]
    evidence: tuple[Evidence, ...]
    vetoes: tuple[str, ...]
    flags: tuple[str, ...]
    needs_decision: tuple[str, ...]
    link_proposals: tuple[LinkProposal, ...]
    changes_when: str
    decision: DecisionRef | None
    evidence_fingerprint: str
    comment_signals: tuple[CommentSignal, ...]
    other_customer_mentions: tuple[VersionMention, ...]
    umbrella: UmbrellaRollup | None


@dataclass(frozen=True)
class GateGroup:
    key: str | None
    role: str
    status: str | None
    owner: str
    assignee: str | None
    unassigned: bool
    stalled: bool
    last_activity: date | None
    missing: bool
    description: str
    unblocks: tuple[str, ...]
    critical_path: tuple[str, ...] = ()


@dataclass(frozen=True)
class BacklogItem:
    key: str
    summary: str
    team: str
    status: str
    stage: str
    priority: str | None
    assignee: str | None
    blocked: bool
    escalations: tuple[str, ...]


@dataclass(frozen=True)
class DataQualityItem:
    code: str
    subject: str
    message: str


@dataclass(frozen=True)
class JiraFilter:
    bucket: str
    label: str
    jql: str
    url: str | None


@dataclass(frozen=True)
class ChangeItem:
    key: str
    field: str
    before: str | None
    after: str | None


@dataclass(frozen=True)
class Changes:
    since_run: str
    added: tuple[str, ...]
    removed: tuple[str, ...]
    changed: tuple[ChangeItem, ...]


@dataclass(frozen=True)
class RunInfo:
    run_id: str
    as_of: datetime
    tool_version: str
    config_digest: str
    overlays: tuple[str, ...]
    snapshot_captured_at: datetime
    snapshot_source: str
    snapshot_digest: str
    site: str | None
    ledger_entries: int
    include_pre_dev: bool
    keys: tuple[str, ...]


@dataclass(frozen=True)
class Totals:
    open_escalations: int
    reported: int
    by_tier: Mapping[str, int]
    by_sub_state: Mapping[str, int]
    count_only: Mapping[str, int]
    umbrellas: int
    nested: int
    needs_decision: int


@dataclass(frozen=True)
class TriageReport:
    schema_version: int
    run: RunInfo
    scope_note: str
    totals: Totals
    escalations: tuple[Verdict, ...]
    umbrellas: tuple[Verdict, ...]
    gates: tuple[GateGroup, ...]
    dev_backlog: tuple[BacklogItem, ...]
    data_quality: tuple[DataQualityItem, ...]
    link_proposals: tuple[LinkProposal, ...]
    filters: tuple[JiraFilter, ...]
    changes: Changes | None
