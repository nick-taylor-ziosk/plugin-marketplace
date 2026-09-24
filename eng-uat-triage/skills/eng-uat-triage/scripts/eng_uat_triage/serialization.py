"""Deterministic JSON, text, time, and atomic-write helpers."""

from __future__ import annotations

import dataclasses
import hashlib
import json
import os
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

from .errors import OperationalError, UsageError


def _reject_duplicate_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate object key {key!r}")
        result[key] = value
    return result


def _reject_constant(value: str) -> Any:
    raise ValueError(f"invalid JSON constant {value}")


def parse_json_text(text: str, *, source: str) -> Any:
    try:
        return json.loads(
            text,
            object_pairs_hook=_reject_duplicate_keys,
            parse_constant=_reject_constant,
        )
    except (json.JSONDecodeError, ValueError) as exc:
        raise UsageError(f"{source} is not valid JSON: {exc}") from exc


def read_json(path: Path) -> Any:
    try:
        raw = path.read_bytes()
    except OSError as exc:
        raise OperationalError(f"cannot read {path}: {exc}") from exc
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise UsageError(f"{path} is not valid UTF-8: {exc}") from exc
    return parse_json_text(text, source=str(path))


def to_jsonable(value: Any) -> Any:
    if dataclasses.is_dataclass(value) and not isinstance(value, type):
        return {
            field.name: to_jsonable(getattr(value, field.name))
            for field in dataclasses.fields(value)
        }
    if isinstance(value, datetime):
        return format_datetime(value)
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, (frozenset, set)):
        return sorted(to_jsonable(item) for item in value)
    if isinstance(value, (list, tuple)):
        return [to_jsonable(item) for item in value]
    if isinstance(value, dict):
        return {str(key): to_jsonable(item) for key, item in value.items()}
    return value


def stable_json_text(value: Any, *, compact: bool = False, ascii_only: bool = False) -> str:
    if compact:
        return json.dumps(
            to_jsonable(value),
            ensure_ascii=ascii_only,
            allow_nan=False,
            sort_keys=True,
            separators=(",", ":"),
        )
    return (
        json.dumps(
            to_jsonable(value),
            ensure_ascii=ascii_only,
            allow_nan=False,
            sort_keys=True,
            indent=2,
        )
        + "\n"
    )


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def digest_json(value: Any) -> str:
    return sha256_text(stable_json_text(value, compact=True))


def normalize_lf(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\r", "\n")


def write_bytes_atomic(path: Path, content: bytes, *, overwrite: bool = True) -> None:
    if not overwrite and path.exists():
        raise OperationalError(f"refusing to overwrite immutable file {path}")
    temporary = path.with_name(f".{path.name}.eng-uat-triage.tmp")
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary.write_bytes(content)
        os.replace(temporary, path)
    except OSError as exc:
        try:
            temporary.unlink()
        except OSError:
            pass
        raise OperationalError(f"cannot write {path}: {exc}") from exc


def write_json(path: Path, value: Any, *, overwrite: bool = True) -> None:
    write_bytes_atomic(path, stable_json_text(value).encode("utf-8"), overwrite=overwrite)


def write_text(path: Path, text: str) -> None:
    body = normalize_lf(text)
    if not body.endswith("\n"):
        body += "\n"
    write_bytes_atomic(path, body.encode("utf-8"))


def format_datetime(value: datetime) -> str:
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def format_date(value: datetime | date | None) -> str | None:
    if value is None:
        return None
    if isinstance(value, datetime):
        return value.astimezone(timezone.utc).date().isoformat()
    return value.isoformat()


def utc_now() -> datetime:
    return datetime.now(timezone.utc).replace(microsecond=0)
