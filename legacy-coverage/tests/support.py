from __future__ import annotations

import copy
import hashlib
import json
import sys
from pathlib import Path
from typing import Any


TEST_ROOT = Path(__file__).resolve().parent
LEGACY_ROOT = TEST_ROOT.parent
SCRIPTS_ROOT = LEGACY_ROOT / "scripts"
FIXTURE_ROOT = TEST_ROOT / "fixtures"
COBERTURA_FIXTURES = FIXTURE_ROOT / "cobertura"
MANIFEST_FIXTURES = FIXTURE_ROOT / "manifests"
GOLDEN_FIXTURES = FIXTURE_ROOT / "golden"

if str(SCRIPTS_ROOT) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_ROOT))

from coverage_traceability.analysis import build_analysis
from coverage_traceability.manifest import plan_projection_sha256
from coverage_traceability.markers import render_marker_blocks
from coverage_traceability.serialization import sha256_lf_text


HEAD_COMMIT = "a" * 40
MANIFEST_LOGICAL_PATH = ".coverage-tmp/GoldenWidget.traceability.v1.json"


def inventory_manifest() -> dict[str, Any]:
    return {
        "pathMappings": [
            {
                "id": "MAP-BUILD",
                "coberturaPrefix": "build",
                "repositoryId": "REPO-MAIN",
                "repositoryPrefix": "src",
            }
        ],
        "scope": {
            "repositoryId": "REPO-MAIN",
            "root": "src",
        },
    }


def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def clone(value: Any) -> Any:
    return copy.deepcopy(value)


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def issue_codes(issues: list[Any]) -> set[str]:
    return {issue.code for issue in issues}


def make_scenario_manifest(
    *,
    status: str = "RATIFIED",
    disposition: str = "MOVE",
    label: str | None = "[spec]",
    defer_reason: str | None = None,
    branch_kind: str = "decision",
    mixed_kinds: list[str] | None = None,
    include_seam: bool = False,
) -> dict[str, Any]:
    proposed = "Use the proposed behavior." if status == "PROPOSED" else None
    answer = (
        None
        if status in ("OPEN", "PROPOSED")
        else "Use the answered behavior."
    )
    defer = (
        {"reason": defer_reason, "detail": f"Deferred because {defer_reason}."}
        if defer_reason is not None
        else None
    )
    seam_ids = ["SEAM-ONE"] if include_seam else []

    return {
        "schemaVersion": 1,
        "workflowPhase": "scenarios",
        "run": {
            "id": "matrix-run",
            "target": {"name": "Matrix", "slug": "Matrix"},
            "branch": "feature/matrix",
            "source": {
                "repositoryId": "REPO-MAIN",
                "headCommit": HEAD_COMMIT,
                "commitMatch": "matched",
                "lineNumbersVerified": True,
            },
        },
        "repositories": [
            {
                "id": "REPO-MAIN",
                "name": "main",
                "workspaceRoot": ".",
            }
        ],
        "scope": {"repositoryId": "REPO-MAIN", "root": "src"},
        "pathMappings": [
            {
                "id": "MAP-BUILD",
                "coberturaPrefix": "build",
                "repositoryId": "REPO-MAIN",
                "repositoryPrefix": "src",
            }
        ],
        "coverageInputs": {
            "baseline": {
                "path": ".coverage-tmp/cobertura.baseline.xml",
                "sha256": "0" * 64,
                "repositoryId": "REPO-MAIN",
                "buildId": "baseline-build",
                "sourceVersion": HEAD_COMMIT,
            },
            "after": None,
        },
        "planApproval": None,
        "scenarios": [
            {
                "id": "SCN-ONE",
                "title": "Matrix scenario",
                "priority": 1,
                "authority": "contract",
                "status": status,
                "observedBehavior": "Observed behavior.",
                "question": "What should happen?",
                "proposedBehavior": proposed,
                "answer": answer,
                "flags": [],
                "evidenceIds": ["EVD-SOURCE"],
            }
        ],
        "semanticOutcomes": [
            {
                "id": "OUT-ONE",
                "scenarioId": "SCN-ONE",
                "entryPoint": "Widget.Run",
                "source": {
                    "repositoryId": "REPO-MAIN",
                    "file": "src/Widget.cs",
                    "line": 7,
                },
                "predicate": "The input is eligible.",
                "outcome": "The operation completes.",
                "disposition": disposition,
                "expectedTestLabel": label,
                "coverageTargetIds": ["CT-ONE"],
                "evidenceIds": ["EVD-SOURCE"],
                "seamIds": seam_ids,
                "defer": defer,
            }
        ],
        "coverageTargets": [
            {
                "id": "CT-ONE",
                "locator": {
                    "repositoryId": "REPO-MAIN",
                    "file": "src/Widget.cs",
                    "line": 7,
                },
                "branchKind": branch_kind,
                "mixedKinds": mixed_kinds,
                "expectation": None,
                "evidenceIds": ["EVD-SOURCE"],
            }
        ],
        "tests": [],
        "evidence": [
            {
                "id": "EVD-SOURCE",
                "kind": "source",
                "summary": "Source behavior.",
                "citation": {
                    "type": "repository",
                    "repositoryId": "REPO-MAIN",
                    "file": "src/Widget.cs",
                    "line": 7,
                },
            }
        ],
        "seams": (
            [
                {
                    "id": "SEAM-ONE",
                    "name": "Widget seam",
                    "requirement": "Provide a controllable collaborator.",
                    "status": "blocked",
                    "resolution": "The collaborator cannot yet be replaced.",
                    "evidenceIds": ["EVD-SOURCE"],
                }
            ]
            if include_seam
            else []
        ),
    }


