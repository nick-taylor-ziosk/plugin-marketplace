"""Embed triage data into the canvas template and write <canvas-dir>/<name>.canvas.tsx."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any, Mapping

from ..errors import UsageError
from ..serialization import stable_json_text, write_text
from .text import SENSITIVE_LABEL, ascii_text, humanize

DATA_MARKER = "/*DATA_JSON*/"
FIRST_LINE_PREFIX = "// eng-uat-triage canvas"
CANVAS_MODULE = "cursor/canvas"
DEFAULT_CANVAS_NAME = "eng-uat-triage"
_IMPORT_SOURCES = re.compile(r"""^\s*(?:import|export)\b[^;]*?\bfrom\s+["']([^"']+)["']""", re.MULTILINE | re.DOTALL)
_DYNAMIC_IMPORT = re.compile(r"""\b(?:require|import)\s*\(""")
_CANVAS_NAME = re.compile(r"^[a-z0-9][a-z0-9-]*$")
SUB_STATE_LABELS = ("1A", "1B", "2A", "2B", "2C", "3", "4")


def _browse(site: str | None, key: str | None) -> str | None:
    return f"https://{site}.atlassian.net/browse/{key}" if site and key else None


def canvas_data(report: Mapping[str, Any]) -> dict[str, Any]:
    run = report["run"]
    site = run.get("site")
    totals = report["totals"]
    escalations = []
    teams_by_key = {}
    for verdict in report.get("escalations", []):
        teams = sorted({fix["team"] for fix in verdict.get("fixes", [])}) or ["No dev ticket"]
        teams_by_key[verdict["key"]] = teams[0]
        gate = verdict.get("next_gate") or {}
        sensitive = bool(verdict.get("sensitive"))
        escalations.append(
            {
                "changesWhen": "" if sensitive else ascii_text(verdict.get("changes_when")),
                "chain": [] if sensitive else [
                    {
                        "key": step["key"],
                        "note": ascii_text(step.get("note")),
                        "role": step["role"],
                        "status": ascii_text(step["status"]),
                    }
                    for step in verdict.get("chain", [])
                ],
                "confidence": verdict["confidence"],
                "currentStatus": ascii_text(verdict["current_status"]),
                "excluded": [] if sensitive else [
                    f"{item['key']} ({ascii_text(item.get('excluded_reason') or item['scope_match'])})"
                    for item in verdict.get("evidence", [])
                    if not item["gates"] and item["role"] in ("qa", "deployment", "implementation")
                ],
                "flags": list(verdict.get("flags", [])),
                "keepsStatus": bool(verdict["keeps_status"]),
                "key": verdict["key"],
                "needsDecision": [humanize(item) for item in verdict.get("needs_decision", [])],
                "nestedUnder": verdict.get("nested_under"),
                "nextGate": ascii_text(
                    f"{gate['key']} - {gate['description']}" if gate.get("key") else gate.get("description") or "none"
                ),
                "owner": ascii_text(verdict["owner"]),
                "recommendedStatus": ascii_text(verdict["recommended_status"]),
                "rung": verdict["rung"],
                "subState": verdict["sub_state"],
                "summary": SENSITIVE_LABEL if sensitive else ascii_text(verdict["summary"]),
                "team": teams[0],
                "url": _browse(site, verdict["key"]),
            }
        )
    umbrellas = []
    for verdict in report.get("umbrellas", []):
        rollup = verdict.get("umbrella") or {}
        umbrellas.append(
            {
                "closed": int(rollup.get("closed", 0)),
                "declined": list(rollup.get("declined", [])),
                "issueType": ascii_text(verdict["issue_type"]),
                "key": verdict["key"],
                "linkedDev": list(rollup.get("linked_dev", [])),
                "open": int(rollup.get("open", 0)),
                "openChildren": list(rollup.get("open_children", [])),
                "owner": ascii_text(verdict["owner"]),
                "summary": SENSITIVE_LABEL if verdict.get("sensitive") else ascii_text(verdict["summary"]),
                "total": int(rollup.get("total", 0)),
                "url": _browse(site, verdict["key"]),
            }
        )
    decisions = [
        {
            "items": [humanize(item) for item in verdict["needs_decision"]],
            "key": verdict["key"],
            "subState": verdict["sub_state"],
            "url": _browse(site, verdict["key"]),
        }
        for verdict in [*report.get("escalations", []), *report.get("umbrellas", [])]
        if verdict.get("needs_decision")
    ]
    return {
        "asOf": run["as_of"],
        "backlog": [
            {
                "assignee": ascii_text(item.get("assignee")) or "UNASSIGNED",
                "blocked": bool(item["blocked"]),
                "escalations": list(item["escalations"]),
                "key": item["key"],
                "priority": ascii_text(item.get("priority")) or "-",
                "status": ascii_text(item["status"]),
                "team": ascii_text(item["team"]),
                "url": _browse(site, item["key"]),
            }
            for item in report.get("dev_backlog", [])
        ],
        "dataQuality": [
            ascii_text(f"{item['code']} {item['subject']}: {item['message']}") for item in report.get("data_quality", [])
        ],
        "decisions": decisions,
        "escalations": escalations,
        "filters": [
            {"label": item["label"], "url": item["url"]} for item in report.get("filters", []) if item.get("url")
        ],
        "gates": [
            {
                "description": ascii_text(gate["description"]),
                "key": gate.get("key"),
                "lastActivity": gate.get("last_activity"),
                "owner": ascii_text(gate["owner"]),
                "role": gate["role"],
                "stalled": bool(gate["stalled"]),
                "status": ascii_text(gate["status"]) if gate.get("status") else None,
                "unassigned": bool(gate["unassigned"]),
                "unblocks": list(gate["unblocks"]),
                "url": _browse(site, gate.get("key")),
            }
            for gate in report.get("gates", [])
        ],
        "runId": run["run_id"],
        "scopeNote": ascii_text(report["scope_note"]),
        "subStates": [
            {"count": int(totals["by_sub_state"].get(label, 0)), "label": label} for label in SUB_STATE_LABELS
        ],
        "totals": {
            "needsDecision": int(totals["needs_decision"]),
            "openEscalations": int(totals["open_escalations"]),
            "reported": int(totals["reported"]),
            "tier1": int(totals["by_tier"]["1"]),
            "tier2": int(totals["by_tier"]["2"]),
            "tier3": int(totals["by_tier"]["3"]),
            "tier4": int(totals["by_tier"]["4"]),
            "umbrellas": int(totals["umbrellas"]),
        },
        "umbrellas": umbrellas,
    }


def verify_canvas_source(text: str) -> None:
    sources = set(_IMPORT_SOURCES.findall(text))
    if sources - {CANVAS_MODULE}:
        raise UsageError(f"canvas may import only from {CANVAS_MODULE}, found {sorted(sources)}")


def verify_template(template: str) -> None:
    if template.count(DATA_MARKER) != 1:
        raise UsageError(f"canvas template must contain exactly one {DATA_MARKER} marker")
    verify_canvas_source(template)
    if _DYNAMIC_IMPORT.search(template):
        raise UsageError("canvas template must not use require() or dynamic import()")


def render_canvas(template: str, report: Mapping[str, Any]) -> str:
    verify_template(template)
    lines = template.replace("\r\n", "\n").split("\n")
    if not lines or not lines[0].startswith(FIRST_LINE_PREFIX):
        raise UsageError(f"canvas template must start with '{FIRST_LINE_PREFIX}'")
    run = report["run"]
    lines[0] = f"{FIRST_LINE_PREFIX} | run {run['run_id']} | as of {run['as_of']}"
    payload = stable_json_text(canvas_data(report), ascii_only=True).rstrip("\n")
    text = "\n".join(lines).replace(DATA_MARKER, payload)
    verify_canvas_source(text)
    return text if text.endswith("\n") else text + "\n"


def write_canvas(canvas_dir: Path, name: str, text: str) -> Path:
    if not _CANVAS_NAME.match(name):
        raise UsageError(f"canvas name {name!r} must be kebab-case")
    path = canvas_dir / f"{name}.canvas.tsx"
    write_text(path, text)
    return path
