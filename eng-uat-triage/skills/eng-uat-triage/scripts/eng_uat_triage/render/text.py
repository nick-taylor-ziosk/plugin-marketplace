"""Shared ASCII-safe text helpers for the plain-text renderers."""

from __future__ import annotations

import unicodedata
from typing import Any, Mapping

SENSITIVE_LABEL = "security-sensitive, see Jira"
_PUNCTUATION = {
    "\u2018": "'",
    "\u2019": "'",
    "\u201c": '"',
    "\u201d": '"',
    "\u2013": "-",
    "\u2014": "-",
    "\u2026": "...",
    "\u00a0": " ",
    "\u2192": "->",
}


def ascii_text(value: Any) -> str:
    text = "" if value is None else str(value)
    for source, replacement in _PUNCTUATION.items():
        text = text.replace(source, replacement)
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii")
    return " ".join(text.split())


def verdict_summary(verdict: Mapping[str, Any]) -> str:
    return SENSITIVE_LABEL if verdict.get("sensitive") else ascii_text(verdict.get("summary"))


def humanize(item: str) -> str:
    code, separator, rest = item.partition(":")
    if not separator:
        return ascii_text(item)
    return ascii_text(f"{code.replace('-', ' ')} {rest.strip()}")


def released_text(fix: Mapping[str, Any]) -> str:
    if fix.get("version_released"):
        date = fix.get("version_release_date")
        return f"released {date}" if date else "released"
    parts = ["unreleased"]
    if fix.get("version_release_date"):
        parts.append(f"planned {fix['version_release_date']}")
    if fix.get("slipped"):
        parts.append("slipped")
    return ", ".join(parts)


def fix_text(fix: Mapping[str, Any]) -> str:
    text = f"{fix['key']} {fix['status']}"
    if fix.get("resolution"):
        text += f" ({fix['resolution']})"
    if fix.get("version"):
        text += f", in {fix['version']} ({released_text(fix)})"
    elif fix.get("channel") == "content" and fix.get("outcome") == "success":
        text += ", content change with no build"
    if fix.get("channel") == "saas" and fix.get("version_released"):
        text += ", SaaS fix live once released"
    return ascii_text(text)


def fixes_line(verdict: Mapping[str, Any]) -> str | None:
    fixes = [fix for fix in verdict.get("fixes", []) if not fix.get("declined")]
    if not fixes:
        return None
    return "Fix: " + "; ".join(fix_text(fix) for fix in fixes) + "."


def gate_status(gate: Mapping[str, Any]) -> str:
    parts = []
    if gate.get("status"):
        parts.append(ascii_text(gate["status"]))
    parts.append("UNASSIGNED" if gate.get("unassigned") else ascii_text(gate.get("assignee") or gate.get("owner")))
    if gate.get("stalled") and gate.get("last_activity"):
        parts.append(f"STALLED since {gate['last_activity']}")
    return "(" + ", ".join(parts) + ")"


def evidence_for(verdict: Mapping[str, Any], key: str | None) -> Mapping[str, Any] | None:
    if key is None:
        return None
    for item in verdict.get("evidence", []):
        if item["key"] == key:
            return item
    return None


def _trail_sources(item: Mapping[str, Any], method: str) -> str:
    sources = [
        entry.partition(":")[2]
        for entry in item.get("trail", [])
        if entry.partition(":")[0] == method and entry.partition(":")[2]
    ]
    return ", ".join(sources)


def discovery_note(verdict: Mapping[str, Any], item: Mapping[str, Any]) -> str | None:
    methods = set(item.get("discovered_by", []))
    if methods & {"direct-link", "dev-link"}:
        return None
    if "key-text" in methods:
        reason = f"found because it names {_trail_sources(item, 'key-text')}"
    elif "version-text" in methods:
        reason = f"found because it names build {_trail_sources(item, 'version-text')}"
    else:
        reason = f"found through its link to {_trail_sources(item, 'delivery-link')}"
    return f"Not linked to {verdict['key']}; {reason}."


def filter_line(report: Mapping[str, Any], bucket: str) -> str | None:
    for item in report.get("filters", []):
        if item["bucket"] == bucket and item.get("url"):
            return f"Jira: {item['url']}"
    return None
