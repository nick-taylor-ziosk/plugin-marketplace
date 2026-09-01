"""Command-line interface for v1 coverage traceability artifacts."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path
from typing import Any, Sequence

from . import __version__
from .analysis import build_analysis, validate_analysis
from .answers import apply_answers
from .errors import CovtraceError, InputError, ValidationError
from .manifest import (
    initialize_manifest,
    plan_projection_sha256,
    validate_manifest,
)
from .markers import (
    render_marker_blocks,
    validate_test_plan_markers,
)
from .render import render_diff, render_scenarios
from .serialization import (
    logical_workspace_path,
    read_json,
    read_utf8,
    resolve_workspace_path,
    sha256_bytes,
    sha256_file,
    sha256_lf_text,
    stable_json_text,
    write_json,
    write_markdown,
)


EXIT_OK = 0
EXIT_OPERATIONAL_ERROR = 1
EXIT_VALIDATION_ERROR = 2
EXIT_NOT_MET = 3
EXIT_INCONCLUSIVE = 4


def _workspace(args: argparse.Namespace) -> Path:
    return Path(args.workspace).resolve()


def _actual_and_logical(raw_path: str, workspace: Path) -> tuple[Path, str]:
    path = Path(raw_path)
    actual = path.resolve() if path.is_absolute() else (workspace / path).resolve()
    return actual, logical_workspace_path(actual, workspace)


def _load_manifest(
    raw_path: str,
    workspace: Path,
) -> tuple[dict[str, Any], bytes, Path, str]:
    path, logical = _actual_and_logical(raw_path, workspace)
    value, raw = read_json(path)
    if not isinstance(value, dict):
        raise InputError(f"{path} must contain a JSON object")
    return value, raw, path, logical


def _default_test_plan_logical(manifest: dict[str, Any]) -> str:
    return f".coverage-tmp/{manifest['run']['target']['slug']}.testplan.md"


def _load_optional_test_plan(
    args: argparse.Namespace,
    manifest: dict[str, Any],
    workspace: Path,
) -> tuple[str | None, Path | None, str | None]:
    raw_path = getattr(args, "test_plan", None)
    if raw_path:
        path, logical = _actual_and_logical(raw_path, workspace)
        text, _ = read_utf8(path)
        return text, path, logical
    if manifest.get("workflowPhase") in ("plan", "implementation", "analysis"):
        logical = _default_test_plan_logical(manifest)
        path = resolve_workspace_path(workspace, logical)
        if path.exists():
            text, _ = read_utf8(path)
            return text, path, logical
    return None, None, None


def _require_valid_manifest(
    manifest: dict[str, Any],
    *,
    logical_path: str,
    test_plan_text: str | None,
) -> None:
    issues = validate_manifest(
        manifest,
        manifest_logical_path=logical_path,
        test_plan_text=test_plan_text,
    )
    if issues:
        raise ValidationError(issues)


def _require_valid_markers(manifest: dict[str, Any], text: str) -> None:
    issues = validate_test_plan_markers(manifest, text)
    if issues:
        raise ValidationError(issues)


def _expected_artifact_path(
    workspace: Path,
    raw_path: str | None,
    logical_default: str,
) -> tuple[Path, str]:
    if raw_path is None:
        return resolve_workspace_path(workspace, logical_default), logical_default
    actual, logical = _actual_and_logical(raw_path, workspace)
    if logical != logical_default:
        raise InputError(
            f"artifact path must be {logical_default!r}, got {logical!r}"
        )
    return actual, logical


def _command_init(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest_path, manifest_logical = _actual_and_logical(args.manifest, workspace)
    baseline_path, baseline_logical = _actual_and_logical(args.baseline, workspace)
    if baseline_logical != ".coverage-tmp/cobertura.baseline.xml":
        raise InputError(
            "baseline path must be '.coverage-tmp/cobertura.baseline.xml'"
        )
    manifest = initialize_manifest(
        run_id=args.run_id,
        target_name=args.target_name,
        target_slug=args.target_slug,
        branch=args.branch,
        repository_id=args.repository_id,
        repository_name=args.repository_name,
        workspace_root=args.repository_workspace_root,
        scope_root=args.scope_root,
        head_commit=args.head_commit,
        commit_match=args.commit_match,
        baseline_sha256=sha256_file(baseline_path),
        baseline_build_id=args.baseline_build_id,
        baseline_source_version=args.baseline_source_version,
        mapping_id=args.mapping_id,
        cobertura_prefix=args.cobertura_prefix,
        repository_prefix=args.repository_prefix,
    )
    issues = validate_manifest(
        manifest,
        manifest_logical_path=manifest_logical,
    )
    if issues:
        raise ValidationError(issues)
    write_json(manifest_path, manifest)
    print(f"initialized {manifest_logical}")
    return EXIT_OK


def _command_validate_manifest(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, _, logical = _load_manifest(args.manifest, workspace)
    test_plan_text, _, _ = _load_optional_test_plan(args, manifest, workspace)
    _require_valid_manifest(
        manifest,
        logical_path=logical,
        test_plan_text=test_plan_text,
    )
    print(f"valid manifest: {logical}")
    return EXIT_OK


def _command_render_scenarios(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, _, logical = _load_manifest(args.manifest, workspace)
    test_plan_text, _, _ = _load_optional_test_plan(args, manifest, workspace)
    _require_valid_manifest(
        manifest,
        logical_path=logical,
        test_plan_text=test_plan_text,
    )
    output_logical = (
        f".coverage-tmp/{manifest['run']['target']['slug']}.scenarios-qa.md"
    )
    output, output_logical = _expected_artifact_path(
        workspace, args.output, output_logical
    )
    write_markdown(output, render_scenarios(manifest))
    print(f"rendered {output_logical}")
    return EXIT_OK


def _default_questionnaire_logical(manifest: dict[str, Any]) -> str:
    return f".coverage-tmp/{manifest['run']['target']['slug']}.scenarios-qa.md"


def _command_apply_answers(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, manifest_path, logical = _load_manifest(args.manifest, workspace)
    _require_valid_manifest(manifest, logical_path=logical, test_plan_text=None)
    questionnaire_logical = _default_questionnaire_logical(manifest)
    questionnaire_path, questionnaire_logical = _expected_artifact_path(
        workspace, args.questionnaire, questionnaire_logical
    )
    text, _ = read_utf8(questionnaire_path)
    updated, count = apply_answers(
        manifest,
        text,
        questionnaire_logical=questionnaire_logical,
    )
    _require_valid_manifest(updated, logical_path=logical, test_plan_text=None)
    write_json(manifest_path, updated)
    write_markdown(questionnaire_path, render_scenarios(updated))
    print(f"applied {count} scenario answers: {logical}")
    print(f"rendered {questionnaire_logical}")
    return EXIT_OK


def _command_render_plan_blocks(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, _, logical = _load_manifest(args.manifest, workspace)
    test_plan_text, _, _ = _load_optional_test_plan(args, manifest, workspace)
    _require_valid_manifest(
        manifest,
        logical_path=logical,
        test_plan_text=test_plan_text,
    )
    rendered = render_marker_blocks(manifest)
    if args.output:
        output, output_logical = _actual_and_logical(args.output, workspace)
        write_markdown(output, rendered)
        print(f"rendered {output_logical}")
    else:
        sys.stdout.write(rendered)
    return EXIT_OK


def _command_validate_test_plan(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, _, logical = _load_manifest(args.manifest, workspace)
    test_plan_path, test_plan_logical = _actual_and_logical(args.test_plan, workspace)
    text, _ = read_utf8(test_plan_path)
    _require_valid_manifest(
        manifest,
        logical_path=logical,
        test_plan_text=text,
    )
    expected_logical = _default_test_plan_logical(manifest)
    if test_plan_logical != expected_logical:
        raise InputError(
            f"test-plan path must be {expected_logical!r}, got {test_plan_logical!r}"
        )
    _require_valid_markers(manifest, text)
    print(f"valid test plan: {test_plan_logical}")
    return EXIT_OK


def _command_approval_digests(args: argparse.Namespace) -> int:
    workspace = _workspace(args)
    manifest, _, _, logical = _load_manifest(args.manifest, workspace)
    test_plan_path, test_plan_logical = _actual_and_logical(args.test_plan, workspace)
    text, _ = read_utf8(test_plan_path)
    _require_valid_manifest(
        manifest,
        logical_path=logical,
        test_plan_text=(
            text
            if manifest["workflowPhase"] in ("plan", "implementation", "analysis")
            else None
        ),
    )
    expected_logical = _default_test_plan_logical(manifest)
    if test_plan_logical != expected_logical:
        raise InputError(
            f"test-plan path must be {expected_logical!r}, got {test_plan_logical!r}"
        )
    _require_valid_markers(manifest, text)
    sys.stdout.write(
        stable_json_text(
            {
                "projectionSha256": plan_projection_sha256(manifest),
                "testPlanSha256": sha256_lf_text(text),
            }
        )
    )
    return EXIT_OK


def _analysis_context(
    args: argparse.Namespace,
) -> tuple[
    Path,
    dict[str, Any],
    bytes,
    str,
    str,
    Path,
    Path,
    str,
    str,
]:
    workspace = _workspace(args)
    manifest, manifest_raw, _, manifest_logical = _load_manifest(
        args.manifest, workspace
    )
    test_plan_text, test_plan_path, _ = _load_optional_test_plan(
        args, manifest, workspace
    )
    _require_valid_manifest(
        manifest,
        logical_path=manifest_logical,
        test_plan_text=test_plan_text,
    )
    if test_plan_text is None or test_plan_path is None:
        raise InputError("analysis requires the approved test plan")
    _require_valid_markers(manifest, test_plan_text)
    baseline_logical = manifest["coverageInputs"]["baseline"]["path"]
    after_binding = manifest["coverageInputs"]["after"]
    if after_binding is None:
        raise InputError("analysis manifest has no after coverage binding")
    after_logical = after_binding["path"]
    baseline_path = resolve_workspace_path(workspace, baseline_logical)
    after_path = resolve_workspace_path(workspace, after_logical)
    return (
        workspace,
        manifest,
        manifest_raw,
        manifest_logical,
        test_plan_text,
        baseline_path,
        after_path,
        sha256_file(baseline_path),
        sha256_file(after_path),
    )


def _build_from_context(
    context: tuple[
        Path,
        dict[str, Any],
        bytes,
        str,
        str,
        Path,
        Path,
        str,
        str,
    ]
) -> dict[str, Any]:
    (
        _,
        manifest,
        manifest_raw,
        manifest_logical,
        _,
        baseline_path,
        after_path,
        baseline_sha,
        after_sha,
    ) = context
    return build_analysis(
        manifest,
        manifest_logical_path=manifest_logical,
        manifest_sha256=sha256_bytes(manifest_raw),
        baseline_path=baseline_path,
        after_path=after_path,
        baseline_actual_sha256=baseline_sha,
        after_actual_sha256=after_sha,
    )


def _command_analyze(args: argparse.Namespace) -> int:
    context = _analysis_context(args)
    workspace, manifest = context[0], context[1]
    analysis = _build_from_context(context)
    issues = validate_analysis(analysis, recomputed=analysis)
    if issues:
        raise ValidationError(issues)

    slug = manifest["run"]["target"]["slug"]
    output, output_logical = _expected_artifact_path(
        workspace,
        args.output,
        f".coverage-tmp/{slug}.coverage-analysis.v1.json",
    )
    markdown, markdown_logical = _expected_artifact_path(
        workspace,
        args.markdown,
        f".coverage-tmp/{slug}.diff.md",
    )
    write_json(output, analysis)
    write_markdown(markdown, render_diff(analysis))
    verdict = analysis["summary"]["coverageVerdict"]
    print(
        f"analyzed {output_logical}; rendered {markdown_logical}; "
        f"coverage verdict={verdict}"
    )

    if (
        not analysis["inputs"]["baseline"]["digestMatches"]
        or not analysis["inputs"]["after"]["digestMatches"]
        or not analysis["sourceVerification"]["lineNumbersVerified"]
        or verdict == "INCONCLUSIVE"
    ):
        return EXIT_INCONCLUSIVE
    if verdict == "NOT_MET":
        return EXIT_NOT_MET
    return EXIT_OK


def _command_validate_analysis(args: argparse.Namespace) -> int:
    context = _analysis_context(args)
    workspace, manifest = context[0], context[1]
    analysis_path, analysis_logical = _actual_and_logical(args.analysis, workspace)
    expected_logical = (
        f".coverage-tmp/{manifest['run']['target']['slug']}.coverage-analysis.v1.json"
    )
    if analysis_logical != expected_logical:
        raise InputError(
            f"analysis path must be {expected_logical!r}, got {analysis_logical!r}"
        )
    analysis, _ = read_json(analysis_path)
    recomputed = _build_from_context(context)
    issues = validate_analysis(analysis, recomputed=recomputed)
    if issues:
        raise ValidationError(issues)
    print(f"valid analysis: {analysis_logical}")
    return EXIT_OK


def _add_workspace(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--workspace",
        default=argparse.SUPPRESS,
        help="workspace root used to resolve all contract-relative paths (default: .)",
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="covtrace",
        description=(
            "Validate and render v1 traceability manifests and analyze exact "
            "class-line Cobertura observations. Requires Python 3.10+."
        ),
        epilog=(
            "Exit codes: 0 success/MET/NOT_APPLICABLE; 1 operational error; "
            "2 usage or validation error; 3 conclusive NOT_MET; 4 INCONCLUSIVE."
        ),
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument(
        "--workspace",
        default=".",
        help=(
            "workspace root; accepted before or after the command and used to "
            "resolve all contract-relative paths (default: .)"
        ),
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    init = subparsers.add_parser("init", help="initialize a baseline-phase manifest")
    _add_workspace(init)
    init.add_argument("--manifest", required=True)
    init.add_argument("--baseline", default=".coverage-tmp/cobertura.baseline.xml")
    init.add_argument("--run-id", required=True)
    init.add_argument("--target-name", required=True)
    init.add_argument("--target-slug", required=True)
    init.add_argument("--branch", required=True)
    init.add_argument("--repository-id", required=True)
    init.add_argument("--repository-name", required=True)
    init.add_argument("--repository-workspace-root", default=".")
    init.add_argument("--scope-root", required=True)
    init.add_argument("--head-commit", required=True)
    init.add_argument(
        "--commit-match",
        required=True,
        choices=("matched", "mismatch-accepted", "mismatch-blocked"),
    )
    init.add_argument("--baseline-build-id", required=True)
    init.add_argument("--baseline-source-version", required=True)
    init.add_argument("--mapping-id", default="MAP-ROOT")
    init.add_argument("--cobertura-prefix", default=".")
    init.add_argument("--repository-prefix", default=".")
    init.set_defaults(handler=_command_init)

    validate = subparsers.add_parser(
        "validate-manifest", help="validate schema and runtime manifest invariants"
    )
    _add_workspace(validate)
    validate.add_argument("--manifest", required=True)
    validate.add_argument("--test-plan")
    validate.set_defaults(handler=_command_validate_manifest)

    scenarios = subparsers.add_parser(
        "render-scenarios", help="render the deterministic scenario questionnaire"
    )
    _add_workspace(scenarios)
    scenarios.add_argument("--manifest", required=True)
    scenarios.add_argument("--test-plan")
    scenarios.add_argument("--output")
    scenarios.set_defaults(handler=_command_render_scenarios)

    answers = subparsers.add_parser(
        "apply-answers",
        help="apply Status/Note questionnaire answers into the manifest",
    )
    _add_workspace(answers)
    answers.add_argument("--manifest", required=True)
    answers.add_argument("--questionnaire")
    answers.set_defaults(handler=_command_apply_answers)

    blocks = subparsers.add_parser(
        "render-plan-blocks",
        help="render canonical marker blocks to stdout or a requested file",
    )
    _add_workspace(blocks)
    blocks.add_argument("--manifest", required=True)
    blocks.add_argument("--test-plan")
    blocks.add_argument("--output")
    blocks.set_defaults(handler=_command_render_plan_blocks)

    plan = subparsers.add_parser(
        "validate-test-plan",
        help="validate every marker-delimited traceability block",
    )
    _add_workspace(plan)
    plan.add_argument("--manifest", required=True)
    plan.add_argument("--test-plan", required=True)
    plan.set_defaults(handler=_command_validate_test_plan)

    digests = subparsers.add_parser(
        "approval-digests",
        help="print the canonical plan projection and LF-normalized plan digests",
    )
    _add_workspace(digests)
    digests.add_argument("--manifest", required=True)
    digests.add_argument("--test-plan", required=True)
    digests.set_defaults(handler=_command_approval_digests)

    analyze = subparsers.add_parser(
        "analyze",
        help="analyze bound baseline/after reports and render the generated diff",
    )
    _add_workspace(analyze)
    analyze.add_argument("--manifest", required=True)
    analyze.add_argument("--test-plan")
    analyze.add_argument("--output")
    analyze.add_argument("--markdown")
    analyze.set_defaults(handler=_command_analyze)

    validate_output = subparsers.add_parser(
        "validate-analysis",
        help="recompute and validate a checked analysis document",
    )
    _add_workspace(validate_output)
    validate_output.add_argument("--manifest", required=True)
    validate_output.add_argument("--test-plan")
    validate_output.add_argument("--analysis", required=True)
    validate_output.set_defaults(handler=_command_validate_analysis)
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    if sys.version_info < (3, 10):
        print("error: covtrace requires Python 3.10 or newer", file=sys.stderr)
        return EXIT_OPERATIONAL_ERROR
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.handler(args))
    except ValidationError as exc:
        for issue in exc.issues:
            print(f"error: {issue.format()}", file=sys.stderr)
        return EXIT_VALIDATION_ERROR
    except CovtraceError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return EXIT_OPERATIONAL_ERROR

