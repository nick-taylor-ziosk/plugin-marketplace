"""Immutable snapshot documents: build, merge, validate, save, load, and query."""

from __future__ import annotations

from datetime import datetime
from pathlib import Path
from typing import Any, Iterable, Mapping

from .errors import IncompleteSnapshotError, UsageError
from .keys import sort_keys
from .normalize import parse_datetime
from .schema import validate_document
from .serialization import digest_json, format_datetime, read_json, write_json

SNAPSHOT_SCHEMA_VERSION = 1
SNAPSHOT_SOURCES = ("rest", "fixture", "mcp")


def new_snapshot(*, captured_at: datetime, source: str, site: str | None, redacted: bool = False) -> dict[str, Any]:
    if source not in SNAPSHOT_SOURCES:
        raise UsageError(f"unknown snapshot source {source!r}")
    return {
        "schema_version": SNAPSHOT_SCHEMA_VERSION,
        "captured_at": format_datetime(captured_at),
        "source": source,
        "site": site,
        "redacted": redacted,
        "complete": True,
        "queries": [],
        "issues": {},
        "versions": {},
        "comments": {},
        "unreadable": [],
        "catalog": {},
    }


def add_query(
    snapshot: dict[str, Any],
    *,
    query_id: str,
    purpose: str,
    jql: str | None,
    pages: int,
    complete: bool,
    keys: Iterable[str],
    unconfirmed: Iterable[str] = (),
) -> None:
    snapshot["queries"].append(
        {
            "complete": complete,
            "id": query_id,
            "jql": jql,
            "keys": sort_keys(keys),
            "pages": pages,
            "purpose": purpose,
            "unconfirmed": sort_keys(unconfirmed),
        }
    )
    if not complete:
        snapshot["complete"] = False


def merge_issue(snapshot: dict[str, Any], raw: Mapping[str, Any]) -> None:
    key = raw.get("key")
    if not isinstance(key, str):
        return
    existing = snapshot["issues"].get(key)
    fields = dict(raw.get("fields") or {})
    if existing is None:
        snapshot["issues"][key] = {"fields": fields, "key": key}
        return
    merged = dict(existing.get("fields") or {})
    merged.update({name: value for name, value in fields.items() if value is not None or name not in merged})
    existing["fields"] = merged


def query_keys(snapshot: Mapping[str, Any], query_id: str) -> list[str]:
    keys: set[str] = set()
    for query in snapshot.get("queries") or []:
        identifier = str(query.get("id", ""))
        if identifier == query_id or identifier.startswith(query_id + "."):
            keys.update(query.get("keys") or [])
    return sort_keys(keys)


def incomplete_queries(snapshot: Mapping[str, Any]) -> list[str]:
    return sorted(str(q.get("id")) for q in snapshot.get("queries") or [] if not q.get("complete"))


def require_complete(snapshot: Mapping[str, Any]) -> None:
    incomplete = incomplete_queries(snapshot)
    if incomplete or not snapshot.get("complete", False):
        detail = ", ".join(incomplete) if incomplete else "snapshot marked incomplete"
        raise IncompleteSnapshotError(
            f"snapshot is incomplete ({detail}); classification refuses partial data"
        )


def captured_at(snapshot: Mapping[str, Any]) -> datetime:
    value = parse_datetime(snapshot.get("captured_at"))
    if value is None:
        raise UsageError("snapshot captured_at is missing or invalid")
    return value


def snapshot_digest(snapshot: Mapping[str, Any]) -> str:
    return digest_json(snapshot)


def load_snapshot(path: Path, plugin_root: Path) -> dict[str, Any]:
    value = read_json(path)
    if not isinstance(value, dict):
        raise UsageError(f"{path} must contain a JSON object")
    issues = validate_document(plugin_root, "snapshot", value)
    if issues:
        raise UsageError(f"{path.name} is not a valid snapshot.v1 document: " + "; ".join(issues[:10]))
    return value


def save_snapshot(path: Path, snapshot: Mapping[str, Any]) -> None:
    write_json(path, snapshot, overwrite=False)
