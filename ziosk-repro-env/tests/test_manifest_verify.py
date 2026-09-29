from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from support import build_manifest_db, jetstream_hash_of

from repro_env.errors import VerifyError
from repro_env.manifest import load_manifest
from repro_env.verify import verify_tree
from repro_env.versions import manifest_versions, site_versions

CURRENT = "6867f990-b331-11f1-a58f-ac1e03310009"
OLDER = "0e736810-9ad2-11f1-9225-ac1e02450014"


class ManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name)

    def db(self, rows: list[dict]) -> Path:
        return build_manifest_db(self.base / "ManifestModel.db", rows)

    def test_only_the_requested_manifest_is_read(self) -> None:
        manifest = load_manifest(
            self.db([
                {"manifest_file_id": CURRENT, "package_name": "Layout", "file_name": "Layout.xml", "file_path": "content/dynamicui/gui3D", "file_hash": "$sha256$a"},
                {"manifest_file_id": OLDER, "package_name": "Layout", "file_name": "Old.xml", "file_path": "content/dynamicui/gui3D", "file_hash": "$sha256$b"},
            ]),
            CURRENT,
        )
        self.assertEqual(["content/dynamicui/gui3D/Layout.xml"], [entry.path for entry in manifest.files])

    def test_unpathed_rows_and_chunks_are_not_content(self) -> None:
        manifest = load_manifest(
            self.db([
                {"manifest_file_id": CURRENT, "package_type": "App_Android", "package_name": "zApp", "package_ver": "7.2.32+62", "file_type": "APK", "file_name": "zApp.apk", "file_path": ""},
                {"manifest_file_id": CURRENT, "package_name": "Big", "file_name": "part", "file_path": "content/big", "file_is_chunk": 1},
                {"manifest_file_id": CURRENT, "package_name": "Cfg", "file_name": "a.json", "file_path": "content/Common", "file_hash": "$sha256$x"},
            ]),
            CURRENT,
        )
        self.assertEqual(1, len(manifest.files))
        self.assertEqual(2, manifest.unpathed_rows)
        self.assertEqual({"zApp": "7.2.32.62"}, manifest_versions(manifest))

    def test_folder_named_like_a_file_keeps_the_file_inside(self) -> None:
        manifest = load_manifest(
            self.db([{"manifest_file_id": CURRENT, "package_name": "Layout", "file_name": "000002.image", "file_path": "content/dynamicui/gui3D/CmsData/000002.image", "file_hash": "$sha256$i"}]),
            CURRENT,
        )
        self.assertEqual("content/dynamicui/gui3D/CmsData/000002.image/000002.image", manifest.files[0].path)

    def test_later_package_wins_a_shared_path(self) -> None:
        manifest = load_manifest(
            self.db([
                {"manifest_file_id": CURRENT, "package_name": "TXRHzMini RNGM Stingray Android Resources", "file_name": "SSP_Patt_Config.json", "file_path": "content/Common/Configs", "file_hash": "$sha256$old"},
                {"manifest_file_id": CURRENT, "package_name": "Brand Configuration", "file_name": "SSP_Patt_Config.json", "file_path": "content/Common/Configs", "file_hash": "$sha256$new"},
            ]),
            CURRENT,
        )
        self.assertEqual("$sha256$new", manifest.files[0].file_hash)
        self.assertEqual("Brand Configuration", manifest.overrides[0].winner)

    def test_paths_that_collide_on_windows_fail_closed(self) -> None:
        database = self.db([
            {"manifest_file_id": CURRENT, "package_name": "A", "file_name": "Layout.xml", "file_path": "content/x", "file_hash": "$sha256$1"},
            {"manifest_file_id": CURRENT, "package_name": "B", "file_name": "layout.xml", "file_path": "content/x", "file_hash": "$sha256$2"},
        ])
        with self.assertRaisesRegex(VerifyError, "collide on Windows"):
            load_manifest(database, CURRENT)

    def test_unknown_manifest_fails_closed(self) -> None:
        with self.assertRaisesRegex(VerifyError, "no rows"):
            load_manifest(self.db([{"manifest_file_id": OLDER, "package_name": "A", "file_name": "a", "file_path": "content"}]), CURRENT)


class VerifyTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.base = Path(self.temporary.name)
        self.tree = self.base / "tree"
        (self.tree / "content" / "Common").mkdir(parents=True)
        (self.tree / "settings").mkdir()
        (self.tree / "content" / "Common" / "a.json").write_bytes(b"alpha")
        (self.tree / "content" / "Common" / "b.json").write_bytes(b"tampered")
        (self.tree / "settings" / "Settings_Global.xml").write_bytes(b"<Settings>local table 14</Settings>")
        rows = [
            {"manifest_file_id": CURRENT, "package_name": "Cfg", "file_name": "a.json", "file_path": "content/Common", "file_hash": jetstream_hash_of(b"alpha")},
            {"manifest_file_id": CURRENT, "package_name": "Cfg", "file_name": "b.json", "file_path": "content/Common", "file_hash": jetstream_hash_of(b"bravo")},
            {"manifest_file_id": CURRENT, "package_name": "Cfg", "file_name": "c.json", "file_path": "content/Common", "file_hash": jetstream_hash_of(b"charlie")},
            {"manifest_file_id": CURRENT, "package_name": "Settings", "file_name": "Settings_Global.xml", "file_path": "settings", "file_hash": jetstream_hash_of(b"<Settings>server copy</Settings>")},
        ]
        self.manifest = load_manifest(build_manifest_db(self.base / "ManifestModel.db", rows), CURRENT)

    def test_report_separates_match_mismatch_missing_and_localized(self) -> None:
        report = verify_tree(self.tree, self.manifest, localized_paths={"settings/Settings_Global.xml"})
        self.assertEqual(1, report.matched)
        self.assertEqual(["content/Common/b.json"], report.mismatched)
        self.assertEqual(["content/Common/c.json"], report.missing)
        self.assertEqual(["settings/Settings_Global.xml"], report.localized)
        self.assertFalse(report.ok)

    def test_localized_file_counts_only_when_declared(self) -> None:
        report = verify_tree(self.tree, self.manifest)
        self.assertIn("settings/Settings_Global.xml", report.mismatched)

    def test_complete_tree_is_ok(self) -> None:
        (self.tree / "content" / "Common" / "b.json").write_bytes(b"bravo")
        (self.tree / "content" / "Common" / "c.json").write_bytes(b"charlie")
        report = verify_tree(self.tree, self.manifest, localized_paths={"settings/Settings_Global.xml"})
        self.assertTrue(report.ok)
        self.assertEqual(3, report.matched)


class SiteVersionTests(unittest.TestCase):
    def test_zapp_from_manifest_is_cross_checked_against_install(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            database = build_manifest_db(Path(directory) / "m.db", [
                {"manifest_file_id": CURRENT, "package_type": "App_Android", "package_name": "zApp", "package_ver": "7.2.32+62", "file_type": "APK", "file_name": "zApp.apk", "file_path": ""},
                {"manifest_file_id": CURRENT, "package_name": "Cfg", "file_name": "a", "file_path": "content"},
            ])
            versions = site_versions(load_manifest(database, CURRENT), {"zapp": "7.2.32.47", "rnzapp": "8.0.1.23"})
        self.assertEqual("7.2.32.62", versions["zapp"])
        self.assertEqual("8.0.1.23", versions["rnzapp"])
        self.assertFalse(versions["zapp_matches_install"])


if __name__ == "__main__":
    unittest.main()
