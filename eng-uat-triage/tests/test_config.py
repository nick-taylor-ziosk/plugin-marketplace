from __future__ import annotations

import copy
import json
import tempfile
import unittest
from pathlib import Path

from support import PLUGIN_ROOT, config

from eng_uat_triage.config import CONFIG_FILES, load_config, validate_raw
from eng_uat_triage.errors import ConfigError


def _raw() -> dict:
    return copy.deepcopy(config().raw)


def _issues(raw: dict) -> str:
    return "\n".join(validate_raw(raw))


class LoadTests(unittest.TestCase):
    def test_bundled_config_is_valid_and_stable(self) -> None:
        first = load_config(PLUGIN_ROOT)
        second = load_config(PLUGIN_ROOT)
        self.assertEqual((), first.overlays)
        self.assertRegex(first.digest, r"^[0-9a-f]{64}$")
        self.assertEqual(first.digest, second.digest)
        self.assertEqual([], validate_raw(first.raw))

    def test_overlays_merge_in_file_order_and_are_recorded(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            overlay = Path(directory)
            (overlay / "policy.json").write_text(json.dumps({"stale_days": 7}), encoding="utf-8")
            (overlay / "customers.json").write_text(
                json.dumps({"customers": {"ZXAPP": {"brand": None, "parent": None, "confirmed": False}, "RRAN": None}}),
                encoding="utf-8",
            )
            merged = load_config(PLUGIN_ROOT, overlay)
        self.assertEqual(("customers.json", "policy.json"), merged.overlays)
        self.assertEqual(7, merged.policy["stale_days"])
        self.assertIn("ZXAPP", merged.customers)
        self.assertNotIn("RRAN", merged.customers)
        self.assertIn("DEAPP", merged.customers)
        self.assertNotEqual(load_config(PLUGIN_ROOT).digest, merged.digest)

    def test_cli_overrides_are_recorded_as_overlays(self) -> None:
        merged = load_config(PLUGIN_ROOT, None, {"policy": {"stale_days": 3}})
        self.assertEqual(("cli:policy",), merged.overlays)
        self.assertEqual(3, merged.policy["stale_days"])

    def test_duplicate_json_keys_are_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "policy.json").write_text('{"stale_days": 7, "stale_days": 8}', encoding="utf-8")
            with self.assertRaisesRegex(ConfigError, "duplicate object key"):
                load_config(PLUGIN_ROOT, Path(directory))

    def test_invalid_overlay_values_fail_validation(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "policy.json").write_text(json.dumps({"follow_up_policy": "maybe"}), encoding="utf-8")
            with self.assertRaisesRegex(ConfigError, "follow_up_policy"):
                load_config(PLUGIN_ROOT, Path(directory))


