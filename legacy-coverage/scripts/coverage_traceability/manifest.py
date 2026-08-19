"""Manifest construction, canonicalization, and runtime validation."""

from __future__ import annotations

import copy
import re
from collections import Counter, defaultdict
from typing import Any, Iterable

from .errors import ValidationIssue
from .schema import validate_schema
from .serialization import (
    is_canonical_relative_path,
    path_in_scope,
    sha256_lf_text,
    stable_json_bytes,
)


PHASES = ("baseline", "scenarios", "plan", "implementation", "analysis")
DEFER_REASONS = (
    "unanswered",
    "bug",
    "seam",
    "unreachable",
    "boilerplate",
    "compiler-noise",
)
ENTITY_COLLECTIONS = (
    "repositories",
    "pathMappings",
    "scenarios",
    "semanticOutcomes",
    "coverageTargets",
    "tests",
    "evidence",
    "seams",
)
_CREDENTIAL_ASSIGNMENT = re.compile(
    r"(?i)\b(?:authorization|password|api[_-]?token|access[_-]?token|secret)"
    r"\b\s*[:=]"
)
_FIXED_CREDENTIAL_PLACEHOLDERS = (
    "<redacted>",
    "<credential>",
    "<secret>",
    "[redacted]",
    "${redacted}",
)


def _issue(
    issues: list[ValidationIssue],
    path: str,
    code: str,
    message: str,
) -> None:
    issues.append(ValidationIssue(path, code, message))


