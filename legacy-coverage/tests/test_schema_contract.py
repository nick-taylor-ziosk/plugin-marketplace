from __future__ import annotations

import unittest

from support import (
    GOLDEN_FIXTURES,
    MANIFEST_FIXTURES,
    clone,
    issue_codes,
    load_json,
)

from coverage_traceability.analysis import validate_analysis
from coverage_traceability.manifest import DEFER_REASONS, PHASES, validate_manifest
from coverage_traceability.schema import load_schema, validate_schema


class ManifestSchemaParityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = load_json(
            MANIFEST_FIXTURES / "scenarios.valid.v1.json"
        )

    def test_valid_manifest_passes_schema_and_runtime_validation(self) -> None:
        schema_issues = validate_schema(self.manifest, "manifest")
        runtime_issues = validate_manifest(
            self.manifest,
            manifest_logical_path=".coverage-tmp/Matrix.traceability.v1.json",
        )

        self.assertEqual([], schema_issues)
        self.assertEqual([], runtime_issues)

    def test_every_required_top_level_manifest_field_is_runtime_required(self) -> None:
        required = load_schema("manifest")["required"]

        for field in required:
            with self.subTest(field=field):
                candidate = clone(self.manifest)
                del candidate[field]

                issues = validate_manifest(candidate)

                self.assertIn("SCHEMA_REQUIRED", issue_codes(issues))

    def test_manifest_forward_schema_version_is_rejected(self) -> None:
        candidate = clone(self.manifest)
        candidate["schemaVersion"] = 2

        schema_issues = validate_schema(candidate, "manifest")
        runtime_issues = validate_manifest(candidate)

        self.assertIn("SCHEMA_CONST", issue_codes(schema_issues))
        self.assertIn("SCHEMA_CONST", issue_codes(runtime_issues))

    def test_runtime_phase_and_defer_enums_match_published_schema(self) -> None:
        schema = load_schema("manifest")
        phase_enum = schema["properties"]["workflowPhase"]["enum"]
        defer_enum = schema["$defs"]["defer"]["properties"]["reason"]["enum"]

        self.assertEqual(list(PHASES), phase_enum)
        self.assertEqual(list(DEFER_REASONS), defer_enum)

    def test_manifest_enums_are_enforced_by_runtime_schema_validation(self) -> None:
        mutations = [
            (("workflowPhase",), "future"),
            (("scenarios", 0, "status"), "ANSWERED"),
            (("semanticOutcomes", 0, "disposition"), "SKIP"),
            (("semanticOutcomes", 0, "expectedTestLabel"), "[unit]"),
            (("coverageTargets", 0, "branchKind"), "true-branch"),
        ]

        for path, value in mutations:
            with self.subTest(path=path):
                candidate = clone(self.manifest)
                cursor = candidate
                for segment in path[:-1]:
                    cursor = cursor[segment]
                cursor[path[-1]] = value

                issues = validate_manifest(candidate)

                self.assertIn("SCHEMA_ENUM", issue_codes(issues))


class AnalysisSchemaParityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.analysis = load_json(
            GOLDEN_FIXTURES / "coverage-analysis.v1.json"
        )

    def test_valid_analysis_passes_schema_and_runtime_recomputation(self) -> None:
        schema_issues = validate_schema(self.analysis, "analysis")
        runtime_issues = validate_analysis(
            self.analysis,
            recomputed=clone(self.analysis),
        )

        self.assertEqual([], schema_issues)
        self.assertEqual([], runtime_issues)

    def test_every_required_top_level_analysis_field_is_schema_required(self) -> None:
        required = load_schema("analysis")["required"]

        for field in required:
            with self.subTest(field=field):
                candidate = clone(self.analysis)
                del candidate[field]

                issues = validate_schema(candidate, "analysis")

                self.assertIn("SCHEMA_REQUIRED", issue_codes(issues))

    def test_analysis_forward_schema_version_is_rejected(self) -> None:
        candidate = clone(self.analysis)
        candidate["schemaVersion"] = 2

        issues = validate_schema(candidate, "analysis")

        self.assertIn("SCHEMA_CONST", issue_codes(issues))

    def test_nonmatched_observation_shapes_are_enforced_by_schema(self) -> None:
        invalid_observations = [
            {
                "status": "missing",
                "occurrences": 1,
                "hits": 1,
                "rawConditionCoverage": "50% (1/2)",
                "covered": 1,
                "total": 2,
                "nestedConditions": [],
                "diagnosticIds": [],
            },
            {
                "status": "conflicting-duplicate",
                "occurrences": 1,
                "hits": 1,
                "rawConditionCoverage": "50% (1/2)",
                "covered": 1,
                "total": 2,
                "nestedConditions": [],
                "diagnosticIds": [],
            },
            {
                "status": "mapping-collision",
                "occurrences": 0,
                "hits": 1,
                "rawConditionCoverage": "50% (1/2)",
                "covered": 1,
                "total": 2,
                "nestedConditions": [],
                "diagnosticIds": [],
            },
            {
                "status": "malformed",
                "occurrences": 1,
                "hits": 1,
                "rawConditionCoverage": "150% (3/2)",
                "covered": 3,
                "total": 2,
                "nestedConditions": [],
                "diagnosticIds": [],
            },
        ]

        for observation in invalid_observations:
            with self.subTest(status=observation["status"]):
                candidate = clone(self.analysis)
                candidate["targets"][0]["baseline"] = observation

                issues = validate_schema(candidate, "analysis")

                self.assertTrue(
                    issues,
                    f"{observation['status']} invariant was not enforced",
                )

    def test_runtime_analysis_validation_requires_recomputed_authority(self) -> None:
        issues = validate_analysis(self.analysis)

        self.assertIn("RECOMPUTATION_REQUIRED", issue_codes(issues))

    def test_runtime_analysis_validation_rejects_first_recomputed_difference(self) -> None:
        candidate = clone(self.analysis)
        candidate["runId"] = "tampered-run"

        issues = validate_analysis(candidate, recomputed=self.analysis)

        self.assertIn("ANALYSIS_RECOMPUTE_MISMATCH", issue_codes(issues))


if __name__ == "__main__":
    unittest.main()
