"""Deterministic coverage analysis over two exact Cobertura inventories."""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass
from decimal import Decimal, ROUND_HALF_UP, localcontext
from pathlib import Path
from typing import Any, Iterable

from .cobertura import (
    CoberturaInventory,
    InventoryDiagnostic,
    InventoryEntry,
    LocatorKey,
    parse_cobertura,
)
from .errors import ValidationIssue
from .schema import validate_schema


@dataclass(frozen=True, order=True)
class DiagnosticSpec:
    code: str
    severity: str
    message: str
    target_id: str | None = None
    outcome_id: str | None = None
    locator: LocatorKey | None = None


class DiagnosticCollector:
    def __init__(self) -> None:
        self._specs: set[DiagnosticSpec] = set()
        self._ids: dict[DiagnosticSpec, str] | None = None

    def add(
        self,
        *,
        code: str,
        severity: str,
        message: str,
        target_id: str | None = None,
        outcome_id: str | None = None,
        locator: LocatorKey | None = None,
    ) -> DiagnosticSpec:
        spec = DiagnosticSpec(
            code=code,
            severity=severity,
            message=message,
            target_id=target_id,
            outcome_id=outcome_id,
            locator=locator,
        )
        self._specs.add(spec)
        return spec

    def _finalize(self) -> None:
        if self._ids is None:
            ordered = sorted(self._specs)
            self._ids = {
                spec: f"DIAG-{index:04d}"
                for index, spec in enumerate(ordered, start=1)
            }

    def resolve(self, value: Any) -> Any:
        self._finalize()
        assert self._ids is not None
        if isinstance(value, DiagnosticSpec):
            return self._ids[value]
        if isinstance(value, list):
            resolved = [self.resolve(item) for item in value]
            if all(isinstance(item, str) and item.startswith("DIAG-") for item in resolved):
                return sorted(set(resolved))
            return resolved
        if isinstance(value, dict):
            return {key: self.resolve(item) for key, item in value.items()}
        return value

    def documents(self) -> list[dict[str, Any]]:
        self._finalize()
        assert self._ids is not None
        result: list[dict[str, Any]] = []
        for spec, identifier in sorted(self._ids.items(), key=lambda item: item[1]):
            result.append(
                {
                    "id": identifier,
                    "severity": spec.severity,
                    "code": spec.code,
                    "message": spec.message,
                    "targetId": spec.target_id,
                    "outcomeId": spec.outcome_id,
                    "locator": _locator_document(spec.locator)
                    if spec.locator is not None
                    else None,
                }
            )
        return result


def _locator_document(locator: LocatorKey | None) -> dict[str, Any] | None:
    if locator is None:
        return None
    return {
        "repositoryId": locator[0],
        "file": locator[1],
        "line": locator[2],
    }


def _rate(covered: int, total: int) -> dict[str, Any]:
    if total == 0:
        return {"covered": 0, "total": 0, "percent": None}
    with localcontext() as context:
        context.prec = max(28, len(str(covered)) + len(str(total)) + 8)
        percent = (
            (Decimal(covered) * Decimal(100) / Decimal(total))
            .quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        )
    return {"covered": covered, "total": total, "percent": f"{percent:.2f}"}


def _inventory_diagnostic_spec(
    collector: DiagnosticCollector,
    phase: str,
    diagnostic: InventoryDiagnostic,
) -> DiagnosticSpec:
    return collector.add(
        code=f"{phase.upper()}_{diagnostic.code}",
        severity=diagnostic.severity,
        message=f"{phase}: {diagnostic.message}",
        locator=diagnostic.locator,
    )


def _inventory_diagnostic_maps(
    collector: DiagnosticCollector,
    phase: str,
    inventory: CoberturaInventory,
) -> tuple[
    dict[InventoryDiagnostic, DiagnosticSpec],
    list[DiagnosticSpec],
]:
    selected = inventory.scoped_problem_diagnostics()
    mapping = {
        diagnostic: _inventory_diagnostic_spec(collector, phase, diagnostic)
        for diagnostic in selected
    }
    return mapping, [mapping[diagnostic] for diagnostic in selected]


