"""Deterministic Markdown renderers for manifest and analysis views."""

from __future__ import annotations

from collections import defaultdict
from typing import Any, Iterable

from .serialization import stable_markdown_text


def _cell(value: Any) -> str:
    if value is None:
        return "—"
    return str(value).replace("\\", "\\\\").replace("|", "\\|").replace("\n", " ")


def _location(location: dict[str, Any]) -> str:
    line = str(location["line"])
    if location.get("endLine") is not None:
        line += f"-{location['endLine']}"
    return f"{location['repositoryId']}:{location['file']}:{line}"


def _single_line(value: str) -> str:
    return value.replace("\r\n", " ").replace("\n", " ").replace("\r", " ")


def _append_scenario(
    lines: list[str],
    scenario: dict[str, Any],
    outcomes: list[dict[str, Any]],
    targets: dict[str, dict[str, Any]],
) -> None:
    flags = f" ({', '.join(sorted(scenario['flags']))})" if scenario["flags"] else ""
    note = "" if scenario["answer"] is None else _single_line(scenario["answer"])
    lines.extend(
        [
            f"### {scenario['id']} — {scenario['title']}{flags}",
            f"- Authority/status: `{scenario['authority']}` / `{scenario['status']}`",
            f"- Observed: {scenario['observedBehavior']}",
            f"- Question: {scenario['question']}",
            f"- Status: {scenario['status']}",
            f"- Note:{f' {note}' if note else ''}",
        ]
    )
    if scenario["proposedBehavior"] is not None:
        lines.append(f"- Proposed: {scenario['proposedBehavior']}")
    lines.append(f"- Evidence: {', '.join(f'`{item}`' for item in sorted(scenario['evidenceIds']))}")
    lines.append("- Semantic outcomes:")
    for outcome in outcomes:
        defer = outcome["defer"]
        disposition = f"`{outcome['disposition']}`"
        if defer is not None:
            disposition += f" (`{defer['reason']}`: {defer['detail']})"
        target_text = ", ".join(
            (
                f"`{target_id}` "
                f"({_location(targets[target_id]['locator'])}; "
                f"{targets[target_id]['branchKind']})"
            )
            for target_id in sorted(outcome["coverageTargetIds"])
        )
        lines.extend(
            [
                f"  - `{outcome['id']}` — `{outcome['entryPoint']}` at "
                f"{_location(outcome['source'])}",
                f"    - Predicate: {outcome['predicate']}",
                f"    - Outcome: {outcome['outcome']}",
                f"    - Disposition/label: {disposition} / "
                f"{_cell(outcome['expectedTestLabel'])}",
                f"    - Coverage targets: {target_text}",
            ]
        )
        if outcome["seamIds"]:
            lines.append(
                "    - Seams: "
                + ", ".join(f"`{item}`" for item in sorted(outcome["seamIds"]))
            )
    lines.append("")


