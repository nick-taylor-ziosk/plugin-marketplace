"""Main-agent handoff: version-matched worktrees, optional compat patch, then ziosk-emulator Setup."""

from __future__ import annotations

import re
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

from .errors import EmulatorSetupError, UsageError
from .jobs import utc_now
from .publish import read_entry
from .serialization import read_json, write_json_atomic

REPRO_ENV_SCHEMA = "ziosk-repro-env/repro-env/v1"
COMPAT_MARKER = ".repro-env-compat.json"
_TERMINAL_STATE = re.compile(r"^TERMINAL_STATE=(\S+)\s*$", re.MULTILINE)

@dataclass(frozen=True)
class EmulatorConfig:
    frontend_repo: Path
    rnzapp_repo: Path
    worktree_root: Path
    compat_submodule: str
    compat_branch: str
    compat_target: str
    compat_label: str


def load_emulator_config(plugin_root: Path) -> EmulatorConfig:
    document = read_json(plugin_root / "config" / "emulator.json")
    compat = document["compat"]
    return EmulatorConfig(
        frontend_repo=Path(document["frontend_repo"]),
        rnzapp_repo=Path(document["rnzapp_repo"]),
        worktree_root=Path(document["worktree_root"]),
        compat_submodule=compat["submodule"],
        compat_branch=compat["branch"],
        compat_target=compat["target"],
        compat_label=compat["pull_request"],
    )


Git = Callable[..., subprocess.CompletedProcess]


def run_git(repo: Path, *args: str, stdin: bytes | None = None, check: bool = True) -> subprocess.CompletedProcess:
    completed = subprocess.run(["git", "-C", str(repo), *args], input=stdin, capture_output=True, check=False)
    if check and completed.returncode != 0:
        detail = completed.stderr.decode("utf-8", "replace").strip()[:400]
        raise UsageError(f"git {' '.join(args[:3])} in {repo} failed: {detail}")
    return completed


def _out(completed: subprocess.CompletedProcess) -> str:
    return completed.stdout.decode("utf-8", "replace").strip()


def tag_commit(repo: Path, tag: str, git: Git = run_git) -> str:
    resolved = git(repo, "rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{commit}}", check=False)
    if resolved.returncode != 0:
        git(repo, "fetch", "origin", "tag", tag, "--no-tags")
        resolved = git(repo, "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}")
    return _out(resolved)


def ensure_worktree(repo: Path, tag: str, path: Path, git: Git = run_git) -> dict[str, Any]:
    commit = tag_commit(repo, tag, git)
    if path.exists():
        head = _out(git(path, "rev-parse", "HEAD"))
        if head != commit:
            raise UsageError(f"{path} exists at {head[:10]}, not tag {tag} ({commit[:10]}); remove it or pick another root")
        return {"path": str(path), "tag": tag, "commit": commit, "created": False}
    path.parent.mkdir(parents=True, exist_ok=True)
    git(repo, "worktree", "add", "--detach", str(path), commit)
    if (path / ".gitmodules").is_file():
        git(path, "submodule", "update", "--init", "--recursive")
    return {"path": str(path), "tag": tag, "commit": commit, "created": True}


def apply_compat_patch(frontend_worktree: Path, config: EmulatorConfig, git: Git = run_git) -> dict[str, Any]:
    """Applies the compat PR's own diff (merge-base with its target .. head) onto the tag's pinned submodule."""

    core = frontend_worktree / config.compat_submodule
    marker = core / COMPAT_MARKER
    if marker.is_file():
        return {**read_json(marker), "reused": True}
    head_ref, target_ref = "refs/repro-env/compat-head", "refs/repro-env/compat-target"
    git(core, "fetch", "origin", f"+refs/heads/{config.compat_branch}:{head_ref}", f"+refs/heads/{config.compat_target}:{target_ref}")
    base = _out(git(core, "merge-base", head_ref, target_ref))
    head = _out(git(core, "rev-parse", head_ref))
    diff = git(core, "diff", "--binary", base, head).stdout
    applied = git(core, "apply", "--3way", "--whitespace=nowarn", stdin=diff, check=False)
    if applied.returncode != 0:
        git(core, "reset", "--hard", check=False)
        git(core, "clean", "-fd", check=False)
        return {
            "state": "not_applied",
            "source": config.compat_label,
            "warning": "compat patch does not apply to this tag's Core; DUI screens stay invisible to Appium",
            "detail": applied.stderr.decode("utf-8", "replace").strip()[:600],
        }
    result = {"state": "applied", "source": config.compat_label, "base": base, "head": head}
    write_json_atomic(marker, result)
    return result