class ValidationTests(unittest.TestCase):
    def assert_rejected(self, raw: dict, fragment: str) -> None:
        self.assertIn(fragment, _issues(raw))

    def test_every_file_must_declare_version_one(self) -> None:
        for name in CONFIG_FILES:
            with self.subTest(file=name):
                raw = _raw()
                raw[name]["version"] = 2
                self.assert_rejected(raw, f"{name}.json must declare version 1")

    def test_project_roles_channels_and_teams_are_checked(self) -> None:
        raw = _raw()
        raw["projects"]["projects"]["FE"]["role"] = "builder"
        self.assert_rejected(raw, "unknown role")
        raw = _raw()
        del raw["projects"]["projects"]["POS"]["channel"]
        self.assert_rejected(raw, "need a channel and a team")
        raw = _raw()
        raw["projects"]["projects"]["AA"]["team"] = "Nobody"
        self.assert_rejected(raw, "unknown team")
        raw = _raw()
        raw["projects"]["issue_type_roles"]["Regression Test"] = "tester"
        self.assert_rejected(raw, "unknown role")

    def test_status_maps_are_checked(self) -> None:
        raw = _raw()
        raw["statuses"]["escalation"]["by_name"]["Parked"] = "limbo"
        self.assert_rejected(raw, "unknown stage")
        raw = _raw()
        raw["statuses"]["escalation"]["by_id"]["abc"] = "std"
        self.assert_rejected(raw, "not a numeric id")
        raw = _raw()
        raw["statuses"]["dev"]["by_name"]["in progress"] = "done"
        self.assert_rejected(raw, "differ only by case")

    def test_resolution_classes_must_be_disjoint(self) -> None:
        raw = _raw()
        raw["resolutions"]["classes"]["negative"].append("Fixed")
        self.assert_rejected(raw, "is in both")

    def test_customer_tree_and_stopwords_are_checked(self) -> None:
        raw = _raw()
        raw["customers"]["customers"]["DEAPP"]["parent"] = "ZZZ"
        self.assert_rejected(raw, "unknown parent")
        raw = _raw()
        raw["customers"]["stopwords"].append("IHOP")
        self.assert_rejected(raw, "also a customer code")
        raw = _raw()
        raw["customers"]["customers"]["lower"] = {"brand": None, "parent": None, "confirmed": True}
        self.assert_rejected(raw, "codes are 2-6 uppercase letters")

    def test_field_ids_and_dead_fields_are_checked(self) -> None:
        raw = _raw()
        raw["fields"]["escalation"]["affected_sites"]["id"] = "Affected Sites"
        self.assert_rejected(raw, "needs a customfield_<n> id")
        raw = _raw()
        raw["fields"]["dead"].append({"id": "customfield_13215", "name": "Old sites", "reason": "test"})
        self.assert_rejected(raw, "wired as live evidence")

    def test_policy_bounds_are_checked(self) -> None:
        raw = _raw()
        raw["policy"]["definition_of_done"]["ENG"]["close_at"] = "R5"
        self.assert_rejected(raw, "must be R6 or R7")
        raw = _raw()
        raw["policy"]["count_only_stages"] = ["std"]
        self.assert_rejected(raw, "overlap")
        raw = _raw()
        raw["policy"]["stale_days"] = 0
        self.assert_rejected(raw, "stale_days must be a positive integer")
        raw = _raw()
        raw["policy"]["environment_markers"]["uat"] = ["("]
        self.assert_rejected(raw, "invalid regex")


class LookupTests(unittest.TestCase):
    def setUp(self) -> None:
        self.config = config()

    def test_project_roles_and_issue_type_overrides(self) -> None:
        self.assertEqual("qa", self.config.project_role("QA"))
        self.assertEqual("qa", self.config.project_role("ZZZ", "Regression Test"))
        self.assertEqual("deployment", self.config.project_role("CRM", "CRM Intake"))
        self.assertEqual("unknown", self.config.project_role("ZZZ"))
        self.assertEqual("saas", self.config.channel("PLAT"))
        self.assertEqual("unverified", self.config.channel("ZZZ"))

    def test_status_lookups_prefer_ids_and_ignore_case(self) -> None:
        self.assertEqual("rfr", self.config.escalation_stage("14056", "Anything"))
        self.assertEqual("std", self.config.escalation_stage(None, "send to development"))
        self.assertIsNone(self.config.escalation_stage(None, "Parked"))
        self.assertEqual(("code-complete", False), self.config.dev_stage("Ready For Final Build", "in-progress"))
        self.assertEqual(("done", True), self.config.dev_stage("Shipped Somewhere", "done"))
        self.assertEqual(("open", False), self.config.delivery_stage("Pending", "in-progress"))

    def test_resolution_and_customer_lookups(self) -> None:
        self.assertEqual("declined", self.config.resolution_class("won't fix"))
        self.assertEqual("success", self.config.resolution_class("Fixed"))
        self.assertIsNone(self.config.resolution_class(None))
        self.assertEqual("negative", self.config.status_outcome("Rejected"))
        self.assertEqual("Applebee's", self.config.brand_for("Applebees"))
        self.assertEqual(["DEAPP", "FGAPP"], self.config.codes_for_brand("Applebee's"))
        self.assertTrue(self.config.is_confirmed("DEAPP"))
        self.assertFalse(self.config.is_confirmed("RRAN"))

    def test_dead_fields_are_never_requested_as_evidence(self) -> None:
        requested = set(self.config.issue_fields())
        for entry in self.config.dead_fields:
            self.assertNotIn(entry.get("id"), requested)
        self.assertIn("customfield_13215", requested)


if __name__ == "__main__":
    unittest.main()
