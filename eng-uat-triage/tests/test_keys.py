from __future__ import annotations

import unittest

import support  # noqa: F401

from eng_uat_triage.errors import UsageError
from eng_uat_triage.keys import (
    batched,
    find_keys,
    is_issue_key,
    jql_key_list,
    jql_or,
    jql_project_list,
    jql_text_phrase,
    mentions_key,
    parse_key_list,
    sort_keys,
    version_matcher,
)


class IssueKeyTests(unittest.TestCase):
    def test_exact_key_matching_respects_boundaries(self) -> None:
        cases = {
            "see FE-13687 today": True,
            "(FE-13687)": True,
            "https://example.atlassian.net/browse/FE-13687": True,
            "FE-13687a follow-up": True,
            "FE-136870": False,
            "XFE-13687": False,
            "fe-13687": False,
            "FE-1368": False,
        }
        for text, expected in cases.items():
            with self.subTest(text=text):
                self.assertEqual(expected, mentions_key(text, "FE-13687"))

    def test_find_keys_is_unique_and_numerically_sorted(self) -> None:
        self.assertEqual(["ENG-790", "ENG-798", "QA-5410"], find_keys("ENG-798, ENG-790 and ENG-798 then QA-5410"))
        self.assertEqual(["ENG-790", "ENG-7900"], sort_keys(["ENG-7900", "ENG-790"]))
        self.assertEqual([], find_keys(""))

    def test_issue_key_validation(self) -> None:
        for key in ("FE-1", "A1-104", "SPARKFLY-123", "RNFE-1699"):
            self.assertTrue(is_issue_key(key), key)
        for key in ("FE-0", "fe-1", "FE1", "-1", "FE-", 12, None):
            self.assertFalse(is_issue_key(key), key)


class VersionTests(unittest.TestCase):
    def test_four_part_versions_must_stand_alone(self) -> None:
        matcher = version_matcher("7.2.32.66")
        cases = {
            "DEAPP - Implement Device Manager & FE Build 7.2.32.66 & Table Sync": True,
            "FE_7.2.32.66_signed.apk": True,
            "shipped in 7.2.32.66.": True,
            "build 17.2.32.66": False,
            "build 7.2.32.660": False,
            "build 7.2.32.66.1": False,
        }
        for text, expected in cases.items():
            with self.subTest(text=text):
                self.assertEqual(expected, matcher.search(text))

    def test_two_part_versions_need_the_product_nearby(self) -> None:
        matcher = version_matcher("zConnect 2.36")
        self.assertEqual("zConnect", matcher.product)
        self.assertTrue(matcher.search("zConnect 2.36 | Regression"))
        self.assertTrue(matcher.search("ZCONNECT v2.36 rollout"))
        self.assertFalse(matcher.search("release 2.36 of the menu"))
        self.assertFalse(matcher.search("zConnect 2.361"))
        self.assertFalse(version_matcher("2.36").enabled)

    def test_version_names_are_parsed_into_product_and_core(self) -> None:
        self.assertEqual(("RNGM", "5.0.0.3"), (version_matcher("RNGM v5.0.0.3").product, version_matcher("RNGM v5.0.0.3").core))
        self.assertIsNone(version_matcher("v7.2.32.66").product)
        self.assertFalse(version_matcher("Unreleased").enabled)


class JqlTests(unittest.TestCase):
    def test_text_phrases_are_quoted_for_exact_search(self) -> None:
        self.assertEqual('text ~ "\\"FE-13687\\""', jql_text_phrase("FE-13687"))
        self.assertEqual('text ~ "\\"7.2.32.66\\""', jql_text_phrase("7.2.32.66"))
        for unsafe in ('bad"term', "back\\slash", "new\nline", ""):
            with self.subTest(term=unsafe):
                with self.assertRaises(UsageError):
                    jql_text_phrase(unsafe)

    def test_key_and_project_lists_are_validated_and_sorted(self) -> None:
        self.assertEqual("ENG-790, ENG-798", jql_key_list(["ENG-798", "ENG-790", "ENG-798"]))
        self.assertEqual("CRM, IM, QA", jql_project_list(["QA", "IM", "CRM"]))
        self.assertEqual("(a OR b)", jql_or(["a", "b"]))
        for bad in (["not a key"], []):
            with self.subTest(keys=bad):
                with self.assertRaises(UsageError):
                    jql_key_list(bad)
        with self.assertRaises(UsageError):
            jql_project_list(["qa"])

    def test_parse_key_list_normalizes_user_input(self) -> None:
        self.assertEqual(["ENG-704", "UAT-1776"], parse_key_list("uat-1776, eng-704"))
        with self.assertRaises(UsageError):
            parse_key_list("ENG-704, nope")
        with self.assertRaises(UsageError):
            parse_key_list(" ")

    def test_batched_splits_in_order(self) -> None:
        self.assertEqual([["a", "b"], ["c", "d"], ["e"]], batched(["a", "b", "c", "d", "e"], 2))
        with self.assertRaises(UsageError):
            batched(["a"], 0)


if __name__ == "__main__":
    unittest.main()