def _nested_conditions(entry: InventoryEntry) -> list[dict[str, Any]]:
    if entry.record is None:
        return []
    return [
        {"number": number, "type": kind, "coverage": coverage}
        for number, kind, coverage in entry.record.nested_conditions
    ]


def _target_observation(
    *,
    phase: str,
    target_id: str,
    locator: LocatorKey,
    inventory: CoberturaInventory,
    diagnostic_map: dict[InventoryDiagnostic, DiagnosticSpec],
    collector: DiagnosticCollector,
) -> dict[str, Any]:
    entry = inventory.entries.get(locator)
    if entry is None:
        diagnostic = collector.add(
            code=f"{phase.upper()}_TARGET_MISSING",
            severity="error",
            message=f"{phase}: no class-level Cobertura record matches the target locator",
            target_id=target_id,
            locator=locator,
        )
        return {
            "status": "missing",
            "occurrences": 0,
            "hits": None,
            "rawConditionCoverage": None,
            "covered": None,
            "total": None,
            "nestedConditions": [],
            "diagnosticIds": [diagnostic],
        }

    diagnostic_ids = [
        diagnostic_map[diagnostic]
        for diagnostic in entry.diagnostic_keys
        if diagnostic in diagnostic_map
    ]
    if entry.status == "mapping-collision":
        return {
            "status": "mapping-collision",
            "occurrences": entry.occurrences,
            "hits": None,
            "rawConditionCoverage": None,
            "covered": None,
            "total": None,
            "nestedConditions": [],
            "diagnosticIds": diagnostic_ids,
        }
    if entry.status == "conflicting-duplicate":
        return {
            "status": "conflicting-duplicate",
            "occurrences": entry.occurrences,
            "hits": None,
            "rawConditionCoverage": None,
            "covered": None,
            "total": None,
            "nestedConditions": [],
            "diagnosticIds": diagnostic_ids,
        }

    assert entry.record is not None
    record = entry.record
    if entry.status == "malformed":
        return {
            "status": "malformed",
            "occurrences": entry.occurrences,
            "hits": record.hits,
            "rawConditionCoverage": record.raw_condition_coverage,
            "covered": None,
            "total": None,
            "nestedConditions": _nested_conditions(entry),
            "diagnosticIds": diagnostic_ids,
        }
    if not record.is_branch or record.covered is None or record.total is None:
        diagnostic_ids.append(
            collector.add(
                code=f"{phase.upper()}_TARGET_NOT_BRANCH",
                severity="error",
                message=f"{phase}: target locator is a line record without exact branch counts",
                target_id=target_id,
                locator=locator,
            )
        )
        return {
            "status": "malformed",
            "occurrences": entry.occurrences,
            "hits": record.hits,
            "rawConditionCoverage": record.raw_condition_coverage,
            "covered": None,
            "total": None,
            "nestedConditions": _nested_conditions(entry),
            "diagnosticIds": diagnostic_ids,
        }
    return {
        "status": "matched",
        "occurrences": entry.occurrences,
        "hits": record.hits,
        "rawConditionCoverage": record.raw_condition_coverage,
        "covered": record.covered,
        "total": record.total,
        "nestedConditions": _nested_conditions(entry),
        "diagnosticIds": diagnostic_ids,
    }


