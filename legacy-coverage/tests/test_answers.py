from __future__ import annotations

import unittest

from support import clone, issue_codes, make_scenario_manifest

from coverage_traceability.answers import (
    QA_ANSWERS_EVIDENCE_ID,
    apply_answers,
)
from coverage_traceability.errors import ValidationError
from coverage_traceability.manifest import validate_manifest
from coverage_traceability.render import render_scenarios


QUESTIONNAIRE_LOGICAL = ".coverage-tmp/Matrix.scenarios-qa.md"
MANIFEST_LOGICAL = ".coverage-tmp/Matrix.traceability.v1.json"


def _open_manifest(**kwargs):
    return make_scenario_manifest(
        status="OPEN",
        disposition="DEFER",
        label=None,
        defer_reason="unanswered",
        **kwargs,
    )


def _fill_status_note(markdown: str, *, status: str, note: str = "") -> str:
    lines = []
    for line in markdown.splitlines():
        if line.startswith("- Status:"):
            lines.append(f"- Status: {status}")
        elif line.startswith("- Note:"):
            lines.append(f"- Note:{f' {note}' if note else ''}")
        else:
            lines.append(line)
    return "\n".join(lines) + "\n"


def _apply(manifest, markdown: str):
    return apply_answers(
        manifest,
        markdown,
        questionnaire_logical=QUESTIONNAIRE_LOGICAL,
    )


def _assert_valid(manifest) -> None:
    issues = validate_manifest(manifest, manifest_logical_path=MANIFEST_LOGICAL)
    if issues:
        raise AssertionError("\n".join(issue.format() for issue in issues))