def find_emulator_plugin(plugin_root: Path, explicit: str | None) -> Path:
    candidates = [Path(explicit)] if explicit else [plugin_root.parent / "ziosk-emulator"]
    if not explicit:
        cache = Path.home() / ".cursor" / "plugins" / "cache"
        if cache.is_dir():
            candidates += sorted(cache.glob("*/ziosk-emulator/*"), key=lambda path: path.stat().st_mtime, reverse=True)
    for candidate in candidates:
        manifest = candidate / ".cursor-plugin" / "plugin.json"
        if manifest.is_file() and read_json(manifest).get("name") == "ziosk-emulator":
            return candidate
    raise UsageError("ziosk-emulator plugin not found; install it or pass --emulator-plugin")


def run_setup(
    emulator_plugin: Path,
    entry: str,
    frontend: Path,
    rnzapp: Path,
    *,
    plan_only: bool,
    log_path: Path,
    runner: Callable[..., subprocess.CompletedProcess] = subprocess.run,
) -> dict[str, Any]:
    script = emulator_plugin / "scripts" / "Start-ZioskTestEnv.ps1"
    argv = [
        "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(script),
        "-Profile", "Setup", "-DepotEntry", entry, "-FrontendRepo", str(frontend), "-RnzappRepo", str(rnzapp),
    ]
    if plan_only:
        argv.append("-PlanOnly")
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with log_path.open("wb") as log:
        completed = runner(argv, stdout=log, stderr=subprocess.STDOUT, check=False)
    states = _TERMINAL_STATE.findall(log_path.read_text(encoding="utf-8", errors="replace"))
    return {"terminal_state": states[-1] if states else None, "exit_code": completed.returncode, "log": str(log_path), "plan_only": plan_only}


def choose_versions(provenance: dict[str, Any], ticket_versions: list[str], zapp_override: str | None) -> dict[str, Any]:
    site = provenance.get("versions") or {}
    zapp, rnzapp = zapp_override or site.get("zapp"), site.get("rnzapp")
    if not zapp or not rnzapp:
        raise UsageError("provenance has no zapp/rnzapp versions; rerun sync with this tool version")
    warnings = []
    if ticket_versions and site.get("zapp") not in ticket_versions and not zapp_override:
        warnings.append(f"ticket names FE {', '.join(ticket_versions)} but the site now runs {site.get('zapp')}; building the site's version")
    return {"zapp": zapp, "rnzapp": rnzapp, "source": "override" if zapp_override else "site", "warnings": warnings}


def setup_emulator(
    plugin_root: Path,
    config: EmulatorConfig,
    depot_root: Path,
    entry_name: str,
    *,
    ticket_key: str | None,
    ticket_versions: list[str],
    zapp_override: str | None,
    compat: bool,
    plan_only: bool,
    emulator_plugin: str | None,
) -> dict[str, Any]:
    entry = read_entry(depot_root / entry_name)
    if entry is None:
        raise UsageError(f"{depot_root / entry_name} is not a verified ziosk-repro-env depot entry")
    versions = choose_versions(entry.provenance, ticket_versions, zapp_override)
    folder = config.worktree_root / (ticket_key or entry_name)
    worktrees = folder / "worktrees"
    frontend = ensure_worktree(config.frontend_repo, versions["zapp"], worktrees / f"frontend-{versions['zapp']}")
    rnzapp = ensure_worktree(config.rnzapp_repo, versions["rnzapp"], worktrees / f"rnzapp-{versions['rnzapp']}")
    compat_result = apply_compat_patch(Path(frontend["path"]), config) if compat else {"state": "skipped"}
    warnings = list(versions["warnings"])
    if compat_result.get("warning"):
        warnings.append(compat_result["warning"])
    plugin = find_emulator_plugin(plugin_root, emulator_plugin)
    setup = run_setup(plugin, entry_name, Path(frontend["path"]), Path(rnzapp["path"]), plan_only=plan_only,
                      log_path=folder / "logs" / f"emulator-setup-{utc_now().replace(':', '')}.log")
    document = {
        "schema": REPRO_ENV_SCHEMA,
        "created_at": utc_now(),
        "ticket": ticket_key,
        "depot_entry": {"name": entry.name, "path": str(entry.path), "provenance": str(entry.path / "sync-provenance.json")},
        "selection": entry.provenance.get("selection"),
        "manifest_id": entry.manifest_id,
        "versions": {key: versions[key] for key in ("zapp", "rnzapp", "source")},
        "worktrees": {"frontend": frontend, "rnzapp": rnzapp},
        "compat": compat_result,
        "emulator_plugin": str(plugin),
        "emulator": setup,
        "warnings": warnings,
    }
    record = folder / "repro-env.json"
    write_json_atomic(record, document)
    terminal = setup["terminal_state"]
    if setup["exit_code"] != 0 or terminal is None:
        raise EmulatorSetupError(f"ziosk-emulator Setup did not finish (exit {setup['exit_code']}); see {setup['log']}", record=str(record))
    final = "plan" if plan_only else ("ready" if terminal == "ready" else terminal)
    return {"final_state": final, "repro_env": str(record), **document}