def make_unit_analysis_manifest(
    baseline_name: str,
    after_name: str,
    *,
    line: int = 7,
    expected_after_covered: int = 2,
    expected_total: int = 4,
    disposition: str = "MOVE",
    branch_kind: str = "decision",
    mixed_kinds: list[str] | None = None,
) -> dict[str, Any]:
    baseline_path = COBERTURA_FIXTURES / baseline_name
    after_path = COBERTURA_FIXTURES / after_name
    manifest = make_scenario_manifest(
        disposition=disposition,
        label="[spec]" if disposition != "DEFER" else None,
        defer_reason="unreachable" if disposition == "DEFER" else None,
        branch_kind=branch_kind,
        mixed_kinds=mixed_kinds,
    )
    manifest["workflowPhase"] = "analysis"
    manifest["coverageInputs"]["baseline"]["sha256"] = sha256_file(baseline_path)
    manifest["coverageInputs"]["after"] = {
        "path": ".coverage-tmp/cobertura.after.xml",
        "sha256": sha256_file(after_path),
        "repositoryId": "REPO-MAIN",
        "buildId": "after-build",
        "sourceVersion": HEAD_COMMIT,
    }
    manifest["coverageTargets"][0]["locator"] = {
        "repositoryId": "REPO-MAIN",
        "file": "src/MoveMatrix.cs",
        "line": line,
    }
    manifest["semanticOutcomes"][0]["coverageTargetIds"] = ["CT-ONE"]
    if disposition == "MOVE":
        manifest["coverageTargets"][0]["expectation"] = {
            "baseline": {"covered": 1, "total": expected_total},
            "after": {
                "covered": expected_after_covered,
                "total": expected_total,
            },
        }
    if disposition in ("MOVE", "LOCK"):
        binding = {
            "repositoryId": "REPO-MAIN",
            "file": "tests/WidgetTests.cs",
            "name": "Widget_behavior",
        }
        manifest["tests"] = [
            {
                "id": "TST-ONE",
                "label": "[spec]",
                "semanticOutcomeIds": ["OUT-ONE"],
                "planned": binding,
                "actual": clone(binding),
                "execution": {
                    "status": "passed",
                    "failureKind": None,
                    "evidenceIds": ["EVD-RUN"],
                },
            }
        ]
        manifest["evidence"].append(
            {
                "id": "EVD-RUN",
                "kind": "test-run",
                "summary": "The test passed.",
                "citation": {
                    "type": "test-run",
                    "command": "python -m unittest WidgetTests",
                    "exitCode": 0,
                },
            }
        )
    return manifest


