from __future__ import annotations

import json
import unittest

from golden import build_golden_snapshot
from support import (
    AS_OF,
    GOLDEN_DIR,
    PLUGIN_ROOT,
    SnapshotBuilder,
    chain_builder,
    classify,
    config,
    document,
    finalize,
    golden_ledger,
    load_golden_snapshot,
    verdict,
    version,
)

from eng_uat_triage.cli import benchmark_mismatches
from eng_uat_triage.errors import IncompleteSnapshotError, UsageError
from eng_uat_triage.ledger import DecisionEntry, Ledger, append_entry
from eng_uat_triage.schema import validate_document


def by_key(doc: dict) -> dict[str, dict]:
    return {item["key"]: item for item in [*doc["escalations"], *doc["umbrellas"]]}


def evidence(item: dict) -> dict[str, dict]:
    return {entry["key"]: entry for entry in item["evidence"]}


class BenchmarkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.snapshot = load_golden_snapshot()
        cls.plain = document(cls.snapshot)
        cls.lead = document(cls.snapshot, ledger=golden_ledger())
        cls.verdicts = by_key(cls.plain)
        cls.lead_verdicts = by_key(cls.lead)

    def test_committed_snapshot_matches_the_builder(self) -> None:
        self.assertEqual(build_golden_snapshot(), self.snapshot)

    def test_golden_snapshot_is_a_valid_snapshot_document(self) -> None:
        self.assertEqual([], validate_document(PLUGIN_ROOT, "snapshot", self.snapshot))

    def test_expectations_contract_holds_for_every_variant(self) -> None:
        expectations = json.loads((GOLDEN_DIR / "expectations.json").read_text(encoding="utf-8"))
        documents = {"no-decisions": self.plain, "lead-verdicts": self.lead}
        for variant in expectations["variants"]:
            with self.subTest(variant=variant["name"]):
                self.assertEqual([], benchmark_mismatches(documents[variant["name"]], variant))

    def test_eng_704_waits_on_unlinked_deapp_regression(self) -> None:
        item = self.verdicts["ENG-704"]
        found = evidence(item)
        self.assertEqual(("2A", "Ready For Regression", True), (item["sub_state"], item["recommended_status"], item["keeps_status"]))
        self.assertEqual(("QA-5396", True), (item["next_gate"]["key"], item["next_gate"]["unassigned"]))
        self.assertEqual(["key-text:FE-13687"], found["QA-5396"]["trail"])
        self.assertEqual(["version-text:7.2.32.66", "delivery-link:QA-5396"], found["CRM-11601"]["trail"])
        self.assertEqual("other-customer: IHOP", found["QA-5409"]["excluded_reason"])
        self.assertTrue(item["fixes"][0]["track1"]["clean"])
        self.assertFalse(found["QA-5390"]["gates"])
        self.assertEqual(["CRM-11601", "QA-5396"], sorted(p["target"] for p in item["link_proposals"]))
        self.assertIn("status-note-stale", item["flags"])
        self.assertEqual("QA-5396 closes as Fixed, then CRM-11601 reaches Done", item["changes_when"])
        self.assertEqual([{"keys": ["CRM-11695"], "version": "7.2.32.66"}], item["other_customer_mentions"])

    def test_eng_704_lead_close_is_reconciled_not_obeyed(self) -> None:
        item = self.lead_verdicts["ENG-704"]
        self.assertEqual(2, item["tier"])
        self.assertEqual("contradicted", item["decision"]["effect"])
        self.assertTrue(any(entry.startswith("override-contradicted: close") for entry in item["needs_decision"]))

    def test_eng_790_is_1b_with_confirmations(self) -> None:
        item = self.verdicts["ENG-790"]
        self.assertEqual(("1B", "medium", "Closed"), (item["sub_state"], item["confidence"], item["recommended_status"]))
        self.assertEqual("confirmation", item["next_gate"]["role"])
        self.assertIn("saas-inference", item["flags"])
        self.assertEqual(2, len(item["fixes"][0]["version_doubt"]))
        self.assertTrue(evidence(item)["QA-5388"]["gates"])
        self.assertEqual("release-notes context", evidence(item)["SDM-1070"]["excluded_reason"])

    def test_eng_798_slipped_build_and_missing_crm(self) -> None:
        item = self.verdicts["ENG-798"]
        self.assertEqual(("2A", "R3", "high"), (item["sub_state"], item["rung"], item["confidence"]))
        self.assertIn("slipped-build:RNFE-1699@8.0.1.28", item["vetoes"])
        self.assertIn("missing-deployment-ticket:STTX", item["flags"])
        self.assertEqual(["direct-link", "dev-link"], evidence(item)["QA-5410"]["discovered_by"])
        self.assertEqual("recorded", self.lead_verdicts["ENG-798"]["decision"]["effect"])

    def test_uat_1776_chain_loop_and_setting_change(self) -> None:
        item = self.verdicts["UAT-1776"]
        self.assertEqual(["QA-5393", "CRM-11519", "IM-34"], item["gate_chain"])
        keys = [entry["key"] for entry in item["evidence"]]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertIn("delivered-via-setting-change:CRM-11519", item["flags"])
        self.assertTrue(evidence(item)["CRM-11519"]["stalled"])
        self.assertEqual("recorded", self.lead_verdicts["UAT-1776"]["decision"]["effect"])

    def test_uat_1476_is_an_umbrella_outside_tier_totals(self) -> None:
        item = self.verdicts["UAT-1476"]
        self.assertEqual((5, "Owner review"), (item["tier"], item["recommended_status"]))
        self.assertEqual({"total": 25, "closed": 25, "open": 0, "declined": ["DA-711"], "open_children": [], "linked_dev": ["CT-10682"]}, item["umbrella"])
        self.assertEqual({"1": 1, "2": 3, "3": 0, "4": 0}, self.plain["totals"]["by_tier"])
        self.assertEqual(1, self.plain["totals"]["umbrellas"])

    def test_report_validates_against_the_published_schema(self) -> None:
        self.assertEqual([], validate_document(PLUGIN_ROOT, "report", self.plain))
        self.assertEqual([], validate_document(PLUGIN_ROOT, "report", self.lead))


