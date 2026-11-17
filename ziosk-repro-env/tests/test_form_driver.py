from __future__ import annotations

import unittest
from dataclasses import replace

from support import (
    GROUP_OPTIONS_TXRHLAB9090,
    SITE_OPTIONS_TXRHLAB,
    FakeClock,
    FakeFormDevice,
    FakeLabModeForm,
    FakeSession,
    test_config,
)

from repro_env.errors import FormError, GroupNotFoundError, SiteAmbiguousError, SiteNotFoundError, UsageError
from repro_env.form_driver import (
    MAX_LIST_SCROLLS,
    Evidence,
    LabModeForm,
    Station,
    fill_lab_mode,
    lookup_sites,
    parse_group_option,
    parse_site_option,
    scroll_direction,
)

STATION = Station(center="3", table="27", pos_ip="10.20.30.40")

EXACT = {"TXRHLAB9090": [SITE_OPTIONS_TXRHLAB[1].replace("item 2 of 6", "item 1 of 1")], "TXRHLAB": SITE_OPTIONS_TXRHLAB}
GROUPS = {"TXRHLAB9090": GROUP_OPTIONS_TXRHLAB9090}
OUTBACK_SITE = {"BBIOBLAB9950": ["BBIOBLAB9950 | BBIOBLAB 9950, in list, item 1 of 1"]}
OUTBACK_GROUP_NAMES = [
    "Bar_ZioskPro", "ToGo_ZioskPro", "UAT_Menu1_Dining_ZMini", "UAT_Menu3_Dining_ZMini", "UAT_Menu4_Dining_ZMini",
    "UAT_Menu9_Dining_ZMini", "UAT_Menu5_Dining_ZMini", "UAT_Menu6_Dining_ZMini", "UAT_Menu2_Dining_ZMini",
    "UAT_Menu7_Dining_ZMini", "UAT_Menu8_Dining_ZMini",
]
OUTBACK_GROUPS = {
    "BBIOBLAB9950": [
        f"{name}, in list, item {index} of {len(OUTBACK_GROUP_NAMES)}"
        for index, name in enumerate(OUTBACK_GROUP_NAMES, start=1)
    ]
}


def make(sites=EXACT, groups=GROUPS, *, config=None, **state):
    form_state = FakeLabModeForm(sites_by_query=sites, groups_by_site=groups, **state)
    config = config or test_config()
    clock = FakeClock()
    device = FakeFormDevice(form_state, config.settings_activity)
    form = LabModeForm(FakeSession(form_state), device, config, Evidence(None), clock=clock, sleep=clock.sleep)
    return form, form_state, device


class OptionParsingTests(unittest.TestCase):
    def test_site_and_group_option_texts(self) -> None:
        option = parse_site_option("TXRHLAB9998 | TXRH_LAB_Ziosk_Product_UAT 9998, in list, item 5 of 6")
        self.assertEqual(("TXRHLAB9998", "TXRH_LAB_Ziosk_Product_UAT 9998", 6), (option.code, option.name, option.total))
        self.assertEqual("Dining_zMini_UAT", parse_group_option(GROUP_OPTIONS_TXRHLAB9090[0]))
        self.assertIsNone(parse_site_option("No results found."))