def build_fixture_analysis(
    manifest: dict[str, Any],
    baseline_name: str,
    after_name: str,
    *,
    baseline_actual_sha256: str | None = None,
    after_actual_sha256: str | None = None,
) -> dict[str, Any]:
    baseline_path = COBERTURA_FIXTURES / baseline_name
    after_path = COBERTURA_FIXTURES / after_name

    return build_analysis(
        manifest,
        manifest_logical_path=".coverage-tmp/Matrix.traceability.v1.json",
        manifest_sha256="f" * 64,
        baseline_path=baseline_path,
        after_path=after_path,
        baseline_actual_sha256=(
            baseline_actual_sha256
            if baseline_actual_sha256 is not None
            else sha256_file(baseline_path)
        ),
        after_actual_sha256=(
            after_actual_sha256
            if after_actual_sha256 is not None
            else sha256_file(after_path)
        ),
    )


def _scenario(
    identifier: str,
    *,
    status: str,
    priority: int,
) -> dict[str, Any]:
    proposed = "Adopt the proposed result." if status == "PROPOSED" else None
    answer = None if status in ("OPEN", "PROPOSED") else "Use the recorded result."
    return {
        "id": identifier,
        "title": identifier.removeprefix("SCN-").replace("-", " ").title(),
        "priority": priority,
        "authority": "contract",
        "status": status,
        "observedBehavior": "The current implementation exposes this aggregate.",
        "question": "Which behavior should the test preserve?",
        "proposedBehavior": proposed,
        "answer": answer,
        "flags": [],
        "evidenceIds": ["EVD-SOURCE"],
    }


def _outcome(
    identifier: str,
    scenario_id: str,
    target_id: str,
    *,
    disposition: str,
    label: str | None,
    line: int,
    defer_reason: str | None = None,
    seam_ids: list[str] | None = None,
) -> dict[str, Any]:
    return {
        "id": identifier,
        "scenarioId": scenario_id,
        "entryPoint": f"Widget.Entry{line}",
        "source": {
            "repositoryId": "REPO-MAIN",
            "file": "src/Widget.cs",
            "line": line,
        },
        "predicate": f"The line {line} predicate is evaluated.",
        "outcome": f"The line {line} outcome is observed.",
        "disposition": disposition,
        "expectedTestLabel": label,
        "coverageTargetIds": [target_id],
        "evidenceIds": ["EVD-SOURCE"],
        "seamIds": seam_ids or [],
        "defer": (
            {
                "reason": defer_reason,
                "detail": f"Deferred as {defer_reason}.",
            }
            if defer_reason is not None
            else None
        ),
    }


def _target(
    identifier: str,
    line: int,
    branch_kind: str,
    *,
    mixed_kinds: list[str] | None = None,
    expectation: dict[str, Any] | None = None,
) -> dict[str, Any]:
    return {
        "id": identifier,
        "locator": {
            "repositoryId": "REPO-MAIN",
            "file": "src/Widget.cs",
            "line": line,
        },
        "branchKind": branch_kind,
        "mixedKinds": mixed_kinds,
        "expectation": expectation,
        "evidenceIds": ["EVD-SOURCE"],
    }


def _test(identifier: str, outcome_id: str, label: str) -> dict[str, Any]:
    binding = {
        "repositoryId": "REPO-MAIN",
        "file": "tests/WidgetTests.cs",
        "name": identifier.removeprefix("TST-").lower(),
    }
    return {
        "id": identifier,
        "label": label,
        "semanticOutcomeIds": [outcome_id],
        "planned": binding,
        "actual": clone(binding),
        "execution": {
            "status": "passed",
            "failureKind": None,
            "evidenceIds": ["EVD-RUN"],
        },
    }