def _raw_rate_snapshot(
    inventory: CoberturaInventory,
    diagnostic_ids: list[DiagnosticSpec],
) -> dict[str, Any]:
    line_covered = 0
    line_total = 0
    branch_covered = 0
    branch_total = 0
    for _, entry in sorted(inventory.scoped_entries().items()):
        if not entry.usable_for_inventory:
            continue
        assert entry.record is not None and entry.record.hits is not None
        line_total += 1
        line_covered += int(entry.record.hits > 0)
        if entry.record.covered is not None and entry.record.total is not None:
            branch_covered += entry.record.covered
            branch_total += entry.record.total
    return {
        "status": "complete" if inventory.scope_complete else "inconclusive",
        "lines": _rate(line_covered, line_total),
        "branches": _rate(branch_covered, branch_total),
        "diagnosticIds": diagnostic_ids,
    }


def _branch_rate_snapshot(
    target_analyses: dict[str, dict[str, Any]],
    target_ids: list[str],
    phase: str,
) -> dict[str, Any]:
    covered = 0
    total = 0
    diagnostics: list[DiagnosticSpec] = []
    complete = True
    for target_id in target_ids:
        observation = target_analyses[target_id][phase]
        if observation["status"] != "matched":
            complete = False
            diagnostics.extend(observation["diagnosticIds"])
            continue
        covered += observation["covered"]
        total += observation["total"]
    return {
        "status": "complete" if complete else "inconclusive",
        "branches": _rate(covered, total),
        "diagnosticIds": diagnostics,
    }


def _contribution(entry: InventoryEntry) -> dict[str, int]:
    assert entry.record is not None and entry.record.hits is not None
    return {
        "lineCovered": int(entry.record.hits > 0),
        "lineTotal": 1,
        "branchCovered": entry.record.covered or 0,
        "branchTotal": entry.record.total or 0,
    }


def _contributor(locator: LocatorKey, entry: InventoryEntry) -> dict[str, Any]:
    return {"locator": _locator_document(locator), **_contribution(entry)}


def _denominator_changes(
    baseline: CoberturaInventory,
    after: CoberturaInventory,
    diagnostic_ids: list[DiagnosticSpec],
) -> dict[str, Any]:
    before = {
        locator: entry
        for locator, entry in baseline.scoped_entries().items()
        if entry.usable_for_inventory
    }
    after_entries = {
        locator: entry
        for locator, entry in after.scoped_entries().items()
        if entry.usable_for_inventory
    }
    added = [
        _contributor(locator, after_entries[locator])
        for locator in sorted(after_entries.keys() - before.keys())
    ]
    removed = [
        _contributor(locator, before[locator])
        for locator in sorted(before.keys() - after_entries.keys())
    ]
    changed: list[dict[str, Any]] = []
    for locator in sorted(before.keys() & after_entries.keys()):
        before_counts = _contribution(before[locator])
        after_counts = _contribution(after_entries[locator])
        if before_counts["branchTotal"] != after_counts["branchTotal"]:
            changed.append(
                {
                    "locator": _locator_document(locator),
                    "baseline": before_counts,
                    "after": after_counts,
                }
            )

    before_branch_total = sum(
        _contribution(entry)["branchTotal"] for entry in before.values()
    )
    after_branch_total = sum(
        _contribution(entry)["branchTotal"] for entry in after_entries.values()
    )
    return {
        "status": (
            "complete"
            if baseline.scope_complete and after.scope_complete
            else "inconclusive"
        ),
        "lineTotalDelta": len(after_entries) - len(before),
        "branchTotalDelta": after_branch_total - before_branch_total,
        "addedContributors": added,
        "removedContributors": removed,
        "changedContributors": changed,
        "diagnosticIds": diagnostic_ids,
    }


def _semantic_verification(
    test_records: list[dict[str, Any]],
) -> str:
    actual = [test for test in test_records if test["actual"] is not None]
    if any(
        test["execution"] is not None
        and test["execution"]["status"] == "failed"
        and test["execution"]["failureKind"] == "assertion"
        for test in actual
    ):
        return "bound-failed"
    if not actual or any(test["execution"] is None for test in actual):
        return "unverified"
    if any(
        test["execution"]["status"] == "failed"
        and test["execution"]["failureKind"] in ("build-or-setup", "execution")
        for test in actual
    ):
        return "unverified"
    if all(test["execution"]["status"] == "passed" for test in actual):
        return "bound-and-passed"
    return "unverified"


