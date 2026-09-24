"""Plugin-root resolution, packaging checks, and the per-user state layout."""

from __future__ import annotations

import json
import os
import time
from dataclasses import dataclass
from pathlib import Path

from . import PLUGIN_NAME
from .errors import OperationalError, PackagingError, UsageError
from .serialization import read_json

REQUIRED_RELATIVE_PATHS = (
    ".cursor-plugin/plugin.json",
    "config/projects.json",
    "config/statuses.json",
    "config/resolutions.json",
    "config/customers.json",
    "config/fields.json",
    "config/policy.json",
    "schemas/snapshot.v1.schema.json",
    "schemas/triage-report.v1.schema.json",
    "templates/triage.canvas.template.tsx",
    "skills/eng-uat-triage/SKILL.md",
    "skills/eng-uat-triage/scripts/audit_pipeline.py",
)

REINSTALL_GUIDANCE = (
    "eng-uat-triage is not installed as a complete Marketplace plugin. Reinstall "
    "eng-uat-triage from Customize -> Plugins -> frontend-plugin-marketplace, then reload "
    "the skill. Do not run scripts from the current directory or copy them from another checkout."
)

LOCK_STALE_SECONDS = 30 * 60


def find_plugin_root(start: str | Path) -> Path:
    candidate = Path(start)
    if not candidate.is_absolute():
        raise PackagingError(
            f"plugin-root discovery requires a rooted absolute path, got {str(start)!r}"
        )
    current = Path(os.path.abspath(candidate))
    if not current.is_dir():
        current = current.parent
    for directory in (current, *current.parents):
        manifest = directory / ".cursor-plugin" / "plugin.json"
        if not manifest.is_file():
            continue
        data = read_json(manifest)
        name = data.get("name") if isinstance(data, dict) else None
        if name != PLUGIN_NAME:
            raise PackagingError(
                f"first plugin manifest above {current} is {name!r}, not {PLUGIN_NAME!r}. "
                + REINSTALL_GUIDANCE
            )
        return directory
    raise PackagingError(
        f"no .cursor-plugin/plugin.json found above {current}; a skill-only copy of SKILL.md "
        "has no scripts or config. " + REINSTALL_GUIDANCE
    )


def installed_plugin_root() -> Path:
    return find_plugin_root(Path(os.path.abspath(__file__)).parent)


def missing_required_files(root: Path) -> list[str]:
    missing = []
    for relative in REQUIRED_RELATIVE_PATHS:
        path = root.joinpath(*relative.split("/"))
        if not path.is_file() or path.stat().st_size == 0:
            missing.append(relative)
    return missing


def require_complete_install(root: Path) -> None:
    missing = missing_required_files(root)
    if missing:
        raise PackagingError(
            f"plugin root {root} is missing {', '.join(missing)}. " + REINSTALL_GUIDANCE
        )


def is_within(child: Path, parent: Path) -> bool:
    child_text = os.path.normcase(os.path.abspath(child))
    parent_text = os.path.normcase(os.path.abspath(parent))
    return child_text == parent_text or child_text.startswith(parent_text.rstrip("\\/") + os.sep)


def default_state_root() -> Path:
    return Path.home() / ".eng-uat-triage"


@dataclass(frozen=True)
class StatePaths:
    root: Path

    @property
    def cache_dir(self) -> Path:
        return self.root / "cache" / "v1"

    @property
    def runs_dir(self) -> Path:
        return self.root / "runs"

    @property
    def ledger(self) -> Path:
        return self.root / "state" / "decisions.jsonl"

    @property
    def lock(self) -> Path:
        return self.root / "state" / "run.lock"

    @property
    def overlay_dir(self) -> Path:
        return self.root / "config"

    @property
    def env_file(self) -> Path:
        return self.root / ".env"

    @property
    def latest_pointer(self) -> Path:
        return self.runs_dir / "latest.txt"

    def run_dir(self, run_id: str) -> Path:
        return self.runs_dir / run_id


def resolve_state_paths(raw: str | None, plugin_root: Path) -> StatePaths:
    root = Path(os.path.abspath(raw)) if raw else default_state_root()
    if is_within(root, plugin_root):
        raise UsageError(
            f"state directory {root} must live outside the plugin folder; plugin updates replace it"
        )
    return StatePaths(root)


class RunLock:
    """Exclusive lock file that stops two runs from sharing one state directory."""

    def __init__(self, path: Path, *, stale_seconds: int = LOCK_STALE_SECONDS):
        self.path = path
        self.stale_seconds = stale_seconds
        self._held = False

    def __enter__(self) -> "RunLock":
        self.path.parent.mkdir(parents=True, exist_ok=True)
        for _ in range(2):
            try:
                descriptor = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            except FileExistsError:
                age = time.time() - self.path.stat().st_mtime
                if age < self.stale_seconds:
                    raise OperationalError(
                        f"another eng-uat-triage run holds {self.path}; wait for it to finish"
                    ) from None
                self.path.unlink(missing_ok=True)
                continue
            with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                stream.write(json.dumps({"pid": os.getpid(), "acquired": time.time()}))
            self._held = True
            return self
        raise OperationalError(f"cannot acquire run lock {self.path}")

    def __exit__(self, *_: object) -> None:
        if self._held:
            self.path.unlink(missing_ok=True)
            self._held = False
