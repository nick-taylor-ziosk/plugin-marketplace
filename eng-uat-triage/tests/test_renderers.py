from __future__ import annotations

import copy
import json
import re
import tempfile
import unittest
from pathlib import Path

from support import (
    GOLDEN_DIR,
    PLUGIN_ROOT,
    SnapshotBuilder,
    chain_builder,
    document,
    finalize,
    golden_ledger,
    load_golden_snapshot,
)

from eng_uat_triage.diffing import diff_reports
from eng_uat_triage.errors import UsageError
from eng_uat_triage.render.canvas import canvas_data, render_canvas, write_canvas
from eng_uat_triage.render.markdown import render_markdown
from eng_uat_triage.render.teams import render_teams
from eng_uat_triage.schema import validate_document
from eng_uat_triage.serialization import stable_json_text

TEMPLATE = (PLUGIN_ROOT / "templates" / "triage.canvas.template.tsx").read_text(encoding="utf-8")
EXPECTED = GOLDEN_DIR / "expected"


def expected(name: str) -> str:
    return (EXPECTED / name).read_bytes().decode("utf-8").replace("\r\n", "\n")


def embedded_data(canvas: str) -> dict:
    match = re.search(r"const DATA: TriageData = (\{.*?\n\});\n", canvas, re.DOTALL)
    assert match is not None, "canvas has no embedded data block"
    return json.loads(match.group(1))


class GoldenRenderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        snapshot = load_golden_snapshot()
        cls.plain = document(snapshot)
        cls.lead = document(snapshot, ledger=golden_ledger())

    def test_teams_message_matches_golden_bytes(self) -> None:
        self.assertEqual(expected("teams.no-decisions.txt"), render_teams(self.plain))
        self.assertEqual(expected("teams.lead-verdicts.txt"), render_teams(self.lead))

    def test_markdown_report_matches_golden_bytes(self) -> None:
        self.assertEqual(expected("report.no-decisions.md"), render_markdown(self.plain))
        self.assertEqual(expected("report.lead-verdicts.md"), render_markdown(self.lead))

    def test_renders_are_deterministic(self) -> None:
        again = document(load_golden_snapshot())
        self.assertEqual(stable_json_text(self.plain), stable_json_text(again))
        self.assertEqual(render_teams(self.plain), render_teams(again))
        self.assertEqual(render_canvas(TEMPLATE, self.plain), render_canvas(TEMPLATE, again))

    def test_plain_text_outputs_are_ascii_without_local_paths(self) -> None:
        for text in (render_teams(self.lead), render_markdown(self.lead)):
            self.assertTrue(text.isascii())
            self.assertNotRegex(text, r"[A-Za-z]:\\|/Users/|\.eng-uat-triage")

    def test_teams_orders_sections_and_omits_empty_ones(self) -> None:
        text = render_teams(self.lead)
        order = [text.index(title) for title in ("WAITING ON QA REGRESSION", "WAITING ON DEPLOYMENT", "READY TO CLOSE", "NEEDS A DECISION", "UMBRELLA TRACKERS")]
        self.assertEqual(sorted(order), order)
        self.assertNotIn("DEV WORK BY TEAM", text)
        self.assertNotIn("NEEDS A DECISION", render_teams(self.plain))

    def test_teams_calls_out_unassigned_qa_and_stalled_crm(self) -> None:
        text = render_teams(self.plain)
        self.assertIn("- QA-5396 (To Do, UNASSIGNED) -> ENG-704", text)
        self.assertIn("Not linked to ENG-704; found because it names FE-13687.", text)
        self.assertIn("- CRM-11519 (Backlog, Release Coordinator A, STALLED since 2026-08-24) -> UAT-1776 (after QA-5393)", text)
        self.assertIn("No STTX CRM ticket exists yet.", text)
        self.assertIn("https://example.atlassian.net/issues/?jql=key%20in%20(QA-5393%2CQA-5396%2CQA-5410)", text)

    def test_single_section_rendering(self) -> None:
        close = render_teams(self.plain, section="close")
        self.assertIn("READY TO CLOSE - PLEASE CONFIRM", close)
        self.assertNotIn("WAITING ON QA", close)
        self.assertIn("Nothing to report in the dev section.", render_teams(self.plain, section="dev"))

    def test_report_json_validates_and_schema_rejects_drift(self) -> None:
        self.assertEqual([], validate_document(PLUGIN_ROOT, "report", self.lead))
        broken = copy.deepcopy(self.lead)
        broken["escalations"][0]["tier"] = 9
        broken["escalations"][0]["surprise"] = True
        del broken["totals"]["reported"]
        issues = validate_document(PLUGIN_ROOT, "report", broken)
        self.assertTrue(any("tier" in issue for issue in issues))
        self.assertTrue(any("surprise" in issue for issue in issues))
        self.assertTrue(any("reported" in issue for issue in issues))


