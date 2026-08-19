from __future__ import annotations

import json
import unittest

from support import (
    GOLDEN_FIXTURES,
    MANIFEST_FIXTURES,
    build_fixture_analysis,
    load_json,
    make_unit_analysis_manifest,
)


def _target(analysis: dict[str, object], target_id: str = "CT-ONE") -> dict[str, object]:
    return next(
        item
        for item in analysis["targets"]
        if item["targetId"] == target_id
    )


class ExactMoveVerdictTests(unittest.TestCase):
    def test_exact_expected_count_is_met(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("MET", _target(analysis)["coverageVerdict"])
        self.assertEqual("MET", analysis["summary"]["coverageVerdict"])

    def test_unchanged_count_is_conclusive_not_met(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=8,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("NOT_MET", _target(analysis)["coverageVerdict"])
        self.assertEqual("NOT_MET", analysis["summary"]["coverageVerdict"])

    def test_overshot_count_is_conclusive_not_met(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=9,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("NOT_MET", _target(analysis)["coverageVerdict"])
        self.assertEqual("NOT_MET", analysis["summary"]["coverageVerdict"])

    def test_changed_target_denominator_is_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=10,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        target = _target(analysis)
        target_codes = {
            diagnostic["code"]
            for diagnostic in analysis["diagnostics"]
            if diagnostic["id"] in target["diagnosticIds"]
        }
        self.assertEqual("INCONCLUSIVE", target["coverageVerdict"])
        self.assertIn("TARGET_DENOMINATOR_CHANGED", target_codes)

    def test_frozen_baseline_mismatch_is_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )
        manifest["coverageTargets"][0]["expectation"]["baseline"]["covered"] = 0

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        target = _target(analysis)
        target_codes = {
            diagnostic["code"]
            for diagnostic in analysis["diagnostics"]
            if diagnostic["id"] in target["diagnosticIds"]
        }
        self.assertEqual("INCONCLUSIVE", target["coverageVerdict"])
        self.assertIn("BASELINE_EXPECTATION_MISMATCH", target_codes)

    def test_baseline_digest_mismatch_is_inconclusive_not_not_met(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
            baseline_actual_sha256="0" * 64,
        )

        self.assertFalse(analysis["inputs"]["baseline"]["digestMatches"])
        self.assertEqual("INCONCLUSIVE", _target(analysis)["coverageVerdict"])

    def test_after_digest_mismatch_is_inconclusive_not_not_met(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
            after_actual_sha256="0" * 64,
        )

        self.assertFalse(analysis["inputs"]["after"]["digestMatches"])
        self.assertEqual("INCONCLUSIVE", _target(analysis)["coverageVerdict"])

    def test_unverified_source_lines_are_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )
        manifest["run"]["source"]["commitMatch"] = "mismatch-accepted"
        manifest["run"]["source"]["lineNumbersVerified"] = False

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("INCONCLUSIVE", _target(analysis)["coverageVerdict"])

    def test_missing_exact_locator_is_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=11,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("missing", _target(analysis)["baseline"]["status"])
        self.assertEqual("INCONCLUSIVE", _target(analysis)["coverageVerdict"])

    def test_lock_is_not_applicable_but_retains_incidental_observations(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
            disposition="LOCK",
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        target = _target(analysis)
        self.assertEqual("matched", target["baseline"]["status"])
        self.assertEqual("matched", target["after"]["status"])
        self.assertEqual("NOT_APPLICABLE", target["coverageVerdict"])
        self.assertEqual("NOT_APPLICABLE", analysis["summary"]["coverageVerdict"])

    def test_defer_is_not_applicable_but_retains_incidental_observations(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
            disposition="DEFER",
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        target = _target(analysis)
        self.assertEqual("matched", target["baseline"]["status"])
        self.assertEqual("matched", target["after"]["status"])
        self.assertEqual("NOT_APPLICABLE", target["coverageVerdict"])


class DuplicateAndMalformedAnalysisTests(unittest.TestCase):
    def test_identical_duplicates_are_counted_once_in_raw_rates(self) -> None:
        manifest = make_unit_analysis_manifest(
            "duplicates.identical.xml",
            "duplicates.identical.xml",
            line=7,
            expected_after_covered=2,
            expected_total=2,
        )
        manifest["coverageTargets"][0]["locator"]["file"] = "src/Duplicate.cs"

        analysis = build_fixture_analysis(
            manifest,
            "duplicates.identical.xml",
            "duplicates.identical.xml",
        )

        target = _target(analysis)
        self.assertEqual(2, target["baseline"]["occurrences"])
        self.assertEqual(1, analysis["rates"]["raw"]["baseline"]["lines"]["total"])
        self.assertEqual(2, analysis["rates"]["raw"]["baseline"]["branches"]["total"])

    def test_conflicting_duplicate_target_is_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "duplicates.identical.xml",
            "duplicates.conflicting.xml",
            line=7,
            expected_after_covered=2,
            expected_total=2,
        )
        manifest["coverageTargets"][0]["locator"]["file"] = "src/Duplicate.cs"

        analysis = build_fixture_analysis(
            manifest,
            "duplicates.identical.xml",
            "duplicates.conflicting.xml",
        )

        target = _target(analysis)
        self.assertEqual("conflicting-duplicate", target["after"]["status"])
        self.assertEqual("INCONCLUSIVE", target["coverageVerdict"])
        self.assertEqual("inconclusive", analysis["rates"]["raw"]["after"]["status"])

    def test_malformed_exact_counts_make_target_and_rate_inconclusive(self) -> None:
        manifest = make_unit_analysis_manifest(
            "malformed.xml",
            "malformed.xml",
            line=7,
            expected_after_covered=2,
            expected_total=2,
        )
        manifest["coverageTargets"][0]["locator"]["file"] = "src/Malformed.cs"

        analysis = build_fixture_analysis(
            manifest,
            "malformed.xml",
            "malformed.xml",
        )

        target = _target(analysis)
        self.assertEqual("malformed", target["baseline"]["status"])
        self.assertEqual("INCONCLUSIVE", target["coverageVerdict"])
        self.assertEqual("inconclusive", analysis["rates"]["raw"]["baseline"]["status"])


class GoldenRateAndTraceabilityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.analysis = load_json(
            GOLDEN_FIXTURES / "coverage-analysis.v1.json"
        )

    def test_raw_rates_use_unique_class_level_records_and_exact_counts(self) -> None:
        raw = self.analysis["rates"]["raw"]

        self.assertEqual(
            {"covered": 6, "total": 9, "percent": "66.67"},
            raw["baseline"]["lines"],
        )
        self.assertEqual(
            {"covered": 7, "total": 17, "percent": "41.18"},
            raw["baseline"]["branches"],
        )
        self.assertEqual(
            {"covered": 8, "total": 9, "percent": "88.89"},
            raw["after"]["lines"],
        )
        self.assertEqual(
            {"covered": 12, "total": 20, "percent": "60.00"},
            raw["after"]["branches"],
        )

    def test_addressable_rates_include_only_decision_and_error_handler_targets(self) -> None:
        addressable = self.analysis["rates"]["addressable"]

        self.assertEqual(
            ["CT-DECISION", "CT-ERROR"],
            addressable["includedTargetIds"],
        )
        self.assertEqual(["CT-MIXED"], addressable["excludedMixedTargetIds"])
        self.assertEqual(
            ["CT-UNCLASSIFIED"],
            addressable["excludedUnclassifiedTargetIds"],
        )
        self.assertEqual(
            {"covered": 2, "total": 4, "percent": "50.00"},
            addressable["baseline"]["branches"],
        )
        self.assertEqual(
            {"covered": 4, "total": 4, "percent": "100.00"},
            addressable["after"]["branches"],
        )

    def test_shared_target_is_emitted_and_counted_once(self) -> None:
        decision = _target(self.analysis, "CT-DECISION")

        self.assertEqual(
            ["OUT-MOVE-CHAR", "OUT-MOVE-SPEC"],
            decision["outcomeIds"],
        )
        self.assertEqual(
            1,
            sum(
                target["targetId"] == "CT-DECISION"
                for target in self.analysis["targets"]
            ),
        )
        self.assertEqual(2, self.analysis["rates"]["addressable"]["baseline"]["branches"]["covered"])

    def test_denominator_changes_list_added_removed_and_changed_contributors(self) -> None:
        changes = self.analysis["denominatorChanges"]

        self.assertEqual(0, changes["lineTotalDelta"])
        self.assertEqual(3, changes["branchTotalDelta"])
        self.assertEqual(
            [80],
            [item["locator"]["line"] for item in changes["addedContributors"]],
        )
        self.assertEqual(
            [70],
            [item["locator"]["line"] for item in changes["removedContributors"]],
        )
        self.assertEqual(
            [90],
            [item["locator"]["line"] for item in changes["changedContributors"]],
        )

    def test_deferred_summary_counts_every_reason_bucket(self) -> None:
        deferred = self.analysis["deferred"]

        self.assertEqual(8, deferred["total"])
        self.assertEqual(
            {
                "unanswered": 2,
                "bug": 1,
                "seam": 1,
                "unreachable": 1,
                "boilerplate": 1,
                "compiler-noise": 2,
            },
            deferred["byReason"],
        )

    def test_compiler_noise_keeps_pure_and_mixed_aggregates_separate(self) -> None:
        compiler = self.analysis["compilerNoise"]

        self.assertEqual(["CT-NOISE"], compiler["pureTargetIds"])
        self.assertEqual(["CT-MIXED"], compiler["mixedTargetIds"])
        self.assertEqual(
            ["OUT-MIXED", "OUT-NOISE"],
            compiler["deferredOutcomeIds"],
        )
        self.assertEqual(
            {"covered": 0, "total": 4, "percent": "0.00"},
            compiler["baseline"]["branches"],
        )
        self.assertEqual(
            {"covered": 1, "total": 4, "percent": "25.00"},
            compiler["after"]["branches"],
        )

    def test_analysis_never_emits_branch_direction(self) -> None:
        serialized = json.dumps(self.analysis, sort_keys=True)

        self.assertNotIn('"direction"', serialized)
        self.assertNotIn('"trueBranch"', serialized)
        self.assertNotIn('"falseBranch"', serialized)

    def test_branch_kind_comes_from_manifest_not_nested_condition_type(self) -> None:
        manifest = load_json(
            MANIFEST_FIXTURES / "golden.traceability.v1.json"
        )
        manifest_kinds = {
            target["id"]: target["branchKind"]
            for target in manifest["coverageTargets"]
        }

        analysis_kinds = {
            target["targetId"]: target["branchKind"]
            for target in self.analysis["targets"]
        }

        self.assertEqual(manifest_kinds, analysis_kinds)
        self.assertEqual(
            "jump-true",
            _target(self.analysis, "CT-DECISION")["baseline"]["nestedConditions"][0]["type"],
        )
        self.assertNotIn("jump-true", analysis_kinds.values())


class SemanticVerificationTests(unittest.TestCase):
    def test_assertion_failure_stays_separate_from_met_coverage(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )
        manifest["tests"][0]["execution"]["status"] = "failed"
        manifest["tests"][0]["execution"]["failureKind"] = "assertion"

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual("MET", analysis["summary"]["coverageVerdict"])
        self.assertEqual(
            "bound-failed",
            analysis["semanticOutcomes"][0]["semanticVerification"],
        )

    def test_build_or_setup_failure_is_semantically_unverified(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )
        manifest["tests"][0]["execution"]["status"] = "failed"
        manifest["tests"][0]["execution"]["failureKind"] = "build-or-setup"

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual(
            "unverified",
            analysis["semanticOutcomes"][0]["semanticVerification"],
        )

    def test_all_executed_passes_are_bound_and_passed(self) -> None:
        manifest = make_unit_analysis_manifest(
            "move.baseline.xml",
            "move.after.xml",
            line=7,
        )

        analysis = build_fixture_analysis(
            manifest,
            "move.baseline.xml",
            "move.after.xml",
        )

        self.assertEqual(
            "bound-and-passed",
            analysis["semanticOutcomes"][0]["semanticVerification"],
        )


if __name__ == "__main__":
    unittest.main()
