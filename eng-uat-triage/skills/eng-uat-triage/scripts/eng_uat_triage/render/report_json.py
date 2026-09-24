"""Assemble triage-report.v1 from a classification and write triage.json."""

from __future__ import annotations

import urllib.parse
from pathlib import Path
from typing import Any, Iterable, Mapping, Sequence

from ..config import Config
from ..errors import OperationalError
from ..keys import jql_key_list, natural_key, sort_keys
from ..ladder import ROLE_ORDER, Classification, PRIORITY_RANK
from ..models import (
    BacklogItem,
    Changes,
    GateGroup,
    JiraFilter,
    LinkProposal,
    RunInfo,
    Totals,
    TriageReport,
    Verdict,
)
from ..schema import validate_document
from ..serialization import to_jsonable, write_json

REPORT_SCHEMA_VERSION = 1
SUB_STATES = ("1A", "1B", "2A", "2B", "2C", "3", "4")
GATE_ROLE_ORDER = (*ROLE_ORDER, "build", "confirmation", "verification", "decision", "owner-review")
FILTER_LABELS = {
    "qa": "QA gates",
    "deployment": "Deployment gates",
    "close": "Ready to close",
    "decision": "Needs a decision",
    "dev": "Dev backlog",
    "umbrella": "Umbrella trackers",
}


def scope_note(config: Config, include_pre_dev: bool) -> str:
    names = [config.recommended_status.get(stage, stage) for stage in config.policy["report_stages"]]
    if include_pre_dev:
        names.append("pre-development statuses")
    listed = ", ".join(names[:-1]) + f", or {names[-1]}" if len(names) > 1 else names[0]
    return f"open {' and '.join(config.escalation_projects)} tickets in {listed}"


def _gate_sort_key(group: GateGroup) -> tuple[int, int, tuple[str, int, str], str]:
    rank = GATE_ROLE_ORDER.index(group.role) if group.role in GATE_ROLE_ORDER else len(GATE_ROLE_ORDER)
    return (0 if group.key else 1, rank, natural_key(group.key or "~"), group.description)


def aggregate_gates(verdicts: Iterable[Verdict]) -> tuple[GateGroup, ...]:
    groups: dict[str, dict[str, Any]] = {}
    for verdict in verdicts:
        gate = verdict.next_gate
        if gate is None:
            continue
        identity = gate.key or f"{gate.role}:{gate.description}:{gate.owner}"
        entry = groups.setdefault(identity, {"gate": gate, "unblocks": []})
        entry["unblocks"].append(verdict.key)
    result = [
        GateGroup(
            key=entry["gate"].key,
            role=entry["gate"].role,
            status=entry["gate"].status,
            owner=entry["gate"].owner,
            assignee=entry["gate"].assignee,
            unassigned=entry["gate"].unassigned,
            stalled=entry["gate"].stalled,
            last_activity=entry["gate"].last_activity,
            missing=entry["gate"].missing,
            description=entry["gate"].description,
            unblocks=tuple(sort_keys(entry["unblocks"])),
            critical_path=entry["gate"].critical_path,
        )
        for entry in groups.values()
    ]
    return tuple(sorted(result, key=_gate_sort_key))


def dev_backlog(verdicts: Iterable[Verdict], config: Config) -> tuple[BacklogItem, ...]:
    items: dict[str, dict[str, Any]] = {}
    for verdict in verdicts:
        for fix in verdict.fixes:
            if fix.declined or fix.stage not in ("not-started", "in-flight"):
                continue
            entry = items.setdefault(fix.key, {"fix": fix, "escalations": []})
            entry["escalations"].append(verdict.key)
    result = [
        BacklogItem(
            key=entry["fix"].key,
            summary=entry["fix"].summary,
            team=entry["fix"].team,
            status=entry["fix"].status,
            stage=entry["fix"].stage,
            priority=entry["fix"].priority,
            assignee=entry["fix"].assignee,
            blocked=entry["fix"].blocked,
            escalations=tuple(sort_keys(entry["escalations"])),
        )
        for entry in items.values()
    ]
    return tuple(
        sorted(
            result,
            key=lambda item: (
                config.team_rank(item.team),
                item.team,
                PRIORITY_RANK.get((item.priority or "").casefold(), 5),
                natural_key(item.key),
            ),
        )
    )