class MaskingAndFilterTests(unittest.TestCase):
    def test_sensitive_escalations_are_masked_everywhere(self) -> None:
        secret = "Game grants terminal access via bookmark share"
        doc = document(finalize(chain_builder(summary=secret, qa=None, crm=None)))
        teams = render_teams(doc)
        self.assertIn("ENG-1 security-sensitive, see Jira", teams)
        self.assertNotIn(secret, teams)
        self.assertNotIn(secret, render_markdown(doc))
        canvas = render_canvas(TEMPLATE, doc)
        self.assertNotIn(secret, canvas)
        self.assertEqual("security-sensitive, see Jira", embedded_data(canvas)["escalations"][0]["summary"])

    def test_filters_need_a_site(self) -> None:
        builder = chain_builder(qa=None, crm=None)
        builder.site = None
        doc = document(finalize(builder))
        self.assertTrue(doc["filters"])
        self.assertTrue(all(item["url"] is None for item in doc["filters"]))
        self.assertNotIn("Jira: ", render_teams(doc))

    def test_dev_section_groups_by_team_and_truncates(self) -> None:
        builder = SnapshotBuilder()
        for number in range(1, 9):
            key = f"ENG-{number}"
            builder.issue(key, f"DEAPP9868 - issue {number}", status="Send To Development")
            builder.issue(f"FE-{number}", f"fix {number}", status="In Progress", priority="Major")
            builder.link(key, "Relates", f"FE-{number}")
        builder.issue("ENG-20", "DEAPP9868 - orphan", status="Send To Development")
        text = render_teams(document(finalize(builder)), section="dev")
        self.assertIn("- Frontend (8): FE-1 In Progress (UNASSIGNED) -> ENG-1;", text)
        self.assertIn("(+2 more)", text)
        self.assertIn("- No dev ticket linked (1): ENG-20", text)


class CanvasTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.doc = document(load_golden_snapshot(), ledger=golden_ledger())
        cls.canvas = render_canvas(TEMPLATE, cls.doc)

    def test_marker_and_first_line_are_replaced(self) -> None:
        self.assertNotIn("/*DATA_JSON*/", self.canvas)
        self.assertEqual(
            "// eng-uat-triage canvas | run test-run | as of 2026-09-23T19:00:00Z", self.canvas.split("\n", 1)[0]
        )
        self.assertIn("const DATA: TriageData = {", self.canvas)

    def test_canvas_imports_only_cursor_canvas_and_is_ascii(self) -> None:
        self.assertEqual({"cursor/canvas"}, set(re.findall(r'from\s+"([^"]+)"', self.canvas)))
        self.assertTrue(self.canvas.isascii())

    def test_embedded_data_is_the_canvas_projection(self) -> None:
        data = embedded_data(self.canvas)
        self.assertEqual(canvas_data(self.doc), data)
        self.assertEqual({"tier1": 1, "tier2": 3, "tier3": 0, "tier4": 0}, {k: data["totals"][k] for k in ("tier1", "tier2", "tier3", "tier4")})
        self.assertEqual(["QA-5393", "QA-5396", "QA-5410", None], [gate["key"] for gate in data["gates"]])
        self.assertEqual(["ENG-704", "ENG-790"], [row["key"] for row in data["decisions"]])
        self.assertEqual("https://example.atlassian.net/browse/UAT-1476", data["umbrellas"][0]["url"])

    def test_template_violations_are_rejected(self) -> None:
        with self.assertRaisesRegex(UsageError, "exactly one"):
            render_canvas(TEMPLATE.replace("/*DATA_JSON*/", "{}"), self.doc)
        with self.assertRaisesRegex(UsageError, "import only"):
            render_canvas(TEMPLATE.replace('from "cursor/canvas";', 'from "react";', 1), self.doc)
        with self.assertRaisesRegex(UsageError, "dynamic import"):
            render_canvas(TEMPLATE + "\nconst later = import('x');\n", self.doc)
        with self.assertRaisesRegex(UsageError, "must start with"):
            render_canvas("\n" + TEMPLATE, self.doc)

    def test_write_canvas_uses_a_kebab_case_name(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = write_canvas(Path(directory), "eng-uat-triage", self.canvas)
            self.assertEqual("eng-uat-triage.canvas.tsx", path.name)
            self.assertEqual(self.canvas, path.read_bytes().decode("utf-8"))
            with self.assertRaises(UsageError):
                write_canvas(Path(directory), "Bad Name", self.canvas)


class DiffTests(unittest.TestCase):
    def test_diff_reports_added_removed_and_changed_verdicts(self) -> None:
        before = document(load_golden_snapshot())
        after = copy.deepcopy(before)
        after["umbrellas"] = []
        eng_704 = next(item for item in after["escalations"] if item["key"] == "ENG-704")
        eng_704["sub_state"] = "1A"
        eng_704["next_gate"] = None
        eng_704["recommended_status"] = "Closed"
        extra = copy.deepcopy(eng_704)
        extra["key"] = "ENG-999"
        after["escalations"].append(extra)
        changes = diff_reports(before, after)
        self.assertEqual(("ENG-999",), changes.added)
        self.assertEqual(("UAT-1476",), changes.removed)
        changed = {(item.key, item.field): (item.before, item.after) for item in changes.changed}
        self.assertEqual(("2A", "1A"), changed[("ENG-704", "tier")])
        self.assertEqual(("QA-5396", None), changed[("ENG-704", "next_gate")])
        self.assertEqual(("Ready For Regression", "Closed"), changed[("ENG-704", "recommended_status")])
        self.assertEqual("test-run", changes.since_run)

    def test_changes_render_in_the_report(self) -> None:
        before = document(load_golden_snapshot())
        after = copy.deepcopy(before)
        after["umbrellas"] = []
        from eng_uat_triage.serialization import to_jsonable

        after["changes"] = to_jsonable(diff_reports(before, after))
        text = render_markdown(after)
        self.assertIn("## Changes since the last run", text)
        self.assertIn("No longer open or in scope: UAT-1476", text)


if __name__ == "__main__":
    unittest.main()
