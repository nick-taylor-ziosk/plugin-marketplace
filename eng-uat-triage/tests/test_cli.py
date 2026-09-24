from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest
import urllib.request
from pathlib import Path
from unittest import mock

from support import (
    AS_OF_TEXT,
    CLI,
    CREDENTIALS_ENV,
    GOLDEN_DIR,
    FakeJira,
    chain_builder,
    finalize,
    load_golden_snapshot,
)

from eng_uat_triage.cli import main
from eng_uat_triage.serialization import stable_json_text


def _environment() -> dict[str, str]:
    environment = dict(os.environ)
    environment.pop("PYTHONPATH", None)
    return environment


def _golden_teams() -> str:
    return (GOLDEN_DIR / "expected" / "teams.no-decisions.txt").read_bytes().decode("utf-8").replace("\r\n", "\n")


class CliProcessTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.workspace = Path(self.temporary.name)

    def run_cli(self, *arguments: str) -> subprocess.CompletedProcess[bytes]:
        return subprocess.run(
            [sys.executable, str(CLI), *arguments],
            cwd=self.workspace,
            env=_environment(),
            capture_output=True,
            check=False,
        )

    def write_snapshot(self, snapshot: dict) -> Path:
        path = self.workspace / "snapshot.json"
        path.write_bytes(stable_json_text(snapshot).encode("utf-8"))
        return path

    def test_version_flag(self) -> None:
        result = self.run_cli("--version")
        self.assertEqual(0, result.returncode)
        self.assertIn(b"audit_pipeline.py 0.1.0", result.stdout)

    def test_usage_errors_exit_two(self) -> None:
        self.assertEqual(2, self.run_cli().returncode)
        self.assertEqual(2, self.run_cli("replay", "--teams-section", "gossip").returncode)
        self.assertIn(b"usage:", self.run_cli("classify").stderr)

    def test_classify_golden_writes_every_output_and_exits_zero(self) -> None:
        out = self.workspace / "out"
        result = self.run_cli(
            "classify", "--snapshot", str(GOLDEN_DIR / "snapshot.json"), "--out-dir", str(out),
            "--run-id", "golden", "--canvas-dir", str(self.workspace / "canvases"), "--format", "json",
        )
        self.assertEqual(0, result.returncode, result.stderr.decode())
        summary = json.loads(result.stdout)
        self.assertEqual(("classify", "golden", 0), (summary["command"], summary["run_id"], summary["exit_code"]))
        self.assertEqual(["ENG-790"], summary["needs_decision"])
        for name in ("triage_json", "report_md", "teams_txt", "canvas"):
            self.assertTrue(Path(summary["outputs"][name]).is_file(), name)
        self.assertEqual(_golden_teams(), (out / "teams.txt").read_bytes().decode("utf-8"))
        self.assertTrue(summary["outputs"]["canvas"].endswith("eng-uat-triage.canvas.tsx"))

    def test_classify_with_the_lead_ledger(self) -> None:
        result = self.run_cli(
            "classify", "--snapshot", str(GOLDEN_DIR / "snapshot.json"), "--out-dir", str(self.workspace / "out"),
            "--ledger", str(GOLDEN_DIR / "decisions.jsonl"), "--format", "json",
        )
        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertEqual(["ENG-704", "ENG-790"], json.loads(result.stdout)["needs_decision"])

    def test_data_quality_items_exit_three(self) -> None:
        snapshot = self.write_snapshot(finalize(chain_builder(escalation_status="Parked")))
        result = self.run_cli("classify", "--snapshot", str(snapshot), "--out-dir", str(self.workspace / "out"), "--format", "json")
        self.assertEqual(3, result.returncode, result.stderr.decode())
        self.assertEqual(["unmapped-status:ENG-1"], json.loads(result.stdout)["data_quality"])

    def test_invalid_snapshot_exits_two_and_incomplete_snapshot_exits_one(self) -> None:
        broken = finalize(chain_builder())
        broken["source"] = "guesswork"
        invalid = self.run_cli("classify", "--snapshot", str(self.write_snapshot(broken)), "--out-dir", str(self.workspace / "a"))
        self.assertEqual(2, invalid.returncode)
        self.assertIn(b"not a valid snapshot.v1 document", invalid.stderr)
        partial = finalize(chain_builder())
        partial["queries"][0]["complete"] = False
        partial["complete"] = False
        incomplete = self.run_cli("classify", "--snapshot", str(self.write_snapshot(partial)), "--out-dir", str(self.workspace / "b"))
        self.assertEqual(1, incomplete.returncode)
        self.assertIn(b"refuses partial data", incomplete.stderr)
        self.assertFalse((self.workspace / "b" / "triage.json").exists())

    def test_selftest_passes_and_detects_a_broken_benchmark(self) -> None:
        passed = self.run_cli("selftest", "--format", "json")
        self.assertEqual(0, passed.returncode, passed.stdout.decode() + passed.stderr.decode())
        fixture = self.workspace / "fixture"
        shutil.copytree(GOLDEN_DIR, fixture)
        expectations = json.loads((fixture / "expectations.json").read_text(encoding="utf-8"))
        expectations["variants"][0]["cases"]["ENG-704"]["tier"] = 1
        (fixture / "expectations.json").write_text(json.dumps(expectations), encoding="utf-8")
        failed = self.run_cli("selftest", "--fixture-dir", str(fixture), "--format", "json")
        self.assertEqual(4, failed.returncode)
        self.assertIn("no-decisions:ENG-704: tier 2 != 1", json.loads(failed.stdout)["mismatches"])


class CliInProcessTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name)
        self.state = self.base / "state"
        self.canvases = self.base / "canvases"

    def invoke(self, *arguments: str, transport=None, environ=None) -> tuple[int, str, str]:
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = main(list(arguments), transport=transport, environ=CREDENTIALS_ENV if environ is None else environ, sleep=lambda _: None)
        return code, stdout.getvalue(), stderr.getvalue()

    def live_run(self, run_id: str = "live-1", jira: FakeJira | None = None, *extra: str) -> tuple[int, str, str]:
        return self.invoke(
            "run", "--state-dir", str(self.state), "--as-of", AS_OF_TEXT, "--run-id", run_id,
            "--canvas-dir", str(self.canvases), "--format", "json", *extra,
            transport=jira or FakeJira(load_golden_snapshot()),
        )

    def test_live_run_against_fake_jira_reproduces_the_golden_benchmark(self) -> None:
        code, stdout, stderr = self.live_run()
        self.assertEqual(0, code, stderr)
        summary = json.loads(stdout)
        run_dir = self.state / "runs" / "live-1"
        self.assertEqual(_golden_teams(), (run_dir / "teams.txt").read_text(encoding="utf-8"))
        self.assertTrue((run_dir / "snapshot.json").is_file())
        self.assertTrue(any((run_dir / "raw").iterdir()))
        self.assertEqual("live-1", (self.state / "runs" / "latest.txt").read_text(encoding="utf-8").strip())
        self.assertLess(summary["requests"], 60)
        snapshot = json.loads((run_dir / "snapshot.json").read_text(encoding="utf-8"))
        self.assertEqual("rest", snapshot["source"])
        self.assertEqual(["Q1", "Q2.1", "Q3", "Q4", "Q5", "Q6.1", "Q7.1", "Q4.2", "Q8", "Q9"], [q["id"] for q in snapshot["queries"]])
        self.assertIn("PLAT-7741", snapshot["comments"])
        self.assertNotIn("runner@example.test", (run_dir / "snapshot.json").read_text(encoding="utf-8"))

    def test_run_without_credentials_exits_two(self) -> None:
        code, _, stderr = self.invoke("run", "--state-dir", str(self.state), environ={})
        self.assertEqual(2, code)
        for name in ("ATLASSIAN_SITE", "ATLASSIAN_EMAIL", "ATLASSIAN_API_TOKEN"):
            self.assertIn(name, stderr)

    def test_incomplete_pagination_exits_one_and_renders_nothing(self) -> None:
        code, _, stderr = self.live_run("broken", FakeJira(load_golden_snapshot(), page_size=2, repeat_token=True))
        self.assertEqual(1, code)
        self.assertIn("did not finish paging", stderr)
        self.assertFalse((self.state / "runs" / "broken" / "triage.json").exists())
        self.assertFalse((self.state / "runs" / "latest.txt").exists())

    def test_request_budget_exits_one(self) -> None:
        code, _, stderr = self.live_run("budget", None, "--max-requests", "3")
        self.assertEqual(1, code)
        self.assertIn("request budget of 3", stderr)

    def test_a_held_lock_blocks_a_second_run(self) -> None:
        lock = self.state / "state" / "run.lock"
        lock.parent.mkdir(parents=True)
        lock.write_text("{}", encoding="utf-8")
        code, _, stderr = self.live_run("locked")
        self.assertEqual(1, code)
        self.assertIn("another eng-uat-triage run", stderr)

    def test_replay_never_opens_a_network_connection(self) -> None:
        self.assertEqual(0, self.live_run()[0])

        def forbidden(*_args, **_kwargs):
            raise AssertionError("replay opened a network connection")

        with mock.patch.object(socket.socket, "connect", forbidden), mock.patch.object(urllib.request, "urlopen", forbidden):
            code, stdout, stderr = self.invoke(
                "replay", "--state-dir", str(self.state), "--run-id", "replay-1", "--teams-section", "close", "--format", "json",
                environ={},
            )
        self.assertEqual(0, code, stderr)
        replay_dir = self.state / "runs" / "replay-1"
        self.assertEqual({"replayed_from": "live-1", "snapshot_run": "live-1"}, json.loads((replay_dir / "source.json").read_text(encoding="utf-8")))
        teams = (replay_dir / "teams.txt").read_text(encoding="utf-8")
        self.assertIn("READY TO CLOSE", teams)
        self.assertNotIn("WAITING ON QA", teams)
        self.assertEqual("replay-1", json.loads(stdout)["run_id"])

    def test_record_decision_binds_the_fingerprint_and_replay_applies_it(self) -> None:
        self.assertEqual(0, self.live_run()[0])
        code, stdout, stderr = self.invoke(
            "record-decision", "--state-dir", str(self.state), "--key", "ENG-704", "--decision", "close",
            "--by", "UAT/ENG lead", "--at", "2026-09-23", "--rationale", "Lead approved the close", "--format", "json",
        )
        self.assertEqual(0, code, stderr)
        entry = json.loads(stdout)["entry"]
        self.assertRegex(entry["fingerprint"], r"^[0-9a-f]{64}$")
        code, stdout, _ = self.invoke("replay", "--state-dir", str(self.state), "--run-id", "replay-2", "--format", "json", environ={})
        self.assertEqual(0, code)
        self.assertIn("ENG-704", json.loads(stdout)["needs_decision"])
        report = json.loads((self.state / "runs" / "replay-2" / "triage.json").read_text(encoding="utf-8"))
        eng_704 = next(item for item in report["escalations"] if item["key"] == "ENG-704")
        self.assertEqual("contradicted", eng_704["decision"]["effect"])

    def test_record_decision_rejects_bad_input(self) -> None:
        base = ("record-decision", "--state-dir", str(self.state), "--key", "ENG-704", "--by", "Lead", "--rationale", "why")
        self.assertEqual(2, self.invoke(*base, "--decision", "maybe", "--at", "2026-09-23")[0])
        self.assertEqual(2, self.invoke(*base, "--decision", "close", "--at", "Sept 23")[0])
        self.assertFalse((self.state / "state" / "decisions.jsonl").exists())

    def test_diff_between_runs(self) -> None:
        self.assertEqual(0, self.live_run()[0])
        self.invoke(
            "record-decision", "--state-dir", str(self.state), "--key", "ENG-790", "--decision", "close",
            "--by", "Support Lead B", "--at", "2026-09-23", "--rationale", "Confirmed live at RRAN0387",
        )
        self.assertEqual(0, self.invoke("replay", "--state-dir", str(self.state), "--run-id", "replay-3", environ={})[0])
        code, stdout, _ = self.invoke("diff", "--state-dir", str(self.state), "--from", "live-1", "--format", "json", environ={})
        self.assertEqual(0, code)
        payload = json.loads(stdout)
        self.assertEqual(("live-1", "replay-3"), (payload["from"], payload["to"]))
        self.assertEqual(
            [{"after": None, "before": "escalation owner confirms the close", "field": "next_gate", "key": "ENG-790"}],
            payload["changes"]["changed"],
        )
        text_code, text, _ = self.invoke("diff", "--state-dir", str(self.state), "--from", "live-1", "--to", "replay-3", environ={})
        self.assertEqual(0, text_code)
        self.assertIn("ENG-790 next_gate: escalation owner confirms the close -> None", text)

    def test_doctor_offline_and_live(self) -> None:
        code, stdout, _ = self.invoke("doctor", "--offline", "--state-dir", str(self.state), "--format", "json", environ={})
        self.assertEqual(0, code)
        statuses = {item["name"]: item["status"] for item in json.loads(stdout)["checks"]}
        self.assertEqual("warn", statuses["credentials"])
        missing, _, _ = self.invoke("doctor", "--state-dir", str(self.state), environ={})
        self.assertEqual(2, missing)
        live, stdout, stderr = self.invoke("doctor", "--state-dir", str(self.state), "--format", "json", transport=FakeJira(load_golden_snapshot()))
        self.assertEqual(0, live, stdout + stderr)
        checks = {item["name"]: item for item in json.loads(stdout)["checks"]}
        self.assertEqual("ok", checks["auth"]["status"])
        self.assertEqual("ok", checks["statuses"]["status"])
        self.assertNotIn(CREDENTIALS_ENV["ATLASSIAN_API_TOKEN"], stdout)


if __name__ == "__main__":
    unittest.main()
