"""Deterministic JSON, text, path, and digest helpers."""

from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any, Iterable

from .errors import InputError


_DRIVE_PATH = re.compile(r"^[A-Za-z]:")


def _reject_duplicate_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate object key {key!r}")
        result[key] = value
    return result


def read_json(path: Path) -> tuple[Any, bytes]:
    try:
        raw = path.read_bytes()
    except OSError as exc:
        raise InputError(f"cannot read {path}: {exc}") from exc
    if raw.startswith(b"\xef\xbb\xbf"):
        raise InputError(f"{path} must be UTF-8 without a byte-order mark")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise InputError(f"{path} is not valid UTF-8: {exc}") from exc
    try:
        return (
            json.loads(
                text,
                object_pairs_hook=_reject_duplicate_keys,
                parse_constant=lambda value: (_ for _ in ()).throw(
                    ValueError(f"invalid JSON constant {value}")
                ),
            ),
            raw,
        )
    except (json.JSONDecodeError, ValueError) as exc:
        raise InputError(f"{path} is not valid JSON: {exc}") from exc


def read_utf8(path: Path) -> tuple[str, bytes]:
    try:
        raw = path.read_bytes()
    except OSError as exc:
        raise InputError(f"cannot read {path}: {exc}") from exc
    if raw.startswith(b"\xef\xbb\xbf"):
        raise InputError(f"{path} must be UTF-8 without a byte-order mark")
    try:
        return raw.decode("utf-8"), raw
    except UnicodeDecodeError as exc:
        raise InputError(f"{path} is not valid UTF-8: {exc}") from exc


def stable_json_text(value: Any, *, compact: bool = False) -> str:
    if compact:
        return json.dumps(
            value,
            ensure_ascii=False,
            allow_nan=False,
            sort_keys=True,
            separators=(",", ":"),
        )
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            allow_nan=False,
            sort_keys=True,
            indent=2,
        )
        + "\n"
    )


def stable_json_bytes(value: Any, *, compact: bool = False) -> bytes:
    return stable_json_text(value, compact=compact).encode("utf-8")


def normalize_lf(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\r", "\n")


def stable_markdown_text(lines: Iterable[str]) -> str:
    return "\n".join(line.rstrip() for line in lines).rstrip("\n") + "\n"


def write_bytes(path: Path, content: bytes) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = path.with_name(f".{path.name}.covtrace.tmp")
        temporary.write_bytes(content)
        os.replace(temporary, path)
    except OSError as exc:
        raise InputError(f"cannot write {path}: {exc}") from exc


def write_json(path: Path, value: Any) -> None:
    write_bytes(path, stable_json_bytes(value))


def write_markdown(path: Path, text: str) -> None:
    write_bytes(path, stable_markdown_text(normalize_lf(text).splitlines()).encode("utf-8"))


def sha256_bytes(content: bytes) -> str:
    return hashlib.sha256(content).hexdigest()


def sha256_file(path: Path) -> str:
    try:
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        return digest.hexdigest()
    except OSError as exc:
        raise InputError(f"cannot hash {path}: {exc}") from exc


def sha256_lf_text(text: str) -> str:
    return sha256_bytes(normalize_lf(text).encode("utf-8"))


def is_canonical_relative_path(value: object, *, allow_dot: bool = False) -> bool:
    if not isinstance(value, str) or not value:
        return False
    if allow_dot and value == ".":
        return True
    if value == "." or value.startswith(("/", "\\")) or _DRIVE_PATH.match(value):
        return False
    if "\\" in value or "//" in value or value.endswith("/"):
        return False
    segments = value.split("/")
    return all(segment not in ("", ".", "..") for segment in segments)


def path_in_scope(file_path: str, scope_root: str) -> bool:
    return file_path.startswith(scope_root + "/")


def logical_workspace_path(path: Path, workspace: Path) -> str:
    """Return a canonical workspace-relative POSIX path."""

    try:
        relative = path.resolve().relative_to(workspace.resolve())
    except (OSError, ValueError) as exc:
        raise InputError(f"{path} is outside workspace {workspace}") from exc
    value = relative.as_posix()
    if not is_canonical_relative_path(value):
        raise InputError(f"{path} does not resolve to a canonical workspace-relative path")
    return value


def resolve_workspace_path(workspace: Path, logical_path: str) -> Path:
    if not is_canonical_relative_path(logical_path):
        raise InputError(f"invalid workspace-relative path {logical_path!r}")
    root = workspace.resolve()
    candidate = (root / Path(*logical_path.split("/"))).resolve()
    try:
        candidate.relative_to(root)
    except ValueError as exc:
        raise InputError(f"path escapes workspace: {logical_path!r}") from exc
    return candidate

