from __future__ import annotations

import json
import os
import socket
import tempfile
import unittest
from dataclasses import replace
from pathlib import Path

from support import FakeClock

from repro_env.decide import AWAIT_SYNC, CACHED, PULL, SELECT, WAIT_ONLINE, decide, sync_baseline_of
from repro_env.errors import BusyError
from repro_env.jobs import JobStore
from repro_env.locks import TabletLock
from repro_env.tablet_state import Selection, Snapshot, SyncState

CURRENT = "6867f990-b331-11f1-a58f-ac1e03310009"
PRIOR = "0e736810-9ad2-11f1-9225-ac1e02450014"
ON_REQUEST = Selection("TXRHLAB9090", "TXRHLAB9090 | TXRHLAB 9090", "site", "Dining_zMini_UAT", "8646022841", "1", "14")
ELSEWHERE = Selection("TXRH0073", "TXRH0073 | Knoxville 73", "other", "Dining_ZMini", "8643941406", "1", "14")
SETTLED = SyncState("Completed on 2026-09-29 13:53:34", "2026-09-29 13:53:34", CURRENT, CURRENT, PRIOR, 1790703983659)
SYNCING = SyncState("In Progress", None, CURRENT, PRIOR, PRIOR, 1790703983659)


def snapshot(selection: Selection = ON_REQUEST, sync: SyncState = SETTLED, online: bool = True) -> Snapshot:
    return Snapshot(online, online, "com.ttm.zapp/com.ttm.zapp.ZActivity", "2026-09-29 13:58:25", selection, sync, {}, None)


def step(shot: Snapshot, *, cached=frozenset(), fresh=None, baseline=None) -> str:
    return decide("TXRHLAB9090", "Dining_zMini_UAT", shot, cached_manifests=cached,
                  fresh_cached_manifest=fresh, sync_baseline=baseline).step


class DecideTests(unittest.TestCase):
    def test_offline_or_booting_waits(self) -> None:
        self.assertEqual(WAIT_ONLINE, step(snapshot(online=False)))

    def test_other_selection_switches_unless_a_fresh_entry_exists(self) -> None:
        self.assertEqual(SELECT, step(snapshot(ELSEWHERE)))
        self.assertEqual(CACHED, step(snapshot(ELSEWHERE), fresh=CURRENT))

    def test_in_progress_or_unsettled_sync_waits(self) -> None:
        self.assertEqual(AWAIT_SYNC, step(snapshot(sync=SYNCING)))
        self.assertEqual(AWAIT_SYNC, step(snapshot(sync=replace(SETTLED, manifest_synced=PRIOR))))

    def test_sync_unchanged_since_submit_waits(self) -> None:
        self.assertEqual(AWAIT_SYNC, step(snapshot(), baseline=sync_baseline_of(SETTLED)))

    def test_new_completion_after_submit_pulls_even_when_the_tablet_changed_timezone(self) -> None:
        earlier_zone = replace(SETTLED, completed_at="2026-09-29 15:53:34", manifest_synced=PRIOR)
        self.assertEqual(PULL, step(snapshot(), baseline=sync_baseline_of(earlier_zone)))
        later_zone = replace(SETTLED, completed_at="2026-09-29 11:53:34")
        self.assertEqual(PULL, step(snapshot(sync=later_zone), baseline=sync_baseline_of(SETTLED)))

    def test_synced_manifest_already_in_depot_is_cached(self) -> None:
        self.assertEqual(CACHED, step(snapshot(), cached=frozenset({CURRENT})))
        self.assertEqual(PULL, step(snapshot(), cached=frozenset({PRIOR})))


class LockTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)

    def lock(self, alive=lambda pid: True, clock=None) -> TabletLock:
        clock = clock or FakeClock()
        return TabletLock(self.directory, "544741BE82F7", owner={"job_id": "j"}, alive=alive, clock=clock, sleep=clock.sleep)

    def test_second_holder_is_busy_and_release_frees_it(self) -> None:
        first = self.lock().acquire()
        with self.assertRaises(BusyError):
            self.lock().acquire()
        first.release()
        self.lock().acquire().release()

    def test_waiting_gives_up_at_the_deadline(self) -> None:
        self.lock().acquire()
        clock = FakeClock()
        with self.assertRaises(BusyError):
            self.lock(clock=clock).acquire(wait_seconds=30, poll_seconds=10)
        self.assertGreaterEqual(clock.now, 30)

    def test_lock_of_a_dead_process_on_this_host_is_taken_over(self) -> None:
        path = self.directory / "544741BE82F7.lock"
        path.write_text(json.dumps({"pid": 999999, "host": socket.gethostname()}), encoding="utf-8")
        taken = self.lock(alive=lambda pid: False).acquire()
        self.assertEqual(os.getpid(), json.loads(path.read_text(encoding="utf-8"))["pid"])
        taken.release()
        self.assertFalse(path.exists())

    def test_lock_from_another_host_is_respected(self) -> None:
        (self.directory / "544741BE82F7.lock").write_text(json.dumps({"pid": 1, "host": "elsewhere"}), encoding="utf-8")
        with self.assertRaises(BusyError):
            self.lock(alive=lambda pid: False).acquire()


class JobStoreTests(unittest.TestCase):
    def test_open_job_for_the_same_request_is_resumed(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            store = JobStore(Path(directory))
            job = store.new("TXRHLAB9090", "Dining_zMini_UAT")
            job.previous_selection = {"site_code": "TXRH0073"}
            job.sync_baseline = {"completed_at": None, "manifest_synced": PRIOR}
            job.record("submitted")
            store.save(job)
            resumed = store.latest_open("TXRHLAB9090", "Dining_zMini_UAT")
            self.assertEqual(job.job_id, resumed.job_id)
            self.assertEqual(job.sync_baseline, resumed.sync_baseline)
            resumed.final_state = "ready"
            store.save(resumed)
            self.assertIsNone(store.latest_open("TXRHLAB9090", "Dining_zMini_UAT"))
            self.assertIsNone(store.latest_open("TXRHLAB9090", "TOGO_ZMini"))


if __name__ == "__main__":
    unittest.main()
