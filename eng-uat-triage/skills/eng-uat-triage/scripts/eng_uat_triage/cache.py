"""Best-effort on-disk caches: catalogs and versions by age, comments by issue update time."""

from __future__ import annotations

import re
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Callable

from .errors import TriageError
from .normalize import parse_datetime
from .serialization import format_datetime, read_json, utc_now, write_json

_UNSAFE = re.compile(r"[^A-Za-z0-9._-]")


class Cache:
    def __init__(self, root: Path, *, enabled: bool = True, now: Callable[[], datetime] = utc_now):
        self.root = root
        self.enabled = enabled
        self.now = now

    def _path(self, namespace: str, key: str) -> Path:
        return self.root / _UNSAFE.sub("_", namespace) / f"{_UNSAFE.sub('_', key)}.json"

    def get(self, namespace: str, key: str, *, ttl: timedelta | None = None) -> Any | None:
        if not self.enabled:
            return None
        path = self._path(namespace, key)
        if not path.is_file():
            return None
        try:
            record = read_json(path)
        except TriageError:
            return None
        if not isinstance(record, dict) or "value" not in record:
            return None
        stored = parse_datetime(record.get("stored_at"))
        if ttl is not None and (stored is None or self.now() - stored > ttl):
            return None
        return record["value"]

    def put(self, namespace: str, key: str, value: Any) -> None:
        try:
            write_json(self._path(namespace, key), {"stored_at": format_datetime(self.now()), "value": value})
        except TriageError:
            pass

    def get_for_update(self, namespace: str, key: str, updated: str | None) -> Any | None:
        return self.get(namespace, f"{key}@{updated}") if updated else None

    def put_for_update(self, namespace: str, key: str, updated: str | None, value: Any) -> None:
        if updated:
            self.put(namespace, f"{key}@{updated}", value)
