"""Full report.md: decisions, gates, tiers with evidence chains, umbrellas, backlog, and data quality."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from ..keys import natural_key
from .text import SENSITIVE_LABEL, ascii_text, humanize, verdict_summary

TIER_TITLES = {
    "1A": "Tier 1A - ready to close",
    "1B": "Tier 1B - close after confirmation",
    "2A": "Tier 2A - waiting on QA regression",
    "2B": "Tier 2B - QA not requested",
    "2C": "Tier 2C - ready for deployment",
    "3": "Tier 3 - dev in flight",
    "4": "Tier 4 - dev not started",
}


def _cell(value: Any) -> str:
    return ascii_text(value).replace("|", "/") or "-"


def _table(headers: Sequence[str], rows: Sequence[Sequence[Any]]) -> list[str]:
    lines = ["| " + " | ".join(headers) + " |", "|" + "|".join("---" for _ in headers) + "|"]
    lines.extend("| " + " | ".join(_cell(value) for value in row) + " |" for row in rows)
    return lines


def _section(title: str, body: list[str]) -> list[str]:
    return ["", f"## {title}", "", *body] if body else []


def _changes(report: Mapping[str, Any]) -> list[str]:
    changes = report.get("changes")
    if not changes or not (changes.get("added") or changes.get("removed") or changes.get("changed")):
        return []
    body = [f"Compared with run `{changes['since_run']}`."]
    if changes.get("added"):
        body.append(f"- New: {', '.join(changes['added'])}")
    if changes.get("removed"):
        body.append(f"- No longer open or in scope: {', '.join(changes['removed'])}")
    for item in changes.get("changed", []):
        body.append(f"- {item['key']} {item['field']}: {_cell(item['before'])} -> {_cell(item['after'])}")
    return _section("Changes since the last run", body)


def _decisions(report: Mapping[str, Any]) -> list[str]:
    body = []
    for verdict in sorted(
        [*report.get("escalations", []), *report.get("umbrellas", [])], key=lambda v: natural_key(v["key"])
    ):
        if not verdict.get("needs_decision"):
            continue
        body.append(f"- **{verdict['key']}** ({verdict['sub_state']}): " + "; ".join(humanize(i) for i in verdict["needs_decision"]))
    return _section("Needs a decision", body)


def _gates(report: Mapping[str, Any]) -> list[str]:
    rows = [
        [
            gate.get("key") or ("(missing)" if gate.get("missing") else "-"),
            gate["role"],
            gate.get("status") or "-",
            gate["owner"],
            f"since {gate['last_activity']}" if gate.get("stalled") and gate.get("last_activity") else "no",
            ", ".join(gate["unblocks"]),
            gate["description"],
        ]
        for gate in report.get("gates", [])
    ]
    if not rows:
        return []
    return _section("Gates by owner", _table(["Gate", "Role", "Status", "Owner", "Stalled", "Unblocks", "Detail"], rows))


def _verdict_block(verdict: Mapping[str, Any]) -> list[str]:
    title = f"### {verdict['key']} - {verdict_summary(verdict)}"
    if verdict.get("sensitive"):
        return [title, "", f"- {SENSITIVE_LABEL}. Tier {verdict['sub_state']}.", ""]
    scope = verdict["scope"]
    scope_text = ", ".join([*scope["sites"], *scope["codes"]]) or ", ".join(scope["brands"]) or "unresolved"
    keep = " (keep)" if verdict["keeps_status"] else ""
    lines = [
        title,
        "",
        f"- Status: {_cell(verdict['current_status'])} -> {_cell(verdict['recommended_status'])}{keep}",
        f"- Tier {verdict['sub_state']}, rung {verdict['rung']}, confidence {verdict['confidence']}; scope {_cell(scope_text)}",
    ]
    gate = verdict.get("next_gate")
    if gate:
        target = gate.get("key") or "(no ticket)"
        lines.append(f"- Next gate: {target} - {_cell(gate['description'])}; owner {_cell(gate['owner'])}")
    if verdict.get("nested_under"):
        lines.append(f"- Nested under {verdict['nested_under']}; not counted separately")
    if verdict.get("chain"):
        lines.append("- Evidence chain:")
        for number, step in enumerate(verdict["chain"], start=1):
            note = f" - {_cell(step['note'])}" if step.get("note") else ""
            lines.append(f"  {number}. {step['key']} ({step['role']}, {_cell(step['status'])}){note}")
    excluded = [item for item in verdict.get("evidence", []) if not item["gates"] and item["role"] in ("qa", "deployment", "implementation")]
    if excluded:
        lines.append(
            "- Not gating: "
            + "; ".join(f"{item['key']} ({_cell(item.get('excluded_reason') or item['scope_match'])})" for item in excluded)
        )
    context = [item for item in verdict.get("evidence", []) if item["role"] not in ("qa", "deployment", "implementation")]
    if context:
        lines.append("- Context: " + "; ".join(f"{item['key']} ({item['role']}, {_cell(item['status'])})" for item in context))
    for mention in verdict.get("other_customer_mentions", []):
        lines.append(f"- {len(mention['keys'])} other-customer tickets mention {mention['version']}: {', '.join(mention['keys'])}")
    if verdict.get("vetoes"):
        lines.append("- Hard stops: " + ", ".join(verdict["vetoes"]))
    if verdict.get("flags"):
        lines.append("- Flags: " + ", ".join(verdict["flags"]))
    decision = verdict.get("decision")
    if decision:
        lines.append(
            f"- Decision: {decision['decision']} by {_cell(decision['by'])} on {decision['at']} ({decision['effect']}): "
            f"{_cell(decision['rationale'])}"
        )
    if verdict.get("changes_when"):
        lines.append(f"- Changes when: {_cell(verdict['changes_when'])}")
    lines.append("")
    return lines


def _tiers(report: Mapping[str, Any]) -> list[str]:
    reported = [v for v in report.get("escalations", []) if v.get("reported")]
    nested = [v for v in report.get("escalations", []) if not v.get("reported")]
    lines: list[str] = []
    for state, title in TIER_TITLES.items():
        members = [v for v in reported if v["sub_state"] == state]
        if not members:
            continue
        lines.extend(["", f"## {title} ({len(members)})", ""])
        for verdict in members:
            lines.extend(_verdict_block(verdict))
            for child in nested:
                if child.get("nested_under") == verdict["key"]:
                    lines.extend(_verdict_block(child))
    return lines


def _umbrellas(report: Mapping[str, Any]) -> list[str]:
    body = []
    for verdict in report.get("umbrellas", []):
        rollup = verdict.get("umbrella") or {}
        body.append(
            f"- **{verdict['key']}** {verdict_summary(verdict)} ({verdict['issue_type']}, owner {_cell(verdict['owner'])}): "
            f"{rollup.get('closed', 0)} of {rollup.get('total', 0)} child issues closed"
            + (f"; declined {', '.join(rollup['declined'])}" if rollup.get("declined") else "")
            + (f"; open {', '.join(rollup['open_children'])}" if rollup.get("open_children") else "")
            + (f"; linked dev {', '.join(rollup['linked_dev'])}" if rollup.get("linked_dev") else "")
        )
    return _section("Umbrella trackers", body)


def _backlog(report: Mapping[str, Any]) -> list[str]:
    rows = [
        [item["team"], item["key"], item.get("priority") or "-", item["status"], item.get("assignee") or "UNASSIGNED",
         "yes" if item["blocked"] else "no", ", ".join(item["escalations"])]
        for item in report.get("dev_backlog", [])
    ]
    if not rows:
        return []
    return _section("Dev backlog by team", _table(["Team", "Ticket", "Priority", "Status", "Assignee", "Blocked", "Escalations"], rows))


def _quality(report: Mapping[str, Any]) -> list[str]:
    body = [f"- `{item['code']}` {item['subject']}: {_cell(item['message'])}" for item in report.get("data_quality", [])]
    return _section("Data quality", body)


def _proposals(report: Mapping[str, Any]) -> list[str]:
    body = [
        f"- Link {item['source']} to {item['target']} ({_cell(item['reason'])})"
        for item in report.get("link_proposals", [])
    ]
    if body:
        body.append("")
        body.append("Proposals are text only. Applying them is a separate, approved Jira write.")
    return _section("Link proposals", body)


def _filters(report: Mapping[str, Any]) -> list[str]:
    body = [
        f"- {item['label']}: {item['url'] or item['jql']}"
        for item in report.get("filters", [])
    ]
    return _section("Jira filters", body)


def render_markdown(report: Mapping[str, Any]) -> str:
    totals = report["totals"]
    by_tier = totals["by_tier"]
    run = report["run"]
    lines = [
        "# ENG/UAT escalation triage",
        "",
        f"As of {run['as_of']} (snapshot {run['snapshot_captured_at']}, source {run['snapshot_source']}). "
        f"Scope: {ascii_text(report['scope_note'])}.",
        "",
        f"Tier 1: {by_tier['1']} | Tier 2: {by_tier['2']} | Tier 3: {by_tier['3']} | Tier 4: {by_tier['4']} | "
        f"Umbrellas: {totals['umbrellas']} | Needs a decision: {totals['needs_decision']} | "
        f"Count-only: " + ", ".join(f"{stage} {count}" for stage, count in sorted(totals["count_only"].items())),
    ]
    for part in (_changes, _decisions, _gates, _tiers, _umbrellas, _backlog, _quality, _proposals, _filters):
        lines.extend(part(report))
    text = "\n".join(line.rstrip() for line in lines).rstrip("\n") + "\n"
    while "\n\n\n" in text:
        text = text.replace("\n\n\n", "\n\n")
    return text
