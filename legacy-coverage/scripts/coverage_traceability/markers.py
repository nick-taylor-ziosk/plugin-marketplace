"""Canonical test-plan traceability marker projections and validation."""

from __future__ import annotations

import json
import re
from collections import defaultdict
from typing import Any

from .errors import ValidationIssue
from .serialization import normalize_lf, stable_json_text, stable_markdown_text


_OUTCOME_ID = r"OUT-[A-Z0-9][A-Z0-9._-]{0,63}"
_BEGIN = re.compile(rf"^<!-- covtrace:v1:begin ({_OUTCOME_ID}) -->$")
_END = re.compile(rf"^<!-- covtrace:v1:end ({_OUTCOME_ID}) -->$")
_PAYLOAD = re.compile(r"^<!-- covtrace:v1:(\{.*\}) -->$")


def marker_projection(
    outcome: dict[str, Any],
    test_ids: list[str],
) -> dict[str, Any]:
    defer = outcome["defer"]
    return {
        "coverageTargetIds": sorted(outcome["coverageTargetIds"]),
        "deferReason": defer["reason"] if defer is not None else None,
        "disposition": outcome["disposition"],
        "expectedTestLabel": outcome["expectedTestLabel"],
        "outcomeId": outcome["id"],
        "scenarioId": outcome["scenarioId"],
        "testIds": sorted(test_ids),
    }


def expected_marker_projections(
    manifest: dict[str, Any],
) -> dict[str, dict[str, Any]]:
    test_ids_by_outcome: dict[str, list[str]] = defaultdict(list)
    for test in manifest["tests"]:
        for outcome_id in test["semanticOutcomeIds"]:
            test_ids_by_outcome[outcome_id].append(test["id"])
    return {
        outcome["id"]: marker_projection(
            outcome,
            test_ids_by_outcome.get(outcome["id"], []),
        )
        for outcome in manifest["semanticOutcomes"]
    }


def render_marker_blocks(manifest: dict[str, Any]) -> str:
    projections = expected_marker_projections(manifest)
    lines: list[str] = []
    for outcome_id in sorted(projections):
        payload = stable_json_text(projections[outcome_id], compact=True)
        lines.extend(
            [
                f"<!-- covtrace:v1:begin {outcome_id} -->",
                f"<!-- covtrace:v1:{payload} -->",
                f"<!-- covtrace:v1:end {outcome_id} -->",
                "",
            ]
        )
    return stable_markdown_text(lines)


def _duplicate_object_hook(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def validate_test_plan_markers(
    manifest: dict[str, Any],
    text: str,
) -> list[ValidationIssue]:
    expected = expected_marker_projections(manifest)
    issues: list[ValidationIssue] = []
    blocks: dict[str, tuple[int, Any, str]] = {}
    active_id: str | None = None
    active_line = 0
    payload_value: Any = None
    payload_text: str | None = None

    for line_number, line in enumerate(normalize_lf(text).split("\n"), start=1):
        path = f"test-plan:{line_number}"
        begin = _BEGIN.fullmatch(line)
        end = _END.fullmatch(line)
        payload = _PAYLOAD.fullmatch(line)

        if begin:
            outcome_id = begin.group(1)
            if active_id is not None:
                issues.append(
                    ValidationIssue(
                        path,
                        "NESTED_MARKER_BLOCK",
                        f"cannot begin {outcome_id} inside {active_id}",
                    )
                )
                continue
            active_id = outcome_id
            active_line = line_number
            payload_value = None
            payload_text = None
            continue

        if end:
            outcome_id = end.group(1)
            if active_id is None:
                issues.append(
                    ValidationIssue(
                        path,
                        "UNEXPECTED_MARKER_END",
                        f"end marker for {outcome_id} has no open block",
                    )
                )
                continue
            if outcome_id != active_id:
                issues.append(
                    ValidationIssue(
                        path,
                        "MARKER_ID_MISMATCH",
                        f"end marker {outcome_id} does not match begin marker {active_id}",
                    )
                )
            if payload_text is None:
                issues.append(
                    ValidationIssue(
                        f"test-plan:{active_line}",
                        "MISSING_MARKER_PAYLOAD",
                        f"block {active_id} has no payload",
                    )
                )
            if active_id in blocks:
                issues.append(
                    ValidationIssue(
                        f"test-plan:{active_line}",
                        "DUPLICATE_MARKER_BLOCK",
                        f"block {active_id} appears more than once",
                    )
                )
            else:
                blocks[active_id] = (active_line, payload_value, payload_text or "")
            active_id = None
            payload_value = None
            payload_text = None
            continue

        if payload:
            if active_id is None:
                issues.append(
                    ValidationIssue(
                        path,
                        "PAYLOAD_OUTSIDE_BLOCK",
                        "traceability payload must be inside a marker block",
                    )
                )
                continue
            if payload_text is not None:
                issues.append(
                    ValidationIssue(
                        path,
                        "DUPLICATE_MARKER_PAYLOAD",
                        f"block {active_id} contains more than one payload",
                    )
                )
                continue
            payload_text = payload.group(1)
            try:
                payload_value = json.loads(
                    payload_text,
                    object_pairs_hook=_duplicate_object_hook,
                    parse_constant=lambda value: (_ for _ in ()).throw(
                        ValueError(f"invalid JSON constant {value}")
                    ),
                )
            except (json.JSONDecodeError, ValueError) as exc:
                issues.append(
                    ValidationIssue(
                        path,
                        "MALFORMED_MARKER_PAYLOAD",
                        f"invalid payload JSON: {exc}",
                    )
                )
                payload_value = None
                continue
            canonical = stable_json_text(payload_value, compact=True)
            if payload_text != canonical:
                issues.append(
                    ValidationIssue(
                        path,
                        "NONCANONICAL_MARKER_PAYLOAD",
                        f"payload must be canonical JSON: {canonical}",
                    )
                )
            continue

        if "covtrace:v1:" in line:
            issues.append(
                ValidationIssue(
                    path,
                    "MALFORMED_MARKER",
                    "traceability marker is not in canonical v1 form",
                )
            )
        elif active_id is not None:
            issues.append(
                ValidationIssue(
                    path,
                    "MARKER_BLOCK_CONTENT",
                    f"block {active_id} may contain only its canonical payload",
                )
            )

    if active_id is not None:
        issues.append(
            ValidationIssue(
                f"test-plan:{active_line}",
                "UNTERMINATED_MARKER_BLOCK",
                f"block {active_id} is not terminated",
            )
        )

    for outcome_id, (line_number, actual, _) in sorted(blocks.items()):
        if outcome_id not in expected:
            issues.append(
                ValidationIssue(
                    f"test-plan:{line_number}",
                    "UNKNOWN_MARKER_OUTCOME",
                    f"unknown semantic outcome {outcome_id}",
                )
            )
        elif actual != expected[outcome_id]:
            canonical = stable_json_text(expected[outcome_id], compact=True)
            issues.append(
                ValidationIssue(
                    f"test-plan:{line_number}",
                    "STALE_MARKER_PAYLOAD",
                    f"payload differs from manifest projection; expected {canonical}",
                )
            )

    for outcome_id in sorted(expected.keys() - blocks.keys()):
        issues.append(
            ValidationIssue(
                "test-plan",
                "MISSING_MARKER_BLOCK",
                f"missing traceability block for {outcome_id}",
            )
        )

    return sorted(set(issues))

