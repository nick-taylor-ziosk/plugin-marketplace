from __future__ import annotations

import unittest

from support import (
    MANIFEST_FIXTURES,
    MANIFEST_LOGICAL_PATH,
    clone,
    issue_codes,
    load_json,
    make_scenario_manifest,
)

from coverage_traceability.manifest import validate_manifest


def _record_citation() -> dict[str, str]:
    return {"type": "record", "value": "record-1"}


def _repository_citation() -> dict[str, object]:
    return {
        "type": "repository",
        "repositoryId": "REPO-MAIN",
        "file": "src/Widget.cs",
        "line": 7,
    }


def _uri_citation() -> dict[str, str]:
    return {"type": "uri", "uri": "https://example.test/evidence"}


def _test_run_citation(command: str = "python -m unittest WidgetTests") -> dict[str, object]:
    return {
        "type": "test-run",
        "command": command,
        "exitCode": 0,
    }


class StatusDispositionMatrixTests(unittest.TestCase):
    def test_every_allowed_status_disposition_label_and_defer_tuple_is_valid(self) -> None:
        valid_cases = [
            ("OPEN", "DEFER", None, "unanswered", "decision", None, False),
            ("PROPOSED", "DEFER", None, "unanswered", "decision", None, False),
            ("BUG", "DEFER", None, "bug", "decision", None, False),
            ("RATIFIED", "MOVE", "[spec]", None, "decision", None, False),
            ("RATIFIED", "LOCK", "[spec]", None, "decision", None, False),
            (
                "CONFIRM-OBSERVED",
                "MOVE",
                "[characterization]",
                None,
                "decision",
                None,
                False,
            ),
            (
                "CONFIRM-OBSERVED",
                "LOCK",
                "[characterization]",
                None,
                "decision",
                None,
                False,
            ),
            ("RATIFIED", "DEFER", None, "seam", "decision", None, True),
            ("RATIFIED", "DEFER", None, "unreachable", "decision", None, False),
            ("RATIFIED", "DEFER", None, "boilerplate", "boilerplate", None, False),
            (
                "RATIFIED",
                "DEFER",
                None,
                "compiler-noise",
                "exception-edge",
                None,
                False,
            ),
            (
                "CONFIRM-OBSERVED",
                "DEFER",
                None,
                "seam",
                "decision",
                None,
                True,
            ),
            (
                "CONFIRM-OBSERVED",
                "DEFER",
                None,
                "unreachable",
                "decision",
                None,
                False,
            ),
            (
                "CONFIRM-OBSERVED",
                "DEFER",
                None,
                "boilerplate",
                "mixed",
                ["boilerplate", "decision"],
                False,
            ),
            (
                "CONFIRM-OBSERVED",
                "DEFER",
                None,
                "compiler-noise",
                "mixed",
                ["decision", "exception-edge"],
                False,
            ),
        ]

        for case in valid_cases:
            status, disposition, label, reason, kind, mixed, seam = case
            with self.subTest(status=status, disposition=disposition, reason=reason):
                manifest = make_scenario_manifest(
                    status=status,
                    disposition=disposition,
                    label=label,
                    defer_reason=reason,
                    branch_kind=kind,
                    mixed_kinds=mixed,
                    include_seam=seam,
                )

                issues = validate_manifest(manifest)

                self.assertEqual([], issues)

    def test_invalid_status_disposition_and_label_tuples_are_rejected(self) -> None:
        invalid_cases = [
            ("OPEN", "MOVE", "[spec]", None, "STATUS_DISPOSITION_MISMATCH"),
            ("PROPOSED", "LOCK", "[spec]", None, "STATUS_DISPOSITION_MISMATCH"),
            ("BUG", "MOVE", "[spec]", None, "STATUS_DISPOSITION_MISMATCH"),
            ("RATIFIED", "MOVE", "[characterization]", None, "STATUS_LABEL_MISMATCH"),
            (
                "CONFIRM-OBSERVED",
                "LOCK",
                "[spec]",
                None,
                "STATUS_LABEL_MISMATCH",
            ),
            ("RATIFIED", "DEFER", None, "unanswered", "RATIFIED_DEFER_MISMATCH"),
            (
                "CONFIRM-OBSERVED",
                "DEFER",
                None,
                "bug",
                "RATIFIED_DEFER_MISMATCH",
            ),
        ]

        for status, disposition, label, reason, expected_code in invalid_cases:
            with self.subTest(status=status, disposition=disposition, reason=reason):
                manifest = make_scenario_manifest(
                    status=status,
                    disposition=disposition,
                    label=label,
                    defer_reason=reason,
                )

                issues = validate_manifest(manifest)

                self.assertIn(expected_code, issue_codes(issues))

    def test_compiler_noise_requires_exception_edge_classification(self) -> None:
        manifest = make_scenario_manifest(
            disposition="DEFER",
            label=None,
            defer_reason="compiler-noise",
            branch_kind="decision",
        )

        issues = validate_manifest(manifest)

        self.assertIn("COMPILER_NOISE_CLASSIFICATION", issue_codes(issues))

    def test_boilerplate_defer_requires_boilerplate_classification(self) -> None:
        manifest = make_scenario_manifest(
            disposition="DEFER",
            label=None,
            defer_reason="boilerplate",
            branch_kind="decision",
        )

        issues = validate_manifest(manifest)

        self.assertIn("BOILERPLATE_CLASSIFICATION", issue_codes(issues))

    def test_seam_defer_requires_a_seam_reference(self) -> None:
        manifest = make_scenario_manifest(
            disposition="DEFER",
            label=None,
            defer_reason="seam",
        )

        issues = validate_manifest(manifest)

        self.assertIn("SCHEMA_MIN_ITEMS", issue_codes(issues))