def _by_id(items: Iterable[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    return {item["id"]: item for item in items}


def _contains_unredacted_credential(command: str) -> bool:
    for match in _CREDENTIAL_ASSIGNMENT.finditer(command):
        nearby = command[match.start() : match.start() + 128].lower()
        if not any(value in nearby for value in _FIXED_CREDENTIAL_PLACEHOLDERS):
            return True
    return False


def _sort_reference(record: dict[str, Any], key: str) -> None:
    value = record.get(key)
    if isinstance(value, list):
        value.sort()


def canonicalize_manifest(manifest: dict[str, Any]) -> dict[str, Any]:
    """Return a deep-copied manifest with every set-like collection sorted."""

    result = copy.deepcopy(manifest)
    for collection in ENTITY_COLLECTIONS:
        items = result.get(collection)
        if isinstance(items, list):
            items.sort(key=lambda item: item.get("id", ""))

    for scenario in result.get("scenarios", []):
        _sort_reference(scenario, "flags")
        _sort_reference(scenario, "evidenceIds")
    for outcome in result.get("semanticOutcomes", []):
        _sort_reference(outcome, "coverageTargetIds")
        _sort_reference(outcome, "evidenceIds")
        _sort_reference(outcome, "seamIds")
    for target in result.get("coverageTargets", []):
        _sort_reference(target, "mixedKinds")
        _sort_reference(target, "evidenceIds")
    for test in result.get("tests", []):
        _sort_reference(test, "semanticOutcomeIds")
        execution = test.get("execution")
        if isinstance(execution, dict):
            _sort_reference(execution, "evidenceIds")
    for seam in result.get("seams", []):
        _sort_reference(seam, "evidenceIds")
    return result


def plan_projection(manifest: dict[str, Any]) -> dict[str, Any]:
    canonical = canonicalize_manifest(manifest)
    tests = [
        {
            "id": test["id"],
            "label": test["label"],
            "semanticOutcomeIds": test["semanticOutcomeIds"],
            "planned": test["planned"],
        }
        for test in canonical["tests"]
    ]
    return {
        "coverageInputs": {"baseline": canonical["coverageInputs"]["baseline"]},
        "coverageTargets": canonical["coverageTargets"],
        "evidence": [
            evidence
            for evidence in canonical["evidence"]
            if evidence["kind"] != "test-run"
        ],
        "pathMappings": canonical["pathMappings"],
        "repositories": canonical["repositories"],
        "run": canonical["run"],
        "scenarios": canonical["scenarios"],
        "schemaVersion": canonical["schemaVersion"],
        "scope": canonical["scope"],
        "seams": canonical["seams"],
        "semanticOutcomes": canonical["semanticOutcomes"],
        "tests": tests,
    }


def plan_projection_sha256(manifest: dict[str, Any]) -> str:
    from .serialization import sha256_bytes

    return sha256_bytes(stable_json_bytes(plan_projection(manifest)))


def initialize_manifest(
    *,
    run_id: str,
    target_name: str,
    target_slug: str,
    branch: str,
    repository_id: str,
    repository_name: str,
    workspace_root: str,
    scope_root: str,
    head_commit: str,
    commit_match: str,
    baseline_sha256: str,
    baseline_build_id: str,
    baseline_source_version: str,
    mapping_id: str,
    cobertura_prefix: str,
    repository_prefix: str,
) -> dict[str, Any]:
    return {
        "schemaVersion": 1,
        "workflowPhase": "baseline",
        "run": {
            "id": run_id,
            "target": {"name": target_name, "slug": target_slug},
            "branch": branch,
            "source": {
                "repositoryId": repository_id,
                "headCommit": head_commit,
                "commitMatch": commit_match,
                "lineNumbersVerified": commit_match == "matched",
            },
        },
        "repositories": [
            {
                "id": repository_id,
                "name": repository_name,
                "workspaceRoot": workspace_root,
            }
        ],
        "scope": {"repositoryId": repository_id, "root": scope_root},
        "pathMappings": [
            {
                "id": mapping_id,
                "coberturaPrefix": cobertura_prefix,
                "repositoryId": repository_id,
                "repositoryPrefix": repository_prefix,
            }
        ],
        "coverageInputs": {
            "baseline": {
                "path": ".coverage-tmp/cobertura.baseline.xml",
                "sha256": baseline_sha256,
                "repositoryId": repository_id,
                "buildId": baseline_build_id,
                "sourceVersion": baseline_source_version,
            },
            "after": None,
        },
        "planApproval": None,
        "scenarios": [],
        "semanticOutcomes": [],
        "coverageTargets": [],
        "tests": [],
        "evidence": [],
        "seams": [],
    }


def validate_manifest(
    manifest: Any,
    *,
    manifest_logical_path: str | None = None,
    test_plan_text: str | None = None,
    profile: str | None = None,
) -> list[ValidationIssue]:
    issues = validate_schema(manifest, "manifest")
    if issues or not isinstance(manifest, dict):
        return sorted(set(issues))

    phase = profile or manifest["workflowPhase"]
    if phase not in PHASES:
        _issue(issues, "$.workflowPhase", "UNSUPPORTED_PHASE", f"unsupported phase {phase!r}")
        return sorted(set(issues))

    repositories = _by_id(manifest["repositories"])
    mappings = _by_id(manifest["pathMappings"])
    scenarios = _by_id(manifest["scenarios"])
    outcomes = _by_id(manifest["semanticOutcomes"])
    targets = _by_id(manifest["coverageTargets"])
    tests = _by_id(manifest["tests"])
    evidence = _by_id(manifest["evidence"])
    seams = _by_id(manifest["seams"])

    # IDs are globally immutable and unique, even though prefixes normally separate them.
    seen_ids: dict[str, str] = {}
    for collection in ENTITY_COLLECTIONS:
        for index, record in enumerate(manifest[collection]):
            identifier = record["id"]
            path = f"$.{collection}[{index}].id"
            if identifier in seen_ids:
                _issue(
                    issues,
                    path,
                    "DUPLICATE_ID",
                    f"{identifier} already appears at {seen_ids[identifier]}",
                )
            else:
                seen_ids[identifier] = path

    workspace_roots: dict[str, str] = {}
    for index, repository in enumerate(manifest["repositories"]):
        root = repository["workspaceRoot"]
        if root in workspace_roots:
            _issue(
                issues,
                f"$.repositories[{index}].workspaceRoot",
                "DUPLICATE_WORKSPACE_ROOT",
                f"workspace root {root!r} is also used by {workspace_roots[root]}",
            )
        else:
            workspace_roots[root] = repository["id"]

    mapping_routes: dict[tuple[str, str, str], str] = {}
    for index, mapping in enumerate(manifest["pathMappings"]):
        if mapping["repositoryId"] not in repositories:
            _issue(
                issues,
                f"$.pathMappings[{index}].repositoryId",
                "DANGLING_REPOSITORY",
                f"unknown repository {mapping['repositoryId']}",
            )
        route = (
            mapping["coberturaPrefix"],
            mapping["repositoryId"],
            mapping["repositoryPrefix"],
        )
        if route in mapping_routes:
            _issue(
                issues,
                f"$.pathMappings[{index}]",
                "DUPLICATE_MAPPING_ROUTE",
                f"duplicates path mapping {mapping_routes[route]}",
            )
        else:
            mapping_routes[route] = mapping["id"]

    source = manifest["run"]["source"]
    scope = manifest["scope"]
    if source["repositoryId"] not in repositories:
        _issue(
            issues,
            "$.run.source.repositoryId",
            "DANGLING_REPOSITORY",
            f"unknown repository {source['repositoryId']}",
        )
    if scope["repositoryId"] not in repositories:
        _issue(
            issues,
            "$.scope.repositoryId",
            "DANGLING_REPOSITORY",
            f"unknown repository {scope['repositoryId']}",
        )
    if scope["root"] == ".":
        _issue(issues, "$.scope.root", "ROOT_SCOPE", "analysis scope must be a non-root folder")

    expected_manifest_path = (
        f".coverage-tmp/{manifest['run']['target']['slug']}.traceability.v1.json"
    )
    if (
        manifest_logical_path is not None
        and manifest_logical_path != expected_manifest_path
    ):
        _issue(
            issues,
            "$",
            "MANIFEST_PATH_MISMATCH",
            f"manifest path must be {expected_manifest_path!r}, got {manifest_logical_path!r}",
        )

    baseline = manifest["coverageInputs"]["baseline"]
    after = manifest["coverageInputs"]["after"]
    for name, binding in (("baseline", baseline), ("after", after)):
        if binding is None:
            continue
        if binding["repositoryId"] not in repositories:
            _issue(
                issues,
                f"$.coverageInputs.{name}.repositoryId",
                "DANGLING_REPOSITORY",
                f"unknown repository {binding['repositoryId']}",
            )
        if binding["repositoryId"] != source["repositoryId"]:
            _issue(
                issues,
                f"$.coverageInputs.{name}.repositoryId",
                "REPORT_REPOSITORY_MISMATCH",
                "report repository must equal run.source.repositoryId",
            )

    commits_match = baseline["sourceVersion"] == source["headCommit"]
    if source["commitMatch"] == "matched" and not commits_match:
        _issue(
            issues,
            "$.coverageInputs.baseline.sourceVersion",
            "COMMIT_MATCH_MISMATCH",
            "matched baseline sourceVersion must equal run.source.headCommit",
        )
    if source["commitMatch"] != "matched" and commits_match:
        _issue(
            issues,
            "$.run.source.commitMatch",
            "COMMIT_STATUS_MISMATCH",
            "a mismatch status requires differing baseline and checked-out commits",
        )

    if source["commitMatch"] == "mismatch-blocked" and phase != "baseline":
        _issue(
            issues,
            "$.run.source.commitMatch",
            "SOURCE_MISMATCH_BLOCKED",
            "mismatch-blocked cannot advance beyond baseline",
        )

    if phase == "analysis":
        if after is None:
            _issue(
                issues,
                "$.coverageInputs.after",
                "AFTER_REQUIRED",
                "analysis requires an after coverage binding",
            )
    elif after is not None:
        _issue(
            issues,
            "$.coverageInputs.after",
            "AFTER_PHASE_MISMATCH",
            "after coverage is allowed only in the analysis phase",
        )

    if phase in ("baseline", "scenarios") and manifest["planApproval"] is not None:
        _issue(
            issues,
            "$.planApproval",
            "APPROVAL_PHASE_MISMATCH",
            f"{phase} requires planApproval to be null",
        )

    referenced_evidence: set[str] = set()
    referenced_seams: set[str] = set()
    outcome_ids_by_scenario: dict[str, list[str]] = defaultdict(list)
    target_ids_by_outcome: dict[str, list[str]] = {}
    test_ids_by_outcome: dict[str, list[str]] = defaultdict(list)

    def check_refs(
        values: list[str],
        known: dict[str, Any],
        path: str,
        code: str,
        noun: str,
    ) -> None:
        for ref_index, identifier in enumerate(values):
            if identifier not in known:
                _issue(
                    issues,
                    f"{path}[{ref_index}]",
                    code,
                    f"unknown {noun} {identifier}",
                )

    for index, scenario in enumerate(manifest["scenarios"]):
        check_refs(
            scenario["evidenceIds"],
            evidence,
            f"$.scenarios[{index}].evidenceIds",
            "DANGLING_EVIDENCE",
            "evidence",
        )
        referenced_evidence.update(scenario["evidenceIds"])

    for index, outcome in enumerate(manifest["semanticOutcomes"]):
        if outcome["scenarioId"] not in scenarios:
            _issue(
                issues,
                f"$.semanticOutcomes[{index}].scenarioId",
                "DANGLING_SCENARIO",
                f"unknown scenario {outcome['scenarioId']}",
            )
        else:
            outcome_ids_by_scenario[outcome["scenarioId"]].append(outcome["id"])
        check_refs(
            outcome["coverageTargetIds"],
            targets,
            f"$.semanticOutcomes[{index}].coverageTargetIds",
            "DANGLING_TARGET",
            "coverage target",
        )
        check_refs(
            outcome["evidenceIds"],
            evidence,
            f"$.semanticOutcomes[{index}].evidenceIds",
            "DANGLING_EVIDENCE",
            "evidence",
        )
        check_refs(
            outcome["seamIds"],
            seams,
            f"$.semanticOutcomes[{index}].seamIds",
            "DANGLING_SEAM",
            "seam",
        )
        referenced_evidence.update(outcome["evidenceIds"])
        referenced_seams.update(outcome["seamIds"])
        target_ids_by_outcome[outcome["id"]] = outcome["coverageTargetIds"]

        source_location = outcome["source"]
        if source_location["repositoryId"] not in repositories:
            _issue(
                issues,
                f"$.semanticOutcomes[{index}].source.repositoryId",
                "DANGLING_REPOSITORY",
                f"unknown repository {source_location['repositoryId']}",
            )
        if source_location.get("endLine", source_location["line"]) < source_location["line"]:
            _issue(
                issues,
                f"$.semanticOutcomes[{index}].source.endLine",
                "INVALID_LINE_RANGE",
                "endLine must be greater than or equal to line",
            )

    physical_locators: dict[tuple[str, str, int], str] = {}
    target_outcome_ids: dict[str, list[str]] = defaultdict(list)
    for outcome in manifest["semanticOutcomes"]:
        for target_id in outcome["coverageTargetIds"]:
            target_outcome_ids[target_id].append(outcome["id"])

    for index, target in enumerate(manifest["coverageTargets"]):
        locator = target["locator"]
        locator_key = (
            locator["repositoryId"],
            locator["file"],
            locator["line"],
        )
        if locator_key in physical_locators:
            _issue(
                issues,
                f"$.coverageTargets[{index}].locator",
                "DUPLICATE_PHYSICAL_LOCATOR",
                f"duplicates locator used by {physical_locators[locator_key]}",
            )
        else:
            physical_locators[locator_key] = target["id"]
        if locator["repositoryId"] not in repositories:
            _issue(
                issues,
                f"$.coverageTargets[{index}].locator.repositoryId",
                "DANGLING_REPOSITORY",
                f"unknown repository {locator['repositoryId']}",
            )
        if locator["repositoryId"] != scope["repositoryId"]:
            _issue(
                issues,
                f"$.coverageTargets[{index}].locator.repositoryId",
                "TARGET_OUTSIDE_SCOPE",
                "coverage target must use the scope repository",
            )
        if not path_in_scope(locator["file"], scope["root"]):
            _issue(
                issues,
                f"$.coverageTargets[{index}].locator.file",
                "TARGET_OUTSIDE_SCOPE",
                f"coverage target must be below {scope['root']!r}",
            )
        check_refs(
            target["evidenceIds"],
            evidence,
            f"$.coverageTargets[{index}].evidenceIds",
            "DANGLING_EVIDENCE",
            "evidence",
        )
        referenced_evidence.update(target["evidenceIds"])

    for index, test in enumerate(manifest["tests"]):
        check_refs(
            test["semanticOutcomeIds"],
            outcomes,
            f"$.tests[{index}].semanticOutcomeIds",
            "DANGLING_OUTCOME",
            "semantic outcome",
        )
        for outcome_id in test["semanticOutcomeIds"]:
            test_ids_by_outcome[outcome_id].append(test["id"])
        for binding_name in ("planned", "actual"):
            binding = test[binding_name]
            if binding is not None and binding["repositoryId"] not in repositories:
                _issue(
                    issues,
                    f"$.tests[{index}].{binding_name}.repositoryId",
                    "DANGLING_REPOSITORY",
                    f"unknown repository {binding['repositoryId']}",
                )
        execution = test["execution"]
        if execution is not None:
            check_refs(
                execution["evidenceIds"],
                evidence,
                f"$.tests[{index}].execution.evidenceIds",
                "DANGLING_EVIDENCE",
                "evidence",
            )
            referenced_evidence.update(execution["evidenceIds"])

    for index, seam in enumerate(manifest["seams"]):
        check_refs(
            seam["evidenceIds"],
            evidence,
            f"$.seams[{index}].evidenceIds",
            "DANGLING_EVIDENCE",
            "evidence",
        )
        referenced_evidence.update(seam["evidenceIds"])

    for scenario_id in scenarios:
        if not outcome_ids_by_scenario.get(scenario_id):
            _issue(
                issues,
                f"$.scenarios[{scenario_id}]",
                "ORPHAN_SCENARIO",
                "scenario is not referenced by any semantic outcome",
            )
    for target_id in targets:
        if not target_outcome_ids.get(target_id):
            _issue(
                issues,
                f"$.coverageTargets[{target_id}]",
                "ORPHAN_TARGET",
                "coverage target is not referenced by any semantic outcome",
            )
    for test_id, test in tests.items():
        if not test["semanticOutcomeIds"]:
            _issue(
                issues,
                f"$.tests[{test_id}]",
                "ORPHAN_TEST",
                "test has no semantic outcome",
            )
    for seam_id in seams:
        if seam_id not in referenced_seams:
            _issue(
                issues,
                f"$.seams[{seam_id}]",
                "ORPHAN_SEAM",
                "seam is not referenced by any semantic outcome",
            )

    # Evidence citation type is part of its authority claim.
    for index, item in enumerate(manifest["evidence"]):
        citation_type = item["citation"]["type"]
        kind = item["kind"]
        allowed: set[str]
        if kind in ("source", "existing-test"):
            allowed = {"repository"}
        elif kind == "inference":
            allowed = {"repository", "record"}
        elif kind in ("ratification", "finding"):
            allowed = {"record", "uri"}
        elif kind == "test-run":
            allowed = {"test-run"}
        else:
            allowed = {"repository", "record", "uri"}
        if citation_type not in allowed:
            _issue(
                issues,
                f"$.evidence[{index}].citation",
                "EVIDENCE_CITATION_KIND",
                f"{kind} evidence requires one of {sorted(allowed)}, got {citation_type}",
            )
        citation = item["citation"]
        if citation_type == "repository":
            if citation["repositoryId"] not in repositories:
                _issue(
                    issues,
                    f"$.evidence[{index}].citation.repositoryId",
                    "DANGLING_REPOSITORY",
                    f"unknown repository {citation['repositoryId']}",
                )
        elif citation_type == "test-run":
            command = citation["command"]
            if (
                _contains_unredacted_credential(command)
                or re.search(r"(?:^|\s)(?:[A-Za-z]:[\\/]|\\\\)", command)
                or re.search(r"(?:^|[\s\"'])/[A-Za-z0-9._-]", command)
                or re.search(
                    r"(?i)(?:%USERPROFILE%|%CD%|\$HOME|\$PWD|"
                    r"\$env:USERPROFILE|\$\{HOME\}|\$\{PWD\})",
                    command,
                )
                or "\n" in command
                or "\r" in command
            ):
                _issue(
                    issues,
                    f"$.evidence[{index}].citation.command",
                    "UNSTABLE_TEST_COMMAND",
                    "test-run command contains an absolute path, unredacted "
                    "credential, environment-specific path, or newline",
                )

    # Status, disposition, label, and defer rules are referential invariants.
    for index, outcome in enumerate(manifest["semanticOutcomes"]):
        scenario = scenarios.get(outcome["scenarioId"])
        if scenario is None:
            continue
        status = scenario["status"]
        disposition = outcome["disposition"]
        label = outcome["expectedTestLabel"]
        defer = outcome["defer"]
        reason = defer["reason"] if defer else None
        base_path = f"$.semanticOutcomes[{index}]"

        if status in ("OPEN", "PROPOSED"):
            expected = ("DEFER", None, "unanswered")
        elif status == "BUG":
            expected = ("DEFER", None, "bug")
        elif status == "RATIFIED":
            expected = (None, "[spec]", None)
        else:
            expected = (None, "[characterization]", None)

        if expected[0] is not None:
            if (disposition, label, reason) != expected:
                _issue(
                    issues,
                    base_path,
                    "STATUS_DISPOSITION_MISMATCH",
                    f"{status} requires disposition/label/defer reason {expected!r}",
                )
        elif disposition in ("MOVE", "LOCK"):
            if label != expected[1] or defer is not None:
                _issue(
                    issues,
                    base_path,
                    "STATUS_LABEL_MISMATCH",
                    f"{status} {disposition} requires label {expected[1]!r} and no defer",
                )
        elif disposition == "DEFER":
            if label is not None or reason not in (
                "seam",
                "unreachable",
                "boilerplate",
                "compiler-noise",
            ):
                _issue(
                    issues,
                    base_path,
                    "RATIFIED_DEFER_MISMATCH",
                    f"{status} DEFER requires no label and an eligible concrete reason",
                )

        bound_tests = test_ids_by_outcome.get(outcome["id"], [])
        if disposition == "DEFER" and bound_tests:
            _issue(
                issues,
                base_path,
                "DEFER_HAS_TEST",
                f"DEFER outcome is bound by tests {sorted(bound_tests)}",
            )
        if disposition != "DEFER":
            for test_id in bound_tests:
                if tests[test_id]["label"] != label:
                    _issue(
                        issues,
                        f"$.tests[{test_id}].label",
                        "TEST_LABEL_MISMATCH",
                        f"test label must equal outcome label {label!r}",
                    )

        if reason == "seam" and not outcome["seamIds"]:
            _issue(
                issues,
                f"{base_path}.seamIds",
                "DEFER_SEAM_REQUIRED",
                "seam deferral requires at least one seam",
            )
        if reason == "compiler-noise":
            for target_id in outcome["coverageTargetIds"]:
                target = targets.get(target_id)
                if target and not (
                    target["branchKind"] == "exception-edge"
                    or (
                        target["branchKind"] == "mixed"
                        and "exception-edge" in (target["mixedKinds"] or [])
                    )
                ):
                    _issue(
                        issues,
                        f"{base_path}.coverageTargetIds",
                        "COMPILER_NOISE_CLASSIFICATION",
                        f"{target_id} is not exception-edge or mixed exception-edge",
                    )
        if reason == "boilerplate":
            for target_id in outcome["coverageTargetIds"]:
                target = targets.get(target_id)
                if target and not (
                    target["branchKind"] == "boilerplate"
                    or (
                        target["branchKind"] == "mixed"
                        and "boilerplate" in (target["mixedKinds"] or [])
                    )
                ):
                    _issue(
                        issues,
                        f"{base_path}.coverageTargetIds",
                        "BOILERPLATE_CLASSIFICATION",
                        f"{target_id} is not boilerplate or mixed boilerplate",
                    )

    # Every referenced evidence/seam is known above; now reject true orphans.
    approval = manifest["planApproval"]
    if approval is not None:
        referenced_evidence.add(approval["evidenceId"])
        if approval["evidenceId"] not in evidence:
            _issue(
                issues,
                "$.planApproval.evidenceId",
                "DANGLING_EVIDENCE",
                f"unknown evidence {approval['evidenceId']}",
            )
    for evidence_id in evidence:
        if evidence_id not in referenced_evidence:
            _issue(
                issues,
                f"$.evidence[{evidence_id}]",
                "ORPHAN_EVIDENCE",
                "evidence is not referenced by another manifest record",
            )

    plan_or_later = PHASES.index(phase) >= PHASES.index("plan")
    implementation_or_later = PHASES.index(phase) >= PHASES.index("implementation")

    move_target_ids: set[str] = set()
    for outcome in manifest["semanticOutcomes"]:
        if outcome["disposition"] == "MOVE":
            move_target_ids.update(outcome["coverageTargetIds"])

    if plan_or_later:
        for index, outcome in enumerate(manifest["semanticOutcomes"]):
            if outcome["disposition"] in ("MOVE", "LOCK") and not test_ids_by_outcome.get(
                outcome["id"]
            ):
                _issue(
                    issues,
                    f"$.semanticOutcomes[{index}]",
                    "PLANNED_TEST_REQUIRED",
                    f"{outcome['disposition']} outcome requires at least one planned test",
                )
        for index, target in enumerate(manifest["coverageTargets"]):
            expectation = target["expectation"]
            if target["id"] in move_target_ids and expectation is None:
                _issue(
                    issues,
                    f"$.coverageTargets[{index}].expectation",
                    "MOVE_EXPECTATION_REQUIRED",
                    "target referenced by MOVE requires a frozen expectation",
                )
            if target["id"] not in move_target_ids and expectation is not None:
                _issue(
                    issues,
                    f"$.coverageTargets[{index}].expectation",
                    "UNUSED_EXPECTATION",
                    "target not referenced by MOVE must not have an expectation",
                )
            if expectation is not None:
                before = expectation["baseline"]
                after_expected = expectation["after"]
                if before["covered"] > before["total"] or after_expected["covered"] > after_expected["total"]:
                    _issue(
                        issues,
                        f"$.coverageTargets[{index}].expectation",
                        "INVALID_EXPECTATION_COUNT",
                        "covered must not exceed total",
                    )
                if before["total"] != after_expected["total"]:
                    _issue(
                        issues,
                        f"$.coverageTargets[{index}].expectation",
                        "EXPECTATION_DENOMINATOR_CHANGE",
                        "baseline and after expected totals must be equal",
                    )
                if after_expected["covered"] <= before["covered"]:
                    _issue(
                        issues,
                        f"$.coverageTargets[{index}].expectation",
                        "EXPECTATION_NOT_INCREASED",
                        "MOVE after.covered must be greater than baseline.covered",
                    )

        if approval is None:
            _issue(
                issues,
                "$.planApproval",
                "PLAN_APPROVAL_REQUIRED",
                f"{phase} requires a current plan approval",
            )
        else:
            approval_evidence = evidence.get(approval["evidenceId"])
            if approval_evidence is not None and approval_evidence["kind"] != "ratification":
                _issue(
                    issues,
                    "$.planApproval.evidenceId",
                    "APPROVAL_EVIDENCE_KIND",
                    "plan approval evidence must have kind ratification",
                )
            actual_projection = plan_projection_sha256(manifest)
            if approval["projectionSha256"] != actual_projection:
                _issue(
                    issues,
                    "$.planApproval.projectionSha256",
                    "STALE_PLAN_PROJECTION",
                    f"expected recomputed projection digest {actual_projection}",
                )
            if test_plan_text is None:
                _issue(
                    issues,
                    "$.planApproval.testPlanSha256",
                    "TEST_PLAN_REQUIRED",
                    "test-plan text is required to verify plan approval",
                )
            else:
                actual_plan = sha256_lf_text(test_plan_text)
                if approval["testPlanSha256"] != actual_plan:
                    _issue(
                        issues,
                        "$.planApproval.testPlanSha256",
                        "STALE_TEST_PLAN",
                        f"expected LF-normalized test-plan digest {actual_plan}",
                    )

    if not implementation_or_later:
        for index, test in enumerate(manifest["tests"]):
            if test["actual"] is not None or test["execution"] is not None:
                _issue(
                    issues,
                    f"$.tests[{index}]",
                    "TEST_EXECUTION_PHASE_MISMATCH",
                    "actual bindings and executions are allowed only in implementation or analysis",
                )
    else:
        for index, test in enumerate(manifest["tests"]):
            if test["actual"] is None or test["execution"] is None:
                _issue(
                    issues,
                    f"$.tests[{index}]",
                    "TEST_EXECUTION_REQUIRED",
                    "implementation and analysis require actual binding and execution",
                )
                continue
            if test["actual"] != test["planned"]:
                _issue(
                    issues,
                    f"$.tests[{index}].actual",
                    "TEST_BINDING_DRIFT",
                    "actual test binding must equal the approved planned binding",
                )
            execution = test["execution"]
            run_records = [
                evidence.get(evidence_id)
                for evidence_id in execution["evidenceIds"]
                if evidence_id in evidence
            ]
            if any(record["kind"] != "test-run" for record in run_records):
                _issue(
                    issues,
                    f"$.tests[{index}].execution.evidenceIds",
                    "EXECUTION_EVIDENCE_KIND",
                    "execution evidence must contain only test-run records",
                )
            exit_codes = [
                record["citation"]["exitCode"]
                for record in run_records
                if record["kind"] == "test-run"
                and record["citation"]["type"] == "test-run"
            ]
            if execution["status"] == "passed" and any(code != 0 for code in exit_codes):
                _issue(
                    issues,
                    f"$.tests[{index}].execution",
                    "PASSED_NONZERO_EXIT",
                    "passed execution requires zero exit codes",
                )
            if execution["status"] == "failed" and not any(code != 0 for code in exit_codes):
                _issue(
                    issues,
                    f"$.tests[{index}].execution",
                    "FAILED_ZERO_EXIT",
                    "failed execution requires at least one nonzero exit code",
                )

    return sorted(set(issues))

