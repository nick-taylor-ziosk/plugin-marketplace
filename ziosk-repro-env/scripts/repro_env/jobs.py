"""Resumable per-request job records: what was asked, what the tablet was on, and what happened."""

from __future__ import annotations

import re
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .serialization import read_json, write_json_atomic

OPEN_STATES = (None, "in_progress")
_UNSAFE = re.compile(r"[^A-Za-z0-9_.-]+")


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


@dataclass
class Job:
    job_id: str
    site_code: str
    group_name: str
    created_at: str
    previous_selection: dict[str, Any] | None = None
    submitted_at_device: str | None = None
    sync_baseline: dict[str, str | None] | None = None
    events: list[dict[str, Any]] = field(default_factory=list)
    final_state: str | None = None
    result: dict[str, Any] | None = None

    def record(self, event: str, **details: Any) -> None:
        self.events.append({"at": utc_now(), "event": event, **details})

    def to_json(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_json(cls, document: dict[str, Any]) -> "Job":
        return cls(**{name: document.get(name) for name in cls.__dataclass_fields__ if name in document})


class JobStore:
    def __init__(self, directory: Path) -> None:
        self.directory = directory

    def path(self, job_id: str) -> Path:
        return self.directory / f"{job_id}.json"

    def new(self, site_code: str, group_name: str) -> Job:
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        job_id = "_".join(_UNSAFE.sub("-", part) for part in (stamp, site_code, group_name))
        return Job(job_id=job_id, site_code=site_code, group_name=group_name, created_at=utc_now())

    def save(self, job: Job) -> None:
        write_json_atomic(self.path(job.job_id), job.to_json())

    def load(self, job_id: str) -> Job:
        return Job.from_json(read_json(self.path(job_id)))

    def latest_open(self, site_code: str, group_name: str) -> Job | None:
        if not self.directory.is_dir():
            return None
        for path in sorted(self.directory.glob("*.json"), reverse=True):
            job = Job.from_json(read_json(path))
            if job.site_code == site_code and job.group_name == group_name and job.final_state in OPEN_STATES:
                return job
        return None
