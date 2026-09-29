from __future__ import annotations

import json
import unittest

from support import SERIAL, FakeRunner, fake_device, fixture_text

from repro_env.device import Device, parse_focus, parse_package_info
from repro_env.errors import WrongDeviceError
from repro_env.tablet_state import (
    parse_lab_mode_done,
    parse_selection,
    parse_sync_status,
    read_snapshot,
    site_code_from_name,
)


class DevicePinningTests(unittest.TestCase):
    def test_any_other_serial_is_refused(self) -> None:
        with self.assertRaises(WrongDeviceError):
            Device("54474155CB49", pinned_serial=SERIAL, su_path="/system/xbin/su")

    def test_every_adb_call_carries_the_pinned_serial(self) -> None:
        runner = FakeRunner().on("get-state", stdout="device\n").on("getprop", stdout="1\n")
        device = fake_device(runner)
        device.state()
        device.boot_completed()
        for argv in runner.calls:
            self.assertEqual(["adb", "-s", SERIAL], argv[:3])

    def test_protected_reads_go_through_su(self) -> None:
        runner = FakeRunner().on("exec-out", "/system/xbin/su", stdout=b"SQLite format 3\x00")
        self.assertTrue(fake_device(runner).read_protected("/data/ziosk/jetstream/ManifestModel.db").startswith(b"SQLite"))
        self.assertEqual(["exec-out", "/system/xbin/su", "0", "cat"], runner.calls[0][3:7])


class DumpsysParsingTests(unittest.TestCase):
    def test_package_version_and_signer(self) -> None:
        info = parse_package_info("com.ttm.zapp", fixture_text("dumpsys-package-zapp.txt"))
        self.assertEqual(("7.2.32.62", 7023262, "64e3cbb6"), (info.version_name, info.version_code, info.signatures))

    def test_missing_package_is_none(self) -> None:
        self.assertIsNone(parse_package_info("io.appium.settings", "Unable to find package: io.appium.settings\n"))

    def test_null_version_name_is_none(self) -> None:
        text = "  Package [io.appium.uiautomator2.server.test] (1):\n    versionCode=0\n    versionName=null\n"
        self.assertIsNone(parse_package_info("io.appium.uiautomator2.server.test", text).version_name)

    def test_focus_component(self) -> None:
        self.assertEqual(
            "com.objectspectrum.Jetstream.Agent/com.objectspectrum.Jetstream.Agent.SettingsWebActivity",
            parse_focus(fixture_text("dumpsys-window.txt")),
        )


class SelectionParsingTests(unittest.TestCase):
    def test_site_comes_from_configuration_and_group_from_settings_global(self) -> None:
        selection = parse_selection(fixture_text("configuration.data"), fixture_text("settings_global.data"))
        self.assertEqual("TXRHLAB9090", selection.site_code)
        self.assertEqual("00000000-0000-4000-8000-000000009090", selection.site_id)
        self.assertEqual(("Dining_zMini_UAT", "8600000011"), (selection.group_name, selection.group_id))
        self.assertTrue(selection.matches("TXRHLAB9090", "Dining_zMini_UAT"))
        self.assertFalse(selection.matches("TXRHLAB9090", "TOGO_ZMini"))

    def test_api_key_is_never_retained(self) -> None:
        selection = parse_selection(fixture_text("configuration.data"), fixture_text("settings_global.data"))
        self.assertNotIn("fixture-not-a-real-key", json.dumps(selection.__dict__))

    def test_unreadable_files_give_an_empty_selection(self) -> None:
        selection = parse_selection(None, "not json")
        self.assertEqual((None, None), (selection.site_code, selection.group_name))

    def test_site_code_falls_back_to_hostname(self) -> None:
        text = json.dumps({"SiteServerInfo": {"hostname": "BBIOBLAB9997"}})
        self.assertEqual("BBIOBLAB9997", parse_selection(text, "{}").site_code)

    def test_site_code_from_label(self) -> None:
        self.assertEqual("BRICLABC00051", site_code_from_name("BRICLABC00051 | BRICLAB 51"))
        self.assertIsNone(site_code_from_name("no separator"))


class SyncSignalTests(unittest.TestCase):
    def test_completed_status_carries_its_device_time(self) -> None:
        self.assertEqual(
            ("Completed on 2026-09-29 13:53:34", "2026-09-29 13:53:34"),
            parse_sync_status("Completed on 2026-09-29 13:53:34\n"),
        )

    def test_in_progress_has_no_completion_time(self) -> None:
        self.assertEqual(("In Progress", None), parse_sync_status("In Progress"))

    def test_lab_mode_done_marker(self) -> None:
        self.assertEqual(1790703983659, parse_lab_mode_done("Setup 1790703983659"))
        self.assertIsNone(parse_lab_mode_done(""))


class SnapshotTests(unittest.TestCase):
    def test_offline_tablet_reads_as_offline_without_further_calls(self) -> None:
        runner = FakeRunner().on("get-state", returncode=1, stderr="error: device not found")
        snapshot = read_snapshot(fake_device(runner))
        self.assertFalse(snapshot.online)
        self.assertEqual(1, len(runner.calls))

    def test_online_snapshot_parses_every_signal(self) -> None:
        runner = (
            FakeRunner()
            .on("get-state", stdout="device")
            .on("sys.boot_completed", stdout="1")
            .on("dumpsys window", stdout=fixture_text("dumpsys-window.txt"))
            .on("date", stdout="2026-09-29 13:58:25\n")
            .on("configuration.data", stdout=fixture_text("configuration.data"))
            .on("settings_global.data", stdout=fixture_text("settings_global.data"))
            .on("sqlite3", stdout="Completed on 2026-09-29 13:53:34\n")
            .on("manifest.current.data", stdout="6867f990-b331-11f1-a58f-ac1e03310009\n")
            .on("sync.data", stdout="6867f990-b331-11f1-a58f-ac1e03310009\n")
            .on("manifest.prior.data", stdout="0e736810-9ad2-11f1-9225-ac1e02450014\n")
            .on("lab_mode_done.data", stdout="Setup 1790703983659")
            .on("dumpsys package", stdout=fixture_text("dumpsys-package-zapp.txt"))
            .on("ro.build.display.id", stdout="Stingray-user 10\n")
        )
        snapshot = read_snapshot(fake_device(runner))
        self.assertTrue(snapshot.sync.settled)
        self.assertFalse(snapshot.sync.in_progress)
        self.assertEqual("TXRHLAB9090", snapshot.selection.site_code)
        self.assertEqual("7.2.32.62", snapshot.versions["zapp"])
        self.assertNotIn("fixture-not-a-real-key", json.dumps(snapshot.to_json()))


if __name__ == "__main__":
    unittest.main()
