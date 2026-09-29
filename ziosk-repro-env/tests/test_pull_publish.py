from __future__ import annotations

import io
import os
import tempfile
import unittest
from pathlib import Path

from support import tar_bytes

from repro_env.errors import VerifyError
from repro_env.publish import (
    PROVENANCE_FILE,
    PROVENANCE_SCHEMA,
    entry_name,
    find_entries,
    publish,
    read_entry,
    staging_dir,
)
from repro_env.pull import PullReport, extract_stream, safe_relative, tar_command

MANIFEST = "6867f990-b331-11f1-a58f-ac1e03310009"


class TarCommandTests(unittest.TestCase):
    def test_members_are_quoted_and_symlinks_followed(self) -> None:
        command = tar_command(["content", "jetstream/audit log.log"])
        self.assertTrue(command.startswith("cd /data/ziosk && tar -chf - "))
        self.assertIn("'jetstream/audit log.log'", command)

    def test_unsafe_names_are_rejected(self) -> None:
        for name in ("/etc/passwd", "../outside", "content/../../x", "", "./"):
            with self.subTest(name=name):
                self.assertIsNone(safe_relative(name))
        self.assertEqual("content/a.json", safe_relative("./content/a.json"))
        self.assertEqual(".hidden/file", safe_relative(".hidden/file"))


class ExtractTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.destination = Path(self.temporary.name) / "staging"

    def extract(self, entries) -> PullReport:
        return extract_stream(io.BytesIO(tar_bytes(entries)), self.destination, PullReport(members=["content"]))

    def test_files_directories_and_hardlinks_become_real_files(self) -> None:
        report = self.extract([
            ("dir", "content", b""),
            ("file", "content/a.json", b"alpha"),
            ("hardlink", "content/copy.json", "content/a.json"),
        ])
        self.assertEqual((2, 1), (report.files, report.hardlinks))
        self.assertEqual(b"alpha", (self.destination / "content" / "copy.json").read_bytes())

    def test_escaping_paths_and_symlinks_are_skipped(self) -> None:
        report = self.extract([
            ("file", "../escape.txt", b"x"),
            ("symlink", "content/link", "/data/ziosk/jetstream/files/x"),
            ("file", "content/ok.txt", b"ok"),
        ])
        self.assertEqual(1, report.files)
        self.assertEqual(["../escape.txt", "content/link"], report.skipped)
        self.assertFalse((self.destination.parent / "escape.txt").exists())

    def test_hardlink_to_a_missing_origin_is_a_failure(self) -> None:
        report = self.extract([("hardlink", "content/copy.json", "content/missing.json")])
        self.assertEqual(["content/copy.json"], report.failed)


class PublishTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.depot = Path(self.temporary.name) / "system_depot"
        self.depot.mkdir()

    def provenance(self, manifest_id: str = MANIFEST, created: str = "2026-09-29T18:05:02Z") -> dict:
        return {
            "created_at": created,
            "selection": {"site_code": "TXRHLAB9090", "group_name": "Dining_zMini_UAT"},
            "sync": {"manifest_id": manifest_id},
            "verify": {"ok": True},
        }

    def staged(self, job: str) -> Path:
        staging = staging_dir(self.depot, job)
        (staging / "content").mkdir(parents=True)
        (staging / "content" / "a.json").write_text("alpha", encoding="utf-8")
        return staging

    def test_entry_names_are_deterministic_and_filesystem_safe(self) -> None:
        self.assertEqual("sync_TXRHLAB9090_Dining_zMini_UAT_6867f990", entry_name("sync", "TXRHLAB9090", "Dining_zMini_UAT", MANIFEST))
        self.assertEqual("sync_A-B_Group-1_0e736810", entry_name("sync", "A/B", "Group 1", "0e736810-9ad2"))

    def test_publish_moves_staging_and_writes_provenance(self) -> None:
        path, published = publish(self.staged("job1"), self.depot, "sync_TXRHLAB9090_Dining_zMini_UAT_6867f990", self.provenance())
        self.assertTrue(published)
        self.assertFalse(staging_dir(self.depot, "job1").exists())
        entry = read_entry(path)
        self.assertEqual(PROVENANCE_SCHEMA, entry.provenance["schema"])
        self.assertEqual(MANIFEST, entry.manifest_id)

    def test_second_publish_of_the_same_manifest_is_cached(self) -> None:
        name = "sync_TXRHLAB9090_Dining_zMini_UAT_6867f990"
        publish(self.staged("job1"), self.depot, name, self.provenance())
        path, published = publish(self.staged("job2"), self.depot, name, self.provenance())
        self.assertFalse(published)
        self.assertFalse(staging_dir(self.depot, "job2").exists())
        self.assertTrue((path / PROVENANCE_FILE).is_file())

    def test_foreign_folder_with_the_entry_name_is_never_overwritten(self) -> None:
        (self.depot / "sync_X").mkdir()
        with self.assertRaisesRegex(VerifyError, "refusing to overwrite"):
            publish(self.staged("job1"), self.depot, "sync_X", self.provenance())

    def test_find_entries_filters_by_request_and_sorts_newest_first(self) -> None:
        publish(self.staged("a"), self.depot, "sync_one", self.provenance("11111111-a", "2026-09-28T10:00:00Z"))
        publish(self.staged("b"), self.depot, "sync_two", self.provenance("22222222-b", "2026-09-29T10:00:00Z"))
        (self.depot / "z_Outback").mkdir()
        entries = find_entries(self.depot, site_code="TXRHLAB9090", group_name="Dining_zMini_UAT")
        self.assertEqual(["sync_two", "sync_one"], [entry.name for entry in entries])
        self.assertEqual([], find_entries(self.depot, site_code="TXRHLAB9090", group_name="TOGO_ZMini"))
        self.assertEqual(["sync_one"], [e.name for e in find_entries(self.depot, site_code="TXRHLAB9090", group_name="Dining_zMini_UAT", manifest_id="11111111-a")])

    def test_unverified_entries_are_invisible(self) -> None:
        path, _ = publish(self.staged("a"), self.depot, "sync_bad", {**self.provenance(), "verify": {"ok": False}})
        self.assertIsNone(read_entry(path))
        os.remove(path / PROVENANCE_FILE)
        self.assertIsNone(read_entry(path))


if __name__ == "__main__":
    unittest.main()
