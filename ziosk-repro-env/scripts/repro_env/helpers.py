"""Ziosk-signed Appium helper APKs and the Agent UI bundle guard, both checked before any form step."""

from __future__ import annotations

import fnmatch
import hashlib
import tempfile
import zipfile
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterator

from .config import HelperSpec, TabletConfig
from .device import Device
from .errors import AgentUiChangedError, HelpersError

DER_SEQUENCE = 0x30
DER_CONTEXT_0 = 0xA0
SIGNATURE_BLOCK_SUFFIXES = (".RSA", ".DSA", ".EC")


def _der_header(data: bytes, offset: int) -> tuple[int, int, int]:
    tag, first = data[offset], data[offset + 1]
    if first < 0x80:
        return tag, 2, first
    count = first & 0x7F
    return tag, 2 + count, int.from_bytes(data[offset + 2 : offset + 2 + count], "big")


def _children(data: bytes, start: int, end: int) -> Iterator[tuple[int, int, int, int]]:
    offset = start
    while offset < end:
        tag, header, length = _der_header(data, offset)
        yield tag, offset, offset + header, offset + header + length
        offset += header + length


def pkcs7_certificate_sha256(block: bytes) -> str:
    """SHA-256 of the first certificate in a PKCS#7 SignedData (the JAR v1 signature block)."""

    tag, header, length = _der_header(block, 0)
    if tag != DER_SEQUENCE:
        raise HelpersError("signature block is not a DER SEQUENCE")
    explicit = next((item for item in _children(block, header, header + length) if item[0] == DER_CONTEXT_0), None)
    if explicit is None:
        raise HelpersError("signature block has no SignedData content")
    _, _, signed_value, signed_end = next(_children(block, explicit[2], explicit[3]))
    for tag, _, value, end in _children(block, signed_value, signed_end):
        if tag == DER_CONTEXT_0:
            _, cert_start, _, cert_end = next(_children(block, value, end))
            return hashlib.sha256(block[cert_start:cert_end]).hexdigest()
    raise HelpersError("signature block has no certificates")


def apk_signer_sha256(apk: Path) -> str:
    with zipfile.ZipFile(apk) as archive:
        blocks = sorted(
            name for name in archive.namelist()
            if name.upper().startswith("META-INF/") and name.upper().endswith(SIGNATURE_BLOCK_SUFFIXES)
        )
        if not blocks:
            raise HelpersError(f"{apk.name} has no v1 (JAR) signature block")
        return pkcs7_certificate_sha256(archive.read(blocks[0]))


@dataclass(frozen=True)
class HelperStatus:
    package: str
    expected_version: str | None
    installed_version: str | None
    installed: bool
    same_signer_as_zapp: bool

    @property
    def ok(self) -> bool:
        version_ok = self.expected_version is None or self.installed_version == self.expected_version
        return self.installed and version_ok and self.same_signer_as_zapp


def helper_statuses(device: Device, config: TabletConfig) -> list[HelperStatus]:
    signer = device.package_info(config.signer_package)
    if signer is None or not signer.signatures:
        raise HelpersError(f"{config.signer_package} is not installed; cannot compare helper signers")
    statuses = []
    for spec in config.helpers:
        info = device.package_info(spec.package)
        statuses.append(
            HelperStatus(
                package=spec.package,
                expected_version=spec.version_name,
                installed_version=info.version_name if info else None,
                installed=info is not None,
                same_signer_as_zapp=bool(info and info.signatures == signer.signatures),
            )
        )
    return statuses


def _find_apk(folder: Path, spec: HelperSpec) -> Path:
    matches = sorted(path for path in folder.rglob("*.apk") if fnmatch.fnmatch(path.name, spec.apk_pattern))
    if len(matches) != 1:
        raise HelpersError(f"expected one APK matching {spec.apk_pattern} in {folder}, found {len(matches)}")
    return matches[0]


def ensure_helpers(device: Device, config: TabletConfig, source: Path | None) -> dict[str, Any]:
    before = helper_statuses(device, config)
    pending = [status for status in before if not status.ok]
    if not pending:
        return {"helpers": "present", "statuses": [asdict(status) for status in before]}
    if source is None:
        raise HelpersError(
            "signed Appium helpers are missing or mismatched; rerun with --helpers <zip or folder of Ziosk-signed APKs>",
            statuses=[asdict(status) for status in before],
        )
    with tempfile.TemporaryDirectory() as scratch:
        folder = source
        if source.is_file():
            with zipfile.ZipFile(source) as archive:
                archive.extractall(scratch)
            folder = Path(scratch)
        specs = {spec.package: spec for spec in config.helpers}
        installed = []
        for status in pending:
            apk = _find_apk(folder, specs[status.package])
            signer = apk_signer_sha256(apk)
            if signer != config.helper_signer_sha256:
                raise HelpersError(f"{apk.name} is signed by {signer}, not the Ziosk certificate; refusing to install")
            device.install(apk)
            installed.append(status.package)
    after = helper_statuses(device, config)
    if not all(status.ok for status in after):
        raise HelpersError("helpers still missing or mismatched after install", statuses=[asdict(s) for s in after])
    return {"helpers": "installed", "installed": installed, "statuses": [asdict(status) for status in after]}


def check_agent_ui(device: Device, config: TabletConfig, cache_dir: Path) -> dict[str, Any]:
    info = device.package_info(config.agent_package)
    remote = device.package_path(config.agent_package)
    if info is None or remote is None:
        raise AgentUiChangedError(f"{config.agent_package} is not installed")
    cached = cache_dir / f"agent-{info.version_code}.apk"
    if not cached.is_file():
        device.pull_file(remote, cached)
    with zipfile.ZipFile(cached) as archive:
        present = config.ui_bundle in archive.namelist()
    if not present:
        raise AgentUiChangedError(
            f"JetStream Agent {info.version_name} no longer ships {config.ui_bundle}; the Lab Mode form driver needs review",
            agent_version=info.version_name,
        )
    return {"agent_version": info.version_name, "agent_version_code": info.version_code, "ui_bundle": config.ui_bundle}