def _coverage_summary_verdict(targets: list[dict[str, Any]]) -> str:
    move = [target for target in targets if "MOVE" in target["dispositions"]]
    if not move:
        return "NOT_APPLICABLE"
    verdicts = {target["coverageVerdict"] for target in move}
    if "INCONCLUSIVE" in verdicts:
        return "INCONCLUSIVE"
    if "NOT_MET" in verdicts:
        return "NOT_MET"
    return "MET"


def _count_target_verdicts(targets: list[dict[str, Any]]) -> dict[str, int]:
    counts = Counter(target["coverageVerdict"] for target in targets)
    return {
        "total": len(targets),
        "met": counts["MET"],
        "notMet": counts["NOT_MET"],
        "inconclusive": counts["INCONCLUSIVE"],
        "notApplicable": counts["NOT_APPLICABLE"],
    }


def _count_semantic_verification(outcomes: list[dict[str, Any]]) -> dict[str, int]:
    counts = Counter(outcome["semanticVerification"] for outcome in outcomes)
    return {
        "total": len(outcomes),
        "boundAndPassed": counts["bound-and-passed"],
        "boundFailed": counts["bound-failed"],
        "unverified": counts["unverified"],
    }


def build_analysis(
    manifest: dict[str, Any],
    *,
    manifest_logical_path: str,
    manifest_sha256: str,
    baseline_path: Path,
    after_path: Path,
    baseline_actual_sha256: str,
    after_actual_sha256: str,
) -> dict[str, Any]:
    collector = DiagnosticCollector()
    baseline_inventory = parse_cobertura(baseline_path, manifest)
    after_inventory = parse_cobertura(after_path, manifest)
    baseline_diag_map, baseline_rate_diags = _inventory_diagnostic_maps(
        collector, "baseline", baseline_inventory
    )
    after_diag_map, after_rate_diags = _inventory_diagnostic_maps(
        collector, "after", after_inventory
    )

    expected_baseline_digest = manifest["coverageInputs"]["baseline"]["sha256"]
    assert manifest["coverageInputs"]["after"] is not None
    expected_after_digest = manifest["coverageInputs"]["after"]["sha256"]
    baseline_digest_matches = baseline_actual_sha256 == expected_baseline_digest
    after_digest_matches = after_actual_sha256 == expected_after_digest
    global_gate_diagnostics: list[DiagnosticSpec] = []
    if not baseline_digest_matches:
        global_gate_diagnostics.append(
            collector.add(
                code="BASELINE_DIGEST_MISMATCH",
                severity="error",
                message="baseline coverage digest does not match the manifest binding",
            )
        )
    if not after_digest_matches:
        global_gate_diagnostics.append(
            collector.add(
                code="AFTER_DIGEST_MISMATCH",
                severity="error",
                message="after coverage digest does not match the manifest binding",
            )
        )
    line_numbers_verified = manifest["run"]["source"]["lineNumbersVerified"]
    if not line_numbers_verified:
        global_gate_diagnostics.append(
            collector.add(
                code="SOURCE_LINES_UNVERIFIED",
                severity="error",
                message="source line numbers were not verified against the baseline report",
            )
        )

    outcomes_by_target: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for outcome in manifest["semanticOutcomes"]:
        for target_id in outcome["coverageTargetIds"]:
            outcomes_by_target[target_id].append(outcome)

    target_analyses: dict[str, dict[str, Any]] = {}
    for target in sorted(manifest["coverageTargets"], key=lambda item: item["id"]):
        target_id = target["id"]
        locator: LocatorKey = (
            target["locator"]["repositoryId"],
            target["locator"]["file"],
            target["locator"]["line"],
        )
        linked_outcomes = sorted(
            outcomes_by_target[target_id], key=lambda item: item["id"]
        )
        dispositions = sorted({item["disposition"] for item in linked_outcomes})
        baseline_observation = _target_observation(
            phase="baseline",
            target_id=target_id,
            locator=locator,
            inventory=baseline_inventory,
            diagnostic_map=baseline_diag_map,
            collector=collector,
        )
        after_observation = _target_observation(
            phase="after",
            target_id=target_id,
            locator=locator,
            inventory=after_inventory,
            diagnostic_map=after_diag_map,
            collector=collector,
        )
        if (
            baseline_observation["status"] == "matched"
            and after_observation["status"] == "matched"
        ):
            delta = {
                "hits": after_observation["hits"] - baseline_observation["hits"],
                "covered": (
                    after_observation["covered"] - baseline_observation["covered"]
                ),
                "total": after_observation["total"] - baseline_observation["total"],
            }
        else:
            delta = None

        target_diagnostics: list[DiagnosticSpec] = (
            list(baseline_observation["diagnosticIds"])
            + list(after_observation["diagnosticIds"])
        )
        if "MOVE" not in dispositions:
            verdict = "NOT_APPLICABLE"
        else:
            target_diagnostics.extend(global_gate_diagnostics)
            expectation = target["expectation"]
            assert expectation is not None
            conclusive = (
                line_numbers_verified
                and baseline_digest_matches
                and after_digest_matches
                and baseline_observation["status"] == "matched"
                and after_observation["status"] == "matched"
            )
            if conclusive:
                observed_before = {
                    "covered": baseline_observation["covered"],
                    "total": baseline_observation["total"],
                }
                if observed_before != expectation["baseline"]:
                    conclusive = False
                    target_diagnostics.append(
                        collector.add(
                            code="BASELINE_EXPECTATION_MISMATCH",
                            severity="error",
                            message=(
                                "observed baseline exact count does not match the "
                                "frozen MOVE expectation"
                            ),
                            target_id=target_id,
                            locator=locator,
                        )
                    )
                if (
                    baseline_observation["total"] != after_observation["total"]
                    or after_observation["total"] != expectation["after"]["total"]
                ):
                    conclusive = False
                    target_diagnostics.append(
                        collector.add(
                            code="TARGET_DENOMINATOR_CHANGED",
                            severity="error",
                            message=(
                                "observed target denominator differs between reports "
                                "or from the frozen expectation"
                            ),
                            target_id=target_id,
                            locator=locator,
                        )
                    )
            if not conclusive:
                verdict = "INCONCLUSIVE"
            elif after_observation["covered"] == expectation["after"]["covered"]:
                verdict = "MET"
            else:
                verdict = "NOT_MET"
                target_diagnostics.append(
                    collector.add(
                        code="EXACT_TARGET_NOT_MET",
                        severity="warning",
                        message=(
                            "after covered count is conclusive but differs from the "
                            "exact frozen expectation"
                        ),
                        target_id=target_id,
                        locator=locator,
                    )
                )

        target_analyses[target_id] = {
            "targetId": target_id,
            "locator": target["locator"],
            "branchKind": target["branchKind"],
            "mixedKinds": (
                sorted(target["mixedKinds"])
                if target["mixedKinds"] is not None
                else None
            ),
            "outcomeIds": [item["id"] for item in linked_outcomes],
            "dispositions": dispositions,
            "expected": target["expectation"],
            "baseline": baseline_observation,
            "after": after_observation,
            "delta": delta,
            "coverageVerdict": verdict,
            "diagnosticIds": target_diagnostics,
        }

    scenarios = {item["id"]: item for item in manifest["scenarios"]}
    tests_by_outcome: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for test in manifest["tests"]:
        for outcome_id in test["semanticOutcomeIds"]:
            tests_by_outcome[outcome_id].append(test)

    semantic_outcomes: list[dict[str, Any]] = []
    for outcome in sorted(manifest["semanticOutcomes"], key=lambda item: item["id"]):
        target_verdicts = [
            target_analyses[target_id]["coverageVerdict"]
            for target_id in outcome["coverageTargetIds"]
        ]
        if outcome["disposition"] != "MOVE":
            coverage_verdict = "NOT_APPLICABLE"
        elif "INCONCLUSIVE" in target_verdicts:
            coverage_verdict = "INCONCLUSIVE"
        elif "NOT_MET" in target_verdicts:
            coverage_verdict = "NOT_MET"
        else:
            coverage_verdict = "MET"
        linked_tests = sorted(
            tests_by_outcome.get(outcome["id"], []), key=lambda item: item["id"]
        )
        semantic_outcomes.append(
            {
                "outcomeId": outcome["id"],
                "scenarioId": outcome["scenarioId"],
                "scenarioStatus": scenarios[outcome["scenarioId"]]["status"],
                "entryPoint": outcome["entryPoint"],
                "source": outcome["source"],
                "predicate": outcome["predicate"],
                "outcome": outcome["outcome"],
                "disposition": outcome["disposition"],
                "expectedTestLabel": outcome["expectedTestLabel"],
                "coverageTargetIds": sorted(outcome["coverageTargetIds"]),
                "testIds": [test["id"] for test in linked_tests],
                "coverageVerdict": coverage_verdict,
                "semanticVerification": _semantic_verification(linked_tests),
            }
        )

    included_target_ids = sorted(
        target_id
        for target_id, target in target_analyses.items()
        if target["branchKind"] in ("decision", "error-handler")
    )
    excluded_mixed_target_ids = sorted(
        target_id
        for target_id, target in target_analyses.items()
        if target["branchKind"] == "mixed"
    )
    excluded_unclassified_target_ids = sorted(
        target_id
        for target_id, target in target_analyses.items()
        if target["branchKind"] == "unclassified"
    )
    pure_compiler_target_ids = sorted(
        target_id
        for target_id, target in target_analyses.items()
        if target["branchKind"] == "exception-edge"
    )
    mixed_compiler_target_ids = sorted(
        target_id
        for target_id, target in target_analyses.items()
        if target["branchKind"] == "mixed"
        and "exception-edge" in (target["mixedKinds"] or [])
    )
    deferred_items = sorted(
        (
            {
                "outcomeId": outcome["id"],
                "reason": outcome["defer"]["reason"],
            }
            for outcome in manifest["semanticOutcomes"]
            if outcome["disposition"] == "DEFER"
        ),
        key=lambda item: item["outcomeId"],
    )
    deferred_counts = Counter(item["reason"] for item in deferred_items)
    deferred_by_reason = {
        reason: deferred_counts[reason]
        for reason in (
            "unanswered",
            "bug",
            "seam",
            "unreachable",
            "boilerplate",
            "compiler-noise",
        )
    }
    deferred_compiler_outcome_ids = [
        item["outcomeId"]
        for item in deferred_items
        if item["reason"] == "compiler-noise"
    ]

    unresolved = {
        "schemaVersion": 1,
        "runId": manifest["run"]["id"],
        "sourceVerification": {
            "commitMatch": manifest["run"]["source"]["commitMatch"],
            "lineNumbersVerified": line_numbers_verified,
        },
        "manifest": {
            "path": manifest_logical_path,
            "sha256": manifest_sha256,
            "schemaVersion": 1,
        },
        "inputs": {
            "baseline": {
                "path": manifest["coverageInputs"]["baseline"]["path"],
                "expectedSha256": expected_baseline_digest,
                "actualSha256": baseline_actual_sha256,
                "digestMatches": baseline_digest_matches,
            },
            "after": {
                "path": manifest["coverageInputs"]["after"]["path"],
                "expectedSha256": expected_after_digest,
                "actualSha256": after_actual_sha256,
                "digestMatches": after_digest_matches,
            },
        },
        "summary": {
            "coverageVerdict": _coverage_summary_verdict(
                list(target_analyses.values())
            ),
            "coverageTargets": _count_target_verdicts(
                list(target_analyses.values())
            ),
            "semanticOutcomes": _count_semantic_verification(semantic_outcomes),
        },
        "targets": [
            target_analyses[target_id] for target_id in sorted(target_analyses)
        ],
        "semanticOutcomes": semantic_outcomes,
        "rates": {
            "raw": {
                "baseline": _raw_rate_snapshot(
                    baseline_inventory, baseline_rate_diags
                ),
                "after": _raw_rate_snapshot(after_inventory, after_rate_diags),
            },
            "addressable": {
                "baseline": _branch_rate_snapshot(
                    target_analyses, included_target_ids, "baseline"
                ),
                "after": _branch_rate_snapshot(
                    target_analyses, included_target_ids, "after"
                ),
                "includedTargetIds": included_target_ids,
                "excludedMixedTargetIds": excluded_mixed_target_ids,
                "excludedUnclassifiedTargetIds": excluded_unclassified_target_ids,
            },
        },
        "denominatorChanges": _denominator_changes(
            baseline_inventory,
            after_inventory,
            baseline_rate_diags + after_rate_diags,
        ),
        "deferred": {
            "total": len(deferred_items),
            "byReason": deferred_by_reason,
            "items": deferred_items,
        },
        "compilerNoise": {
            "pureTargetIds": pure_compiler_target_ids,
            "mixedTargetIds": mixed_compiler_target_ids,
            "deferredOutcomeIds": deferred_compiler_outcome_ids,
            "baseline": _branch_rate_snapshot(
                target_analyses, pure_compiler_target_ids, "baseline"
            ),
            "after": _branch_rate_snapshot(
                target_analyses, pure_compiler_target_ids, "after"
            ),
        },
    }
    resolved = collector.resolve(unresolved)
    resolved["diagnostics"] = collector.documents()
    return resolved


