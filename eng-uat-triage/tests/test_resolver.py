from __future__ import annotations

import unittest

from support import AS_OF, SnapshotBuilder, chain_builder, classify, config, finalize, verdict

from eng_uat_triage.graph import LinkGraph
from eng_uat_triage.ledger import DecisionEntry, Ledger
from eng_uat_triage.normalize import build_issue_index
from eng_uat_triage.resolver import Resolver


def resolver_for(snapshot: dict, delivery: list[str] | None = None) -> tuple[Resolver, dict]:
    cfg = config()
    index = build_issue_index(snapshot, cfg)
    keys = delivery if delivery is not None else [q for query in snapshot["queries"] if query["id"] in ("Q5", "Q6.1") for q in query["keys"]]
    return Resolver(index, cfg, delivery_index=keys), index


def candidates(resolution) -> dict[str, tuple[str, ...]]:
    return {candidate.key: candidate.discovered_by for candidate in resolution.candidates}


class GraphTests(unittest.TestCase):
    def test_duplicate_edges_merge_and_keep_both_link_types(self) -> None:
        builder = SnapshotBuilder()
        builder.issue("ENG-1", "DEAPP9868 - issue", status="Send To Development")
        builder.issue("FE-1", "fix", status="Closed", resolution="Fixed", resolved="2026-09-01")
        builder.link("ENG-1", "Relates", "FE-1").link("ENG-1", "Polaris issue link", "FE-1")
        graph = LinkGraph(build_issue_index(finalize(builder), config()))
        neighbors = graph.neighbors("ENG-1")
        self.assertEqual(["FE-1"], [key for key, _ in neighbors])
        self.assertEqual({"Polaris issue link", "Relates"}, {edge.type_name for edge in neighbors[0][1]})
        self.assertEqual({"inward"}, {edge.direction for edge in graph.edges_between("FE-1", "ENG-1")})

    def test_simple_paths_never_revisit_a_node(self) -> None:
        builder = SnapshotBuilder()
        for key in ("QA-1", "CRM-1", "IM-1"):
            builder.issue(key, key)
        builder.link("QA-1", "Relates", "CRM-1").link("CRM-1", "Relates", "IM-1").link("IM-1", "Relates", "QA-1")
        graph = LinkGraph(build_issue_index(finalize(builder, escalations=[]), config()))
        paths = graph.simple_paths("QA-1", max_depth=3)
        self.assertEqual(4, len(paths))
        for path in paths:
            self.assertEqual(len(path), len(set(path)))