def render_scenarios(manifest: dict[str, Any]) -> str:
    scenarios = sorted(
        manifest["scenarios"], key=lambda item: (item["priority"], item["id"])
    )
    outcomes_by_scenario: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for outcome in manifest["semanticOutcomes"]:
        outcomes_by_scenario[outcome["scenarioId"]].append(outcome)
    for values in outcomes_by_scenario.values():
        values.sort(key=lambda item: item["id"])
    targets = {item["id"]: item for item in manifest["coverageTargets"]}

    lines = [
        f"# Coverage scenarios: {manifest['run']['target']['name']}",
        "",
        "> Generated from the v1 traceability manifest except the `Status` and `Note` lines "
        "under each question. Fill those two lines, then apply with `covtrace apply-answers`.",
        "",
        f"- Run: `{manifest['run']['id']}`",
        f"- Branch: `{manifest['run']['branch']}`",
        f"- Workflow phase: `{manifest['workflowPhase']}`",
        f"- Scope: `{manifest['scope']['repositoryId']}:{manifest['scope']['root']}`",
        f"- Source commit: `{manifest['run']['source']['headCommit']}`",
        f"- Commit match: `{manifest['run']['source']['commitMatch']}`",
        "",
    ]
    if not manifest["run"]["source"]["lineNumbersVerified"]:
        lines.extend(
            [
                "> WARNING: source line numbers are unverified because the baseline "
                "report does not match the checked-out commit.",
                "",
            ]
        )

    sections = [
        ("Needs an answer", {"OPEN"}),
        ("Proposed answers (confirm or override)", {"PROPOSED"}),
        ("Ratified and confirmed behavior", {"RATIFIED", "CONFIRM-OBSERVED"}),
        ("Confirmed bugs", {"BUG"}),
    ]
    for title, statuses in sections:
        lines.extend([f"## {title}", ""])
        selected = [item for item in scenarios if item["status"] in statuses]
        if not selected:
            lines.extend(["_None._", ""])
            continue
        for scenario in selected:
            _append_scenario(
                lines,
                scenario,
                outcomes_by_scenario.get(scenario["id"], []),
                targets,
            )

    lines.extend(["## Coverage target inventory", ""])
    if not targets:
        lines.extend(["_None._", ""])
    else:
        lines.extend(
            [
                "| Target | Physical locator | Kind | Mixed kinds | Frozen MOVE expectation |",
                "|---|---|---|---|---|",
            ]
        )
        for target_id in sorted(targets):
            target = targets[target_id]
            expectation = target["expectation"]
            if expectation is None:
                expectation_text = "—"
            else:
                expectation_text = (
                    f"{expectation['baseline']['covered']}/{expectation['baseline']['total']}"
                    f" → {expectation['after']['covered']}/{expectation['after']['total']}"
                )
            lines.append(
                "| "
                + " | ".join(
                    [
                        f"`{target_id}`",
                        f"`{_location(target['locator'])}`",
                        f"`{target['branchKind']}`",
                        _cell(", ".join(target["mixedKinds"] or [])),
                        expectation_text,
                    ]
                )
                + " |"
            )
        lines.append("")

    return stable_markdown_text(lines)


def _observation(value: dict[str, Any]) -> str:
    if value["status"] != "matched":
        return value["status"]
    occurrence = f"; n={value['occurrences']}" if value["occurrences"] > 1 else ""
    return (
        f"hits={value['hits']}; {value['covered']}/{value['total']}{occurrence}"
    )


def _rate_text(snapshot: dict[str, Any], kind: str) -> str:
    rate = snapshot[kind]
    percent = "—" if rate["percent"] is None else f"{rate['percent']}%"
    return f"{rate['covered']}/{rate['total']} ({percent}; {snapshot['status']})"


def _render_contributors(
    lines: list[str],
    title: str,
    contributors: Iterable[dict[str, Any]],
) -> None:
    values = list(contributors)
    lines.extend([f"### {title}", ""])
    if not values:
        lines.extend(["_None._", ""])
        return
    lines.extend(
        [
            "| Locator | Lines | Branches |",
            "|---|---:|---:|",
        ]
    )
    for item in values:
        lines.append(
            f"| `{_location(item['locator'])}` | "
            f"{item['lineCovered']}/{item['lineTotal']} | "
            f"{item['branchCovered']}/{item['branchTotal']} |"
        )
    lines.append("")


