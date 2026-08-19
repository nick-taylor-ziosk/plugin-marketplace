from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from support import (
    COBERTURA_FIXTURES,
    GOLDEN_FIXTURES,
    LEGACY_ROOT,
    MANIFEST_FIXTURES,
    load_json,
)

from coverage_traceability.serialization import stable_json_bytes


CLI = LEGACY_ROOT / "scripts" / "covtrace.py"
MANIFEST_LOGICAL = ".coverage-tmp/GoldenWidget.traceability.v1.json"
TEST_PLAN_LOGICAL = ".coverage-tmp/GoldenWidget.testplan.md"
ANALYSIS_LOGICAL = ".coverage-tmp/GoldenWidget.coverage-analysis.v1.json"
DIFF_LOGICAL = ".coverage-tmp/GoldenWidget.diff.md"


class CliEndToEndTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.workspace = Path(self.temporary.name)
        coverage_directory = self.workspace / ".coverage-tmp"
        coverage_directory.mkdir()
        shutil.copyfile(
            COBERTURA_FIXTURES / "golden.baseline.xml",
            coverage_directory / "cobertura.baseline.xml",
        )
        shutil.copyfile(
            COBERTURA_FIXTURES / "golden.after.xml",
            coverage_directory / "cobertura.after.xml",
        )
        shutil.copyfile(
            MANIFEST_FIXTURES / "golden.traceability.v1.json",
            self.workspace / MANIFEST_LOGICAL,
        )
        shutil.copyfile(
            MANIFEST_FIXTURES / "golden.testplan.md",
            self.workspace / TEST_PLAN_LOGICAL,
        )

    def run_cli(
        self,
        *arguments: str,
        script: Path = CLI,
        workspace: Path | None = None,
    ) -> subprocess.CompletedProcess[bytes]:
        selected_workspace = workspace or self.workspace
        environment = dict(os.environ)
        environment.pop("PYTHONPATH", None)
        return subprocess.run(
            [
                sys.executable,
                str(script),
                "--workspace",
                str(selected_workspace),
                *arguments,
            ],
            cwd=selected_workspace,
            env=environment,
            capture_output=True,
            check=False,
        )

    def write_manifest(self, manifest: dict[str, object]) -> None:
        (self.workspace / MANIFEST_LOGICAL).write_bytes(
            stable_json_bytes(manifest)
        )

    def make_after_not_met(self) -> bytes:
        path = self.workspace / ".coverage-tmp" / "cobertura.after.xml"
        content = path.read_text(encoding="utf-8")
        original = (
            '<line number="10" hits="2" branch="true" '
            'condition-coverage="100% (2/2)">'
        )
        replacement = (
            '<line number="10" hits="1" branch="true" '
            'condition-coverage="50% (1/2)">'
        )
        self.assertIn(original, content)
        updated = content.replace(original, replacement, 1).encode("utf-8")
        path.write_bytes(updated)
        return updated

    def test_analyze_met_exit_zero_matches_golden_json_and_markdown(self) -> None:
        result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)

        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertEqual(
            (GOLDEN_FIXTURES / "coverage-analysis.v1.json").read_bytes(),
            (self.workspace / ANALYSIS_LOGICAL).read_bytes(),
        )
        self.assertEqual(
            (GOLDEN_FIXTURES / "diff.md").read_bytes(),
            (self.workspace / DIFF_LOGICAL).read_bytes(),
        )

    def test_analyze_not_met_exit_three(self) -> None:
        after_bytes = self.make_after_not_met()
        manifest = load_json(self.workspace / MANIFEST_LOGICAL)
        manifest["coverageInputs"]["after"]["sha256"] = hashlib.sha256(
            after_bytes
        ).hexdigest()
        self.write_manifest(manifest)

        result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)

        self.assertEqual(3, result.returncode, result.stderr.decode())
        self.assertIn(b"coverage verdict=NOT_MET", result.stdout)

    def test_analyze_digest_mismatch_exit_four(self) -> None:
        self.make_after_not_met()

        result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)

        self.assertEqual(4, result.returncode, result.stderr.decode())
        self.assertIn(b"coverage verdict=INCONCLUSIVE", result.stdout)

    def test_schema_validation_failure_exit_two(self) -> None:
        manifest = load_json(self.workspace / MANIFEST_LOGICAL)
        manifest["schemaVersion"] = 2
        self.write_manifest(manifest)

        result = self.run_cli(
            "validate-manifest",
            "--manifest",
            MANIFEST_LOGICAL,
        )

        self.assertEqual(2, result.returncode)
        self.assertIn(b"SCHEMA_CONST", result.stderr)

    def test_missing_input_operational_failure_exit_one(self) -> None:
        (
            self.workspace / ".coverage-tmp" / "cobertura.baseline.xml"
        ).unlink()

        result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)

        self.assertEqual(1, result.returncode)
        self.assertIn(b"cannot hash", result.stderr)

    def test_usage_failure_exit_two(self) -> None:
        environment = dict(os.environ)
        environment.pop("PYTHONPATH", None)

        result = subprocess.run(
            [sys.executable, str(CLI)],
            cwd=self.workspace,
            env=environment,
            capture_output=True,
            check=False,
        )

        self.assertEqual(2, result.returncode)
        self.assertIn(b"usage:", result.stderr)

    def test_validate_analysis_rejects_tampered_checked_output(self) -> None:
        analyze = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)
        self.assertEqual(0, analyze.returncode, analyze.stderr.decode())
        analysis = load_json(self.workspace / ANALYSIS_LOGICAL)
        analysis["runId"] = "tampered-run"
        (self.workspace / ANALYSIS_LOGICAL).write_bytes(
            stable_json_bytes(analysis)
        )

        result = self.run_cli(
            "validate-analysis",
            "--manifest",
            MANIFEST_LOGICAL,
            "--analysis",
            ANALYSIS_LOGICAL,
        )

        self.assertEqual(2, result.returncode)
        self.assertIn(b"ANALYSIS_RECOMPUTE_MISMATCH", result.stderr)

    def test_validate_test_plan_rejects_marker_drift(self) -> None:
        drifted_plan = "# Marker blocks removed\n"
        (self.workspace / TEST_PLAN_LOGICAL).write_text(
            drifted_plan,
            encoding="utf-8",
            newline="\n",
        )
        manifest = load_json(self.workspace / MANIFEST_LOGICAL)
        manifest["planApproval"]["testPlanSha256"] = hashlib.sha256(
            drifted_plan.encode("utf-8")
        ).hexdigest()
        self.write_manifest(manifest)

        result = self.run_cli(
            "validate-test-plan",
            "--manifest",
            MANIFEST_LOGICAL,
            "--test-plan",
            TEST_PLAN_LOGICAL,
        )

        self.assertEqual(2, result.returncode)
        self.assertIn(b"MISSING_MARKER_BLOCK", result.stderr)

    def test_repeated_cli_analysis_is_byte_identical(self) -> None:
        first_result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)
        self.assertEqual(
            0,
            first_result.returncode,
            first_result.stderr.decode(),
        )
        first_json = (self.workspace / ANALYSIS_LOGICAL).read_bytes()
        first_markdown = (self.workspace / DIFF_LOGICAL).read_bytes()

        second_result = self.run_cli("analyze", "--manifest", MANIFEST_LOGICAL)

        self.assertEqual(
            0,
            second_result.returncode,
            second_result.stderr.decode(),
        )
        self.assertEqual(
            first_json,
            (self.workspace / ANALYSIS_LOGICAL).read_bytes(),
        )
        self.assertEqual(
            first_markdown,
            (self.workspace / DIFF_LOGICAL).read_bytes(),
        )

    def test_cli_resolves_schemas_from_copied_installed_layout(self) -> None:
        install_root = self.workspace / "installed" / "legacy-coverage"
        shutil.copytree(LEGACY_ROOT / "scripts", install_root / "scripts")
        shutil.copytree(LEGACY_ROOT / "schemas", install_root / "schemas")
        copied_cli = install_root / "scripts" / "covtrace.py"

        result = self.run_cli(
            "validate-manifest",
            "--manifest",
            MANIFEST_LOGICAL,
            script=copied_cli,
        )

        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertIn(b"valid manifest", result.stdout)


if __name__ == "__main__":
    unittest.main()