class LadderRuleTests(unittest.TestCase):
    def classify_one(self, builder: SnapshotBuilder, key: str = "ENG-1", **kwargs):
        return verdict(classify(finalize(builder, **kwargs)), key)

    def test_rungs_follow_dev_status_and_release_state(self) -> None:
        cases = [
            (dict(fix_status="To Do"), "R0", 4),
            (dict(fix_status="In Progress"), "R1", 3),
            (dict(fix_status="Ready For Final Build", fix_versions=()), "R2", 2),
            (dict(fix_versions=(version("7.2.40.1", False, "2026-12-01"),)), "R3", 2),
        ]
        for overrides, rung, tier in cases:
            with self.subTest(overrides=overrides):
                item = self.classify_one(chain_builder(qa=None, crm=None, **overrides))
                self.assertEqual((rung, tier), (item.rung, item.tier))
        future = self.classify_one(chain_builder(fix_versions=(version("7.2.40.1", False, "2026-12-01"),)))
        self.assertIn("unreleased-build:FE-1@7.2.40.1", future.vetoes)
        self.assertNotIn("slipped-build:FE-1@7.2.40.1", future.vetoes)

    def test_structured_chain_reaches_1a(self) -> None:
        item = self.classify_one(chain_builder())
        self.assertEqual(("1A", "high", "Closed", False), (item.sub_state, item.confidence, item.recommended_status, item.keeps_status))
        self.assertIsNone(item.next_gate)
        self.assertEqual("R7", item.rung)
        self.assertEqual("ready to close now", item.changes_when)

    def test_orphan_escalation_is_tier_4(self) -> None:
        builder = SnapshotBuilder()
        builder.issue("ENG-5", "DEAPP9868 - no dev yet", status="Send To Development")
        item = self.classify_one(builder, "ENG-5")
        self.assertEqual(4, item.tier)
        self.assertIn("orphan-no-dev-link", item.flags)
        self.assertTrue(item.next_gate.missing)
        self.assertEqual("UNASSIGNED (dev)", item.owner)

    def test_blocked_and_declined_dev_work(self) -> None:
        blocked = self.classify_one(chain_builder(fix_status="Blocked", qa=None, crm=None))
        self.assertIn("blocked-dev:FE-1", blocked.flags)
        self.assertEqual("blocked", blocked.next_gate.description)
        declined = self.classify_one(chain_builder(fix_resolution="Won't Fix", qa=None, crm=None))
        self.assertEqual(4, declined.tier)
        self.assertIn("dev-declined", declined.flags)
        self.assertIn("dev-declined:FE-1 (Won't Fix)", declined.needs_decision)

    def test_2b_when_qa_was_never_requested(self) -> None:
        item = self.classify_one(chain_builder(qa=None, crm=None))
        self.assertEqual(("2B", "Ready For Regression"), (item.sub_state, item.recommended_status))
        self.assertEqual("no DEAPP QA ticket yet", item.next_gate.description)
        self.assertEqual("UNASSIGNED (QA)", item.next_gate.owner)

    def test_2c_when_qa_passed_and_deployment_is_open(self) -> None:
        item = self.classify_one(chain_builder(crm=("Backlog", None)))
        self.assertEqual(("2C", "Ready for Deployment"), (item.sub_state, item.recommended_status))
        self.assertEqual("CRM-1", item.next_gate.key)
        self.assertIn("open-in-scope-deployment:CRM-1", item.vetoes)

    def test_done_is_not_success(self) -> None:
        rejected = self.classify_one(chain_builder(crm=("Rejected", None)))
        self.assertEqual(2, rejected.tier)
        self.assertEqual("no DEAPP CRM ticket yet", rejected.next_gate.description)
        failed = self.classify_one(chain_builder(qa=("Closed", "Rejected")))
        self.assertEqual("2A", failed.sub_state)
        self.assertIn("failed-qa:QA-1", failed.vetoes)

    def test_rollback_after_deployment_blocks_close(self) -> None:
        builder = chain_builder()
        builder.issue("CRM-2", "DEAPP - Rollback to A1POS", issue_type="CRM Intake", status="Done", resolution="Done", resolved="2026-09-08", created="2026-09-07")
        builder.link("CRM-1", "Relates", "CRM-2")
        item = self.classify_one(builder)
        self.assertEqual(2, item.tier)
        self.assertIn("rollback-after-deploy:CRM-2", item.vetoes)
        self.assertEqual("CRM-2", item.next_gate.key)

    def test_uat_deployment_counts_for_uat_but_not_for_eng(self) -> None:
        crm = ("Done", "Done")
        summary = "REDEPLOY TO UAT - DEAPP FE Build 7.2.32.66"
        eng = self.classify_one(chain_builder(crm=crm, crm_summary=summary))
        self.assertEqual(2, eng.tier)
        self.assertIn("non-prod-deployment:CRM-1", eng.flags)
        uat = self.classify_one(chain_builder(escalation="UAT-1", crm=crm, crm_summary=summary), "UAT-1")
        self.assertEqual(1, uat.tier)

    def test_released_saas_fix_is_deployed_but_released_tablet_fix_is_not(self) -> None:
        saas = self.classify_one(
            chain_builder(fix="PLAT-1", fix_versions=(version("zConnect 2.36", True, "2026-09-01"),), fix_resolved="2026-08-30", qa=None, crm=None)
        )
        self.assertEqual(("1B", "medium"), (saas.sub_state, saas.confidence))
        self.assertIn("saas-inference", saas.flags)
        tablet = self.classify_one(chain_builder(qa=None, crm=None))
        self.assertEqual(2, tablet.tier)

    def test_content_done_is_1b_at_medium_confidence(self) -> None:
        item = self.classify_one(chain_builder(fix="CT-1", fix_versions=(), qa=None, crm=None))
        self.assertEqual(("1B", "medium"), (item.sub_state, item.confidence))
        self.assertIn("content-done", item.flags)

    def test_recurrence_after_deployment_is_a_hard_stop(self) -> None:
        builder = chain_builder()
        builder.issue("ZROS-1", "DEAPP9868 - tables not swapping again", issue_type="Incident", created="2026-09-12")
        builder.link("ENG-1", "Relates", "ZROS-1")
        item = self.classify_one(builder)
        self.assertEqual((2, True), (item.tier, item.keeps_status))
        self.assertIn("recurrence-after-deploy:ZROS-1", item.vetoes)
        self.assertTrue(any(entry.startswith("close-blocked") for entry in item.needs_decision))

    def test_follow_up_policy_controls_open_follow_ups(self) -> None:
        def build() -> dict:
            builder = chain_builder()
            builder.issue("FE-2", "Follow-up polish", issue_type="Story", created="2026-09-02")
            builder.link("FE-2", "Cloners", "FE-1")
            return finalize(builder)

        confirm = verdict(classify(build()), "ENG-1")
        self.assertEqual("1B", confirm.sub_state)
        self.assertIn("open-follow-up:FE-2 (Backlog)", confirm.needs_decision)
        block = verdict(classify(build(), cfg=config({"policy": {"follow_up_policy": "block"}})), "ENG-1")
        self.assertEqual(2, block.tier)
        self.assertIn("open-follow-up:FE-2", block.vetoes)
        ignore = verdict(classify(build(), cfg=config({"policy": {"follow_up_policy": "ignore"}})), "ENG-1")
        self.assertEqual("1A", ignore.sub_state)

    def test_unreadable_linked_issue_caps_at_1b(self) -> None:
        builder = chain_builder()
        builder.stub_link("ENG-1", "Relates", "SDM-9", direction="outward", issue_type="Task")
        builder.unreadable.append("SDM-9")
        item = self.classify_one(builder)
        self.assertEqual(("1B", "medium"), (item.sub_state, item.confidence))

    def test_version_named_by_the_customer_package_wins(self) -> None:
        versions = (version("7.2.32.66", True, "2026-08-31"), version("7.2.33.1", True, "2026-08-20"))
        item = self.classify_one(chain_builder(fix_versions=versions))
        self.assertEqual("7.2.32.66", item.fixes[0].version)
        unnamed = self.classify_one(chain_builder(fix_versions=versions, crm_summary="DEAPP - package"))
        self.assertIn("multiple-fix-versions:FE-1", unnamed.flags)

    def test_unreleased_placeholder_is_not_a_build(self) -> None:
        item = self.classify_one(chain_builder(fix_versions=(version("Unreleased", False, None),), qa=None, crm=None))
        self.assertEqual("R2", item.rung)
        self.assertEqual("FE-1 has no fix version", item.next_gate.description)

    def test_stalled_gates_and_status_drift(self) -> None:
        builder = chain_builder(crm=("Backlog", None))
        builder.specs["CRM-1"].updated = "2026-08-20"
        item = self.classify_one(builder)
        self.assertTrue(item.next_gate.stalled)
        self.assertIn("stalled-gate:CRM-1", item.flags)
        self.assertIn("status-drift", item.flags)

    def test_unmapped_escalation_status_is_classified_and_reported(self) -> None:
        result = classify(finalize(chain_builder(escalation_status="Parked")))
        item = verdict(result, "ENG-1")
        self.assertEqual("unknown", item.current_stage)
        self.assertIn("unmapped-status: Parked", item.needs_decision)
        self.assertIn("unmapped-status", {q.code for q in result.data_quality})

    def test_pre_dev_escalations_are_counted_unless_included(self) -> None:
        snapshot = finalize(chain_builder(escalation_status="In Triage"))
        counted = classify(snapshot)
        self.assertEqual(({"pre-dev": 1, "waiting": 0}, ()), (dict(counted.count_only), counted.verdicts))
        included = classify(snapshot, include_pre_dev=True)
        self.assertEqual(["ENG-1"], [item.key for item in included.verdicts])

    def test_subtask_escalations_nest_under_their_story(self) -> None:
        builder = chain_builder()
        builder.specs["ENG-1"].issue_type = "Story"
        builder.specs["ENG-1"].subtasks = ("ENG-2",)
        builder.issue("ENG-2", "DEAPP9868 - part two", issue_type="Sub-task", status="Send To Development", parent="ENG-1", subtask=True)
        result = classify(finalize(builder))
        child = verdict(result, "ENG-2")
        parent = verdict(result, "ENG-1")
        self.assertEqual((False, "ENG-1"), (child.reported, child.nested_under))
        self.assertIn("umbrella-story", parent.flags)
        self.assertIn("nested-subtasks:ENG-2", parent.flags)

    def test_epic_without_children(self) -> None:
        builder = SnapshotBuilder()
        builder.issue("UAT-9", "DRIOG pilot tracker", issue_type="Epic", status="Send To Development")
        item = verdict(classify(finalize(builder)), "UAT-9")
        self.assertEqual(5, item.tier)
        self.assertIn("no-children", item.flags)

    def test_sensitive_summaries_are_flagged(self) -> None:
        item = self.classify_one(chain_builder(summary="Game grants terminal access via bookmark share"))
        self.assertTrue(item.sensitive)

    def test_incomplete_snapshots_are_refused(self) -> None:
        snapshot = finalize(chain_builder())
        snapshot["queries"][0]["complete"] = False
        with self.assertRaises(IncompleteSnapshotError):
            classify(snapshot)


