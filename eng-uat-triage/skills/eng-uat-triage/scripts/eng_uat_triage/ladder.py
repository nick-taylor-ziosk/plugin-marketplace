"""Deterministic verification ladder (R0-R7), tiers 1-5, vetoes, and snapshot classification."""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Mapping, Sequence

from .config import DELIVERY_ROLES, RUNGS, Config
from .keys import natural_key, sort_keys, version_matcher
from .ledger import DecisionEntry, Ledger, evidence_fingerprint, is_stale
from .models import (
    ChainStep,
    CommentSignal,
    DataQualityItem,
    DecisionRef,
    Evidence,
    FixAssessment,
    Gate,
    IssueRecord,
    LinkProposal,
    Scope,
    Track1Result,
    UmbrellaRollup,
    Verdict,
    VersionMention,
    VersionRef,
)
from .normalize import build_issue_index, parse_datetime
from .resolver import STRUCTURED_DISCOVERY, Resolver
from .scope import delivery_scope, escalation_scope, match_scope
from .snapshot import query_keys, require_complete
from .tracks import classify_candidate, completion_time, dev_outcome, open_blockers, track1
from .serialization import format_date

RUNG_INDEX = {rung: index for index, rung in enumerate(RUNGS)}
ROLE_ORDER = ("qa", "deployment", "implementation", "incident", "dev", "release-notes", "program", "escalation", "unknown")
ROLE_LABEL = {
    "qa": "QA",
    "deployment": "CRM",
    "implementation": "IM",
    "dev": "dev",
    "build": "release",
    "confirmation": "ENG/UAT",
    "owner-review": "owner",
    "verification": "field",
    "decision": "ENG/UAT",
    "incident": "support",
}
PRIORITY_RANK = {"blocker": 0, "highest": 0, "critical": 1, "high": 1, "major": 2, "medium": 2, "minor": 3, "low": 3, "trivial": 4, "lowest": 4}
DECLINED_OUTCOMES = ("declined", "negative", "void")
_MONTHS = {
    name: index
    for index, name in enumerate(
        ["january", "february", "march", "april", "may", "june", "july", "august",
         "september", "october", "november", "december"],
        start=1,
    )
}
_MONTH_YEAR = re.compile(r"\b(" + "|".join(_MONTHS) + r")\b\s*(\d{4})?", re.IGNORECASE)


@dataclass(frozen=True)
class ClassifyOptions:
    as_of: datetime
    include_pre_dev: bool = False
    keys: tuple[str, ...] = ()


@dataclass(frozen=True)
class Classification:
    verdicts: tuple[Verdict, ...]
    umbrellas: tuple[Verdict, ...]
    count_only: Mapping[str, int]
    open_escalations: int
    data_quality: tuple[DataQualityItem, ...]


@dataclass(frozen=True)
class _Delivery:
    qa_status: str
    deploy_status: str
    open_qa: tuple[Evidence, ...]
    failed_qa: tuple[Evidence, ...]
    open_deploy: tuple[Evidence, ...]
    nonprod_deploy: tuple[Evidence, ...]
    later_rollbacks: tuple[Evidence, ...]
    deploy_time: datetime | None


def owner_label(role: str) -> str:
    return f"UNASSIGNED ({ROLE_LABEL.get(role, role)})"


def trail_text(trail: Sequence[str]) -> str:
    grouped: dict[str, list[str]] = {}
    for entry in trail:
        method, _, through = entry.partition(":")
        grouped.setdefault(method, [])
        if through:
            grouped[method].append(through)
    return "; ".join(
        f"{method} via {', '.join(sources)}" if sources else method for method, sources in grouped.items()
    )


def rung_at_least(rung: str, target: str) -> bool:
    return RUNG_INDEX.get(rung, -1) >= RUNG_INDEX[target]


def _date(value: datetime | None) -> date | None:
    return value.date() if value else None


def _priority_rank(priority: str | None) -> int:
    return PRIORITY_RANK.get((priority or "").casefold(), 5)


def _scope_label(scope: Scope) -> str:
    return "/".join(scope.codes) if scope.codes else "/".join(scope.brands) if scope.brands else "this customer"


def _evidence_sort_key(item: Evidence) -> tuple[int, int, tuple[str, int, str]]:
    return (0 if item.gates else 1, ROLE_ORDER.index(item.role) if item.role in ROLE_ORDER else len(ROLE_ORDER), natural_key(item.key))


def _gate_from_evidence(item: Evidence, description: str, critical_path: tuple[str, ...] = ()) -> Gate:
    return Gate(
        key=item.key,
        role=item.role,
        status=item.status,
        assignee=item.assignee,
        owner=item.assignee or owner_label(item.role),
        unassigned=item.assignee is None,
        stalled=item.stalled,
        last_activity=_date(item.updated_at),
        missing=False,
        description=description,
        critical_path=critical_path,
    )


def _virtual_gate(role: str, description: str, *, assignee: str | None = None, missing: bool = False) -> Gate:
    return Gate(
        key=None,
        role=role,
        status=None,
        assignee=assignee,
        owner=assignee or owner_label(role),
        unassigned=assignee is None,
        stalled=False,
        last_activity=None,
        missing=missing,
        description=description,
    )


def _release_notes_month(item: Evidence, default_year: int) -> tuple[int, int] | None:
    match = _MONTH_YEAR.search(item.summary)
    if match is None:
        return None
    return (int(match.group(2) or default_year), _MONTHS[match.group(1).casefold()])


