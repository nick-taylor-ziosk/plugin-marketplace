"""Plain-text Teams message grouped by the next blocking gate and its owner."""

from __future__ import annotations

from datetime import datetime
from typing import Any, Callable, Mapping, Sequence

from ..keys import natural_key
from ..normalize import parse_datetime
from .text import (
    ascii_text,
    discovery_note,
    evidence_for,
    filter_line,
    fixes_line,
    gate_status,
    humanize,
    verdict_summary,
)

TEAMS_SECTIONS = ("qa", "deployment", "close", "decision", "dev", "umbrella")
DELIVERY_GATE_ROLES = ("deployment", "implementation")


def _reported(report: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    return [verdict for verdict in report.get("escalations", []) if verdict.get("reported")]


def _as_of(report: Mapping[str, Any]) -> str:
    moment = parse_datetime(report["run"]["as_of"])
    return moment.strftime("%Y-%m-%d %H:%M UTC") if isinstance(moment, datetime) else str(report["run"]["as_of"])


def _group_by_gate(verdicts: Sequence[Mapping[str, Any]]) -> list[tuple[Mapping[str, Any], list[Mapping[str, Any]]]]:
    groups: dict[str, tuple[Mapping[str, Any], list[Mapping[str, Any]]]] = {}
    for verdict in verdicts:
        gate = verdict.get("next_gate") or {}
        identity = gate.get("key") or f"~{verdict['key']}"
        groups.setdefault(identity, (gate, []))[1].append(verdict)
    return [groups[identity] for identity in sorted(groups, key=natural_key)]


def _member_lines(verdict: Mapping[str, Any], gate: Mapping[str, Any], *, label: str, prefix: str) -> list[str]:
    if verdict.get("sensitive"):
        return []
    lines = []
    fix_line = fixes_line(verdict)
    if fix_line:
        lines.append(fix_line)
    notes = []
    item = evidence_for(verdict, gate.get("key"))
    if item is not None:
        note = discovery_note(verdict, item)
        if note:
            notes.append(note)
    rest = [key for key in verdict.get("gate_chain", []) if key != gate.get("key")]
    if rest:
        notes.append(f"Next after {label}: {', '.join(rest)}.")
    for flag in verdict.get("flags", []):
        if flag.startswith("missing-deployment-ticket:"):
            notes.append(f"No {flag.split(':', 1)[1]} CRM ticket exists yet.")
        elif flag.startswith("release-train-blockers:"):
            _, train, count = flag.split(":")
            notes.append(f"{train} is a release train waiting on {count} open items.")
        elif flag.startswith("delivered-via-setting-change:"):
            notes.append(f"{flag.split(':', 1)[1]} says the fix ships as a setting change.")
    if notes:
        lines.append(" ".join(notes))
    return [f"  {prefix}{ascii_text(line)}" for line in lines]


def _members_text(members: Sequence[Mapping[str, Any]]) -> str:
    return "; ".join(f"{m['key']} {verdict_summary(m)}" for m in members)


def section_qa(report: Mapping[str, Any], **_: Any) -> list[str]:
    reported = _reported(report)
    waiting = [v for v in reported if v["sub_state"] == "2A"]
    not_requested = [v for v in reported if v["sub_state"] == "2B"]
    if not waiting and not not_requested:
        return []
    lines = ["WAITING ON QA REGRESSION"]
    for gate, members in _group_by_gate(waiting):
        if gate.get("key"):
            lines.append(f"- {gate['key']} {gate_status(gate)} -> {_members_text(members)}")
        else:
            lines.append(f"- {_members_text(members)}: {ascii_text(gate.get('description'))}")
        for member in members:
            prefix = f"{member['key']}: " if len(members) > 1 else ""
            lines.extend(_member_lines(member, gate, label="QA", prefix=prefix))
    for verdict in not_requested:
        gate = verdict.get("next_gate") or {}
        lines.append(
            f"- {verdict['key']} {verdict_summary(verdict)} -> QA not requested ({ascii_text(gate.get('description'))})"
        )
        lines.extend(_member_lines(verdict, gate, label="QA", prefix=""))
    footer = filter_line(report, "qa")
    return lines + ([footer] if footer else [])


def section_deployment(report: Mapping[str, Any], **_: Any) -> list[str]:
    reported = _reported(report)
    waiting = [v for v in reported if v["sub_state"] == "2C"]
    downstream: dict[str, tuple[Mapping[str, Any], list[str]]] = {}
    for verdict in reported:
        if verdict["sub_state"] == "2C":
            continue
        gate_key = (verdict.get("next_gate") or {}).get("key")
        chain = list(verdict.get("gate_chain", []))
        for item in verdict.get("evidence", []):
            if (
                item["key"] in chain
                and item["key"] != gate_key
                and item["role"] in DELIVERY_GATE_ROLES
                and item.get("stalled")
            ):
                before = ", ".join(chain[: chain.index(item["key"])])
                downstream.setdefault(item["key"], (item, []))[1].append(
                    f"{verdict['key']} (after {before})" if before else verdict["key"]
                )
    if not waiting and not downstream:
        return []
    lines = ["WAITING ON DEPLOYMENT"]
    for gate, members in _group_by_gate(waiting):
        if gate.get("key"):
            lines.append(f"- {gate['key']} {gate_status(gate)} -> {_members_text(members)}")
        else:
            lines.append(f"- {_members_text(members)}: {ascii_text(gate.get('description'))}")
        for member in members:
            prefix = f"{member['key']}: " if len(members) > 1 else ""
            lines.extend(_member_lines(member, gate, label="deployment", prefix=prefix))
    for key in sorted(downstream, key=natural_key):
        item, escalations = downstream[key]
        owner = ascii_text(item.get("assignee")) or "UNASSIGNED"
        since = (item.get("updated_at") or "")[:10]
        lines.append(
            f"- {key} ({ascii_text(item['status'])}, {owner}, STALLED since {since}) -> {'; '.join(escalations)}"
        )
    footer = filter_line(report, "deployment")
    return lines + ([footer] if footer else [])


def section_close(report: Mapping[str, Any], **_: Any) -> list[str]:
    ready = [v for v in _reported(report) if v["tier"] == 1]
    if not ready:
        return []
    title = "READY TO CLOSE - PLEASE CONFIRM" if any(v["sub_state"] == "1B" for v in ready) else "READY TO CLOSE"
    lines = [title]
    for verdict in ready:
        suffix = " (confirm first)" if verdict["sub_state"] == "1B" else ""
        lines.append(
            f"- {verdict['key']} {verdict_summary(verdict)}: {ascii_text(verdict['current_status'])} -> Closed{suffix}"
        )
        if verdict.get("sensitive"):
            continue
        fix_line = fixes_line(verdict)
        if fix_line:
            lines.append(f"  {fix_line}")
        deployed = [s for s in verdict.get("comment_signals", []) if s["kind"] == "deployed"]
        if deployed:
            first = deployed[0]
            lines.append(f"  A {str(first.get('created') or '')[:10]} comment on {first['key']} says it is deployed.")
        if verdict["sub_state"] == "1B" and verdict.get("needs_decision"):
            lines.append("  Confirm: " + "; ".join(humanize(item) for item in verdict["needs_decision"]) + ".")
    footer = filter_line(report, "close")
    return lines + ([footer] if footer else [])


def _decision_text(verdict: Mapping[str, Any]) -> list[str]:
    decision = verdict.get("decision")
    texts = []
    for item in verdict.get("needs_decision", []):
        if item.startswith("override-contradicted") and decision:
            chain = ", ".join(verdict.get("gate_chain", [])) or ", ".join(verdict.get("vetoes", []))
            first = (verdict.get("gate_chain") or ["the open gate"])[0]
            texts.append(
                f"{ascii_text(decision['by'])} decided '{decision['decision']}' on {decision['at']}, but open "
                f"in-scope gates remain ({chain}). {decision['decision'].capitalize()} now, or keep in "
                f"{ascii_text(verdict['current_status'])} until {first} passes?"
            )
        else:
            texts.append(humanize(item) + ".")
    return texts


def section_decision(report: Mapping[str, Any], **_: Any) -> list[str]:
    candidates = [
        v for v in [*_reported(report), *report.get("umbrellas", [])]
        if v.get("needs_decision") and v["tier"] != 1
    ]
    if not candidates:
        return []
    lines = ["NEEDS A DECISION"]
    for verdict in sorted(candidates, key=lambda v: natural_key(v["key"])):
        if verdict.get("sensitive"):
            lines.append(f"- {verdict['key']}: {verdict_summary(verdict)}")
            continue
        texts = _decision_text(verdict)
        lines.append(f"- {verdict['key']}: {ascii_text(texts[0])}")
        lines.extend(f"  {ascii_text(text)}" for text in texts[1:])
    footer = filter_line(report, "decision")
    return lines + ([footer] if footer else [])


def section_dev(report: Mapping[str, Any], *, max_per_team: int = 6, **_: Any) -> list[str]:
    backlog = report.get("dev_backlog", [])
    orphans = [
        v["key"] for v in _reported(report)
        if v["tier"] == 4 and "orphan-no-dev-link" in v.get("flags", [])
    ]
    if not backlog and not orphans:
        return []
    lines = ["DEV WORK BY TEAM"]
    teams: dict[str, list[Mapping[str, Any]]] = {}
    for item in backlog:
        teams.setdefault(item["team"], []).append(item)
    for team, items in teams.items():
        shown = [
            f"{item['key']} {ascii_text(item['status'])} ({ascii_text(item.get('assignee')) or 'UNASSIGNED'}) -> "
            f"{', '.join(item['escalations'])}"
            for item in items[:max_per_team]
        ]
        more = f" (+{len(items) - max_per_team} more)" if len(items) > max_per_team else ""
        lines.append(f"- {ascii_text(team)} ({len(items)}): " + "; ".join(shown) + more)
    if orphans:
        lines.append(f"- No dev ticket linked ({len(orphans)}): {', '.join(orphans)}")
    footer = filter_line(report, "dev")
    return lines + ([footer] if footer else [])


def section_umbrella(report: Mapping[str, Any], **_: Any) -> list[str]:
    umbrellas = report.get("umbrellas", [])
    if not umbrellas:
        return []
    lines = ["UMBRELLA TRACKERS"]
    for verdict in umbrellas:
        rollup = verdict.get("umbrella") or {}
        owner = ascii_text(verdict.get("assignee")) or "UNASSIGNED"
        head = f"- {verdict['key']} {verdict_summary(verdict)} ({ascii_text(verdict['issue_type'])}, {owner}): "
        total = rollup.get("total", 0)
        if not total:
            detail = "no child issues found"
        elif not rollup.get("open"):
            declined = rollup.get("declined") or []
            extra = f" ({len(declined)} declined: {', '.join(declined)})" if declined else ""
            detail = f"all {total} child issues closed{extra}"
        else:
            detail = f"{rollup['open']} of {total} child issues open ({', '.join(rollup.get('open_children', [])[:6])})"
        lines.append(head + detail + ".")
    footer = filter_line(report, "umbrella")
    return lines + ([footer] if footer else [])


BUILDERS: dict[str, Callable[..., list[str]]] = {
    "qa": section_qa,
    "deployment": section_deployment,
    "close": section_close,
    "decision": section_decision,
    "dev": section_dev,
    "umbrella": section_umbrella,
}


def render_teams(report: Mapping[str, Any], *, section: str = "all", max_per_team: int = 6) -> str:
    totals = report["totals"]
    by_tier = totals["by_tier"]
    lines = [
        f"ENG/UAT escalation triage - as of {_as_of(report)}",
        f"Scope: {ascii_text(report['scope_note'])}.",
        (
            f"Totals: {by_tier['1']} ready to close, {by_tier['2']} waiting on regression or deployment, "
            f"{by_tier['3']} in flight, {by_tier['4']} not started, {totals['umbrellas']} umbrella; "
            f"decision items on {totals['needs_decision']}."
        ),
    ]
    blocks = [
        BUILDERS[name](report, max_per_team=max_per_team)
        for name in TEAMS_SECTIONS
        if section in ("all", name)
    ]
    blocks = [block for block in blocks if block]
    if not blocks:
        blocks = [[f"Nothing to report{'' if section == 'all' else f' in the {section} section'}."]]
    for block in blocks:
        lines.append("")
        lines.extend(block)
    return "\n".join(lines) + "\n"