class SelectTests(unittest.TestCase):
    def test_happy_path_submits_through_the_handle_cached_at_open(self) -> None:
        form, state, device = make()
        result = fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertEqual({"site": "TXRHLAB9090", "group": "Dining_zMini_UAT"}, state.submitted)
        self.assertEqual("2026-09-29 13:46:23", result.submitted_at_device)
        self.assertEqual(["Dining_zMini_UAT", "TOGO_ZioskPro", "TOGO_ZMini"], result.groups)
        self.assertEqual(1, device.broadcasts)
        self.assertEqual("button", state.clicks[-1])

    def test_dry_run_leaves_without_submitting(self) -> None:
        form, state, _ = make()
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=False)
        self.assertIsNone(state.submitted)
        self.assertFalse(state.open)

    def test_every_field_is_set_before_the_submit(self) -> None:
        form, state, _ = make()
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertEqual({"Center": "3", "Table": "27", "POS IP Address": "10.20.30.40"}, state.submitted_station)
        self.assertEqual(
            ["site-clear", "site-field", "option:0", "group-spinner", "option:0", "tap:Center", "tap:Table",
             "tap:POS IP Address", "button"],
            state.clicks,
        )

    def test_enter_closes_the_keyboard_that_covers_update_settings(self) -> None:
        form, state, _ = make()
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertEqual(["go"], state.editor_actions)
        self.assertFalse(state.keyboard_shown)
        self.assertIsNotNone(state.submitted)

    def test_station_values_are_checked_before_the_tablet_is_touched(self) -> None:
        for bad in ({"center": "one"}, {"table": ""}, {"pos_ip": "10.20.30"}):
            with self.subTest(bad), self.assertRaises(UsageError):
                Station(**{"center": "3", "table": "27", "pos_ip": "10.20.30.40", **bad})

    def test_dry_run_fills_every_field_and_leaves_without_submitting(self) -> None:
        form, state, _ = make()
        result = fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=False)
        self.assertEqual({"Center": "3", "Table": "27", "POS IP Address": "10.20.30.40"}, state.station)
        self.assertIn("update_ready", result.timings)
        self.assertIsNone(state.submitted)

    def test_saved_site_is_cleared_first_so_a_group_of_the_same_name_is_not_deselected(self) -> None:
        form, state, _ = make(site="TXRH0073", group="Dining_zMini_UAT")
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertEqual("site-clear", state.clicks[0])
        self.assertEqual({"site": "TXRHLAB9090", "group": "Dining_zMini_UAT"}, state.submitted)

    def test_form_that_opens_without_a_site_has_nothing_to_clear(self) -> None:
        form, state, _ = make(site=None, group=None)
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertNotIn("site-clear", state.clicks)
        self.assertEqual({"site": "TXRHLAB9090", "group": "Dining_zMini_UAT"}, state.submitted)

    def test_a_stale_open_page_is_closed_before_a_fresh_open(self) -> None:
        form, state, device = make(open=True, popover="group", site="TXRHLAB9090")
        fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertEqual(["dismiss", "close"], state.clicks[:2])
        self.assertEqual(1, device.broadcasts)

    def test_missing_site_fails_closed_and_flags_truncation(self) -> None:
        ten = [f"TXBB{n:04d} | Store {n}, in list, item {i} of 10" for i, n in enumerate(range(461, 471), start=1)]
        form, state, _ = make(sites={"TXBBLAB9090": ten})
        with self.assertRaises(SiteNotFoundError) as raised:
            fill_lab_mode(form, "TXBBLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertTrue(raised.exception.details["possibly_truncated"])
        self.assertIsNone(state.submitted)
        self.assertFalse(state.open)

    def test_duplicate_site_codes_are_ambiguous(self) -> None:
        duplicate = ["TXRHLAB9090 | A, in list, item 1 of 2", "TXRHLAB9090 | B, in list, item 2 of 2"]
        form, state, _ = make(sites={"TXRHLAB9090": duplicate})
        with self.assertRaises(SiteAmbiguousError):
            fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertIsNone(state.submitted)

    def test_unknown_group_fails_closed_with_the_offered_groups(self) -> None:
        form, state, _ = make()
        with self.assertRaises(GroupNotFoundError) as raised:
            fill_lab_mode(form, "TXRHLAB9090", "TXBB_LAB_zMini", STATION, submit=True)
        self.assertEqual(["Dining_zMini_UAT", "TOGO_ZioskPro", "TOGO_ZMini"], raised.exception.details["groups"])
        self.assertIsNone(state.submitted)
        self.assertFalse(state.open)

    def test_form_past_its_budget_is_not_submitted(self) -> None:
        config = test_config()
        config = replace(config, timeouts=replace(config.timeouts, form_budget_seconds=0.1))
        form, state, _ = make(config=config)
        with self.assertRaisesRegex(FormError, "budget"):
            fill_lab_mode(form, "TXRHLAB9090", "Dining_zMini_UAT", STATION, submit=True)
        self.assertIsNone(state.submitted)


class GroupScrollTests(unittest.TestCase):
    def test_direction_follows_the_option_position_against_the_popup(self) -> None:
        area = {"x": 0, "y": 100, "width": 500, "height": 400}
        self.assertEqual("down", scroll_direction(area, {"x": 0, "y": 500, "width": 500, "height": 50}))
        self.assertEqual("up", scroll_direction(area, {"x": 0, "y": 40, "width": 500, "height": 50}))
        self.assertIsNone(scroll_direction(area, {"x": 0, "y": 450, "width": 500, "height": 50}))

    def test_group_below_the_popup_edge_is_scrolled_into_view_before_the_click(self) -> None:
        form, state, _ = make(sites=OUTBACK_SITE, groups=OUTBACK_GROUPS, visible_rows=8)
        fill_lab_mode(form, "BBIOBLAB9950", "UAT_Menu2_Dining_ZMini", STATION, submit=True)
        self.assertEqual({"site": "BBIOBLAB9950", "group": "UAT_Menu2_Dining_ZMini"}, state.submitted)
        self.assertEqual(["down"], [scroll["direction"] for scroll in state.scrolls])

    def test_group_inside_the_popup_is_clicked_without_scrolling(self) -> None:
        form, state, _ = make(sites=OUTBACK_SITE, groups=OUTBACK_GROUPS, visible_rows=8)
        fill_lab_mode(form, "BBIOBLAB9950", "UAT_Menu1_Dining_ZMini", STATION, submit=True)
        self.assertEqual({"site": "BBIOBLAB9950", "group": "UAT_Menu1_Dining_ZMini"}, state.submitted)
        self.assertEqual([], state.scrolls)

    def test_group_that_never_scrolls_into_view_fails_closed(self) -> None:
        form, state, _ = make(sites=OUTBACK_SITE, groups=OUTBACK_GROUPS, visible_rows=8, scroll_stuck=True)
        with self.assertRaisesRegex(FormError, "outside the group list"):
            fill_lab_mode(form, "BBIOBLAB9950", "UAT_Menu2_Dining_ZMini", STATION, submit=True)
        self.assertEqual(MAX_LIST_SCROLLS, len(state.scrolls))
        self.assertIsNone(state.submitted)
        self.assertFalse(state.open)


class LookupTests(unittest.TestCase):
    def test_prefix_lookup_lists_sites_and_closes(self) -> None:
        form, state, _ = make()
        result = lookup_sites(form, "TXRHLAB")
        self.assertEqual(6, len(result.site_options))
        self.assertIsNone(state.submitted)
        self.assertFalse(state.open)

    def test_site_lookup_lists_groups_and_closes(self) -> None:
        form, state, _ = make()
        result = lookup_sites(form, "", site_code="TXRHLAB9090")
        self.assertEqual(["Dining_zMini_UAT", "TOGO_ZioskPro", "TOGO_ZMini"], result.groups)
        self.assertFalse(state.open)


if __name__ == "__main__":
    unittest.main()