class ScenarioAnswerTests(unittest.TestCase):
    def test_render_emits_status_and_note_immediately_after_question(self) -> None:
        markdown = render_scenarios(_open_manifest())
        lines = markdown.splitlines()
        question_index = next(
            index for index, line in enumerate(lines) if line.startswith("- Question:")
        )

        self.assertEqual("- Status: OPEN", lines[question_index + 1])
        self.assertEqual("- Note:", lines[question_index + 2])
        self.assertNotIn("- Answer:", markdown)
        self.assertIn("apply with `covtrace apply-answers`", markdown)
        self.assertLess(
            question_index + 2,
            next(index for index, line in enumerate(lines) if line.startswith("- Evidence:")),
        )

    def test_round_trip_open_to_confirm_observed(self) -> None:
        manifest = _open_manifest()
        filled = _fill_status_note(
            render_scenarios(manifest),
            status="CONFIRM-OBSERVED",
            note="Keep current behavior.",
        )

        updated, count = _apply(manifest, filled)
        _assert_valid(updated)

        scenario = updated["scenarios"][0]
        self.assertEqual(1, count)
        self.assertEqual("CONFIRM-OBSERVED", scenario["status"])
        self.assertEqual("Keep current behavior.", scenario["answer"])
        self.assertEqual("LOCK", updated["semanticOutcomes"][0]["disposition"])
        self.assertEqual("[characterization]", updated["semanticOutcomes"][0]["expectedTestLabel"])
        self.assertIsNone(updated["semanticOutcomes"][0]["defer"])
        self.assertIn(QA_ANSWERS_EVIDENCE_ID, scenario["evidenceIds"])
        self.assertIn(
            QA_ANSWERS_EVIDENCE_ID,
            updated["semanticOutcomes"][0]["evidenceIds"],
        )

        rerendered = render_scenarios(updated)
        question_index = next(
            index
            for index, line in enumerate(rerendered.splitlines())
            if line.startswith("- Question:")
        )
        lines = rerendered.splitlines()
        self.assertEqual("- Status: CONFIRM-OBSERVED", lines[question_index + 1])
        self.assertEqual("- Note: Keep current behavior.", lines[question_index + 2])

    def test_bug_without_note_fails(self) -> None:
        manifest = _open_manifest()
        filled = _fill_status_note(render_scenarios(manifest), status="BUG")

        with self.assertRaises(ValidationError) as raised:
            _apply(manifest, filled)

        self.assertIn("ANSWER_BUG_NOTE_REQUIRED", issue_codes(list(raised.exception.issues)))

    def test_missing_answer_block_fails(self) -> None:
        manifest = _open_manifest()
        lines = [
            line
            for line in render_scenarios(manifest).splitlines()
            if not line.startswith("- Status:") and not line.startswith("- Note:")
        ]
        stripped = "\n".join(lines) + "\n"

        with self.assertRaises(ValidationError) as raised:
            _apply(manifest, stripped)

        self.assertIn("ANSWER_BLOCK_MISSING", issue_codes(list(raised.exception.issues)))

    def test_scenario_id_set_mismatch_fails(self) -> None:
        manifest = _open_manifest()
        extra = (
            render_scenarios(manifest)
            + "### SCN-TWO — Extra\n"
            + "- Question: Extra?\n"
            + "- Status: OPEN\n"
            + "- Note:\n"
        )

        with self.assertRaises(ValidationError) as raised:
            _apply(manifest, extra)

        self.assertIn("ANSWER_SCENARIO_MISMATCH", issue_codes(list(raised.exception.issues)))

    def test_boilerplate_confirm_defers_with_boilerplate_reason(self) -> None:
        manifest = _open_manifest(branch_kind="boilerplate")
        filled = _fill_status_note(
            render_scenarios(manifest),
            status="CONFIRM-OBSERVED",
        )

        updated, _ = _apply(manifest, filled)
        _assert_valid(updated)
        outcome = updated["semanticOutcomes"][0]
        self.assertEqual("DEFER", outcome["disposition"])
        self.assertIsNone(outcome["expectedTestLabel"])
        self.assertEqual("boilerplate", outcome["defer"]["reason"])

    def test_mixed_boilerplate_without_decision_defers_boilerplate(self) -> None:
        manifest = _open_manifest(
            branch_kind="mixed",
            mixed_kinds=["boilerplate", "exception-edge"],
        )
        filled = _fill_status_note(render_scenarios(manifest), status="RATIFIED")

        updated, _ = _apply(manifest, filled)
        _assert_valid(updated)
        outcome = updated["semanticOutcomes"][0]
        self.assertEqual("DEFER", outcome["disposition"])
        self.assertEqual("boilerplate", outcome["defer"]["reason"])

    def test_exception_edge_confirm_defers_compiler_noise(self) -> None:
        manifest = _open_manifest(branch_kind="exception-edge")
        filled = _fill_status_note(render_scenarios(manifest), status="CONFIRM-OBSERVED")

        updated, _ = _apply(manifest, filled)
        _assert_valid(updated)
        outcome = updated["semanticOutcomes"][0]
        self.assertEqual("DEFER", outcome["disposition"])
        self.assertIsNone(outcome["expectedTestLabel"])
        self.assertEqual("compiler-noise", outcome["defer"]["reason"])

    def test_decision_ratified_locks_with_spec_label(self) -> None:
        manifest = _open_manifest(branch_kind="decision")
        filled = _fill_status_note(
            render_scenarios(manifest),
            status="RATIFIED",
            note="This is required.",
        )

        updated, _ = _apply(manifest, filled)
        _assert_valid(updated)
        outcome = updated["semanticOutcomes"][0]
        self.assertEqual("LOCK", outcome["disposition"])
        self.assertEqual("[spec]", outcome["expectedTestLabel"])
        self.assertIsNone(outcome["defer"])

    def test_unchanged_open_is_noop(self) -> None:
        manifest = _open_manifest()
        updated, count = _apply(manifest, render_scenarios(manifest))

        self.assertEqual(0, count)
        self.assertEqual("OPEN", updated["scenarios"][0]["status"])
        self.assertIsNone(updated["scenarios"][0]["answer"])
        self.assertEqual(
            ["EVD-SOURCE"],
            [item["id"] for item in updated["evidence"]],
        )

    def test_empty_note_defaults_to_proposed_then_observed(self) -> None:
        proposed = make_scenario_manifest(
            status="PROPOSED",
            disposition="DEFER",
            label=None,
            defer_reason="unanswered",
        )
        filled = _fill_status_note(render_scenarios(proposed), status="CONFIRM-OBSERVED")

        updated, _ = _apply(proposed, filled)
        _assert_valid(updated)
        self.assertEqual("Use the proposed behavior.", updated["scenarios"][0]["answer"])

        open_manifest = _open_manifest()
        filled_open = _fill_status_note(
            render_scenarios(open_manifest),
            status="CONFIRM-OBSERVED",
        )
        updated_open, _ = _apply(open_manifest, filled_open)
        self.assertEqual("Observed behavior.", updated_open["scenarios"][0]["answer"])

    def test_second_apply_reuses_ratification_evidence(self) -> None:
        manifest = _open_manifest()
        first, _ = _apply(
            manifest,
            _fill_status_note(
                render_scenarios(manifest),
                status="CONFIRM-OBSERVED",
                note="First note.",
            ),
        )
        second, _ = _apply(
            first,
            _fill_status_note(
                render_scenarios(first),
                status="CONFIRM-OBSERVED",
                note="Second note.",
            ),
        )
        _assert_valid(second)

        evidence_ids = [item["id"] for item in second["evidence"]]
        self.assertEqual(1, evidence_ids.count(QA_ANSWERS_EVIDENCE_ID))
        self.assertEqual("Second note.", second["scenarios"][0]["answer"])

    def test_existing_move_is_not_downgraded_on_reapply(self) -> None:
        manifest = clone(
            make_scenario_manifest(status="RATIFIED", disposition="MOVE", label="[spec]")
        )
        filled = _fill_status_note(
            render_scenarios(manifest),
            status="RATIFIED",
            note="Use the answered behavior.",
        )

        updated, count = _apply(manifest, filled)
        _assert_valid(updated)
        self.assertEqual(1, count)
        self.assertEqual("MOVE", updated["semanticOutcomes"][0]["disposition"])
        self.assertEqual("[spec]", updated["semanticOutcomes"][0]["expectedTestLabel"])


if __name__ == "__main__":
    unittest.main()
