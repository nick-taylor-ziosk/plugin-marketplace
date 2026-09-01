"""Parse Status/Note questionnaire answers and apply them to a v1 manifest."""

from __future__ import annotations

import copy
import re
from collections import defaultdict
from dataclasses import dataclass
from typing import Any

from .errors import ValidationError, ValidationIssue
from .manifest import canonicalize_manifest


ALLOWED_STATUSES = (
    "OPEN",
    "PROPOSED",
    "CONFIRM-OBSERVED",
    "RATIFIED",
    "BUG",
)
QA_ANSWERS_EVIDENCE_ID = "EVD-QA-ANSWERS"
QA_ANSWERS_SUMMARY = (
    "Human Status/Note answers applied from the scenario questionnaire."
)
_BEHAVIORAL_KINDS = frozenset({"decision", "error-handler"})
_HEADING_RE = re.compile(r"^### (SCN-[A-Z0-9][A-Z0-9._-]{0,63})\b", re.MULTILINE)
_STATUS_RE = re.compile(r"^- Status:(.*)$")
_NOTE_RE = re.compile(r"^- Note:(.*)$")


@dataclass(frozen=True)
class QuestionnaireAnswer:
    scenario_id: str
    status: str
    note: str


def _issue(
    issues: list[ValidationIssue],
    path: str,
    code: str,
    message: str,
) -> None:
    issues.append(ValidationIssue(path, code, message))


def _iter_sections(text: str) -> list[tuple[str, str]]:
    matches = list(_HEADING_RE.finditer(text))
    sections: list[tuple[str, str]] = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        sections.append((match.group(1), text[match.start() : end]))
    return sections


def parse_questionnaire(text: str) -> tuple[list[QuestionnaireAnswer], list[ValidationIssue]]:
    """Parse every SCN heading's Status/Note block immediately under Question."""

    issues: list[ValidationIssue] = []
    answers: list[QuestionnaireAnswer] = []
    seen: set[str] = set()
    for scenario_id, body in _iter_sections(text):
        path = f"$questionnaire.{scenario_id}"
        if scenario_id in seen:
            _issue(
                issues,
                path,
                "ANSWER_SCENARIO_MISMATCH",
                f"duplicate scenario heading {scenario_id}",
            )
            continue
        seen.add(scenario_id)
        lines = body.splitlines()
        question_index = next(
            (index for index, line in enumerate(lines) if line.startswith("- Question:")),
            None,
        )
        if question_index is None or question_index + 2 >= len(lines):
            _issue(
                issues,
                path,
                "ANSWER_BLOCK_MISSING",
                "the two lines after - Question: must be - Status: and - Note:",
            )
            answers.append(QuestionnaireAnswer(scenario_id, "", ""))
            continue
        status_match = _STATUS_RE.fullmatch(lines[question_index + 1])
        note_match = _NOTE_RE.fullmatch(lines[question_index + 2])
        if status_match is None or note_match is None:
            _issue(
                issues,
                path,
                "ANSWER_BLOCK_MISSING",
                "the two lines after - Question: must be - Status: and - Note:",
            )
            answers.append(QuestionnaireAnswer(scenario_id, "", ""))
            continue
        status = status_match.group(1).strip()
        note = note_match.group(1).strip()
        if status and status not in ALLOWED_STATUSES:
            _issue(
                issues,
                f"{path}.status",
                "ANSWER_STATUS_INVALID",
                f"status must be one of {list(ALLOWED_STATUSES)}, got {status!r}",
            )
        answers.append(QuestionnaireAnswer(scenario_id, status, note))
    return answers, issues


def _is_noop(answer: QuestionnaireAnswer, current_status: str) -> bool:
    if not answer.status:
        return True
    return answer.status in ("OPEN", "PROPOSED") and answer.status == current_status


def _component_kinds(target: dict[str, Any]) -> set[str]:
    kind = target["branchKind"]
    if kind == "mixed":
        return set(target.get("mixedKinds") or [])
    return {kind}


def _is_boilerplate_exclusion(target: dict[str, Any]) -> bool:
    kinds = _component_kinds(target)
    return "boilerplate" in kinds and not (kinds & _BEHAVIORAL_KINDS)


def _is_compiler_noise(target: dict[str, Any]) -> bool:
    kinds = _component_kinds(target)
    return "exception-edge" in kinds and not (kinds & _BEHAVIORAL_KINDS)


def _confirmed_label(status: str) -> str:
    return "[spec]" if status == "RATIFIED" else "[characterization]"


def _defer(reason: str, detail: str) -> dict[str, str]:
    return {"reason": reason, "detail": detail}


def _inherit_disposition(
    outcome: dict[str, Any],
    targets: dict[str, dict[str, Any]],
    status: str,
) -> None:
    if status in ("OPEN", "PROPOSED"):
        outcome["disposition"] = "DEFER"
        outcome["expectedTestLabel"] = None
        outcome["defer"] = _defer(
            "unanswered",
            "Awaiting a human Status/Note answer.",
        )
        return
    if status == "BUG":
        outcome["disposition"] = "DEFER"
        outcome["expectedTestLabel"] = None
        outcome["defer"] = _defer("bug", "Confirmed as a bug; no auto-spec test.")
        return
    records = [targets[target_id] for target_id in outcome["coverageTargetIds"]]
    if records and all(_is_boilerplate_exclusion(item) for item in records):
        outcome["disposition"] = "DEFER"
        outcome["expectedTestLabel"] = None
        outcome["defer"] = _defer(
            "boilerplate",
            "Confirmed as boilerplate exclusion.",
        )
        return
    if records and all(_is_compiler_noise(item) for item in records):
        outcome["disposition"] = "DEFER"
        outcome["expectedTestLabel"] = None
        outcome["defer"] = _defer(
            "compiler-noise",
            "Confirmed as compiler-noise exclusion.",
        )
        return
    outcome["disposition"] = "LOCK"
    outcome["expectedTestLabel"] = _confirmed_label(status)
    outcome["defer"] = None


