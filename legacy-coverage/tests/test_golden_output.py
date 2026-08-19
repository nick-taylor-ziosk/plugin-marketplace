from __future__ import annotations

import unittest

from support import (
    GOLDEN_FIXTURES,
    MANIFEST_FIXTURES,
    build_golden_analysis,
    build_golden_manifest,
    load_json,
)

from coverage_traceability.render import render_diff
from coverage_traceability.serialization import stable_json_bytes


class GoldenFixtureTests(unittest.TestCase):
    def test_checked_in_manifest_matches_canonical_fixture_builder(self) -> None:
        expected_manifest, _ = build_golden_manifest()

        actual_bytes = (
            MANIFEST_FIXTURES / "golden.traceability.v1.json"
        ).read_bytes()

        self.assertEqual(stable_json_bytes(expected_manifest), actual_bytes)

    def test_checked_in_test_plan_matches_canonical_marker_projection(self) -> None:
        _, expected_test_plan = build_golden_manifest()

        actual_bytes = (
            MANIFEST_FIXTURES / "golden.testplan.md"
        ).read_bytes()

        self.assertEqual(expected_test_plan.encode("utf-8"), actual_bytes)

    def test_analysis_json_matches_golden_bytes(self) -> None:
        manifest_path = MANIFEST_FIXTURES / "golden.traceability.v1.json"
        manifest_bytes = manifest_path.read_bytes()
        manifest = load_json(manifest_path)

        analysis = build_golden_analysis(manifest, manifest_bytes)

        self.assertEqual(
            stable_json_bytes(analysis),
            (GOLDEN_FIXTURES / "coverage-analysis.v1.json").read_bytes(),
        )

    def test_analysis_markdown_matches_golden_bytes(self) -> None:
        manifest_path = MANIFEST_FIXTURES / "golden.traceability.v1.json"
        manifest_bytes = manifest_path.read_bytes()
        manifest = load_json(manifest_path)
        analysis = build_golden_analysis(manifest, manifest_bytes)

        markdown = render_diff(analysis).encode("utf-8")

        self.assertEqual(
            markdown,
            (GOLDEN_FIXTURES / "diff.md").read_bytes(),
        )

    def test_repeated_analysis_is_byte_identical(self) -> None:
        manifest_path = MANIFEST_FIXTURES / "golden.traceability.v1.json"
        manifest_bytes = manifest_path.read_bytes()
        manifest = load_json(manifest_path)

        first = stable_json_bytes(
            build_golden_analysis(manifest, manifest_bytes)
        )
        second = stable_json_bytes(
            build_golden_analysis(manifest, manifest_bytes)
        )

        self.assertEqual(first, second)

    def test_golden_outputs_are_utf8_lf_terminated_without_host_paths(self) -> None:
        paths = [
            MANIFEST_FIXTURES / "golden.traceability.v1.json",
            MANIFEST_FIXTURES / "golden.testplan.md",
            GOLDEN_FIXTURES / "coverage-analysis.v1.json",
            GOLDEN_FIXTURES / "diff.md",
        ]

        for path in paths:
            with self.subTest(path=path.name):
                content = path.read_bytes()

                self.assertFalse(content.startswith(b"\xef\xbb\xbf"))
                self.assertNotIn(b"\r\n", content)
                self.assertTrue(content.endswith(b"\n"))
                self.assertFalse(content.endswith(b"\n\n"))
                self.assertNotIn(b"C:\\agent", content)


if __name__ == "__main__":
    unittest.main()
