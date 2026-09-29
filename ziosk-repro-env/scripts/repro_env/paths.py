"""Plugin-root resolution, packaging checks, and the per-user state layout."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from . import PLUGIN_NAME
from .errors import PackagingError, UsageError
from .serialization import read_json

REQUIRED_RELATIVE_PATHS = (
    ".cursor-plugin/plugin.json",
    "config/sync-tablet.json",
    "config/brands.json",
    "skills/repro-env/SKILL.md",
    "scripts/repro.py",
)

REINSTALL_GUIDANCE = (
    "ziosk-repro-env is not installed as a complete Marketplace plugin. Reinstall it from "
    "Customize -> Plugins -> frontend-plugin-marketplace, then reload the skill."
)


def find_plugin_root(start: str | Path) -> Path:
    candidate = Path(start)
    if not candidate.is_absolute():
        raise PackagingError(f"plugin-root discovery requires a rooted absolute path, got {str(start)!r}")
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
                f"first plugin manifest above {current} is {name!r}, not {PLUGIN_NAME!r}. " + REINSTALL_GUIDANCE
            )
        return directory
    raise PackagingError(f"no .cursor-plugin/plugin.json found above {current}. " + REINSTALL_GUIDANCE)


def installed_plugin_root() -> Path:
    return find_plugin_root(Path(os.path.abspath(__file__)).parent)


def missing_required_files(root: Path) -> list[str]:
    missing = []
    for relative in REQUIRED_RELATIVE_PATHS:
        path = root.joinpath(*relative.split("/"))
        if not path.is_file() or path.stat().st_size == 0:
            missing.append(relative)
    return missing


def is_within(child: Path, parent: Path) -> bool:
    child_text = os.path.normcase(os.path.abspath(child))
    parent_text = os.path.normcase(os.path.abspath(parent))
    return child_text == parent_text or child_text.startswith(parent_text.rstrip("\\/") + os.sep)


def default_state_root() -> Path:
    local = os.environ.get("LOCALAPPDATA")
    return Path(local) / PLUGIN_NAME if local else Path.home() / f".{PLUGIN_NAME}"


@dataclass(frozen=True)
class StatePaths:
    root: Path

    @property
    def locks(self) -> Path:
        return self.root / "locks"

    @property
    def jobs(self) -> Path:
        return self.root / "jobs"

    @property
    def logs(self) -> Path:
        return self.root / "logs"

    def evidence(self, job_id: str) -> Path:
        return self.root / "evidence" / job_id


def resolve_state_paths(raw: str | None, plugin_root: Path) -> StatePaths:
    root = Path(os.path.abspath(raw)) if raw else default_state_root()
    if is_within(root, plugin_root):
        raise UsageError(f"state directory {root} must live outside the plugin folder; plugin updates replace it")
    return StatePaths(root)