def render_diff(analysis: dict[str, Any]) -> str:
    manifest_name = analysis["manifest"]["path"].rsplit("/", 1)[-1]
    suffix = ".traceability.v1.json"
    target_slug = manifest_name[: -len(suffix)] if manifest_name.endswith(suffix) else manifest_name
    summary = analysis["summary"]
    raw = analysis["rates"]["raw"]
    addressable = analysis["rates"]["addressable"]
    lines = [
        f"# Coverage analysis: {target_slug}",
        "",
        "> Generated from the v1 coverage analysis. Coverage movement and semantic "
        "test execution are separate verdict dimensions. Cobertura aggregates do not "
        "identify a branch direction or attribute movement to a test or outcome.",
        "",
        "## Result",
        "",
        f"- Coverage verdict: **{summary['coverageVerdict']}**",
        f"- Run: `{analysis['runId']}`",
        f"- Source verification: `{analysis['sourceVerification']['commitMatch']}`; "
        f"line numbers verified = `{str(analysis['sourceVerification']['lineNumbersVerified']).lower()}`",
        f"- Baseline digest matches: "
        f"`{str(analysis['inputs']['baseline']['digestMatches']).lower()}`",
        f"- After digest matches: "
        f"`{str(analysis['inputs']['after']['digestMatches']).lower()}`",
        "",
        "### Coverage target counts",
        "",
        f"- Total: {summary['coverageTargets']['total']}",
        f"- MET: {summary['coverageTargets']['met']}",
        f"- NOT_MET: {summary['coverageTargets']['notMet']}",
        f"- INCONCLUSIVE: {summary['coverageTargets']['inconclusive']}",
        f"- NOT_APPLICABLE: {summary['coverageTargets']['notApplicable']}",
        "",
        "### Semantic verification counts",
        "",
        f"- Total: {summary['semanticOutcomes']['total']}",
        f"- Bound and passed: {summary['semanticOutcomes']['boundAndPassed']}",
        f"- Bound failed: {summary['semanticOutcomes']['boundFailed']}",
        f"- Unverified: {summary['semanticOutcomes']['unverified']}",
        "",
        "## Exact target observations",
        "",
    ]
    if not analysis["targets"]:
        lines.extend(["_None._", ""])
    else:
        lines.extend(
            [
                "| Target | Locator | Kind | Dispositions | Baseline | After | Delta covered/total | Expected | Verdict |",
                "|---|---|---|---|---|---|---:|---|---|",
            ]
        )
        for target in analysis["targets"]:
            delta = target["delta"]
            delta_text = "—" if delta is None else f"{delta['covered']:+d}/{delta['total']:+d}"
            expected = target["expected"]
            expected_text = (
                "—"
                if expected is None
                else (
                    f"{expected['baseline']['covered']}/{expected['baseline']['total']}"
                    f" → {expected['after']['covered']}/{expected['after']['total']}"
                )
            )
            lines.append(
                "| "
                + " | ".join(
                    [
                        f"`{target['targetId']}`",
                        f"`{_location(target['locator'])}`",
                        f"`{target['branchKind']}`",
                        ", ".join(f"`{item}`" for item in target["dispositions"]),
                        _observation(target["baseline"]),
                        _observation(target["after"]),
                        delta_text,
                        expected_text,
                        f"**{target['coverageVerdict']}**",
                    ]
                )
                + " |"
            )
        lines.append("")

    lines.extend(["## Semantic outcomes", ""])
    if not analysis["semanticOutcomes"]:
        lines.extend(["_None._", ""])
    else:
        lines.extend(
            [
                "| Outcome | Scenario/status | Entry point | Disposition/label | Targets | Coverage | Semantic verification |",
                "|---|---|---|---|---|---|---|",
            ]
        )
        for outcome in analysis["semanticOutcomes"]:
            lines.append(
                "| "
                + " | ".join(
                    [
                        f"`{outcome['outcomeId']}`",
                        f"`{outcome['scenarioId']}` / `{outcome['scenarioStatus']}`",
                        f"`{_cell(outcome['entryPoint'])}`",
                        f"`{outcome['disposition']}` / {_cell(outcome['expectedTestLabel'])}",
                        ", ".join(f"`{item}`" for item in outcome["coverageTargetIds"]),
                        f"**{outcome['coverageVerdict']}**",
                        f"**{outcome['semanticVerification']}**",
                    ]
                )
                + " |"
            )
        lines.append("")

    lines.extend(
        [
            "## Rates",
            "",
            "| Scope | Baseline | After |",
            "|---|---|---|",
            f"| Raw lines | {_rate_text(raw['baseline'], 'lines')} | "
            f"{_rate_text(raw['after'], 'lines')} |",
            f"| Raw branches | {_rate_text(raw['baseline'], 'branches')} | "
            f"{_rate_text(raw['after'], 'branches')} |",
            f"| Addressable branches | {_rate_text(addressable['baseline'], 'branches')} | "
            f"{_rate_text(addressable['after'], 'branches')} |",
            "",
            "Addressable target sets:",
            "",
            "- Included decision/error-handler targets: "
            + (", ".join(f"`{item}`" for item in addressable["includedTargetIds"]) or "none"),
            "- Excluded mixed targets: "
            + (", ".join(f"`{item}`" for item in addressable["excludedMixedTargetIds"]) or "none"),
            "- Excluded unclassified targets: "
            + (
                ", ".join(f"`{item}`" for item in addressable["excludedUnclassifiedTargetIds"])
                or "none"
            ),
            "",
            "## Denominator changes",
            "",
            f"- Status: `{analysis['denominatorChanges']['status']}`",
            f"- Line denominator delta: {analysis['denominatorChanges']['lineTotalDelta']:+d}",
            f"- Branch denominator delta: {analysis['denominatorChanges']['branchTotalDelta']:+d}",
            "",
        ]
    )
    _render_contributors(
        lines,
        "Added contributors",
        analysis["denominatorChanges"]["addedContributors"],
    )
    _render_contributors(
        lines,
        "Removed contributors",
        analysis["denominatorChanges"]["removedContributors"],
    )

    lines.extend(["### Changed-denominator contributors", ""])
    changed = analysis["denominatorChanges"]["changedContributors"]
    if not changed:
        lines.extend(["_None._", ""])
    else:
        lines.extend(
            [
                "| Locator | Baseline lines/branches | After lines/branches |",
                "|---|---:|---:|",
            ]
        )
        for item in changed:
            before = item["baseline"]
            after = item["after"]
            lines.append(
                f"| `{_location(item['locator'])}` | "
                f"{before['lineCovered']}/{before['lineTotal']}; "
                f"{before['branchCovered']}/{before['branchTotal']} | "
                f"{after['lineCovered']}/{after['lineTotal']}; "
                f"{after['branchCovered']}/{after['branchTotal']} |"
            )
        lines.append("")

    deferred = analysis["deferred"]
    lines.extend(
        [
            "## Deferred outcomes",
            "",
            f"- Total: {deferred['total']}",
            "- By reason: "
            + ", ".join(
                f"`{reason}`={count}" for reason, count in deferred["byReason"].items()
            ),
            "",
        ]
    )
    if deferred["items"]:
        lines.extend(["| Outcome | Reason |", "|---|---|"])
        for item in deferred["items"]:
            lines.append(f"| `{item['outcomeId']}` | `{item['reason']}` |")
        lines.append("")

    compiler = analysis["compilerNoise"]
    lines.extend(
        [
            "## Compiler-noise summary",
            "",
            "- Pure exception-edge targets: "
            + (", ".join(f"`{item}`" for item in compiler["pureTargetIds"]) or "none"),
            "- Mixed targets containing exception edges: "
            + (", ".join(f"`{item}`" for item in compiler["mixedTargetIds"]) or "none"),
            "- Explicitly deferred outcomes: "
            + (", ".join(f"`{item}`" for item in compiler["deferredOutcomeIds"]) or "none"),
            f"- Baseline pure-noise branches: {_rate_text(compiler['baseline'], 'branches')}",
            f"- After pure-noise branches: {_rate_text(compiler['after'], 'branches')}",
            "",
            "## Diagnostics",
            "",
        ]
    )
    if not analysis["diagnostics"]:
        lines.extend(["_None._", ""])
    else:
        for diagnostic in analysis["diagnostics"]:
            references = []
            if diagnostic["targetId"] is not None:
                references.append(diagnostic["targetId"])
            if diagnostic["outcomeId"] is not None:
                references.append(diagnostic["outcomeId"])
            if diagnostic["locator"] is not None:
                references.append(_location(diagnostic["locator"]))
            suffix = f" ({'; '.join(references)})" if references else ""
            lines.append(
                f"- `{diagnostic['id']}` **{diagnostic['severity']} "
                f"{diagnostic['code']}**: {diagnostic['message']}{suffix}"
            )
        lines.append("")

    return stable_markdown_text(lines)