class DecisionTests(unittest.TestCase):
    def decide(self, builder: SnapshotBuilder, decision: str, *, at=None, fingerprint=None, cfg=None):
        entry = DecisionEntry("ENG-1", decision, "Lead", at or AS_OF.date(), "Recorded in triage", fingerprint)
        return verdict(classify(finalize(builder), ledger=Ledger([entry]), cfg=cfg), "ENG-1")

    def current_fingerprint(self, builder_factory) -> str:
        return verdict(classify(finalize(builder_factory())), "ENG-1").evidence_fingerprint

    def test_close_without_a_hard_stop_confirms_a_1b(self) -> None:
        factory = lambda: chain_builder(fix="PLAT-1", fix_versions=(version("zConnect 2.36", True, "2026-09-01"),), fix_resolved="2026-08-30", qa=None, crm=None)
        item = self.decide(factory(), "close", fingerprint=self.current_fingerprint(factory))
        self.assertEqual("1B", item.sub_state)
        self.assertIsNone(item.next_gate)
        self.assertIn("confirmed-by-decision", item.flags)
        self.assertEqual("confirmed", item.decision.effect)

    def test_close_with_no_delivery_tickets_takes_the_signed_off_path(self) -> None:
        factory = lambda: chain_builder(qa=None, crm=None)
        item = self.decide(factory(), "close", fingerprint=self.current_fingerprint(factory))
        self.assertEqual(("1B", "Closed"), (item.sub_state, item.recommended_status))
        self.assertIn("closed-by-decision", item.flags)
        self.assertEqual("applied", item.decision.effect)

    def test_close_against_dev_in_flight_is_contradicted(self) -> None:
        factory = lambda: chain_builder(fix_status="In Progress", qa=None, crm=None)
        item = self.decide(factory(), "close", fingerprint=self.current_fingerprint(factory))
        self.assertEqual(3, item.tier)
        self.assertIn("override-contradicted: close (Lead, 2026-09-23)", item.needs_decision)

    def test_stale_decisions_are_ignored(self) -> None:
        by_fingerprint = self.decide(chain_builder(crm=("Backlog", None)), "close", fingerprint="0" * 64)
        self.assertEqual("ignored-stale", by_fingerprint.decision.effect)
        self.assertTrue(any(entry.startswith("decision-stale: close") for entry in by_fingerprint.needs_decision))
        from datetime import date

        by_date = self.decide(chain_builder(crm=("Backlog", None)), "close", at=date(2026, 9, 1))
        self.assertTrue(by_date.decision.stale)

    def test_only_a_current_close_confirms_the_field_rung(self) -> None:
        cfg = config({"policy": {"definition_of_done": {"ENG": {"close_at": "R7", "environment": "prod"}}}})

        def recent_deploy() -> SnapshotBuilder:
            builder = chain_builder()
            builder.specs["CRM-1"].resolved = "2026-09-20"
            builder.specs["CRM-1"].updated = "2026-09-20"
            return builder

        soaking = verdict(classify(finalize(recent_deploy()), cfg=cfg), "ENG-1")
        self.assertEqual(("2C", "R6", "verification"), (soaking.sub_state, soaking.rung, soaking.next_gate.role))
        fingerprint = soaking.evidence_fingerprint
        confirmed = self.decide(recent_deploy(), "close", fingerprint=fingerprint, cfg=cfg)
        self.assertEqual(("R7", 1), (confirmed.rung, confirmed.tier))
        stale = self.decide(recent_deploy(), "close", fingerprint="f" * 64, cfg=cfg)
        self.assertEqual(("R6", 2), (stale.rung, stale.tier))

    def test_keep_against_a_tier_1_verdict_is_contradicted(self) -> None:
        item = self.decide(chain_builder(), "keep", fingerprint=self.current_fingerprint(chain_builder))
        self.assertEqual(1, item.tier)
        self.assertIn("override-contradicted: keep (Lead, 2026-09-23)", item.needs_decision)

    def test_scope_override_changes_what_gates(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("QA-7", "IHOP - Regression Testing for FE-1", issue_type="Regression Test")
        item = self.decide(builder, "scope:IHOP")
        self.assertEqual(("IHOP",), item.scope.codes)
        self.assertTrue({e.key: e for e in item.evidence}["QA-7"].gates)

    def test_ledger_files_are_validated_line_by_line(self) -> None:
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "decisions.jsonl"
            append_entry(path, DecisionEntry("ENG-1", "keep", "Lead", AS_OF.date(), "why"))
            self.assertEqual(1, len(Ledger.load(path)))
            with path.open("a", encoding="utf-8") as stream:
                stream.write('{"key": "ENG-1", "decision": "maybe", "by": "x", "at": "2026-09-23", "rationale": "r"}\n')
            with self.assertRaisesRegex(UsageError, "decisions.jsonl:2"):
                Ledger.load(path)


if __name__ == "__main__":
    unittest.main()