def build_golden_manifest() -> tuple[dict[str, Any], str]:
    baseline_path = COBERTURA_FIXTURES / "golden.baseline.xml"
    after_path = COBERTURA_FIXTURES / "golden.after.xml"
    move_expectation = {
        "baseline": {"covered": 1, "total": 2},
        "after": {"covered": 2, "total": 2},
    }
    scenario_specs = [
        ("SCN-MOVE-SPEC", "RATIFIED"),
        ("SCN-MOVE-CHAR", "CONFIRM-OBSERVED"),
        ("SCN-LOCK", "RATIFIED"),
        ("SCN-NOISE", "RATIFIED"),
        ("SCN-MIXED", "CONFIRM-OBSERVED"),
        ("SCN-UNCLASSIFIED", "RATIFIED"),
        ("SCN-BOILER", "RATIFIED"),
        ("SCN-SEAM", "RATIFIED"),
        ("SCN-OPEN", "OPEN"),
        ("SCN-PROPOSED", "PROPOSED"),
        ("SCN-BUG", "BUG"),
    ]
    outcomes = [
        _outcome(
            "OUT-MOVE-SPEC",
            "SCN-MOVE-SPEC",
            "CT-DECISION",
            disposition="MOVE",
            label="[spec]",
            line=10,
        ),
        _outcome(
            "OUT-MOVE-CHAR",
            "SCN-MOVE-CHAR",
            "CT-DECISION",
            disposition="MOVE",
            label="[characterization]",
            line=10,
        ),
        _outcome(
            "OUT-LOCK",
            "SCN-LOCK",
            "CT-ERROR",
            disposition="LOCK",
            label="[spec]",
            line=20,
        ),
        _outcome(
            "OUT-NOISE",
            "SCN-NOISE",
            "CT-NOISE",
            disposition="DEFER",
            label=None,
            line=30,
            defer_reason="compiler-noise",
        ),
        _outcome(
            "OUT-MIXED",
            "SCN-MIXED",
            "CT-MIXED",
            disposition="DEFER",
            label=None,
            line=40,
            defer_reason="compiler-noise",
        ),
        _outcome(
            "OUT-UNCLASSIFIED",
            "SCN-UNCLASSIFIED",
            "CT-UNCLASSIFIED",
            disposition="DEFER",
            label=None,
            line=50,
            defer_reason="unreachable",
        ),
        _outcome(
            "OUT-BOILER",
            "SCN-BOILER",
            "CT-BOILER",
            disposition="DEFER",
            label=None,
            line=60,
            defer_reason="boilerplate",
        ),
        _outcome(
            "OUT-SEAM",
            "SCN-SEAM",
            "CT-UNCLASSIFIED",
            disposition="DEFER",
            label=None,
            line=50,
            defer_reason="seam",
            seam_ids=["SEAM-ONLY"],
        ),
        _outcome(
            "OUT-OPEN",
            "SCN-OPEN",
            "CT-UNCLASSIFIED",
            disposition="DEFER",
            label=None,
            line=50,
            defer_reason="unanswered",
        ),
        _outcome(
            "OUT-PROPOSED",
            "SCN-PROPOSED",
            "CT-UNCLASSIFIED",
            disposition="DEFER",
            label=None,
            line=50,
            defer_reason="unanswered",
        ),
        _outcome(
            "OUT-BUG",
            "SCN-BUG",
            "CT-UNCLASSIFIED",
            disposition="DEFER",
            label=None,
            line=50,
            defer_reason="bug",
        ),
    ]
    manifest = {
        "schemaVersion": 1,
        "workflowPhase": "analysis",
        "run": {
            "id": "golden-run",
            "target": {"name": "Golden Widget", "slug": "GoldenWidget"},
            "branch": "feature/golden",
            "source": {
                "repositoryId": "REPO-MAIN",
                "headCommit": HEAD_COMMIT,
                "commitMatch": "matched",
                "lineNumbersVerified": True,
            },
        },
        "repositories": [
            {
                "id": "REPO-MAIN",
                "name": "main",
                "workspaceRoot": ".",
            }
        ],
        "scope": {"repositoryId": "REPO-MAIN", "root": "src"},
        "pathMappings": [
            {
                "id": "MAP-BUILD",
                "coberturaPrefix": "build",
                "repositoryId": "REPO-MAIN",
                "repositoryPrefix": "src",
            }
        ],
        "coverageInputs": {
            "baseline": {
                "path": ".coverage-tmp/cobertura.baseline.xml",
                "sha256": sha256_file(baseline_path),
                "repositoryId": "REPO-MAIN",
                "buildId": "baseline-build",
                "sourceVersion": HEAD_COMMIT,
            },
            "after": {
                "path": ".coverage-tmp/cobertura.after.xml",
                "sha256": sha256_file(after_path),
                "repositoryId": "REPO-MAIN",
                "buildId": "after-build",
                "sourceVersion": HEAD_COMMIT,
            },
        },
        "planApproval": None,
        "scenarios": [
            _scenario(identifier, status=status, priority=index)
            for index, (identifier, status) in enumerate(scenario_specs, start=1)
        ],
        "semanticOutcomes": outcomes,
        "coverageTargets": [
            _target(
                "CT-DECISION",
                10,
                "decision",
                expectation=move_expectation,
            ),
            _target("CT-ERROR", 20, "error-handler"),
            _target("CT-NOISE", 30, "exception-edge"),
            _target(
                "CT-MIXED",
                40,
                "mixed",
                mixed_kinds=["decision", "exception-edge"],
            ),
            _target("CT-UNCLASSIFIED", 50, "unclassified"),
            _target("CT-BOILER", 60, "boilerplate"),
        ],
        "tests": [
            _test("TST-MOVE-SPEC", "OUT-MOVE-SPEC", "[spec]"),
            _test(
                "TST-MOVE-CHAR",
                "OUT-MOVE-CHAR",
                "[characterization]",
            ),
            _test("TST-LOCK", "OUT-LOCK", "[spec]"),
        ],
        "evidence": [
            {
                "id": "EVD-SOURCE",
                "kind": "source",
                "summary": "The aggregate source lines.",
                "citation": {
                    "type": "repository",
                    "repositoryId": "REPO-MAIN",
                    "file": "src/Widget.cs",
                    "line": 10,
                },
            },
            {
                "id": "EVD-APPROVAL",
                "kind": "ratification",
                "summary": "The plan was explicitly approved.",
                "citation": {
                    "type": "record",
                    "value": "approval-record-1",
                },
            },
            {
                "id": "EVD-RUN",
                "kind": "test-run",
                "summary": "The bound tests passed.",
                "citation": {
                    "type": "test-run",
                    "command": "python -m unittest WidgetTests",
                    "exitCode": 0,
                },
            },
        ],
        "seams": [
            {
                "id": "SEAM-ONLY",
                "name": "Unavailable clock",
                "requirement": "Control the clock deterministically.",
                "status": "blocked",
                "resolution": "The current public surface owns the clock.",
                "evidenceIds": ["EVD-SOURCE"],
            }
        ],
    }
    test_plan = "# Golden test plan\n\n" + render_marker_blocks(manifest)
    manifest["planApproval"] = {
        "projectionSha256": plan_projection_sha256(manifest),
        "testPlanSha256": sha256_lf_text(test_plan),
        "evidenceId": "EVD-APPROVAL",
    }
    return manifest, test_plan


def build_golden_analysis(
    manifest: dict[str, Any],
    manifest_bytes: bytes,
) -> dict[str, Any]:
    baseline_path = COBERTURA_FIXTURES / "golden.baseline.xml"
    after_path = COBERTURA_FIXTURES / "golden.after.xml"

    return build_analysis(
        manifest,
        manifest_logical_path=MANIFEST_LOGICAL_PATH,
        manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
        baseline_path=baseline_path,
        after_path=after_path,
        baseline_actual_sha256=sha256_file(baseline_path),
        after_actual_sha256=sha256_file(after_path),
    )
