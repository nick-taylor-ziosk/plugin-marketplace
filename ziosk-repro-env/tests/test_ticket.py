from __future__ import annotations

import json
import unittest

from support import FIXTURES, PLUGIN_ROOT

from repro_env.ticket import SiteCode, load_brands, parse_site_code, rank_groups, suggested_group, ticket_facts


def facts_of(name: str):
    document = json.loads((FIXTURES / name).read_text(encoding="utf-8"))
    return ticket_facts(document, load_brands(PLUGIN_ROOT))


class SiteCodeTests(unittest.TestCase):
    def test_jetstream_codes_normalize_to_brand_lab_and_number(self) -> None:
        cases = {
            "TXRHLAB9090": SiteCode("TXRH", True, 9090),
            "BRICLABC00051": SiteCode("BRIC", True, 51),
            "BRICLAB0051": SiteCode("BRIC", True, 51),
            "BBIOBLAB9997": SiteCode("BBIOB", True, 9997),
            "TXRH0073": SiteCode("TXRH", False, 73),
            "DRIOG1547": SiteCode("DRIOG", False, 1547),
        }
        for code, expected in cases.items():
            with self.subTest(code=code):
                self.assertEqual(expected, parse_site_code(code))
        self.assertIsNone(parse_site_code("FE-13856"))


class TicketFactsTests(unittest.TestCase):
    def test_lab_phrase_and_linked_issue_resolve_to_one_candidate(self) -> None:
        facts = facts_of("ticket-lab-phrase.json")
        self.assertEqual(1, len(facts.site_candidates))
        candidate = facts.site_candidates[0]
        self.assertEqual(("TXRH", True, 9090, "TXRHLAB"), (candidate.brand, candidate.lab, candidate.number, candidate.query))
        self.assertTrue(candidate.matches("TXRHLAB9090"))
        self.assertFalse(candidate.matches("TXRHLAB9100"))
        self.assertEqual(["7.2.32.62"], facts.versions)
        self.assertIn("dining", facts.group_hints)
        self.assertIn("uat", facts.group_hints)

    def test_explicit_code_matches_jetstreams_spelling_and_drops_shorthand(self) -> None:
        facts = facts_of("ticket-explicit-code.json")
        self.assertEqual(1, len(facts.site_candidates))
        candidate = facts.site_candidates[0]
        self.assertEqual("BRICLAB", candidate.query)
        self.assertTrue(candidate.matches("BRICLABC00051"))
        self.assertEqual("Chili's Grill & Bar", facts.brand)

    def test_customer_config_version_ranks_first(self) -> None:
        self.assertEqual(["7.2.32.47", "7.2.32.54", "7.2.32.442"], facts_of("ticket-explicit-code.json").versions)

    def test_unknown_brand_codes_are_not_candidates(self) -> None:
        facts = ticket_facts({"key": "FE-1", "summary": "Seen at ABCDLAB0042 and UAT1772"}, load_brands(PLUGIN_ROOT))
        self.assertEqual([], facts.site_candidates)


class GroupRankingTests(unittest.TestCase):
    def test_hint_overlap_suggests_a_single_best_group(self) -> None:
        ranked = rank_groups(["Dining_zMini_UAT", "TOGO_ZioskPro", "TOGO_ZMini"], ["dining", "uat", "zmini"])
        self.assertEqual("Dining_zMini_UAT", suggested_group(ranked))

    def test_ties_leave_the_choice_to_a_person(self) -> None:
        ranked = rank_groups(["TOGO_ZioskPro", "TOGO_ZMini"], ["togo"])
        self.assertIsNone(suggested_group(ranked))

    def test_single_group_is_the_suggestion(self) -> None:
        self.assertEqual("Dining_ZMini", suggested_group(rank_groups(["Dining_ZMini"], [])))


if __name__ == "__main__":
    unittest.main()