def _should_replace_disposition(
    old_status: str,
    new_status: str,
    outcome: dict[str, Any],
) -> bool:
    if new_status in ("OPEN", "PROPOSED", "BUG"):
        return True
    if old_status in ("OPEN", "PROPOSED", "BUG"):
        return True
    defer = outcome.get("defer")
    return (
        outcome["disposition"] == "DEFER"
        and isinstance(defer, dict)
        and defer.get("reason") == "unanswered"
    )


def _resolved_answer(note: str, scenario: dict[str, Any]) -> str:
    if note:
        return note
    proposed = scenario.get("proposedBehavior")
    if proposed:
        return proposed
    return scenario["observedBehavior"]


def _ensure_qa_evidence(manifest: dict[str, Any], questionnaire_logical: str) -> None:
    record = {
        "id": QA_ANSWERS_EVIDENCE_ID,
        "kind": "ratification",
        "summary": QA_ANSWERS_SUMMARY,
        "citation": {"type": "record", "value": questionnaire_logical},
    }
    for index, existing in enumerate(manifest["evidence"]):
        if existing["id"] == QA_ANSWERS_EVIDENCE_ID:
            manifest["evidence"][index] = record
            return
    manifest["evidence"].append(record)


def _attach_evidence(record: dict[str, Any], evidence_id: str) -> None:
    if evidence_id not in record["evidenceIds"]:
        record["evidenceIds"].append(evidence_id)


def apply_answers(
    manifest: dict[str, Any],
    questionnaire_text: str,
    *,
    questionnaire_logical: str,
) -> tuple[dict[str, Any], int]:
    """Apply Status/Note answers into a deep-copied, canonicalized manifest."""

    answers, issues = parse_questionnaire(questionnaire_text)
    expected = {scenario["id"] for scenario in manifest["scenarios"]}
    found = [answer.scenario_id for answer in answers]
    found_set = set(found)
    if found_set != expected:
        _issue(
            issues,
            "$questionnaire",
            "ANSWER_SCENARIO_MISMATCH",
            "questionnaire scenario IDs "
            f"{sorted(found_set)} do not match the manifest {sorted(expected)}",
        )
    by_id = {scenario["id"]: scenario for scenario in manifest["scenarios"]}
    for answer in answers:
        if answer.scenario_id not in by_id:
            continue
        if _is_noop(answer, by_id[answer.scenario_id]["status"]):
            continue
        if answer.status == "BUG" and not answer.note:
            _issue(
                issues,
                f"$questionnaire.{answer.scenario_id}.note",
                "ANSWER_BUG_NOTE_REQUIRED",
                "BUG requires a nonempty Note describing the expected behavior",
            )
        if (
            answer.status == "PROPOSED"
            and not answer.note
            and not by_id[answer.scenario_id].get("proposedBehavior")
        ):
            _issue(
                issues,
                f"$questionnaire.{answer.scenario_id}.note",
                "ANSWER_PROPOSED_NOTE_REQUIRED",
                "PROPOSED requires a nonempty Note or an existing proposedBehavior",
            )
    if issues:
        raise ValidationError(issues)

    result = copy.deepcopy(manifest)
    scenarios = {item["id"]: item for item in result["scenarios"]}
    outcomes_by_scenario: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for outcome in result["semanticOutcomes"]:
        outcomes_by_scenario[outcome["scenarioId"]].append(outcome)
    targets = {item["id"]: item for item in result["coverageTargets"]}
    updated_ids: list[str] = []

    for answer in answers:
        scenario = scenarios[answer.scenario_id]
        old_status = scenario["status"]
        if _is_noop(answer, old_status):
            continue
        new_status = answer.status
        if new_status == "OPEN":
            scenario["status"] = "OPEN"
            scenario["proposedBehavior"] = None
            scenario["answer"] = None
        elif new_status == "PROPOSED":
            scenario["status"] = "PROPOSED"
            scenario["answer"] = None
            if answer.note:
                scenario["proposedBehavior"] = answer.note
        elif new_status == "BUG":
            scenario["status"] = "BUG"
            scenario["answer"] = answer.note
        else:
            scenario["status"] = new_status
            scenario["answer"] = _resolved_answer(answer.note, scenario)
        for outcome in outcomes_by_scenario[answer.scenario_id]:
            if _should_replace_disposition(old_status, new_status, outcome):
                _inherit_disposition(outcome, targets, new_status)
            elif new_status in ("RATIFIED", "CONFIRM-OBSERVED") and outcome[
                "disposition"
            ] in ("MOVE", "LOCK"):
                outcome["expectedTestLabel"] = _confirmed_label(new_status)
        updated_ids.append(answer.scenario_id)

    if updated_ids:
        _ensure_qa_evidence(result, questionnaire_logical)
        updated = set(updated_ids)
        for scenario in result["scenarios"]:
            if scenario["id"] in updated:
                _attach_evidence(scenario, QA_ANSWERS_EVIDENCE_ID)
        for outcome in result["semanticOutcomes"]:
            if outcome["scenarioId"] in updated:
                _attach_evidence(outcome, QA_ANSWERS_EVIDENCE_ID)

    return canonicalize_manifest(result), len(updated_ids)