class DiscoveryTests(unittest.TestCase):
    def test_links_dev_hops_and_loops_list_each_ticket_once(self) -> None:
        builder = chain_builder(qa=None)
        builder.issue("QA-2", "DEAPP - seat regression", issue_type="Regression Test", created="2026-09-02")
        builder.link("FE-1", "Post-Incident Reviews", "QA-2").link("FE-1", "Relates", "CRM-1").link("QA-2", "Blocks", "CRM-1")
        resolver, index = resolver_for(finalize(builder))
        resolution = resolver.resolve(index["ENG-1"])
        found = candidates(resolution)
        self.assertEqual(("FE-1",), resolution.fixes)
        self.assertEqual(("dev-link",), found["QA-2"])
        self.assertEqual(("direct-link", "dev-link", "version-text", "delivery-link"), found["CRM-1"])
        self.assertEqual(sorted(found), sorted(set(found)))

    def test_key_text_requires_an_exact_key(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("QA-2", "DEAPP - Regression for FE-10", issue_type="Regression Test")
        builder.issue("QA-3", "DEAPP - Regression for the FE-1 fix", issue_type="Regression Test")
        builder.issue("QA-4", "DEAPP - follow up", issue_type="Regression Test", description="Tracks ENG-1 at the store.")
        resolver, index = resolver_for(finalize(builder))
        found = {c.key: c for c in resolver.resolve(index["ENG-1"]).candidates}
        self.assertNotIn("QA-2", found)
        self.assertEqual(("key-text",), found["QA-3"].discovered_by)
        self.assertEqual(("key-text:FE-1",), found["QA-3"].trail)
        self.assertEqual(("key-text:ENG-1",), found["QA-4"].trail)

    def test_server_only_text_hit_is_not_evidence(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("QA-5", "DEAPP - unrelated regression", issue_type="Regression Test")
        snapshot = finalize(builder, delivery=[], q6=["QA-5"])
        resolver, index = resolver_for(snapshot)
        self.assertNotIn("QA-5", candidates(resolver.resolve(index["ENG-1"])))

    def test_version_text_matches_whole_versions_only(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("CRM-2", "DEAPP - Deploy FE Build 7.2.32.66", issue_type="CRM Intake")
        builder.issue("CRM-3", "DEAPP - Deploy FE Build 17.2.32.66", issue_type="CRM Intake")
        resolver, index = resolver_for(finalize(builder))
        resolution = resolver.resolve(index["ENG-1"])
        found = candidates(resolution)
        self.assertEqual(("version-text",), found["CRM-2"])
        self.assertNotIn("CRM-3", found)
        self.assertEqual(("CRM-2",), resolution.version_hits["7.2.32.66"])

    def test_delivery_hops_follow_pipeline_order(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("QA-5", "DEAPP - Regression Testing for FE-1", issue_type="Regression Test")
        builder.issue("CRM-5", "DEAPP - package", issue_type="CRM Intake")
        builder.issue("CRM-6", "DEAPP - earlier package", issue_type="CRM Intake")
        builder.issue("QA-6", "DEAPP - earlier regression", issue_type="Regression Test")
        builder.link("QA-5", "Blocks", "CRM-5").link("ENG-1", "Relates", "CRM-6").link("QA-6", "Blocks", "CRM-6")
        resolver, index = resolver_for(finalize(builder, delivery=["QA-5", "CRM-5", "CRM-6", "QA-6"]))
        found = {c.key: c for c in resolver.resolve(index["ENG-1"]).candidates}
        self.assertEqual(("delivery-link:QA-5",), found["CRM-5"].trail)
        self.assertNotIn("QA-6", found)

    def test_ignored_evidence_is_dropped(self) -> None:
        resolver, index = resolver_for(finalize(chain_builder()))
        found = candidates(resolver.resolve(index["ENG-1"], ignored=frozenset({"CRM-1"})))
        self.assertNotIn("CRM-1", found)
        self.assertIn("QA-1", found)


class ClassifiedDiscoveryTests(unittest.TestCase):
    def test_hops_run_only_from_in_scope_delivery_tickets(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.issue("QA-7", "IHOP - Regression Testing for FE-1", issue_type="Regression Test")
        builder.issue("CRM-7", "IHOP - package", issue_type="CRM Intake")
        builder.link("QA-7", "Blocks", "CRM-7")
        item = verdict(classify(finalize(builder)), "ENG-1")
        keys = {evidence.key: evidence for evidence in item.evidence}
        self.assertFalse(keys["QA-7"].gates)
        self.assertEqual("other-customer: IHOP", keys["QA-7"].excluded_reason)
        self.assertNotIn("CRM-7", keys)

    def test_unknown_projects_and_unreadable_links_are_reported(self) -> None:
        builder = chain_builder()
        builder.issue("ZZZ-9", "mystery tracker", issue_type="Task")
        builder.link("ENG-1", "Relates", "ZZZ-9")
        builder.stub_link("ENG-1", "Relates", "QA-9", direction="outward", issue_type="Regression Test")
        builder.unreadable.append("QA-9")
        result = classify(finalize(builder))
        item = verdict(result, "ENG-1")
        codes = {(q.code, q.subject) for q in result.data_quality}
        self.assertIn(("unknown-project", "ZZZ-9"), codes)
        self.assertIn(("unreadable", "QA-9"), codes)
        self.assertIn("unknown-project:ZZZ-9", item.flags)
        self.assertIn("unreadable:QA-9", item.flags)
        roles = {e.key: e.role for e in item.evidence}
        self.assertEqual("unknown", roles["ZZZ-9"])

    def test_link_proposals_cover_only_unlinked_gates(self) -> None:
        builder = chain_builder(qa=None)
        builder.issue("QA-3", "DEAPP - Regression Testing for FE-1", issue_type="Regression Test")
        builder.issue("QA-8", "IHOP - Regression Testing for FE-1", issue_type="Regression Test")
        item = verdict(classify(finalize(builder)), "ENG-1")
        self.assertEqual([("QA-3", "key-text via FE-1")], [(p.target, p.reason) for p in item.link_proposals])

    def test_version_mentions_for_other_customers_are_counted_not_listed(self) -> None:
        builder = chain_builder()
        builder.issue("CRM-8", "IHOP - Deploy FE Build 7.2.32.66", issue_type="CRM Intake")
        item = verdict(classify(finalize(builder)), "ENG-1")
        self.assertNotIn("CRM-8", {e.key for e in item.evidence})
        self.assertEqual([("7.2.32.66", ("CRM-8",))], [(m.version, m.keys) for m in item.other_customer_mentions])

    def test_ignore_evidence_decision_reaches_the_resolver(self) -> None:
        builder = chain_builder(crm=("Backlog", None))
        ledger = Ledger([DecisionEntry("ENG-1", "ignore-evidence:CRM-1", "Lead", AS_OF.date(), "Wrong package")])
        item = verdict(classify(finalize(builder), ledger=ledger), "ENG-1")
        self.assertNotIn("CRM-1", {e.key for e in item.evidence})


if __name__ == "__main__":
    unittest.main()
