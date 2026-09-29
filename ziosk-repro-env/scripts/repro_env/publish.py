"""Immutable depot entries: naming, cache lookup, and atomic publish with provenance."""

from __future__ import annotations

import os
import re
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .errors import UsageError, VerifyError
from .serialization import read_json, write_json_atomic

PROVENANCE_FILE = "sync-provenance.json"
PROVENANCE_SCHEMA = "ziosk-repro-env/sync-provenance/v1"
STAGING_DIR = ".repro-env-staging"
_UNSAFE = re.compile(r"[^A-Za-z0-9_.-]+")


@dataclass(frozen=True)
class DepotEntry:
    name: str
    path: Path
    provenance: dict[str, Any]

    @property
    def manifest_id(self) -> str | None:
        return (self.provenance.get("sync") or {}).get("manifest_id")

    @property
    def created_at(self) -> str:
        return str(self.provenance.get("created_at") or "")


def entry_name(prefix: str, site_code: str, group_name: str, manifest_id: str) -> str:
    parts = (prefix, site_code, group_name, manifest_id.split("-")[0])
    return "_".join(_UNSAFE.sub("-", part).strip("-") for part in parts)


def staging_dir(depot_root: Path, job_id: str) -> Path:
    return depot_root / STAGING_DIR / job_id


def read_entry(path: Path) -> DepotEntry | None:
    provenance_path = path / PROVENANCE_FILE
    if not provenance_path.is_file():
        return None
    try:
        provenance = read_json(provenance_path)
    except UsageError:
        return None
    if not isinstance(provenance, dict) or provenance.get("schema") != PROVENANCE_SCHEMA:
        return None
    if not (provenance.get("verify") or {}).get("ok"):
        return None
    return DepotEntry(path.name, path, provenance)


def find_entries(depot_root: Path, *, site_code: str, group_name: str, manifest_id: str | None = None) -> list[DepotEntry]:
    if not depot_root.is_dir():
        return []
    matches = []
    for child in depot_root.iterdir():
        if not child.is_dir() or child.name.startswith("."):
            continue
        entry = read_entry(child)
        if entry is None:
            continue
        selection = entry.provenance.get("selection") or {}
        if selection.get("site_code") != site_code or selection.get("group_name") != group_name:
            continue
        if manifest_id is not None and entry.manifest_id != manifest_id:
            continue
        matches.append(entry)
    return sorted(matches, key=lambda entry: entry.created_at, reverse=True)


def publish(staging: Path, depot_root: Path, name: str, provenance: dict[str, Any]) -> tuple[Path, bool]:
    """Returns (entry path, published_now). An existing verified entry for the same manifest wins."""

    final = depot_root / name
    existing = read_entry(final) if final.exists() else None
    if existing is not None and existing.manifest_id == (provenance.get("sync") or {}).get("manifest_id"):
        shutil.rmtree(staging, ignore_errors=True)
        return final, False
    if final.exists():
        raise VerifyError(f"{final} already exists and is not a verified entry for this manifest; refusing to overwrite")
    write_json_atomic(staging / PROVENANCE_FILE, {**provenance, "schema": PROVENANCE_SCHEMA, "entry": name})
    os.replace(staging, final)
    return final, True


def discard_staging(depot_root: Path, job_id: str) -> None:
    shutil.rmtree(staging_dir(depot_root, job_id), ignore_errors=True)
