from __future__ import annotations

import json
import unittest

from support import issue_codes, make_scenario_manifest

from coverage_traceability.markers import (
    expected_marker_projections,
    render_marker_blocks,
    validate_test_plan_markers,
)
from coverage_traceability.serialization import stable_json_text


class MarkerRenderingTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = make_scenario_manifest()
        self.canonical = render_marker_blocks(self.manifest)

    def test_rendered_marker_block_validates_without_drift(self) -> None:
        issues = validate_test_plan_markers(
            self.manifest,
            self.canonical,
        )

        self.assertEqual([], issues)

    def test_marker_rendering_is_byte_stable(self) -> None:
        first = render_marker_blocks(self.manifest).encode("utf-8")
        second = render_marker_blocks(self.manifest).encode("utf-8")

        self.assertEqual(first, second)
        self.assertTrue(first.endswith(b"\n"))
        self.assertNotIn(b"\r\n", first)

    def test_crlf_plan_text_normalizes_to_same_marker_validation(self) -> None:
        crlf = self.canonical.replace("\n", "\r\n")

        issues = validate_test_plan_markers(self.manifest, crlf)

        self.assertEqual([], issues)


class MarkerDriftTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = make_scenario_manifest()
        self.canonical = render_marker_blocks(self.manifest)

    def test_missing_marker_block_is_rejected(self) -> None:
        issues = validate_test_plan_markers(self.manifest, "# Empty plan\n")

        self.assertIn("MISSING_MARKER_BLOCK", issue_codes(issues))

    def test_duplicate_marker_block_is_rejected(self) -> None:
        duplicated = self.canonical + self.canonical

        issues = validate_test_plan_markers(self.manifest, duplicated)

        self.assertIn("DUPLICATE_MARKER_BLOCK", issue_codes(issues))

    def test_nested_marker_block_is_rejected(self) -> None:
        nested = self.canonical.replace(
            "<!-- covtrace:v1:begin OUT-ONE -->",
            "<!-- covtrace:v1:begin OUT-ONE -->\n"
            "<!-- covtrace:v1:begin OUT-ONE -->",
            1,
        )

        issues = validate_test_plan_markers(self.manifest, nested)

        self.assertIn("NESTED_MARKER_BLOCK", issue_codes(issues))

    def test_unterminated_marker_block_is_rejected(self) -> None:
        unterminated = self.canonical.replace(
            "<!-- covtrace:v1:end OUT-ONE -->",
            "",
        )

        issues = validate_test_plan_markers(self.manifest, unterminated)

        self.assertIn("UNTERMINATED_MARKER_BLOCK", issue_codes(issues))

    def test_unknown_marker_outcome_is_rejected(self) -> None:
        unknown = self.canonical.replace("OUT-ONE", "OUT-UNKNOWN")

        issues = validate_test_plan_markers(self.manifest, unknown)

        self.assertIn("UNKNOWN_MARKER_OUTCOME", issue_codes(issues))
        self.assertIn("MISSING_MARKER_BLOCK", issue_codes(issues))

    def test_begin_and_end_marker_ids_must_match(self) -> None:
        mismatched = self.canonical.replace(
            "<!-- covtrace:v1:end OUT-ONE -->",
            "<!-- covtrace:v1:end OUT-OTHER -->",
        )

        issues = validate_test_plan_markers(self.manifest, mismatched)

        self.assertIn("MARKER_ID_MISMATCH", issue_codes(issues))

    def test_malformed_payload_json_is_rejected(self) -> None:
        payload = self.canonical.splitlines()[1]
        malformed = self.canonical.replace(
            payload,
            "<!-- covtrace:v1:{not-json} -->",
        )

        issues = validate_test_plan_markers(self.manifest, malformed)

        self.assertIn("MALFORMED_MARKER_PAYLOAD", issue_codes(issues))

    def test_noncanonical_payload_json_is_rejected(self) -> None:
        projection = expected_marker_projections(self.manifest)["OUT-ONE"]
        noncanonical_payload = json.dumps(projection, sort_keys=False)
        payload = self.canonical.splitlines()[1]
        noncanonical = self.canonical.replace(
            payload,
            f"<!-- covtrace:v1:{noncanonical_payload} -->",
        )

        issues = validate_test_plan_markers(self.manifest, noncanonical)

        self.assertIn("NONCANONICAL_MARKER_PAYLOAD", issue_codes(issues))

    def test_stale_payload_value_is_rejected(self) -> None:
        projection = expected_marker_projections(self.manifest)["OUT-ONE"]
        projection["disposition"] = "LOCK"
        stale_payload = stable_json_text(projection, compact=True)
        payload = self.canonical.splitlines()[1]
        stale = self.canonical.replace(
            payload,
            f"<!-- covtrace:v1:{stale_payload} -->",
        )

        issues = validate_test_plan_markers(self.manifest, stale)

        self.assertIn("STALE_MARKER_PAYLOAD", issue_codes(issues))

    def test_extra_content_inside_marker_block_is_rejected(self) -> None:
        with_content = self.canonical.replace(
            "<!-- covtrace:v1:end OUT-ONE -->",
            "human prose\n<!-- covtrace:v1:end OUT-ONE -->",
        )

        issues = validate_test_plan_markers(self.manifest, with_content)

        self.assertIn("MARKER_BLOCK_CONTENT", issue_codes(issues))

    def test_blank_line_inside_marker_block_is_rejected(self) -> None:
        with_blank_line = self.canonical.replace(
            "<!-- covtrace:v1:end OUT-ONE -->",
            "\n<!-- covtrace:v1:end OUT-ONE -->",
        )

        issues = validate_test_plan_markers(self.manifest, with_blank_line)

        self.assertIn("MARKER_BLOCK_CONTENT", issue_codes(issues))

    def test_payload_outside_marker_block_is_rejected(self) -> None:
        payload = self.canonical.splitlines()[1]
        outside = payload + "\n" + self.canonical

        issues = validate_test_plan_markers(self.manifest, outside)

        self.assertIn("PAYLOAD_OUTSIDE_BLOCK", issue_codes(issues))

    def test_duplicate_payload_inside_block_is_rejected(self) -> None:
        payload = self.canonical.splitlines()[1]
        duplicated = self.canonical.replace(payload, payload + "\n" + payload)

        issues = validate_test_plan_markers(self.manifest, duplicated)

        self.assertIn("DUPLICATE_MARKER_PAYLOAD", issue_codes(issues))


if __name__ == "__main__":
    unittest.main()
