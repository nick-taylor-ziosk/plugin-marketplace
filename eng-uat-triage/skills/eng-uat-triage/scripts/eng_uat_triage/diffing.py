"""Compare two triage-report.v1 documents."""

from __future__ import annotations

from typing import Any, Mapping

from .keys import sort_keys
from .models import ChangeItem, Changes

TRACKED_FIELDS = ("tier", "current_status", "recommended_status", "next_gate")


def _index(report: Mapping[str, Any]) -> dict[str, Mapping[str, Any]]:
    verdicts = [*report.get("escalations", []), *report.get("umbrellas", [])]
    return {verdict["key"]: verdict for verdict in verdicts}


def _value(verdict: Mapping[str, Any], field: str) -> str | None:
    if field == "tier":
        return str(verdict.get("sub_state"))
    if field == "next_gate":
        gate = verdict.get("next_gate")
        if not gate:
            return None
        return gate.get("key") or gate.get("description")
    value = verdict.get(field)
    return None if value is None else str(value)


def diff_reports(old: Mapping[str, Any], new: Mapping[str, Any]) -> Changes:
    before = _index(old)
    after = _index(new)
    changed = [
        ChangeItem(key=key, field=field, before=_value(before[key], field), after=_value(after[key], field))
        for key in sort_keys(before.keys() & after.keys())
        for field in TRACKED_FIELDS
        if _value(before[key], field) != _value(after[key], field)
    ]
    return Changes(
        since_run=str(old.get("run", {}).get("run_id", "")),
        added=tuple(sort_keys(after.keys() - before.keys())),
        removed=tuple(sort_keys(before.keys() - after.keys())),
        changed=tuple(changed),
    )
