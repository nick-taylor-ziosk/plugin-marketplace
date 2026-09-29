from __future__ import annotations

import hashlib
import tempfile
import unittest
import zipfile
from dataclasses import replace
from pathlib import Path

from support import test_config

from repro_env.device import PackageInfo
from repro_env.errors import HelpersError
from repro_env.helpers import apk_signer_sha256, ensure_helpers, helper_statuses, pkcs7_certificate_sha256

SIGNED_DATA_OID = bytes.fromhex("2a864886f70d010702")
DATA_OID = bytes.fromhex("2a864886f70d010701")


def der(tag: int, content: bytes) -> bytes:
    length = len(content)
    if length < 0x80:
        return bytes([tag, length]) + content
    encoded = length.to_bytes((length.bit_length() + 7) // 8, "big")
    return bytes([tag, 0x80 | len(encoded)]) + encoded + content


def certificate(subject: str, padding: int = 0) -> bytes:
    return der(0x30, der(0x02, b"\x01") + der(0x0C, subject.encode()) + der(0x04, b"\x00" * padding))


def signature_block(cert: bytes) -> bytes:
    signed = der(0x30, der(0x02, b"\x01") + der(0x31, b"") + der(0x30, der(0x06, DATA_OID)) + der(0xA0, cert) + der(0x31, b""))
    return der(0x30, der(0x06, SIGNED_DATA_OID) + der(0xA0, signed))


def apk(path: Path, cert: bytes) -> Path:
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("AndroidManifest.xml", b"\x03\x00")
        archive.writestr("META-INF/CERT.RSA", signature_block(cert))
    return path


class SignerTests(unittest.TestCase):
    def test_first_certificate_hash_short_and_long_form_lengths(self) -> None:
        for padding in (0, 400):
            with self.subTest(padding=padding):
                cert = certificate("CN=Ziosk", padding)
                self.assertEqual(hashlib.sha256(cert).hexdigest(), pkcs7_certificate_sha256(signature_block(cert)))

    def test_apk_without_v1_signature_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "unsigned.apk"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("AndroidManifest.xml", b"")
            with self.assertRaisesRegex(HelpersError, "no v1"):
                apk_signer_sha256(path)


class FakeHelperDevice:
    def __init__(self, packages: dict[str, PackageInfo]) -> None:
        self.packages = packages
        self.installed: list[str] = []

    def package_info(self, package: str) -> PackageInfo | None:
        return self.packages.get(package)

    def install(self, apk_path: Path) -> str:
        self.installed.append(apk_path.name)
        package = {
            "io.appium.uiautomator2.server-signed-10_3_3_267.apk": ("io.appium.uiautomator2.server", "10.3.3"),
            "io.appium.uiautomator2.server.test-signed-_.apk": ("io.appium.uiautomator2.server.test", None),
            "io.appium.settings-signed-8_0_1_183.apk": ("io.appium.settings", "8.0.1"),
        }[apk_path.name]
        self.packages[package[0]] = PackageInfo(package[0], package[1], 1, "64e3cbb6")
        return "Success"


ZAPP = PackageInfo("com.ttm.zapp", "7.2.32.62", 7023262, "64e3cbb6")
ALL_HELPERS = {
    "com.ttm.zapp": ZAPP,
    "io.appium.uiautomator2.server": PackageInfo("io.appium.uiautomator2.server", "10.3.3", 267, "64e3cbb6"),
    "io.appium.uiautomator2.server.test": PackageInfo("io.appium.uiautomator2.server.test", None, 0, "64e3cbb6"),
    "io.appium.settings": PackageInfo("io.appium.settings", "8.0.1", 183, "64e3cbb6"),
}


class EnsureHelpersTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.folder = Path(self.temporary.name)
        self.cert = certificate("CN=Ziosk")
        self.config = replace(test_config(), helper_signer_sha256=hashlib.sha256(self.cert).hexdigest())

    def test_present_helpers_install_nothing(self) -> None:
        device = FakeHelperDevice(dict(ALL_HELPERS))
        self.assertEqual("present", ensure_helpers(device, self.config, None)["helpers"])
        self.assertEqual([], device.installed)

    def test_helper_signed_by_another_key_counts_as_missing(self) -> None:
        packages = dict(ALL_HELPERS)
        packages["io.appium.settings"] = PackageInfo("io.appium.settings", "8.0.1", 183, "deadbeef")
        statuses = {status.package: status.ok for status in helper_statuses(FakeHelperDevice(packages), self.config)}
        self.assertFalse(statuses["io.appium.settings"])

    def test_missing_helpers_without_a_source_fail_with_guidance(self) -> None:
        with self.assertRaisesRegex(HelpersError, "--helpers"):
            ensure_helpers(FakeHelperDevice({"com.ttm.zapp": ZAPP}), self.config, None)

    def test_only_missing_helpers_are_installed_from_a_verified_source(self) -> None:
        packages = dict(ALL_HELPERS)
        del packages["io.appium.settings"]
        apk(self.folder / "io.appium.settings-signed-8_0_1_183.apk", self.cert)
        device = FakeHelperDevice(packages)
        result = ensure_helpers(device, self.config, self.folder)
        self.assertEqual(["io.appium.settings-signed-8_0_1_183.apk"], device.installed)
        self.assertEqual("installed", result["helpers"])

    def test_wrongly_signed_apk_is_never_installed(self) -> None:
        packages = dict(ALL_HELPERS)
        del packages["io.appium.settings"]
        apk(self.folder / "io.appium.settings-signed-8_0_1_183.apk", certificate("CN=Someone Else"))
        device = FakeHelperDevice(packages)
        with self.assertRaisesRegex(HelpersError, "refusing to install"):
            ensure_helpers(device, self.config, self.folder)
        self.assertEqual([], device.installed)


if __name__ == "__main__":
    unittest.main()