class EvidenceAndSeamMatrixTests(unittest.TestCase):
    def test_allowed_evidence_kind_and_citation_pairs_are_valid(self) -> None:
        valid_cases = [
            ("source", _repository_citation()),
            ("existing-test", _repository_citation()),
            ("inference", _repository_citation()),
            ("inference", _record_citation()),
            ("ratification", _record_citation()),
            ("ratification", _uri_citation()),
            ("finding", _record_citation()),
            ("finding", _uri_citation()),
            ("contract", _uri_citation()),
            ("policy", _record_citation()),
            ("coverage", _repository_citation()),
            ("test-run", _test_run_citation()),
        ]

        for kind, citation in valid_cases:
            with self.subTest(kind=kind, citation=citation["type"]):
                manifest = make_scenario_manifest()
                manifest["evidence"][0]["kind"] = kind
                manifest["evidence"][0]["citation"] = citation

                issues = validate_manifest(manifest)

                self.assertEqual([], issues)

    def test_disallowed_evidence_kind_and_citation_pairs_are_rejected(self) -> None:
        invalid_cases = [
            ("source", _record_citation()),
            ("existing-test", _uri_citation()),
            ("inference", _uri_citation()),
            ("ratification", _repository_citation()),
            ("finding", _repository_citation()),
        ]

        for kind, citation in invalid_cases:
            with self.subTest(kind=kind, citation=citation["type"]):
                manifest = make_scenario_manifest()
                manifest["evidence"][0]["kind"] = kind
                manifest["evidence"][0]["citation"] = citation

                issues = validate_manifest(manifest)

                self.assertIn("EVIDENCE_CITATION_KIND", issue_codes(issues))

    def test_test_run_commands_reject_unstable_or_sensitive_values(self) -> None:
        invalid_commands = [
            r"python C:\work\tests.py",
            "python /home/user/tests.py",
            "python %USERPROFILE%/tests.py",
            "python $HOME/tests.py",
            "python tests.py --api-token=actual-value",
            "python tests.py\nsecond-command",
        ]

        for command in invalid_commands:
            with self.subTest(command=command):
                manifest = make_scenario_manifest()
                manifest["evidence"][0]["kind"] = "test-run"
                manifest["evidence"][0]["citation"] = _test_run_citation(command)

                issues = validate_manifest(manifest)

                self.assertIn("UNSTABLE_TEST_COMMAND", issue_codes(issues))

    def test_every_seam_status_is_valid_when_the_record_is_complete(self) -> None:
        for status in ("available", "planned", "blocked", "unavailable"):
            with self.subTest(status=status):
                manifest = make_scenario_manifest(
                    disposition="DEFER",
                    label=None,
                    defer_reason="seam",
                    include_seam=True,
                )
                manifest["seams"][0]["status"] = status

                issues = validate_manifest(manifest)

                self.assertEqual([], issues)

    def test_dangling_seam_reference_is_rejected(self) -> None:
        manifest = make_scenario_manifest(
            disposition="DEFER",
            label=None,
            defer_reason="seam",
            include_seam=True,
        )
        manifest["semanticOutcomes"][0]["seamIds"] = ["SEAM-MISSING"]

        issues = validate_manifest(manifest)

        self.assertIn("DANGLING_SEAM", issue_codes(issues))

    def test_unreferenced_seam_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        manifest["seams"].append(
            {
                "id": "SEAM-ORPHAN",
                "name": "Orphan seam",
                "requirement": "Provide a seam.",
                "status": "planned",
                "resolution": "No outcome uses it.",
                "evidenceIds": ["EVD-SOURCE"],
            }
        )

        issues = validate_manifest(manifest)

        self.assertIn("ORPHAN_SEAM", issue_codes(issues))


