"""Stream the default content set off the sync tablet into a staging folder."""

from __future__ import annotations

import shlex
import shutil
import tarfile
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath
from typing import IO, Any

from .config import TabletConfig
from .device import Device

ZIOSK_ROOT = "/data/ziosk"
JETSTREAM_ROOT = f"{ZIOSK_ROOT}/jetstream"


@dataclass
class PullReport:
    members: list[str]
    files: int = 0
    bytes: int = 0
    hardlinks: int = 0
    skipped: list[str] = field(default_factory=list)
    failed: list[str] = field(default_factory=list)

    def to_json(self, *, limit: int = 20) -> dict[str, Any]:
        return {
            "members": self.members,
            "files": self.files,
            "bytes": self.bytes,
            "hardlinks": self.hardlinks,
            "skipped_count": len(self.skipped),
            "failed_count": len(self.failed),
            "skipped": self.skipped[:limit],
            "failed": self.failed[:limit],
        }


def plan_members(device: Device, config: TabletConfig) -> list[str]:
    members = [tree for tree in config.pull_trees if device.exists(f"{ZIOSK_ROOT}/{tree}")]
    for path in device.list_files(JETSTREAM_ROOT, max_depth=1):
        name = path.rsplit("/", 1)[-1]
        if name.endswith(config.jetstream_root_suffixes):
            members.append(f"jetstream/{name}")
    return members


def tar_command(members: list[str]) -> str:
    return f"cd {ZIOSK_ROOT} && tar -chf - " + " ".join(shlex.quote(member) for member in members)


def safe_relative(name: str) -> str | None:
    while name.startswith("./"):
        name = name[2:]
    name = name.rstrip("/")
    if not name or name.startswith("/") or any(part in ("", ".", "..") for part in name.split("/")):
        return None
    return PurePosixPath(name).as_posix()


def extract_stream(stream: IO[bytes], destination: Path, report: PullReport) -> PullReport:
    destination.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=stream, mode="r|") as archive:
        for member in archive:
            relative = safe_relative(member.name)
            if relative is None:
                report.skipped.append(member.name)
                continue
            target = destination.joinpath(*relative.split("/"))
            try:
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif member.isreg():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    source = archive.extractfile(member)
                    with target.open("wb") as sink:
                        shutil.copyfileobj(source, sink, 1024 * 1024)
                    report.files += 1
                    report.bytes += member.size
                elif member.islnk():
                    linked = safe_relative(member.linkname)
                    origin = destination.joinpath(*linked.split("/")) if linked else None
                    if origin is None or not origin.is_file():
                        report.failed.append(relative)
                        continue
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(origin, target)
                    report.files += 1
                    report.hardlinks += 1
                    report.bytes += origin.stat().st_size
                else:
                    report.skipped.append(relative)
            except OSError:
                report.failed.append(relative)
    return report


def pull_to_staging(device: Device, members: list[str], staging: Path) -> PullReport:
    report = PullReport(members=list(members))
    with device.stream_protected(tar_command(members)) as stream:
        extract_stream(stream, staging, report)
    return report
