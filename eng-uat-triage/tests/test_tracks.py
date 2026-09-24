from __future__ import annotations

import unittest

from support import SnapshotBuilder, chain_builder, classify, config, custom_fields, finalize, verdict

from eng_uat_triage.models import Scope
from eng_uat_triage.normalize import build_issue_index
from eng_uat_triage.scope import delivery_scope, escalation_scope, match_scope
from eng_uat_triage.tracks import evidence_shape, qa_shape


def record(summary: str, *, issue_type: str = "Regression Test", description: str = "", custom=None, key: str = "QA-1"):
    builder = SnapshotBuilder()
    builder.issue(key, summary, issue_type=issue_type, description=description, custom=custom or {})
    return build_issue_index(finalize(builder, escalations=[]), config())[key]


def scope(**values) -> Scope:
    defaults = {"codes": (), "sites": (), "brands": (), "parents": (), "environment": None, "brand_wide": False, "sources": ()}
    defaults.update(values)
    return Scope(**defaults)


DEAPP = scope(codes=("DEAPP",), sites=("DEAPP9868",), brands=("Applebee's",), environment="prod")


class ScopeExtractionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.config = config()

    def test_escalation_scope_uses_sites_codes_and_brand_but_not_stopwords(self) -> None:
        issue = record(
            "PATT issue in the LAB for TOGBH",
            issue_type="Bug",
            key="ENG-1",
            custom=custom_fields(brand="Applebee's", sites="DEAPP9868, DEAPP1001"),
        )
        found = escalation_scope(issue, self.config)
        self.assertEqual(("DEAPP", "TOGBH"), found.codes)
        self.assertEqual(("DEAPP1001", "DEAPP9868"), found.sites)
        self.assertEqual(("Applebee's", "Benihana"), found.brands)
        self.assertEqual(("affected-sites", "summary", "brand-franchise"), found.sources)
        self.assertEqual("prod", found.environment)
        self.assertFalse(found.brand_wide)

    def test_lab_site_codes_and_incident_sites_add_scope(self) -> None:
        issue = record("DRIOGLAB2 Screen Display", issue_type="Bug", key="UAT-1")
        incident = record("RRAN0387 - devices stuck", issue_type="Incident", key="ZROS-1")
        found = escalation_scope(issue, self.config, incidents=[incident])
        self.assertEqual(("DRIOG", "RRAN"), found.codes)
        self.assertIn("DRIOGLAB2", found.sites)
        self.assertEqual("lab-or-prod", found.environment)
        self.assertIn("incident", found.sources)

    def test_brand_only_and_override_scopes(self) -> None:
        issue = record("Olive Garden brand-wide issue", issue_type="Bug", key="ENG-2", custom=custom_fields(brand="Olive Garden"))
        self.assertTrue(escalation_scope(issue, self.config).brand_wide)
        overridden = escalation_scope(issue, self.config, override_codes=["DRIOG", "NOPE"])
        self.assertEqual(("DRIOG",), overridden.codes)
        self.assertEqual(("decision-scope",), overridden.sources)

    def test_delivery_scope_reads_prefix_path_and_environment(self) -> None:
        cases = [
            ("DEAPP - Implement Device Manager & FE Build 7.2.32.66", "", ("DEAPP",), None),
            ("[TOGBH] seat regression", "", ("TOGBH",), None),
            ("Release regression", "Scope: Root > IHOP > Corporate > LAB", ("IHOP",), "lab"),
            ("REDEPLOY TO UAT - DEAPP pilot", "", ("DEAPP",), "uat"),
            ("IHOP UAT Deployment", "", ("IHOP",), "uat"),
            ("DigiSite QA Activities", "", (), None),
        ]
        for summary, description, codes, environment in cases:
            with self.subTest(summary=summary):
                found = delivery_scope(record(summary, description=description), self.config)
                self.assertEqual(codes, found.codes)
                self.assertEqual(environment, found.environment)


class MatchScopeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.config = config()

    def test_matching_table(self) -> None:
        cases = [
            ("same site", DEAPP, scope(codes=("DEAPP",), sites=("DEAPP9868",)), False, False, "exact-site", True),
            ("same code", DEAPP, scope(codes=("DEAPP",)), False, False, "exact-code", True),
            ("other confirmed", DEAPP, scope(codes=("IHOP",), brands=("IHOP",)), False, False, "other-customer", False),
            ("parent only", DEAPP, scope(parents=("TOG",)), False, False, "parent-only", False),
            ("no customer, linked", DEAPP, scope(), True, False, "linked-no-scope", True),
            ("no customer, saas", DEAPP, scope(), False, True, "global-saas", True),
            ("no customer, text only", DEAPP, scope(), False, False, "unresolved", False),
            ("unconfirmed, linked", DEAPP, scope(codes=("FGAPP",), brands=("Applebee's",)), True, False, "linked-unconfirmed", True),
            ("unconfirmed, text only", DEAPP, scope(codes=("FGAPP",), brands=("Applebee's",)), False, False, "unresolved", False),
            (
                "brand-only escalation",
                scope(brands=("Olive Garden",), brand_wide=True),
                scope(codes=("DRIOG",), brands=("Olive Garden",)),
                False,
                False,
                "brand-only",
                True,
            ),
            ("sibling under one parent", scope(codes=("DRIOG",), brands=("Olive Garden",)), scope(codes=("DRIYH",)), False, False, "unresolved", False),
        ]
        for label, escalation, delivery, linked, saas, kind, gates in cases:
            with self.subTest(case=label):
                result = match_scope(escalation, delivery, self.config, directly_linked=linked, saas_global=saas)
                self.assertEqual((kind, gates), (result.kind, result.gates))


class ShapeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.config = config()

    def test_qa_shapes(self) -> None:
        self.assertEqual("umbrella-activity", qa_shape(record("DigiSite - September | QA Activities & Regression Coverage"), self.config))
        self.assertEqual("per-bug", qa_shape(record("DEAPP - Regression Testing for FE-13687"), self.config))
        self.assertEqual("release-train", qa_shape(record("STTX - RNZAPP Regression"), self.config))
        self.assertEqual("per-bug", qa_shape(record("TOGBH Seats disappearing"), self.config))

    def test_many_blockers_make_a_release_train_and_rollbacks_are_detected(self) -> None:
        builder = SnapshotBuilder()
        builder.issue("QA-9", "IHOP - quarterly package", issue_type="Regression Test")
        for number in range(1, 6):
            builder.stub_link("QA-9", "Blocks", f"POS-{number}", status_name="In Testing")
        builder.issue("CRM-9", "DEAPP - Rollback to A1POS", issue_type="CRM Intake")
        index = build_issue_index(finalize(builder, escalations=[]), self.config)
        self.assertEqual("release-train", qa_shape(index["QA-9"], self.config))
        self.assertEqual("rollback", evidence_shape(index["CRM-9"], "deployment", self.config))


class TrackOneTests(unittest.TestCase):
    def test_structured_baseline_is_tier_1a(self) -> None:
        item = verdict(classify(finalize(chain_builder())), "ENG-1")
        self.assertEqual(("1A", True), (item.sub_state, item.fixes[0].track1.clean))

    def test_open_defect_filed_after_the_fix_blocks_every_customer(self) -> None:
        builder = chain_builder()
        builder.issue("POS-9", "IHOP crash in table reset", issue_type="Bug", created="2026-09-10", updated="2026-09-12")
        builder.link("POS-9", "Problem/Incident", "FE-1")
        item = verdict(classify(finalize(builder)), "ENG-1")
        self.assertEqual(4, item.tier)
        self.assertIn("track1-dirty:FE-1:open-defect:POS-9", item.vetoes)
        self.assertEqual(("POS-9", "dev"), (item.next_gate.key, item.next_gate.role))
        self.assertTrue(any(entry.startswith("track1-dirty:FE-1") for entry in item.needs_decision))

    def test_defects_before_the_fix_or_already_closed_are_ignored(self) -> None:
        builder = chain_builder()
        builder.issue("POS-8", "old crash", issue_type="Bug", created="2026-08-15")
        builder.issue("POS-7", "closed crash", issue_type="Bug", status="Closed", resolution="Fixed", resolved="2026-09-15", created="2026-09-10")
        builder.link("POS-8", "Problem/Incident", "FE-1").link("POS-7", "Problem/Incident", "FE-1")
        item = verdict(classify(finalize(builder)), "ENG-1")
        self.assertTrue(item.fixes[0].track1.clean)
        self.assertEqual(1, item.tier)

    def test_unlinked_bug_naming_the_fix_is_found_through_q7(self) -> None:
        builder = chain_builder()
        builder.issue("TRAY-50", "IHOP crash after FE-1 table reset", issue_type="Bug", created="2026-09-12")
        item = verdict(classify(finalize(builder, q7=["TRAY-50"])), "ENG-1")
        self.assertIn("open-defect:TRAY-50", item.fixes[0].track1.signals)
        self.assertNotEqual(1, item.tier)

    def test_failed_qa_anywhere_that_names_the_fix_dirties_track_one(self) -> None:
        builder = chain_builder()
        builder.issue(
            "QA-20", "IHOP - Regression Testing for FE-1", issue_type="Regression Test",
            status="Closed", resolution="Rejected", resolved="2026-09-10", created="2026-09-06",
        )
        item = verdict(classify(finalize(builder)), "ENG-1")
        self.assertIn("failed-qa:QA-20", item.fixes[0].track1.signals)
        self.assertEqual(2, item.tier)
        self.assertEqual("dev", item.next_gate.role)

    def test_reopened_fix_is_back_in_dev(self) -> None:
        item = verdict(classify(finalize(chain_builder(fix_status="Reopened", fix_resolution=None))), "ENG-1")
        self.assertEqual(4, item.tier)
        self.assertEqual("R0", item.fixes[0].rung)

    def test_another_brands_blocked_release_train_is_not_a_code_signal(self) -> None:
        builder = chain_builder()
        builder.issue("QA-30", "IHOP - Release Regression", issue_type="Regression Test", status="Blocked", created="2026-09-06")
        builder.link("FE-1", "Blocks", "QA-30")
        for number in range(1, 5):
            builder.stub_link("QA-30", "Blocks", f"TRAY-{number}", status_name="In Testing")
        item = verdict(classify(finalize(builder)), "ENG-1")
        evidence = {e.key: e for e in item.evidence}
        self.assertTrue(item.fixes[0].track1.clean)
        self.assertFalse(evidence["QA-30"].gates)
        self.assertEqual("other-customer: IHOP", evidence["QA-30"].excluded_reason)
        self.assertEqual("1A", item.sub_state)


if __name__ == "__main__":
    unittest.main()
