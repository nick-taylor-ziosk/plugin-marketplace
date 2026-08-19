from __future__ import annotations

import unittest

from support import COBERTURA_FIXTURES, clone, inventory_manifest

from coverage_traceability.cobertura import parse_cobertura


class CoberturaProjectionTests(unittest.TestCase):
    def test_class_inventory_ignores_method_line_projection(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "golden.baseline.xml",
            manifest,
        )

        record = inventory.entries[("REPO-MAIN", "src/Widget.cs", 10)].record
        self.assertIsNotNone(record)
        assert record is not None
        self.assertEqual(1, record.hits)
        self.assertEqual((1, 2), (record.covered, record.total))
        self.assertNotIn(("REPO-MAIN", "src/Widget.cs", 999), inventory.entries)

    def test_absolute_windows_filename_maps_through_exact_source_and_prefix(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "golden.baseline.xml",
            manifest,
        )

        self.assertIn(("REPO-MAIN", "src/Widget.cs", 10), inventory.entries)
        self.assertFalse(inventory.incomplete_without_locator)

    def test_parent_exact_counts_override_rounded_percentage_text(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "golden.after.xml",
            manifest,
        )

        record = inventory.entries[("REPO-MAIN", "src/Widget.cs", 30)].record
        self.assertIsNotNone(record)
        assert record is not None
        self.assertEqual("25.4% (1/4)", record.raw_condition_coverage)
        self.assertEqual((1, 4), (record.covered, record.total))

    def test_nested_conditions_are_diagnostics_sorted_by_raw_attributes(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "golden.baseline.xml",
            manifest,
        )

        record = inventory.entries[("REPO-MAIN", "src/Widget.cs", 10)].record
        self.assertIsNotNone(record)
        assert record is not None
        self.assertEqual(
            (
                ("0", "jump-true", "0%"),
                ("1", "jump-false", "100%"),
            ),
            record.nested_conditions,
        )


class CoberturaDuplicateTests(unittest.TestCase):
    def test_identical_class_records_are_canonicalized_once(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "duplicates.identical.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Duplicate.cs", 7)]
        self.assertEqual("canonical", entry.status)
        self.assertEqual(2, entry.occurrences)
        self.assertEqual(
            ["IDENTICAL_DUPLICATE"],
            [item.code for item in entry.diagnostic_keys],
        )
        self.assertTrue(entry.usable_for_inventory)

    def test_conflicting_class_records_are_not_usable(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "duplicates.conflicting.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Duplicate.cs", 7)]
        self.assertEqual("conflicting-duplicate", entry.status)
        self.assertEqual(2, entry.occurrences)
        self.assertIsNone(entry.record)
        self.assertFalse(entry.usable_for_inventory)
        self.assertFalse(inventory.scope_complete)


class CoberturaMalformedObservationTests(unittest.TestCase):
    def test_missing_exact_condition_counts_are_malformed(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "malformed.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Malformed.cs", 7)]
        self.assertEqual("malformed", entry.status)
        self.assertIn(
            "condition-coverage lacks an exact (covered/total) suffix",
            entry.record.malformed_reason if entry.record is not None else "",
        )

    def test_covered_count_above_total_is_malformed(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "malformed.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Malformed.cs", 8)]
        self.assertEqual("malformed", entry.status)
        self.assertIn(
            "covered count exceeds total",
            entry.record.malformed_reason if entry.record is not None else "",
        )

    def test_negative_hits_are_malformed(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "malformed.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Malformed.cs", 9)]
        self.assertEqual("malformed", entry.status)
        self.assertIn(
            "hits is missing or is not a nonnegative integer",
            entry.record.malformed_reason if entry.record is not None else "",
        )

    def test_zero_condition_denominator_is_malformed(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "malformed.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Malformed.cs", 10)]
        self.assertEqual("malformed", entry.status)
        self.assertIn(
            "condition total must be greater than zero",
            entry.record.malformed_reason if entry.record is not None else "",
        )


class CoberturaPathMappingTests(unittest.TestCase):
    def test_prefix_matching_is_segment_bound_and_case_sensitive(self) -> None:
        manifest = inventory_manifest()

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "mapping.rejected.xml",
            manifest,
        )

        self.assertEqual({}, inventory.entries)
        self.assertEqual(
            {"PATH_MAPPING_FAILED"},
            {item.code for item in inventory.diagnostics},
        )
        self.assertTrue(inventory.incomplete_without_locator)

    def test_multiple_applicable_mappings_create_mapping_collision(self) -> None:
        manifest = inventory_manifest()
        duplicate_route = clone(manifest["pathMappings"][0])
        duplicate_route["id"] = "MAP-SECOND"
        manifest["pathMappings"].append(duplicate_route)

        inventory = parse_cobertura(
            COBERTURA_FIXTURES / "golden.baseline.xml",
            manifest,
        )

        entry = inventory.entries[("REPO-MAIN", "src/Widget.cs", 10)]
        self.assertEqual("mapping-collision", entry.status)
        self.assertIsNone(entry.record)
        self.assertFalse(inventory.scope_complete)


if __name__ == "__main__":
    unittest.main()