class IdentityAndReferenceTests(unittest.TestCase):
    def test_duplicate_global_id_is_rejected_even_when_records_differ(self) -> None:
        manifest = make_scenario_manifest()
        duplicate = clone(manifest["scenarios"][0])
        duplicate["title"] = "Different prose with the same immutable ID"
        manifest["scenarios"].append(duplicate)

        issues = validate_manifest(manifest)

        self.assertIn("DUPLICATE_ID", issue_codes(issues))

    def test_duplicate_physical_locator_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        duplicate = clone(manifest["coverageTargets"][0])
        duplicate["id"] = "CT-TWO"
        manifest["coverageTargets"].append(duplicate)
        manifest["semanticOutcomes"][0]["coverageTargetIds"].append("CT-TWO")

        issues = validate_manifest(manifest)

        self.assertIn("DUPLICATE_PHYSICAL_LOCATOR", issue_codes(issues))

    def test_duplicate_reference_tuple_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        manifest["semanticOutcomes"][0]["coverageTargetIds"].append("CT-ONE")

        issues = validate_manifest(manifest)

        self.assertIn("SCHEMA_UNIQUE_ITEMS", issue_codes(issues))

    def test_dangling_reference_kinds_are_rejected(self) -> None:
        cases: list[tuple[str, dict[str, object]]] = []

        unknown_source_repository = make_scenario_manifest()
        unknown_source_repository["run"]["source"]["repositoryId"] = "REPO-MISSING"
        cases.append(("DANGLING_REPOSITORY", unknown_source_repository))

        unknown_mapping_repository = make_scenario_manifest()
        unknown_mapping_repository["pathMappings"][0]["repositoryId"] = "REPO-MISSING"
        cases.append(("DANGLING_REPOSITORY", unknown_mapping_repository))

        unknown_scenario = make_scenario_manifest()
        unknown_scenario["semanticOutcomes"][0]["scenarioId"] = "SCN-MISSING"
        cases.append(("DANGLING_SCENARIO", unknown_scenario))

        unknown_target = make_scenario_manifest()
        unknown_target["semanticOutcomes"][0]["coverageTargetIds"] = ["CT-MISSING"]
        cases.append(("DANGLING_TARGET", unknown_target))

        unknown_evidence = make_scenario_manifest()
        unknown_evidence["semanticOutcomes"][0]["evidenceIds"] = ["EVD-MISSING"]
        cases.append(("DANGLING_EVIDENCE", unknown_evidence))

        unknown_test_outcome = make_scenario_manifest()
        unknown_test_outcome["tests"] = [
            {
                "id": "TST-ONE",
                "label": "[spec]",
                "semanticOutcomeIds": ["OUT-MISSING"],
                "planned": {
                    "repositoryId": "REPO-MAIN",
                    "file": "tests/WidgetTests.cs",
                    "name": "test_widget",
                },
                "actual": None,
                "execution": None,
            }
        ]
        cases.append(("DANGLING_OUTCOME", unknown_test_outcome))

        for expected_code, manifest in cases:
            with self.subTest(code=expected_code):
                issues = validate_manifest(manifest)

                self.assertIn(expected_code, issue_codes(issues))

    def test_orphan_entity_kinds_are_rejected(self) -> None:
        orphan_scenario = make_scenario_manifest()
        extra_scenario = clone(orphan_scenario["scenarios"][0])
        extra_scenario["id"] = "SCN-ORPHAN"
        orphan_scenario["scenarios"].append(extra_scenario)

        orphan_target = make_scenario_manifest()
        extra_target = clone(orphan_target["coverageTargets"][0])
        extra_target["id"] = "CT-ORPHAN"
        extra_target["locator"]["line"] = 8
        orphan_target["coverageTargets"].append(extra_target)

        orphan_evidence = make_scenario_manifest()
        orphan_evidence["evidence"].append(
            {
                "id": "EVD-ORPHAN",
                "kind": "source",
                "summary": "Unused evidence.",
                "citation": _repository_citation(),
            }
        )

        cases = [
            ("ORPHAN_SCENARIO", orphan_scenario),
            ("ORPHAN_TARGET", orphan_target),
            ("ORPHAN_EVIDENCE", orphan_evidence),
        ]

        for expected_code, manifest in cases:
            with self.subTest(code=expected_code):
                issues = validate_manifest(manifest)

                self.assertIn(expected_code, issue_codes(issues))

    def test_missing_required_evidence_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        manifest["coverageTargets"][0]["evidenceIds"] = []

        issues = validate_manifest(manifest)

        self.assertIn("SCHEMA_MIN_ITEMS", issue_codes(issues))


