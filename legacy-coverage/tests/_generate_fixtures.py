from __future__ import annotations

from support import (
    GOLDEN_FIXTURES,
    MANIFEST_FIXTURES,
    build_golden_analysis,
    build_golden_manifest,
    make_scenario_manifest,
)

from coverage_traceability.render import render_diff
from coverage_traceability.serialization import stable_json_bytes, write_json, write_markdown


def main() -> None:
    golden_manifest, test_plan = build_golden_manifest()
    manifest_bytes = stable_json_bytes(golden_manifest)
    golden_analysis = build_golden_analysis(golden_manifest, manifest_bytes)

    write_json(
        MANIFEST_FIXTURES / "scenarios.valid.v1.json",
        make_scenario_manifest(),
    )
    write_json(
        MANIFEST_FIXTURES / "golden.traceability.v1.json",
        golden_manifest,
    )
    write_markdown(
        MANIFEST_FIXTURES / "golden.testplan.md",
        test_plan,
    )
    write_json(
        GOLDEN_FIXTURES / "coverage-analysis.v1.json",
        golden_analysis,
    )
    write_markdown(
        GOLDEN_FIXTURES / "diff.md",
        render_diff(golden_analysis),
    )


if __name__ == "__main__":
    main()
