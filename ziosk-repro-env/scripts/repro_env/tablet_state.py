"""Parse the JetStream Agent's selection and sync signals from the sync tablet."""

from __future__ import annotations

import json
import re
from dataclasses import asdict, dataclass, field
from typing import Any

from .device import Device

JETSTREAM = "/data/ziosk/jetstream"
ZIOSK_DB = "/data/ziosk/databases/ziosk.db"
SYNC_STATUS_SQL = "SELECT value FROM shared_memory WHERE name='sync_status';"
_COMPLETED = re.compile(r"^Completed on (\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})$")
_LAB_MODE_DONE = re.compile(r"^\s*\S+\s+(\d{10,})\s*$")
_SITE_CODE = re.compile(r"^\s*([^|]+?)\s*\|")

TRACKED_PACKAGES = {
    "zapp": "com.ttm.zapp",
    "rnzapp": "com.ttm.rnzapp",
    "agent": "com.objectspectrum.Jetstream.Agent",
}


@dataclass(frozen=True)
class Selection:
    site_code: str | None
    site_name: str | None
    site_id: str | None
    group_name: str | None
    group_id: str | None
    center: str | None
    table: str | None
    group_map: dict[str, str] = field(default_factory=dict)

    def matches(self, site_code: str, group_name: str) -> bool:
        return self.site_code == site_code and self.group_name == group_name


@dataclass(frozen=True)
class SyncState:
    status: str | None
    completed_at: str | None
    manifest_current: str | None
    manifest_synced: str | None
    manifest_prior: str | None
    submitted_at_ms: int | None

    @property
    def in_progress(self) -> bool:
        return self.status == "In Progress"

    @property
    def settled(self) -> bool:
        return (
            self.completed_at is not None
            and bool(self.manifest_current)
            and self.manifest_current == self.manifest_synced
        )


@dataclass(frozen=True)
class Snapshot:
    online: bool
    boot_completed: bool
    foreground: str | None
    device_time: str | None
    selection: Selection | None
    sync: SyncState | None
    versions: dict[str, str | None]
    build: str | None

    def to_json(self) -> dict[str, Any]:
        document = asdict(self)
        if self.selection is not None:
            document["selection"].pop("group_map", None)
            document["selection"]["groups"] = sorted(self.selection.group_map)
        return document


def _json_object(text: str | None) -> dict[str, Any]:
    if not text:
        return {}
    try:
        value = json.loads(text)
    except ValueError:
        return {}
    return value if isinstance(value, dict) else {}


def site_code_from_name(site_name: str | None) -> str | None:
    match = _SITE_CODE.match(site_name or "")
    return match.group(1) if match else None


def parse_selection(configuration_text: str | None, settings_global_text: str | None) -> Selection:
    configuration = _json_object(configuration_text)
    settings = _json_object(settings_global_text)
    server = configuration.get("SiteServerInfo") if isinstance(configuration.get("SiteServerInfo"), dict) else {}
    site_name = configuration.get("SiteName") if isinstance(configuration.get("SiteName"), str) else None
    group_map = configuration.get("GroupMap") if isinstance(configuration.get("GroupMap"), dict) else {}
    hostname = server.get("hostname") if isinstance(server.get("hostname"), str) else None
    return Selection(
        site_code=site_code_from_name(site_name) or hostname,
        site_name=site_name,
        site_id=configuration.get("SiteID") if isinstance(configuration.get("SiteID"), str) else None,
        group_name=settings.get("groupName") if isinstance(settings.get("groupName"), str) else None,
        group_id=str(settings["group"]) if settings.get("group") is not None else None,
        center=str(settings["center"]) if settings.get("center") is not None else None,
        table=str(settings["table"]) if settings.get("table") is not None else None,
        group_map={str(name): str(value) for name, value in group_map.items()},
    )


def parse_sync_status(text: str | None) -> tuple[str | None, str | None]:
    status = (text or "").strip() or None
    match = _COMPLETED.match(status or "")
    return status, match.group(1) if match else None


def parse_lab_mode_done(text: str | None) -> int | None:
    match = _LAB_MODE_DONE.match(text or "")
    return int(match.group(1)) if match else None


def _manifest_id(text: str | None) -> str | None:
    value = (text or "").strip()
    return value or None


def read_sync_state(device: Device) -> SyncState:
    status, completed_at = parse_sync_status(device.sqlite_scalar(ZIOSK_DB, SYNC_STATUS_SQL))
    return SyncState(
        status=status,
        completed_at=completed_at,
        manifest_current=_manifest_id(device.read_text(f"{JETSTREAM}/manifest.current.data")),
        manifest_synced=_manifest_id(device.read_text(f"{JETSTREAM}/sync.data")),
        manifest_prior=_manifest_id(device.read_text(f"{JETSTREAM}/manifest.prior.data")),
        submitted_at_ms=parse_lab_mode_done(device.read_text(f"{JETSTREAM}/lab_mode_done.data")),
    )


def read_selection(device: Device) -> Selection:
    return parse_selection(
        device.read_text(f"{JETSTREAM}/configuration.data"),
        device.read_text(f"{JETSTREAM}/settings_global.data"),
    )


def read_versions(device: Device) -> dict[str, str | None]:
    versions: dict[str, str | None] = {}
    for name, package in TRACKED_PACKAGES.items():
        info = device.package_info(package)
        versions[name] = info.version_name if info else None
    return versions


def read_snapshot(device: Device, *, with_versions: bool = True) -> Snapshot:
    if device.state() != "device":
        return Snapshot(False, False, None, None, None, None, {}, None)
    booted = device.boot_completed()
    if not booted:
        return Snapshot(True, False, None, None, None, None, {}, None)
    return Snapshot(
        online=True,
        boot_completed=True,
        foreground=device.foreground(),
        device_time=device.device_time(),
        selection=read_selection(device),
        sync=read_sync_state(device),
        versions=read_versions(device) if with_versions else {},
        build=device.getprop("ro.build.display.id") if with_versions else None,
    )
