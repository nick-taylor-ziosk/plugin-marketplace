"""Typed view of config/sync-tablet.json."""

from __future__ import annotations

from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any

from .errors import ConfigError, UsageError
from .serialization import read_json


@dataclass(frozen=True)
class HelperSpec:
    package: str
    version_name: str | None
    apk_pattern: str


@dataclass(frozen=True)
class Timeouts:
    form_budget_seconds: float
    options_seconds: float
    button_seconds: float
    applied_seconds: float
    sync_start_seconds: float
    sync_seconds: float
    offline_seconds: float
    poll_seconds: float


@dataclass(frozen=True)
class TabletConfig:
    serial: str
    model: str
    depot_root: Path
    entry_prefix: str
    su_path: str
    appium_port: int
    appium_commands: tuple[tuple[str, ...], ...]
    appium_startup_seconds: float
    agent_package: str
    settings_broadcast: str
    settings_activity: str
    ui_bundle: str
    signer_package: str
    helpers: tuple[HelperSpec, ...]
    helper_signer_sha256: str
    timeouts: Timeouts
    pull_trees: tuple[str, ...]
    jetstream_root_suffixes: tuple[str, ...]
    localized_paths: frozenset[str]

    @property
    def appium_url(self) -> str:
        return f"http://127.0.0.1:{self.appium_port}"


def _require(document: dict[str, Any], key: str, kind: type, where: str) -> Any:
    value = document.get(key)
    if not isinstance(value, kind):
        raise ConfigError(f"{where}.{key} must be {kind.__name__}, got {value!r}")
    return value


def parse_config(document: Any, *, source: str = "sync-tablet.json") -> TabletConfig:
    if not isinstance(document, dict) or document.get("schema") != 1:
        raise ConfigError(f"{source} must be an object with schema 1")
    appium = _require(document, "appium", dict, source)
    agent = _require(document, "agent", dict, source)
    timeouts = _require(document, "timeouts", dict, source)
    pull = _require(document, "pull", dict, source)
    verify = _require(document, "verify", dict, source)
    helpers = tuple(
        HelperSpec(
            package=_require(item, "package", str, f"{source}.helpers"),
            version_name=item.get("version_name"),
            apk_pattern=_require(item, "apk_pattern", str, f"{source}.helpers"),
        )
        for item in _require(document, "helpers", list, source)
    )
    try:
        timeout_values = Timeouts(**{name: float(value) for name, value in timeouts.items()})
    except (TypeError, ValueError) as exc:
        raise ConfigError(f"{source}.timeouts is invalid: {exc}") from exc
    return TabletConfig(
        serial=_require(document, "serial", str, source),
        model=_require(document, "model", str, source),
        depot_root=Path(_require(document, "depot_root", str, source)),
        entry_prefix=_require(document, "entry_prefix", str, source),
        su_path=_require(document, "su_path", str, source),
        appium_port=int(_require(appium, "port", int, f"{source}.appium")),
        appium_commands=tuple(tuple(command) for command in _require(appium, "commands", list, f"{source}.appium")),
        appium_startup_seconds=float(_require(appium, "startup_seconds", int, f"{source}.appium")),
        agent_package=_require(agent, "package", str, f"{source}.agent"),
        settings_broadcast=_require(agent, "settings_broadcast", str, f"{source}.agent"),
        settings_activity=_require(agent, "settings_activity", str, f"{source}.agent"),
        ui_bundle=_require(agent, "ui_bundle", str, f"{source}.agent"),
        signer_package=_require(document, "signer_package", str, source),
        helpers=helpers,
        helper_signer_sha256=_require(document, "helper_signer_sha256", str, source).lower(),
        timeouts=timeout_values,
        pull_trees=tuple(_require(pull, "trees", list, f"{source}.pull")),
        jetstream_root_suffixes=tuple(_require(pull, "jetstream_root_suffixes", list, f"{source}.pull")),
        localized_paths=frozenset(_require(verify, "localized_paths", list, f"{source}.verify")),
    )


def load_config(plugin_root: Path, *, depot_root: str | None = None) -> TabletConfig:
    path = plugin_root / "config" / "sync-tablet.json"
    try:
        config = parse_config(read_json(path), source=str(path))
    except UsageError as exc:
        raise ConfigError(str(exc)) from exc
    return replace(config, depot_root=Path(depot_root)) if depot_root else config