class _Classifier:
    def __init__(
        self,
        snapshot: Mapping[str, Any],
        config: Config,
        ledger: Ledger,
        options: ClassifyOptions,
    ):
        self.config = config
        self.ledger = ledger
        self.options = options
        self.as_of = options.as_of
        self.issues = build_issue_index(snapshot, config)
        self.escalation_keys = query_keys(snapshot, "Q1")
        self.bug_keys = query_keys(snapshot, "Q7")
        delivery_keys = sort_keys([*query_keys(snapshot, "Q5"), *query_keys(snapshot, "Q6")])
        self.resolver = Resolver(self.issues, config, delivery_index=delivery_keys)
        self.qa_index = [
            self.issues[key]
            for key in delivery_keys
            if key in self.issues and self.resolver.role(key) == "qa"
        ]
        self.quality: dict[tuple[str, str], DataQualityItem] = {}
        self._track1: dict[str, Track1Result] = {}
        self.policy = config.policy

    def note_quality(self, code: str, subject: str, message: str) -> None:
        self.quality.setdefault((code, subject), DataQualityItem(code=code, subject=subject, message=message))

    def track1_for(self, fix: IssueRecord) -> Track1Result:
        if fix.key not in self._track1:
            self._track1[fix.key] = track1(
                fix,
                issues=self.issues,
                graph=self.resolver.graph,
                config=self.config,
                bug_keys=self.bug_keys,
                qa_index=self.qa_index,
            )
        return self._track1[fix.key]

    def run(self) -> Classification:
        verdicts: list[Verdict] = []
        umbrellas: list[Verdict] = []
        count_only: dict[str, int] = {stage: 0 for stage in self.policy["count_only_stages"]}
        requested = set(self.options.keys)
        selected: list[tuple[IssueRecord, str]] = []
        for key in self.escalation_keys:
            issue = self.issues.get(key)
            if issue is None or not issue.readable:
                self.note_quality("escalation-unreadable", key, "escalation could not be read")
                continue
            stage = self.config.escalation_stage(issue.status_id, issue.status)
            if stage is None:
                self.note_quality(
                    "unmapped-status",
                    key,
                    f"escalation status {issue.status!r} (id {issue.status_id}) is not mapped in statuses.json",
                )
                stage = "unknown"
            report = (
                stage in self.policy["report_stages"]
                or key in requested
                or stage == "unknown"
                or (self.options.include_pre_dev and stage == "pre-dev")
            )
            if report:
                selected.append((issue, stage))
            elif stage in count_only:
                count_only[stage] += 1
        selected_keys = {issue.key for issue, _ in selected}
        umbrella_keys = {issue.key for issue, _ in selected if self.config.is_umbrella_type(issue.issue_type)}
        nested_parent: dict[str, str] = {}
        for issue, _ in selected:
            parent = issue.parent_key
            if parent in selected_keys and parent not in umbrella_keys:
                nested_parent[issue.key] = parent
        nested_children: dict[str, list[str]] = {}
        for child, parent in nested_parent.items():
            nested_children.setdefault(parent, []).append(child)
        for issue, stage in selected:
            if issue.key in umbrella_keys:
                umbrellas.append(self.classify_umbrella(issue, stage))
            else:
                verdicts.append(
                    self.classify_escalation(
                        issue,
                        stage,
                        nested_under=nested_parent.get(issue.key),
                        nested_children=tuple(sort_keys(nested_children.get(issue.key, []))),
                    )
                )
        return Classification(
            verdicts=tuple(sorted(verdicts, key=lambda v: natural_key(v.key))),
            umbrellas=tuple(sorted(umbrellas, key=lambda v: natural_key(v.key))),
            count_only=count_only,
            open_escalations=len(self.escalation_keys),
            data_quality=tuple(sorted(self.quality.values(), key=lambda q: (q.code, natural_key(q.subject)))),
        )

    def is_sensitive(self, issue: IssueRecord) -> bool:
        if {label.casefold() for label in issue.labels} & self.config.sensitive_labels:
            return True
        summary = issue.summary.casefold()
        return any(pattern in summary for pattern in self.config.sensitive_patterns)

    def classify_umbrella(self, issue: IssueRecord, stage: str) -> Verdict:
        children = [self.issues[key] for key in self.resolver.children_of(issue.key) if key in self.issues]
        closed = [child for child in children if child.is_done]
        open_children = tuple(sort_keys(child.key for child in children if not child.is_done))
        declined = tuple(
            sort_keys(
                child.key
                for child in closed
                if self.config.resolution_class(child.resolution) in DECLINED_OUTCOMES
            )
        )
        linked_dev = tuple(self.resolver.direct_neighbors(issue.key, "dev"))
        rollup = UmbrellaRollup(
            total=len(children),
            closed=len(closed),
            open=len(open_children),
            declined=declined,
            open_children=open_children,
            linked_dev=linked_dev,
        )
        flags = []
        if not children:
            flags.append("no-children")
        elif not open_children:
            flags.append("all-children-closed")
        if stage == "unknown":
            flags.append("unmapped-status")
        description = (
            f"owner reviews the umbrella: all {len(children)} child issues closed"
            if children and not open_children
            else f"owner reviews the umbrella: {len(open_children)} of {len(children)} child issues open"
            if children
            else "owner reviews the umbrella: no child issues found"
        )
        gate = _virtual_gate("owner-review", description, assignee=issue.assignee)
        changes_when = (
            "the owner confirms the umbrella can close"
            if not open_children
            else f"the remaining {len(open_children)} child issues close"
        )
        return Verdict(
            key=issue.key,
            summary=issue.summary,
            project=issue.project,
            issue_type=issue.issue_type,
            assignee=issue.assignee,
            priority=issue.priority,
            sensitive=self.is_sensitive(issue),
            reported=True,
            nested_under=None,
            current_status=issue.status,
            current_stage=stage,
            tier=5,
            sub_state="5",
            rung="n/a",
            confidence="high",
            recommended_status="Owner review",
            keeps_status=False,
            owner=gate.owner,
            scope=escalation_scope(issue, self.config),
            fixes=(),
            next_gate=gate,
            gate_chain=(),
            chain=tuple(
                ChainStep(key=key, role="dev", status=(self.issues[key].status if key in self.issues else "Unreadable"), note="linked dev ticket")
                for key in linked_dev
            ),
            evidence=(),
            vetoes=(),
            flags=tuple(flags),
            needs_decision=("unmapped-status: escalation status is not mapped",) if stage == "unknown" else (),
            link_proposals=(),
            changes_when=changes_when,
            decision=None,
            evidence_fingerprint=evidence_fingerprint((), ()),
            comment_signals=(),
            other_customer_mentions=(),
            umbrella=rollup,
        )

    def assess_fix(self, key: str, gating: Sequence[Evidence], context: Sequence[Evidence]) -> FixAssessment:
        config = self.config
        issue = self.issues.get(key)
        project = key.rsplit("-", 1)[0]
        channel = config.channel(project)
        team = config.team(project)
        if issue is None or not issue.readable:
            return FixAssessment(
                key=key, summary="", project=project, team=team, channel=channel, status="Unreadable",
                resolution=None, stage="unknown", outcome="unknown", rung="R0", blocked=False, declined=False,
                version=None, version_released=None, version_release_date=None, version_doubt=(), slipped=False,
                resolved_at=None, assignee=None, priority=None,
                track1=Track1Result(clean=True, signals=(), defect_keys=()), notes=("unreadable",),
            )
        stage, outcome = dev_outcome(issue, config)
        _, fallback = config.dev_stage(issue.status, issue.status_category)
        if fallback:
            self.note_quality(
                "unmapped-dev-status", key, f"dev status {issue.status!r} fell back to its status category"
            )
        notes: list[str] = []
        declined = stage == "done" and outcome in DECLINED_OUTCOMES
        version: VersionRef | None = None
        doubts: list[str] = []
        slipped = False
        if stage == "not-started":
            rung = "R0"
        elif stage == "in-flight":
            rung = "R1"
        elif declined:
            rung = "n/a"
        elif outcome != "success":
            rung = "R1"
            notes.append("outcome-unknown")
        elif channel == "content":
            rung = "R4"
            notes.append("content: no build")
        else:
            rung = "R2"
            version, multiple = self.select_version(issue, gating)
            if multiple:
                notes.append("multiple-fix-versions")
            if version is None:
                notes.append("no-fix-version")
            else:
                rung = "R3"
                doubts = self.version_doubts(issue, version, context)
                if version.released:
                    rung = "R4"
                elif version.release_date and version.release_date < self.as_of.date():
                    slipped = True
        return FixAssessment(
            key=key,
            summary=issue.summary,
            project=project,
            team=team,
            channel=channel,
            status=issue.status,
            resolution=issue.resolution,
            stage=stage,
            outcome=outcome,
            rung=rung,
            blocked=config.is_blocked(issue.status),
            declined=declined,
            version=version.name if version else None,
            version_released=version.released if version else None,
            version_release_date=version.release_date if version else None,
            version_doubt=tuple(doubts),
            slipped=slipped,
            resolved_at=completion_time(issue),
            assignee=issue.assignee,
            priority=issue.priority,
            track1=self.track1_for(issue),
            notes=tuple(notes),
        )

    def select_version(self, fix: IssueRecord, gating: Sequence[Evidence]) -> tuple[VersionRef | None, bool]:
        candidates = [v for v in fix.fix_versions if not self.config.is_placeholder_version(v.name)]
        if not candidates:
            return None, False
        gating_text = "\n".join(
            self.issues[item.key].headline_text for item in gating if item.key in self.issues
        )
        mentioned = [v for v in candidates if version_matcher(v.name).search(gating_text)]
        if mentioned:
            return mentioned[0], False
        released = [v for v in candidates if v.released]
        pool = released or candidates
        chosen = sorted(pool, key=lambda v: (v.release_date or date.max, v.name))[0]
        return chosen, len(candidates) > 1

    def version_doubts(self, fix: IssueRecord, version: VersionRef, context: Sequence[Evidence]) -> list[str]:
        doubts: list[str] = []
        completed = completion_time(fix)
        tolerance = timedelta(days=int(self.policy["version_doubt_tolerance_days"]))
        if version.release_date and completed and completed.date() > version.release_date + tolerance:
            doubts.append(
                f"resolved {format_date(completed)} after {version.name} shipped {version.release_date.isoformat()}"
            )
        if version.release_date:
            for item in context:
                if item.role != "release-notes" or fix.key not in item.via:
                    continue
                month = _release_notes_month(item, version.release_date.year)
                if month and month > (version.release_date.year, version.release_date.month):
                    doubts.append(f"release notes {item.key} file it under {item.summary}")
        return doubts

    def delivery_state(self, gating: Sequence[Evidence], environment_rule: str) -> _Delivery:
        qa = [item for item in gating if item.role == "qa"]
        deploy = [item for item in gating if item.role in ("deployment", "implementation")]
        open_qa = tuple(item for item in qa if item.state == "open")
        failed_qa = tuple(item for item in qa if item.state == "negative")
        passed_qa = [item for item in qa if item.state == "success"]
        unknown_qa = [item for item in qa if item.state == "unknown"]
        if open_qa:
            qa_status = "open"
        elif failed_qa:
            qa_status = "failed"
        elif unknown_qa:
            qa_status = "unknown"
        elif passed_qa:
            qa_status = "passed"
        else:
            qa_status = "none"

        def environment_ok(item: Evidence) -> bool:
            return environment_rule == "lab-or-prod" or item.environment in (None, "prod")

        rollbacks = [item for item in deploy if item.shape == "rollback"]
        regular = [item for item in deploy if item.shape != "rollback"]
        open_deploy = tuple(item for item in deploy if item.state == "open")
        passed = tuple(item for item in regular if item.state == "success" and environment_ok(item))
        nonprod = tuple(item for item in regular if item.state == "success" and not environment_ok(item))
        rejected = [item for item in regular if item.state in ("negative", "void")]
        times = [item.resolved_at or item.updated_at for item in passed if item.resolved_at or item.updated_at]
        deploy_time = max(times) if times else None
        later_rollbacks = tuple(
            item for item in rollbacks
            if deploy_time and item.created_at and item.created_at > deploy_time and item.state != "void"
        )
        if open_deploy:
            deploy_status = "open"
        elif later_rollbacks:
            deploy_status = "rolled-back"
        elif passed:
            deploy_status = "passed"
        elif nonprod:
            deploy_status = "non-prod"
        elif rejected:
            deploy_status = "rejected"
        else:
            deploy_status = "none"
        return _Delivery(
            qa_status=qa_status,
            deploy_status=deploy_status,
            open_qa=open_qa,
            failed_qa=failed_qa,
            open_deploy=open_deploy,
            nonprod_deploy=nonprod,
            later_rollbacks=later_rollbacks,
            deploy_time=deploy_time,
        )

    def fix_final_rung(self, fix: FixAssessment, delivery: _Delivery) -> tuple[str, list[str]]:
        if fix.declined or not rung_at_least(fix.rung, "R4"):
            return fix.rung, []
        inferred: list[str] = []
        lenient = fix.channel in ("saas", "content")
        inference = "saas-inference" if fix.channel == "saas" else "content-done"
        if lenient:
            if delivery.qa_status == "passed" and not (fix.channel == "saas" and fix.version_doubt):
                qa_ok = True
            elif delivery.qa_status in ("none", "passed"):
                qa_ok = True
                inferred.append(inference)
            else:
                qa_ok = False
        else:
            qa_ok = delivery.qa_status == "passed"
        if not qa_ok:
            return "R4", inferred
        if delivery.deploy_status == "passed":
            return "R6", inferred
        if lenient and delivery.deploy_status == "none":
            inferred.append(inference)
            return "R6", inferred
        return "R5", inferred

    def comment_signals(self, keys: Sequence[str], reference: datetime | None) -> tuple[CommentSignal, ...]:
        signals: list[CommentSignal] = []
        phrases = {
            "deployed": self.config.text_signals.get("deployed_phrases", ()),
            "pending": self.config.text_signals.get("pending_phrases", ()),
        }
        for key in keys:
            issue = self.issues.get(key)
            if issue is None:
                continue
            for comment in issue.comments:
                body = comment.body.casefold()
                for kind, candidates in phrases.items():
                    for phrase in candidates:
                        if phrase in body:
                            signals.append(
                                CommentSignal(
                                    key=key,
                                    kind=kind,
                                    phrase=phrase,
                                    created=comment.created,
                                    author=comment.author,
                                    after_resolution=bool(reference and comment.created and comment.created > reference),
                                )
                            )
                            break
        return tuple(sorted(signals, key=lambda s: (natural_key(s.key), s.created or datetime.min.replace(tzinfo=self.as_of.tzinfo), s.kind)))

    def apply_decision(
        self,
        entry: DecisionEntry | None,
        *,
        fingerprint: str,
        newest_evidence: date | None,
        tier: int,
        vetoes: Sequence[str],
        pm_path_open: bool,
    ) -> tuple[DecisionRef | None, str]:
        if entry is None:
            return None, "none"
        stale = is_stale(entry, fingerprint, newest_evidence)
        if stale:
            effect = "ignored-stale"
        elif entry.kind == "keep":
            effect = "contradicted" if tier == 1 else "recorded"
        elif vetoes:
            effect = "contradicted"
        elif tier == 1:
            effect = "confirmed"
        elif pm_path_open:
            effect = "applied"
        else:
            effect = "contradicted"
        return (
            DecisionRef(
                decision=entry.decision,
                by=entry.by,
                at=entry.at,
                rationale=entry.rationale,
                stale=stale,
                effect=effect,
            ),
            effect,
        )

    def classify_escalation(
        self,
        issue: IssueRecord,
        stage: str,
        *,
        nested_under: str | None,
        nested_children: tuple[str, ...],
    ) -> Verdict:
        config = self.config
        key = issue.key
        decision_entry = self.ledger.verdict_decision(key)
        ignored = self.ledger.ignored_evidence(key)
        incidents = [
            self.issues[other]
            for other in self.resolver.direct_neighbors(key, "incident")
            if self.resolver.readable(other)
        ]
        scope = escalation_scope(issue, config, incidents=incidents, override_codes=self.ledger.scope_override(key))

        def hop_from(candidate_key: str, directly_linked: bool) -> bool:
            ticket = self.issues.get(candidate_key)
            if ticket is None or not ticket.readable:
                return False
            return match_scope(
                scope, delivery_scope(ticket, config), config, directly_linked=directly_linked, saas_global=False
            ).gates

        resolution = self.resolver.resolve(issue, ignored=ignored, hop_from=hop_from)
        for unknown in resolution.unknown_projects:
            self.note_quality("unknown-project", unknown, f"project {unknown.rsplit('-', 1)[0]} is not in projects.json")
        for unreadable in resolution.unreadable:
            self.note_quality("unreadable", unreadable, "linked issue could not be read; this is a visibility gap")

        fix_records = [self.issues[k] for k in resolution.fixes if self.resolver.readable(k)]
        saas_fixes = [fix for fix in fix_records if config.channel(fix.project) == "saas"]
        evidence: list[Evidence] = []
        mentions: dict[str, list[str]] = {}
        for candidate in resolution.candidates:
            item = classify_candidate(
                candidate,
                issues=self.issues,
                role=self.resolver.role(candidate.key),
                escalation_scope=scope,
                saas_fixes=saas_fixes,
                config=config,
                as_of=self.as_of,
            )
            if item.discovered_by == ("version-text",) and not item.gates:
                if item.scope_match == "other-customer":
                    for version in item.via:
                        mentions.setdefault(version, []).append(item.key)
                continue
            evidence.append(item)
        evidence.sort(key=_evidence_sort_key)
        gating = [item for item in evidence if item.gates and item.role in DELIVERY_ROLES]
        context = [item for item in evidence if not (item.gates and item.role in DELIVERY_ROLES)]
        fixes = [self.assess_fix(fix_key, gating, context) for fix_key in resolution.fixes]
        required = [fix for fix in fixes if not fix.declined]
        dod = config.definition_of_done(issue.project)
        close_at = dod["close_at"]
        delivery = self.delivery_state(gating, dod["environment"])

        flags: list[str] = []
        needs: list[str] = []
        vetoes: list[str] = []
        inferred: set[str] = set()
        defects: list[IssueRecord] = []

        for item in delivery.open_qa:
            vetoes.append(f"open-in-scope-qa:{item.key}")
        for item in delivery.open_deploy:
            vetoes.append(f"open-in-scope-{item.role}:{item.key}")
        for item in delivery.failed_qa:
            vetoes.append(f"failed-qa:{item.key}")
            needs.append(f"failed-qa:{item.key} closed as {self.issues[item.key].resolution or item.status}; retest needed")
        for item in delivery.later_rollbacks:
            vetoes.append(f"rollback-after-deploy:{item.key}")
            needs.append(f"rollback-after-deploy:{item.key} reverted the deployment")

        fix_rungs: list[str] = []
        for fix in fixes:
            if fix.declined:
                needs.append(f"dev-declined:{fix.key} ({fix.resolution or fix.status})")
                continue
            if "unreadable" in fix.notes:
                needs.append(f"unreadable-fix:{fix.key}")
            if "outcome-unknown" in fix.notes:
                needs.append(f"dev-outcome-unknown:{fix.key} ({fix.status} without a success resolution)")
            if fix.blocked:
                flags.append(f"blocked-dev:{fix.key}")
            if "multiple-fix-versions" in fix.notes:
                flags.append(f"multiple-fix-versions:{fix.key}")
            if fix.version_doubt:
                flags.append(f"version-doubt:{fix.key}")
            if fix.version and fix.version_released is False:
                vetoes.append(f"unreleased-build:{fix.key}@{fix.version}")
                if fix.slipped:
                    vetoes.append(f"slipped-build:{fix.key}@{fix.version}")
            if fix.channel == "unverified" and rung_at_least(fix.rung, "R2"):
                needs.append(f"unverified-channel:{fix.key} ({fix.project} delivery path is not configured)")
            if not fix.track1.clean:
                for signal in fix.track1.signals:
                    vetoes.append(f"track1-dirty:{fix.key}:{signal}")
                    needs.append(f"track1-dirty:{fix.key} ({signal})")
                for defect_key in fix.track1.defect_keys:
                    if defect_key in self.issues:
                        defects.append(self.issues[defect_key])
            rung, fix_inferred = self.fix_final_rung(fix, delivery)
            inferred.update(fix_inferred)
            if not fix.track1.clean and rung_at_least(rung, "R3"):
                rung = "R2"
            fix_rungs.append(rung)
        for defect in defects:
            stage_name, _ = dev_outcome(defect, config)
            fix_rungs.append("R1" if stage_name == "in-flight" else "R0")

        orphan = not fixes
        declined_only = bool(fixes) and not required
        rung = min(fix_rungs, key=lambda r: RUNG_INDEX[r]) if fix_rungs else "R0"
        follow_ups = self.open_follow_ups(fixes, context)
        comment_refs = sort_keys([key, *(fix.key for fix in fixes)])
        newest_completion = max((fix.resolved_at for fix in required if fix.resolved_at), default=None)
        comments = self.comment_signals(comment_refs, newest_completion)
        fingerprint = evidence_fingerprint(fixes, evidence)
        newest_evidence = max(
            (d for d in (*(_date(item.updated_at) for item in evidence), *(_date(f.resolved_at) for f in fixes)) if d),
            default=None,
        )

        confirmed_by_comment = False
        recurrences: list[Evidence] = []
        if rung_at_least(rung, "R6"):
            deploy_time = self.effective_deploy_time(delivery, required)
            recurrences = [
                item for item in evidence
                if item.role == "incident"
                and item.scope_match in ("exact-site", "exact-code")
                and deploy_time is not None
                and item.created_at is not None
                and item.created_at > deploy_time
            ]
            for item in recurrences:
                vetoes.append(f"recurrence-after-deploy:{item.key}")
                needs.append(f"recurrence-after-deploy:{item.key} opened after the fix was deployed")
            confirmed_by_comment = any(
                signal.kind == "deployed" and deploy_time is not None and signal.created and signal.created > deploy_time
                for signal in comments
            )
            soaked = deploy_time is not None and (self.as_of - deploy_time).days >= int(self.policy["soak_days"])
            decision_confirms = (
                decision_entry is not None
                and decision_entry.kind == "close"
                and not is_stale(decision_entry, fingerprint, newest_evidence)
            )
            if not recurrences and (soaked or confirmed_by_comment or decision_confirms):
                rung = "R7"

        follow_policy = self.policy["follow_up_policy"]
        if follow_policy == "block":
            vetoes.extend(f"open-follow-up:{item.key}" for item in follow_ups)

        if orphan:
            tier = 4
        elif declined_only:
            tier = 4
        elif rung == "R0":
            tier = 4
        elif rung == "R1":
            tier = 3
        elif rung_at_least(rung, close_at):
            tier = 1
        else:
            tier = 2
        vetoed_close = tier == 1 and bool(vetoes)
        if vetoed_close:
            tier = 2
            needs.append("close-blocked: " + ", ".join(sorted(set(vetoes))))

        pm_path_open = (
            tier == 2
            and not gating
            and all(fix.track1.clean for fix in required)
            and all(rung_at_least(fix.rung, "R2") for fix in required)
            and not vetoes
        )
        decision, effect = self.apply_decision(
            decision_entry,
            fingerprint=fingerprint,
            newest_evidence=newest_evidence,
            tier=tier,
            vetoes=sorted(set(vetoes)),
            pm_path_open=pm_path_open,
        )
        closed_by_decision = effect == "applied"
        if closed_by_decision:
            tier = 1
            flags.append("closed-by-decision")
        if decision is not None:
            when = f"{decision.by}, {decision.at.isoformat()}"
            if effect == "contradicted":
                needs.append(f"override-contradicted: {decision.decision} ({when})")
            elif effect == "ignored-stale":
                needs.append(f"decision-stale: {decision.decision} ({when}); evidence changed since")
            elif effect == "confirmed":
                flags.append("confirmed-by-decision")

        one_b_reasons: list[str] = []
        if tier == 1:
            if inferred:
                one_b_reasons.extend(sorted(inferred))
            if any(fix.version_doubt for fix in required):
                one_b_reasons.append("version-doubt")
                for fix in required:
                    if fix.version_doubt:
                        needs.append(f"version-date-conflict:{fix.key} ({'; '.join(fix.version_doubt)})")
            if follow_ups and follow_policy == "confirm":
                one_b_reasons.append("open-follow-up")
                for item in follow_ups:
                    needs.append(f"open-follow-up:{item.key} ({item.status})")
            if confirmed_by_comment and close_at == "R7":
                one_b_reasons.append("comment")
            if resolution.unreadable:
                one_b_reasons.append("unreadable")
            if closed_by_decision:
                one_b_reasons.append("decision")
            if any(fix.channel == "unverified" for fix in required):
                one_b_reasons.append("unverified-channel")
        sub_state = self.sub_state(tier, delivery, required, one_b_reasons)

        for item in gating:
            if not STRUCTURED_DISCOVERY & set(item.discovered_by):
                if "unlinked-evidence" not in flags:
                    flags.append("unlinked-evidence")
            if "setting-change" in item.notes:
                flags.append(f"delivered-via-setting-change:{item.key}")
            for note in item.notes:
                if note.startswith("open-blockers:"):
                    flags.append(f"release-train-blockers:{item.key}:{note.split(':', 1)[1]}")
        for item in evidence:
            if (
                item.role in DELIVERY_ROLES
                and item.state == "open"
                and item.scope_match == "unresolved"
                and item.shape != "umbrella-activity"
                and set(item.discovered_by) & {"direct-link", "dev-link", "key-text"}
            ):
                needs.append(f"unresolved-scope:{item.key} (open {item.role} ticket without a matching customer)")
        for item in delivery.nonprod_deploy:
            flags.append(f"non-prod-deployment:{item.key}")
        if inferred:
            flags.extend(sorted(inferred))
        unconfirmed = [code for code in scope.codes if not config.is_confirmed(code)]
        if unconfirmed:
            flags.append("unconfirmed-customer:" + ",".join(unconfirmed))
        if scope.empty:
            flags.append("unresolved-scope")
        if orphan:
            flags.append("orphan-no-dev-link")
        if declined_only:
            flags.append("dev-declined")
        for unreadable in resolution.unreadable:
            flags.append(f"unreadable:{unreadable}")
        for unknown in resolution.unknown_projects:
            flags.append(f"unknown-project:{unknown}")
        if nested_children:
            flags.append("nested-subtasks:" + ",".join(nested_children))
        children = resolution.children
        if nested_children or len(children) >= int(self.policy["umbrella_child_threshold"]):
            flags.append("umbrella-story")
        if stage in ("closed", "done"):
            flags.append("escalation-already-closed")
        if stage == "unknown":
            needs.append(f"unmapped-status: {issue.status}")
        for signal in comments:
            if signal.kind == "pending" and signal.after_resolution:
                flags.append(f"comment-pending:{signal.key}")
        progress_updated = parse_datetime(issue.fields.get("progress_status_updated"))
        drift_days = int(self.policy["drift_days"])
        if newest_completion and progress_updated and (newest_completion - progress_updated).days > drift_days:
            flags.append("status-note-stale")

        recommended, keeps = self.recommendation(issue, tier, sub_state, vetoed_close)
        if (
            not keeps
            and tier in (1, 2)
            and newest_completion is not None
            and (self.as_of - newest_completion).days > drift_days
        ):
            flags.append("status-drift")

        next_gate = self.next_gate(
            issue, tier, sub_state, fixes, defects, delivery, scope, orphan, declined_only, one_b_reasons,
            effect, recurrences,
        )
        if next_gate is not None and next_gate.stalled and next_gate.key:
            flags.append(f"stalled-gate:{next_gate.key}")
        if tier == 2 and delivery.deploy_status in ("none", "rejected", "non-prod") and any(
            fix.channel not in ("saas", "content") for fix in required
        ) and not delivery.open_deploy:
            flags.append(f"missing-deployment-ticket:{_scope_label(scope)}")

        gate_chain = tuple(
            dict.fromkeys(
                item.key
                for item in (*delivery.open_qa, *delivery.failed_qa, *sorted(delivery.open_deploy, key=lambda e: (ROLE_ORDER.index(e.role), natural_key(e.key))))
            )
        )
        proposals = tuple(
            LinkProposal(source=key, target=item.key, reason=trail_text(item.trail))
            for item in gating
            if not STRUCTURED_DISCOVERY & set(item.discovered_by)
        )
        return Verdict(
            key=key,
            summary=issue.summary,
            project=issue.project,
            issue_type=issue.issue_type,
            assignee=issue.assignee,
            priority=issue.priority,
            sensitive=self.is_sensitive(issue),
            reported=nested_under is None,
            nested_under=nested_under,
            current_status=issue.status,
            current_stage=stage,
            tier=tier,
            sub_state=sub_state,
            rung=rung,
            confidence=self.confidence(scope, gating, inferred, required, resolution.unreadable, confirmed_by_comment and close_at == "R7"),
            recommended_status=recommended,
            keeps_status=keeps,
            owner=next_gate.owner if next_gate else (issue.assignee or owner_label("confirmation")),
            scope=scope,
            fixes=tuple(fixes),
            next_gate=next_gate,
            gate_chain=gate_chain,
            chain=self.chain(fixes, gating),
            evidence=tuple(evidence),
            vetoes=tuple(sorted(set(vetoes))),
            flags=tuple(dict.fromkeys(flags)),
            needs_decision=tuple(dict.fromkeys(needs)),
            link_proposals=proposals,
            changes_when=self.changes_when(tier, sub_state, fixes, defects, delivery, scope, orphan, follow_ups, close_at),
            decision=decision,
            evidence_fingerprint=fingerprint,
            comment_signals=comments,
            other_customer_mentions=tuple(
                VersionMention(version=version, keys=tuple(sort_keys(keys)))
                for version, keys in sorted(mentions.items())
            ),
            umbrella=None,
        )

    def effective_deploy_time(self, delivery: _Delivery, required: Sequence[FixAssessment]) -> datetime | None:
        if delivery.deploy_time is not None:
            return delivery.deploy_time
        times = []
        for fix in required:
            candidates = [fix.resolved_at]
            if fix.version_release_date is not None:
                candidates.append(datetime.combine(fix.version_release_date, time.min, tzinfo=timezone.utc))
            present = [moment for moment in candidates if moment is not None]
            if present:
                times.append(max(present))
        return max(times) if times else None

    def open_follow_ups(self, fixes: Sequence[FixAssessment], context: Sequence[Evidence]) -> list[Evidence]:
        patterns = self.config.text_signals.get("follow_up_link_patterns", ())
        found: list[Evidence] = []
        for item in context:
            if item.role != "dev" or item.state != "open":
                continue
            for fix in fixes:
                edges = self.resolver.graph.edges_between(fix.key, item.key)
                if any(pattern in edge.type_name.casefold() for edge in edges for pattern in patterns):
                    found.append(item)
                    break
        return found

    def sub_state(
        self,
        tier: int,
        delivery: _Delivery,
        required: Sequence[FixAssessment],
        one_b_reasons: Sequence[str],
    ) -> str:
        if tier == 1:
            return "1B" if one_b_reasons else "1A"
        if tier == 2:
            if delivery.open_qa or delivery.failed_qa:
                return "2A"
            needs_qa = any(
                fix.channel not in ("saas", "content") and delivery.qa_status in ("none", "unknown")
                for fix in required
            )
            return "2B" if needs_qa else "2C"
        return str(tier)

    def recommendation(self, issue: IssueRecord, tier: int, sub_state: str, vetoed_close: bool) -> tuple[str, bool]:
        stages = {"1": "closed", "3": "std", "4": "std", "2A": "rfr", "2B": "rfr", "2C": "rfd"}
        if vetoed_close:
            return issue.status, True
        stage = stages["1"] if tier == 1 else stages.get(sub_state, "std")
        recommended = self.config.recommended_status.get(stage, issue.status)
        return recommended, recommended.casefold() == issue.status.casefold()

    def next_gate(
        self,
        issue: IssueRecord,
        tier: int,
        sub_state: str,
        fixes: Sequence[FixAssessment],
        defects: Sequence[IssueRecord],
        delivery: _Delivery,
        scope: Scope,
        orphan: bool,
        declined_only: bool,
        one_b_reasons: Sequence[str],
        decision_effect: str,
        recurrences: Sequence[Evidence],
    ) -> Gate | None:
        label = _scope_label(scope)
        if orphan:
            return _virtual_gate("dev", "no dev fix linked", missing=True)
        if declined_only:
            return _virtual_gate("decision", "dev declined every linked fix", assignee=issue.assignee)
        required = [fix for fix in fixes if not fix.declined]
        if tier in (3, 4):
            for defect in defects:
                stage_name, _ = dev_outcome(defect, self.config)
                return Gate(
                    key=defect.key, role="dev", status=defect.status, assignee=defect.assignee,
                    owner=defect.assignee or owner_label("dev"), unassigned=defect.assignee is None,
                    stalled=False, last_activity=_date(defect.updated_at), missing=False,
                    description="open defect in the shared fix",
                )
            wanted = "R0" if tier == 4 else "R1"
            pending = sorted(
                (fix for fix in required if fix.rung == wanted),
                key=lambda f: (_priority_rank(f.priority), natural_key(f.key)),
            )
            if pending:
                fix = pending[0]
                description = "blocked" if fix.blocked else ("not started" if tier == 4 else "in flight")
                return Gate(
                    key=fix.key, role="dev", status=fix.status, assignee=fix.assignee,
                    owner=fix.assignee or owner_label("dev"), unassigned=fix.assignee is None,
                    stalled=False, last_activity=None, missing=False, description=description,
                )
            return None
        if tier == 1:
            if decision_effect in ("confirmed", "applied"):
                return None
            if one_b_reasons:
                return _virtual_gate("confirmation", "escalation owner confirms the close", assignee=issue.assignee)
            return None
        dirty = [fix for fix in required if not fix.track1.clean]
        if dirty:
            signals = ", ".join(dirty[0].track1.signals)
            return _virtual_gate("dev", f"shared fix {dirty[0].key} has a code-health signal ({signals})")
        if delivery.open_qa:
            item = delivery.open_qa[0]
            return _gate_from_evidence(item, "waiting on QA regression", open_blockers(self.issues[item.key]) if item.key in self.issues else ())
        if delivery.failed_qa:
            return _gate_from_evidence(delivery.failed_qa[0], "QA failed; needs a retest")
        for fix in required:
            if fix.version and fix.version_released is False:
                planned = f" (planned {fix.version_release_date.isoformat()})" if fix.version_release_date else ""
                slipped = "slipped; " if fix.slipped else ""
                return _virtual_gate("build", f"{fix.version} is not released ({slipped}{fix.key}){planned}")
            if "no-fix-version" in fix.notes:
                return _virtual_gate("build", f"{fix.key} has no fix version")
        if sub_state == "2B":
            return _virtual_gate("qa", f"no {label} QA ticket yet", missing=True)
        if delivery.open_deploy:
            ordered = sorted(delivery.open_deploy, key=lambda e: (ROLE_ORDER.index(e.role), natural_key(e.key)))
            return _gate_from_evidence(ordered[0], f"waiting on {ordered[0].role}")
        if delivery.later_rollbacks:
            return _gate_from_evidence(delivery.later_rollbacks[0], "rolled back after deployment")
        if recurrences:
            return _gate_from_evidence(recurrences[0], "incident after deployment")
        if delivery.deploy_status in ("none", "rejected", "non-prod") and any(
            fix.channel not in ("saas", "content") for fix in required
        ):
            return _virtual_gate("deployment", f"no {label} CRM ticket yet", missing=True)
        deployed = self.effective_deploy_time(delivery, required)
        soak_until = (deployed + timedelta(days=int(self.policy["soak_days"]))).date() if deployed else None
        return _virtual_gate(
            "verification",
            f"field verification through {soak_until.isoformat()}" if soak_until else "field verification",
        )

    def confidence(
        self,
        scope: Scope,
        gating: Sequence[Evidence],
        inferred: set[str],
        required: Sequence[FixAssessment],
        unreadable: Sequence[str],
        comment_based: bool,
    ) -> str:
        if scope.brand_wide or scope.empty or any(fix.channel == "unverified" for fix in required):
            return "low"
        if (
            any(not STRUCTURED_DISCOVERY & set(item.discovered_by) for item in gating)
            or inferred
            or any(fix.version_doubt for fix in required)
            or unreadable
            or comment_based
        ):
            return "medium"
        return "high"

    def chain(self, fixes: Sequence[FixAssessment], gating: Sequence[Evidence]) -> tuple[ChainStep, ...]:
        steps: list[ChainStep] = []
        for fix in fixes:
            parts = []
            if fix.resolution:
                resolved = f" {format_date(fix.resolved_at)}" if fix.resolved_at else ""
                parts.append(f"{fix.resolution}{resolved}")
            if fix.version:
                if fix.version_released:
                    released = f"released {fix.version_release_date.isoformat()}" if fix.version_release_date else "released"
                else:
                    released = "unreleased"
                parts.append(f"in {fix.version} ({released})")
            elif fix.channel == "content" and fix.outcome == "success":
                parts.append("content change, no build")
            if fix.declined:
                parts.append("declined")
            steps.append(ChainStep(key=fix.key, role="dev", status=fix.status, note="; ".join(parts)))
        ordered = sorted(gating, key=lambda e: (ROLE_ORDER.index(e.role), natural_key(e.key)))
        for item in ordered:
            parts = []
            if item.state == "open":
                parts.append(item.assignee or "UNASSIGNED")
                if item.stalled and item.updated_at:
                    parts.append(f"stalled since {format_date(item.updated_at)}")
            else:
                parts.append(item.state)
            if not STRUCTURED_DISCOVERY & set(item.discovered_by):
                parts.append("not linked; found by " + ", ".join(item.discovered_by))
            steps.append(ChainStep(key=item.key, role=item.role, status=item.status, note="; ".join(parts)))
        return tuple(steps)

    def changes_when(
        self,
        tier: int,
        sub_state: str,
        fixes: Sequence[FixAssessment],
        defects: Sequence[IssueRecord],
        delivery: _Delivery,
        scope: Scope,
        orphan: bool,
        follow_ups: Sequence[Evidence],
        close_at: str,
    ) -> str:
        label = _scope_label(scope)
        required = [fix for fix in fixes if not fix.declined]
        if orphan:
            return "a dev fix is linked"
        if not required:
            return "someone decides what happens after dev declined the fix"
        if tier == 1:
            if sub_state == "1A":
                return "ready to close now"
            parts = ["the escalation owner confirms the close"]
            parts.extend(f"{item.key} is confirmed not required" for item in follow_ups)
            return ", and ".join(parts)
        if tier == 4:
            steps = [f"{defect.key} is fixed" for defect in defects]
            steps += [
                f"{fix.key} is {'unblocked' if fix.blocked else 'started'}"
                for fix in required if fix.rung == "R0"
            ]
            return " and ".join(steps) or "the linked dev work starts"
        if tier == 3:
            steps = [f"{defect.key} is fixed" for defect in defects]
            steps += [f"{fix.key} reaches code complete" for fix in required if fix.rung == "R1"]
            return " and ".join(steps)
        steps = []
        for fix in required:
            if fix.version and fix.version_released is False:
                steps.append(f"{fix.version} is released")
            elif "no-fix-version" in fix.notes:
                steps.append(f"{fix.key} gets a fix version")
        steps += [f"{item.key} closes as Fixed" for item in delivery.open_qa]
        steps += [f"{item.key} is retested and passes" for item in delivery.failed_qa]
        if sub_state == "2B":
            steps.append(f"a QA ticket for {label} is created and passes")
        ordered = sorted(delivery.open_deploy, key=lambda e: (ROLE_ORDER.index(e.role), natural_key(e.key)))
        steps += [f"{item.key} reaches Done" for item in ordered]
        if delivery.later_rollbacks:
            steps.append(f"the fix is redeployed after {delivery.later_rollbacks[0].key}")
        if not ordered and delivery.deploy_status in ("none", "rejected", "non-prod") and any(
            fix.channel not in ("saas", "content") for fix in required
        ):
            steps.append(f"a deployment ticket for {label} reaches Done")
        if not steps and close_at == "R7":
            steps.append("the field soak window passes without new incidents")
        return ", then ".join(steps) or "the remaining evidence arrives"


def classify_snapshot(
    snapshot: Mapping[str, Any],
    config: Config,
    *,
    ledger: Ledger | None = None,
    options: ClassifyOptions,
) -> Classification:
    require_complete(snapshot)
    return _Classifier(snapshot, config, ledger or Ledger(), options).run()