def _first_difference(actual: Any, expected: Any, path: str = "$") -> tuple[str, str] | None:
    if type(actual) is not type(expected):
        return path, f"type/value differs from recomputed analysis"
    if isinstance(actual, dict):
        if actual.keys() != expected.keys():
            missing = sorted(expected.keys() - actual.keys())
            extra = sorted(actual.keys() - expected.keys())
            return path, f"object keys differ (missing={missing}, extra={extra})"
        for key in sorted(actual):
            difference = _first_difference(actual[key], expected[key], f"{path}.{key}")
            if difference:
                return difference
        return None
    if isinstance(actual, list):
        if len(actual) != len(expected):
            return path, f"array length {len(actual)} differs from {len(expected)}"
        for index, (actual_item, expected_item) in enumerate(zip(actual, expected)):
            difference = _first_difference(
                actual_item, expected_item, f"{path}[{index}]"
            )
            if difference:
                return difference
        return None
    if actual != expected:
        return path, f"{actual!r} differs from recomputed {expected!r}"
    return None


def validate_analysis(
    analysis: Any,
    *,
    recomputed: dict[str, Any] | None = None,
) -> list[ValidationIssue]:
    issues = validate_schema(analysis, "analysis")
    if issues or not isinstance(analysis, dict):
        return sorted(set(issues))
    if recomputed is None:
        issues.append(
            ValidationIssue(
                "$",
                "RECOMPUTATION_REQUIRED",
                "runtime analysis validation requires the manifest and both Cobertura inputs",
            )
        )
    else:
        difference = _first_difference(analysis, recomputed)
        if difference:
            issues.append(
                ValidationIssue(
                    difference[0],
                    "ANALYSIS_RECOMPUTE_MISMATCH",
                    difference[1],
                )
            )
    return sorted(set(issues))