class PathAndMappingContractTests(unittest.TestCase):
    def test_noncanonical_manifest_paths_are_rejected(self) -> None:
        invalid_paths = [
            "/absolute/Widget.cs",
            "C:/absolute/Widget.cs",
            r"src\Widget.cs",
            "src/../Widget.cs",
            "src/./Widget.cs",
            "src//Widget.cs",
            "src/Widget.cs/",
        ]

        for invalid_path in invalid_paths:
            with self.subTest(path=invalid_path):
                manifest = make_scenario_manifest()
                manifest["coverageTargets"][0]["locator"]["file"] = invalid_path

                issues = validate_manifest(manifest)

                self.assertTrue(issue_codes(issues) & {"SCHEMA_PATTERN", "SCHEMA_NOT"})

    def test_duplicate_mapping_route_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        duplicate = clone(manifest["pathMappings"][0])
        duplicate["id"] = "MAP-DUPLICATE"
        manifest["pathMappings"].append(duplicate)

        issues = validate_manifest(manifest)

        self.assertIn("DUPLICATE_MAPPING_ROUTE", issue_codes(issues))

    def test_duplicate_repository_workspace_root_is_rejected(self) -> None:
        manifest = make_scenario_manifest()
        manifest["repositories"].append(
            {
                "id": "REPO-SECOND",
                "name": "second",
                "workspaceRoot": ".",
            }
        )

        issues = validate_manifest(manifest)

        self.assertIn("DUPLICATE_WORKSPACE_ROOT", issue_codes(issues))


class PlanAndExecutionInvariantTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = load_json(
            MANIFEST_FIXTURES / "golden.traceability.v1.json"
        )
        self.test_plan = (
            MANIFEST_FIXTURES / "golden.testplan.md"
        ).read_text(encoding="utf-8")

    def validate(self, manifest: dict[str, object]) -> set[str]:
        return issue_codes(
            validate_manifest(
                manifest,
                manifest_logical_path=MANIFEST_LOGICAL_PATH,
                test_plan_text=self.test_plan,
            )
        )

    def test_checked_in_analysis_manifest_satisfies_plan_and_execution_invariants(self) -> None:
        issues = validate_manifest(
            self.manifest,
            manifest_logical_path=MANIFEST_LOGICAL_PATH,
            test_plan_text=self.test_plan,
        )

        self.assertEqual([], issues)

    def test_move_and_lock_require_bound_planned_tests(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"] = [
            test
            for test in candidate["tests"]
            if test["id"] != "TST-MOVE-SPEC"
        ]

        codes = self.validate(candidate)

        self.assertIn("PLANNED_TEST_REQUIRED", codes)

    def test_defer_forbids_a_test_binding(self) -> None:
        candidate = clone(self.manifest)
        outcome = next(
            item
            for item in candidate["semanticOutcomes"]
            if item["id"] == "OUT-LOCK"
        )
        outcome["disposition"] = "DEFER"
        outcome["expectedTestLabel"] = None
        outcome["defer"] = {
            "reason": "unreachable",
            "detail": "The state cannot be reached.",
        }

        codes = self.validate(candidate)

        self.assertIn("DEFER_HAS_TEST", codes)

    def test_bound_test_label_must_equal_outcome_label(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"][0]["label"] = "[characterization]"

        codes = self.validate(candidate)

        self.assertIn("TEST_LABEL_MISMATCH", codes)

    def test_move_target_requires_frozen_expectation(self) -> None:
        candidate = clone(self.manifest)
        target = next(
            item
            for item in candidate["coverageTargets"]
            if item["id"] == "CT-DECISION"
        )
        target["expectation"] = None

        codes = self.validate(candidate)

        self.assertIn("MOVE_EXPECTATION_REQUIRED", codes)

    def test_nonmove_target_forbids_unused_expectation(self) -> None:
        candidate = clone(self.manifest)
        target = next(
            item
            for item in candidate["coverageTargets"]
            if item["id"] == "CT-ERROR"
        )
        target["expectation"] = {
            "baseline": {"covered": 1, "total": 2},
            "after": {"covered": 2, "total": 2},
        }

        codes = self.validate(candidate)

        self.assertIn("UNUSED_EXPECTATION", codes)

    def test_move_expectation_rejects_covered_above_total(self) -> None:
        candidate = clone(self.manifest)
        target = next(
            item
            for item in candidate["coverageTargets"]
            if item["id"] == "CT-DECISION"
        )
        target["expectation"]["after"]["covered"] = 3

        codes = self.validate(candidate)

        self.assertIn("INVALID_EXPECTATION_COUNT", codes)

    def test_move_expectation_rejects_denominator_change(self) -> None:
        candidate = clone(self.manifest)
        target = next(
            item
            for item in candidate["coverageTargets"]
            if item["id"] == "CT-DECISION"
        )
        target["expectation"]["after"]["total"] = 3

        codes = self.validate(candidate)

        self.assertIn("EXPECTATION_DENOMINATOR_CHANGE", codes)

    def test_move_expectation_requires_strict_coverage_increase(self) -> None:
        candidate = clone(self.manifest)
        target = next(
            item
            for item in candidate["coverageTargets"]
            if item["id"] == "CT-DECISION"
        )
        target["expectation"]["after"]["covered"] = 1

        codes = self.validate(candidate)

        self.assertIn("EXPECTATION_NOT_INCREASED", codes)

    def test_plan_or_later_requires_approval(self) -> None:
        candidate = clone(self.manifest)
        candidate["planApproval"] = None

        codes = self.validate(candidate)

        self.assertIn("PLAN_APPROVAL_REQUIRED", codes)

    def test_plan_projection_digest_detects_drift(self) -> None:
        candidate = clone(self.manifest)
        candidate["planApproval"]["projectionSha256"] = "0" * 64

        codes = self.validate(candidate)

        self.assertIn("STALE_PLAN_PROJECTION", codes)

    def test_test_plan_digest_detects_drift(self) -> None:
        candidate = clone(self.manifest)
        candidate["planApproval"]["testPlanSha256"] = "0" * 64

        codes = self.validate(candidate)

        self.assertIn("STALE_TEST_PLAN", codes)

    def test_implementation_requires_actual_binding_and_execution(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"][0]["actual"] = None
        candidate["tests"][0]["execution"] = None

        codes = self.validate(candidate)

        self.assertIn("TEST_EXECUTION_REQUIRED", codes)

    def test_actual_binding_must_equal_approved_planned_binding(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"][0]["actual"]["name"] = "renamed_test"

        codes = self.validate(candidate)

        self.assertIn("TEST_BINDING_DRIFT", codes)

    def test_execution_evidence_must_be_test_run_evidence(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"][0]["execution"]["evidenceIds"] = ["EVD-SOURCE"]

        codes = self.validate(candidate)

        self.assertIn("EXECUTION_EVIDENCE_KIND", codes)

    def test_passed_execution_requires_zero_exit_codes(self) -> None:
        candidate = clone(self.manifest)
        run_evidence = next(
            item for item in candidate["evidence"] if item["id"] == "EVD-RUN"
        )
        run_evidence["citation"]["exitCode"] = 1

        codes = self.validate(candidate)

        self.assertIn("PASSED_NONZERO_EXIT", codes)

    def test_failed_execution_requires_a_nonzero_exit_code(self) -> None:
        candidate = clone(self.manifest)
        candidate["tests"][0]["execution"]["status"] = "failed"
        candidate["tests"][0]["execution"]["failureKind"] = "assertion"

        codes = self.validate(candidate)

        self.assertIn("FAILED_ZERO_EXIT", codes)


if __name__ == "__main__":
    unittest.main()