def filter_url(site: str | None, jql: str) -> str | None:
    if not site:
        return None
    return f"https://{site}.atlassian.net/issues/?jql={urllib.parse.quote(jql, safe='()')}"


def bucket_keys(
    verdicts: Sequence[Verdict],
    umbrellas: Sequence[Verdict],
    backlog: Sequence[BacklogItem],
) -> dict[str, list[str]]:
    reported = [verdict for verdict in verdicts if verdict.reported]

    def gate_keys(sub_states: tuple[str, ...], roles: tuple[str, ...]) -> list[str]:
        selected = [v for v in reported if v.sub_state in sub_states]
        keys = [v.next_gate.key for v in selected if v.next_gate and v.next_gate.key and v.next_gate.role in roles]
        return sort_keys(keys) or sort_keys(v.key for v in selected)

    return {
        "qa": gate_keys(("2A", "2B"), ("qa",)),
        "deployment": gate_keys(("2C",), ("deployment", "implementation")),
        "close": sort_keys(v.key for v in reported if v.tier == 1),
        "decision": sort_keys(
            v.key for v in [*reported, *umbrellas] if v.needs_decision and v.tier != 1
        ),
        "dev": sort_keys(item.key for item in backlog),
        "umbrella": sort_keys(v.key for v in umbrellas),
    }


def jira_filters(buckets: Mapping[str, list[str]], site: str | None) -> tuple[JiraFilter, ...]:
    filters = []
    for bucket in FILTER_LABELS:
        keys = buckets.get(bucket) or []
        if not keys:
            continue
        jql = f"key in ({jql_key_list(keys)})".replace(", ", ",")
        filters.append(JiraFilter(bucket=bucket, label=FILTER_LABELS[bucket], jql=jql, url=filter_url(site, jql)))
    return tuple(filters)


def build_report(
    classification: Classification,
    *,
    run: RunInfo,
    config: Config,
    changes: Changes | None = None,
) -> TriageReport:
    verdicts = classification.verdicts
    reported = [verdict for verdict in verdicts if verdict.reported]
    everything = [*verdicts, *classification.umbrellas]
    totals = Totals(
        open_escalations=classification.open_escalations,
        reported=len(reported),
        by_tier={str(tier): sum(1 for v in reported if v.tier == tier) for tier in (1, 2, 3, 4)},
        by_sub_state={state: sum(1 for v in reported if v.sub_state == state) for state in SUB_STATES},
        count_only=dict(classification.count_only),
        umbrellas=len(classification.umbrellas),
        nested=sum(1 for v in verdicts if not v.reported),
        needs_decision=sum(1 for v in everything if v.needs_decision),
    )
    backlog = dev_backlog(reported, config)
    proposals: list[LinkProposal] = [proposal for verdict in verdicts for proposal in verdict.link_proposals]
    return TriageReport(
        schema_version=REPORT_SCHEMA_VERSION,
        run=run,
        scope_note=scope_note(config, run.include_pre_dev),
        totals=totals,
        escalations=verdicts,
        umbrellas=classification.umbrellas,
        gates=aggregate_gates(reported),
        dev_backlog=backlog,
        data_quality=classification.data_quality,
        link_proposals=tuple(sorted(proposals, key=lambda p: (natural_key(p.source), natural_key(p.target)))),
        filters=jira_filters(bucket_keys(verdicts, classification.umbrellas, backlog), run.site),
        changes=changes,
    )


def report_document(report: TriageReport) -> dict[str, Any]:
    return to_jsonable(report)


def write_report_json(path: Path, document: Mapping[str, Any], plugin_root: Path) -> None:
    issues = validate_document(plugin_root, "report", document)
    if issues:
        raise OperationalError("internal error: triage report failed schema validation: " + "; ".join(issues[:10]))
    write_json(path, document)
