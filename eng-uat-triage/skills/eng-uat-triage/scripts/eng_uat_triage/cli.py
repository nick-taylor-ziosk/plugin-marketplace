"""Command-line interface: run, replay, classify, doctor, selftest, record-decision, diff."""

from __future__ import annotations

import argparse
import os
import re
import secrets
import sys
import tempfile
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence

from . import PLUGIN_NAME, __version__
from .cache import Cache
from .collector import CollectOptions, Collector
from .config import Config, load_config
from .credentials import load_credentials
from .diffing import diff_reports
from .errors import (
    EXIT_DATA_QUALITY,
    EXIT_OK,
    EXIT_OPERATIONAL,
    EXIT_USAGE,
    ConfigError,
    MissingCredentialsError,
    OperationalError,
    SelftestMismatch,
    TriageError,
    UsageError,
)
from .jira_client import JiraClient, RetryPolicy, Transport
from .keys import parse_key_list, sort_keys
from .ladder import ClassifyOptions, classify_snapshot
from .ledger import DecisionEntry, Ledger, append_entry, parse_decision
from .models import RunInfo
from .normalize import parse_date, parse_datetime
from .paths import (
    StatePaths,
    RunLock,
    installed_plugin_root,
    missing_required_files,
    require_complete_install,
    resolve_state_paths,
)
from .render.canvas import DEFAULT_CANVAS_NAME, render_canvas, write_canvas
from .render.markdown import render_markdown
from .render.report_json import build_report, report_document, write_report_json
from .render.teams import TEAMS_SECTIONS, render_teams
from .serialization import (
    read_json,
    stable_json_text,
    to_jsonable,
    utc_now,
    write_json,
    write_text,
)
from .snapshot import captured_at, load_snapshot, save_snapshot, snapshot_digest

GOLDEN_FIXTURE = ("tests", "fixtures", "golden-2026-09-23")
_RUN_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")


@dataclass(frozen=True)
class RenderOptions:
    canvas_dir: Path | None
    canvas_name: str
    teams_section: str
    max_per_team: int


@dataclass(frozen=True)
class Outcome:
    document: dict[str, Any]
    outputs: dict[str, str | None]
    exit_code: int


@dataclass
class Runtime:
    transport: Transport | None
    environ: Mapping[str, str]
    sleep: Callable[[float], None] | None


def make_run_id(moment: datetime) -> str:
    return moment.strftime("%Y%m%dT%H%M%SZ") + "-" + secrets.token_hex(2)


def _run_id(raw: str | None, moment: datetime) -> str:
    if raw is None:
        return make_run_id(moment)
    if not _RUN_ID.match(raw) or raw == "latest":
        raise UsageError(f"invalid run id {raw!r}")
    return raw


def _as_of(raw: str | None, default: datetime) -> datetime:
    if raw is None:
        return default
    value = parse_datetime(raw)
    if value is None:
        raise UsageError(f"--as-of must be an ISO-8601 timestamp, got {raw!r}")
    return value


def _plugin_root() -> Path:
    root = installed_plugin_root()
    require_complete_install(root)
    return root


def _config(root: Path, state: StatePaths | None, overrides: dict[str, Any] | None = None) -> Config:
    return load_config(root, state.overlay_dir if state else None, overrides)


def _resolve_run(state: StatePaths, value: str) -> str:
    if value == "latest":
        if not state.latest_pointer.is_file():
            raise OperationalError(f"no runs recorded yet under {state.runs_dir}")
        value = state.latest_pointer.read_text(encoding="utf-8").strip()
    if not _RUN_ID.match(value) or not state.run_dir(value).is_dir():
        raise OperationalError(f"run {value!r} was not found under {state.runs_dir}")
    return value


def _snapshot_path(state: StatePaths, run_id: str) -> tuple[Path, str]:
    current = run_id
    for _ in range(16):
        candidate = state.run_dir(current) / "snapshot.json"
        if candidate.is_file():
            return candidate, current
        source = state.run_dir(current) / "source.json"
        if not source.is_file():
            break
        current = str(read_json(source).get("snapshot_run", ""))
        if not _RUN_ID.match(current):
            break
    raise OperationalError(f"run {run_id!r} has no snapshot to replay")


def _previous_report(state: StatePaths) -> dict[str, Any] | None:
    try:
        previous = _resolve_run(state, "latest")
    except OperationalError:
        return None
    path = state.run_dir(previous) / "triage.json"
    return read_json(path) if path.is_file() else None


def _canvas_dir(raw: str | None) -> Path | None:
    return Path(os.path.abspath(raw)) if raw else None


def classify_and_render(
    snapshot: Mapping[str, Any],
    *,
    plugin_root: Path,
    config: Config,
    ledger: Ledger,
    as_of: datetime,
    run_id: str,
    out_dir: Path,
    include_pre_dev: bool,
    keys: tuple[str, ...],
    previous: Mapping[str, Any] | None,
    render: RenderOptions,
) -> Outcome:
    classification = classify_snapshot(
        snapshot,
        config,
        ledger=ledger,
        options=ClassifyOptions(as_of=as_of, include_pre_dev=include_pre_dev, keys=keys),
    )
    run = RunInfo(
        run_id=run_id,
        as_of=as_of,
        tool_version=__version__,
        config_digest=config.digest,
        overlays=config.overlays,
        snapshot_captured_at=captured_at(snapshot),
        snapshot_source=str(snapshot.get("source")),
        snapshot_digest=snapshot_digest(snapshot),
        site=snapshot.get("site"),
        ledger_entries=len(ledger),
        include_pre_dev=include_pre_dev,
        keys=keys,
    )
    document = report_document(build_report(classification, run=run, config=config))
    if previous is not None:
        document["changes"] = to_jsonable(diff_reports(previous, document))
    triage_path = out_dir / "triage.json"
    write_report_json(triage_path, document, plugin_root)
    report_path = out_dir / "report.md"
    write_text(report_path, render_markdown(document))
    teams_path = out_dir / "teams.txt"
    write_text(teams_path, render_teams(document, section=render.teams_section, max_per_team=render.max_per_team))
    canvas_path = None
    if render.canvas_dir is not None:
        template = (plugin_root / "templates" / "triage.canvas.template.tsx").read_text(encoding="utf-8")
        canvas_path = write_canvas(render.canvas_dir, render.canvas_name, render_canvas(template, document))
    return Outcome(
        document=document,
        outputs={
            "canvas": str(canvas_path) if canvas_path else None,
            "report_md": str(report_path),
            "teams_txt": str(teams_path),
            "triage_json": str(triage_path),
        },
        exit_code=EXIT_DATA_QUALITY if document["data_quality"] else EXIT_OK,
    )


def _summary(command: str, outcome: Outcome, extra: Mapping[str, Any] | None = None) -> dict[str, Any]:
    document = outcome.document
    payload = {
        "as_of": document["run"]["as_of"],
        "command": command,
        "data_quality": [f"{item['code']}:{item['subject']}" for item in document["data_quality"]],
        "exit_code": outcome.exit_code,
        "needs_decision": sort_keys(
            v["key"] for v in [*document["escalations"], *document["umbrellas"]] if v["needs_decision"]
        ),
        "outputs": outcome.outputs,
        "run_id": document["run"]["run_id"],
        "totals": document["totals"],
    }
    payload.update(extra or {})
    return payload


def _emit(args: argparse.Namespace, payload: Mapping[str, Any], lines: Sequence[str]) -> None:
    if getattr(args, "format", "text") == "json":
        sys.stdout.write(stable_json_text(payload, compact=True) + "\n")
    else:
        sys.stdout.write("\n".join(lines) + "\n")


def _outcome_lines(outcome: Outcome) -> list[str]:
    totals = outcome.document["totals"]
    lines = [
        f"run {outcome.document['run']['run_id']}: tier1={totals['by_tier']['1']} tier2={totals['by_tier']['2']} "
        f"tier3={totals['by_tier']['3']} tier4={totals['by_tier']['4']} umbrellas={totals['umbrellas']} "
        f"needs_decision={totals['needs_decision']}",
    ]
    lines.extend(f"{name}: {path}" for name, path in outcome.outputs.items() if path)
    for item in outcome.document["data_quality"]:
        lines.append(f"data-quality {item['code']} {item['subject']}: {item['message']}")
    return lines


def _render_options(args: argparse.Namespace, config: Config) -> RenderOptions:
    return RenderOptions(
        canvas_dir=_canvas_dir(getattr(args, "canvas_dir", None)),
        canvas_name=getattr(args, "canvas_name", None) or DEFAULT_CANVAS_NAME,
        teams_section=getattr(args, "teams_section", "all"),
        max_per_team=int(config.policy.get("teams_max_items_per_team", 6)),
    )


def command_run(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    state = resolve_state_paths(args.state_dir, root)
    overrides: dict[str, Any] = {"policy": {}}
    if args.stale_days is not None:
        overrides["policy"]["stale_days"] = args.stale_days
    if args.window_days is not None:
        overrides["policy"]["delivery_index_days"] = args.window_days
    config = _config(root, state, overrides if overrides["policy"] else None)
    credentials = load_credentials(
        runtime.environ,
        env_file=Path(os.path.abspath(args.env_file)) if args.env_file else None,
        default_env_file=state.env_file,
    )
    keys = tuple(parse_key_list(args.keys)) if args.keys else ()
    as_of = _as_of(args.as_of, utc_now())
    run_id = _run_id(args.run_id, as_of)
    run_dir = state.run_dir(run_id)
    if run_dir.exists():
        raise UsageError(f"run directory {run_dir} already exists")
    collection = config.collection
    retry = collection["retry"]
    with RunLock(state.lock):
        client = JiraClient(
            credentials,
            runtime.transport,
            pacing_seconds=int(collection["pacing_ms"]) / 1000,
            retry=RetryPolicy(
                max_retries=int(retry["max_retries"]),
                base_seconds=float(retry["base_seconds"]),
                max_seconds=float(retry["max_seconds"]),
                retry_after_cap_seconds=float(retry["retry_after_cap_seconds"]),
                statuses=frozenset(int(code) for code in retry["statuses"]),
            ),
            request_budget=args.max_requests or int(collection["request_budget"]),
            timeout=float(collection["timeout_seconds"]),
            **({"sleep": runtime.sleep} if runtime.sleep else {}),
        )
        collector = Collector(
            client,
            config,
            Cache(state.cache_dir, enabled=not args.refresh),
            captured_at=as_of,
            raw_dir=run_dir / "raw",
        )
        snapshot = collector.collect(
            CollectOptions(
                keys=keys,
                window_days=int(config.policy["delivery_index_days"]),
                include_comments=not args.no_comments,
            )
        )
        save_snapshot(run_dir / "snapshot.json", snapshot)
        outcome = classify_and_render(
            snapshot,
            plugin_root=root,
            config=config,
            ledger=Ledger.load(state.ledger),
            as_of=as_of,
            run_id=run_id,
            out_dir=run_dir,
            include_pre_dev=args.include_pre_dev,
            keys=keys,
            previous=_previous_report(state),
            render=_render_options(args, config),
        )
        write_text(state.latest_pointer, run_id)
    _emit(args, _summary("run", outcome, {"requests": client.requests}), _outcome_lines(outcome) + [f"requests: {client.requests}"])
    return outcome.exit_code


def command_replay(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    state = resolve_state_paths(args.state_dir, root)
    config = _config(root, state)
    source_run = _resolve_run(state, args.run)
    snapshot_path, snapshot_run = _snapshot_path(state, source_run)
    snapshot = load_snapshot(snapshot_path, root)
    as_of = _as_of(args.as_of, captured_at(snapshot))
    run_id = _run_id(args.run_id, utc_now())
    out_dir = state.run_dir(run_id)
    if out_dir.exists():
        raise UsageError(f"run directory {out_dir} already exists")
    source_report_path = state.run_dir(source_run) / "triage.json"
    previous = read_json(source_report_path) if source_report_path.is_file() else None
    options = (previous or {}).get("run", {})
    write_json(out_dir / "source.json", {"replayed_from": source_run, "snapshot_run": snapshot_run})
    outcome = classify_and_render(
        snapshot,
        plugin_root=root,
        config=config,
        ledger=Ledger.load(Path(os.path.abspath(args.ledger)) if args.ledger else state.ledger),
        as_of=as_of,
        run_id=run_id,
        out_dir=out_dir,
        include_pre_dev=bool(options.get("include_pre_dev", False)),
        keys=tuple(options.get("keys", ())),
        previous=previous,
        render=_render_options(args, config),
    )
    write_text(state.latest_pointer, run_id)
    _emit(args, _summary("replay", outcome, {"replayed_from": source_run}), _outcome_lines(outcome))
    return outcome.exit_code


def command_classify(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    state = resolve_state_paths(args.state_dir, root) if args.state_dir or not args.out_dir else None
    config = _config(root, state)
    snapshot = load_snapshot(Path(os.path.abspath(args.snapshot)), root)
    as_of = _as_of(args.as_of, captured_at(snapshot))
    run_id = _run_id(args.run_id, as_of)
    if args.out_dir:
        out_dir = Path(os.path.abspath(args.out_dir))
    else:
        assert state is not None
        out_dir = state.run_dir(run_id)
    keys = tuple(parse_key_list(args.keys)) if args.keys else ()
    outcome = classify_and_render(
        snapshot,
        plugin_root=root,
        config=config,
        ledger=Ledger.load(Path(os.path.abspath(args.ledger))) if args.ledger else Ledger(),
        as_of=as_of,
        run_id=run_id,
        out_dir=out_dir,
        include_pre_dev=args.include_pre_dev,
        keys=keys,
        previous=None,
        render=_render_options(args, config),
    )
    _emit(args, _summary("classify", outcome), _outcome_lines(outcome))
    return outcome.exit_code


def command_doctor(args: argparse.Namespace, runtime: Runtime) -> int:
    checks: list[dict[str, str]] = []

    def check(name: str, status: str, detail: str) -> None:
        checks.append({"detail": detail, "name": name, "status": status})

    exit_code = EXIT_OK
    check("python", "ok", f"Python {sys.version.split()[0]}")
    root = installed_plugin_root()
    missing = missing_required_files(root)
    if missing:
        check("packaging", "fail", "missing " + ", ".join(missing))
        exit_code = EXIT_USAGE
    else:
        check("packaging", "ok", f"{PLUGIN_NAME} {__version__} at {root}")
    state = resolve_state_paths(args.state_dir, root)
    config = None
    try:
        config = _config(root, state)
        overlays = ", ".join(config.overlays) or "none"
        check("config", "ok", f"digest {config.digest[:12]}, overlays: {overlays}")
    except ConfigError as exc:
        check("config", "fail", "; ".join(exc.issues))
        exit_code = EXIT_USAGE
    try:
        state.root.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=state.root, prefix=".doctor-", delete=True):
            pass
        check("state", "ok", f"writable state directory {state.root}")
    except OSError as exc:
        check("state", "fail", f"cannot write {state.root}: {exc.strerror}")
        exit_code = EXIT_OPERATIONAL
    credentials = None
    try:
        credentials = load_credentials(
            runtime.environ,
            env_file=Path(os.path.abspath(args.env_file)) if args.env_file else None,
            default_env_file=state.env_file,
        )
        check("credentials", "ok", "found " + ", ".join(credentials.sources))
    except MissingCredentialsError as exc:
        status = "warn" if args.offline else "fail"
        check("credentials", status, f"missing {', '.join(exc.missing)}; set them in the environment or pass --env-file")
        if not args.offline and exit_code == EXIT_OK:
            exit_code = EXIT_USAGE
    except TriageError as exc:
        check("credentials", "fail", str(exc))
        exit_code = exc.exit_code
    if not args.offline and credentials is not None and config is not None and exit_code == EXIT_OK:
        client = JiraClient(
            credentials,
            runtime.transport,
            request_budget=20,
            **({"sleep": runtime.sleep} if runtime.sleep else {}),
        )
        try:
            client.myself()
            check("auth", "ok", f"authenticated to {credentials.base_url}")
            known = {item.get("id") for item in client.fields_catalog()}
            absent = sorted(field for field in config.escalation_fields.values() if field not in known)
            if absent:
                check("fields", "warn", "custom fields not found: " + ", ".join(absent))
                exit_code = EXIT_DATA_QUALITY
            else:
                check("fields", "ok", "all configured custom fields exist")
            unmapped = sorted(
                {
                    f"{project}:{status.get('name')}"
                    for project in config.escalation_projects
                    for issue_type in client.project_statuses(project)
                    for status in issue_type.get("statuses") or []
                    if config.escalation_stage(str(status.get("id")), str(status.get("name"))) is None
                }
            )
            if unmapped:
                check("statuses", "warn", "unmapped escalation statuses: " + ", ".join(unmapped))
                exit_code = EXIT_DATA_QUALITY
            else:
                check("statuses", "ok", "every escalation status is mapped")
        except TriageError as exc:
            check("auth", "fail", str(exc))
            exit_code = exc.exit_code
    payload = {"checks": checks, "command": "doctor", "exit_code": exit_code}
    _emit(args, payload, [f"{item['status']}: {item['name']} - {item['detail']}" for item in checks])
    return exit_code


def _expect(mismatches: list[str], where: str, condition: bool, message: str) -> None:
    if not condition:
        mismatches.append(f"{where}: {message}")


def benchmark_mismatches(document: Mapping[str, Any], variant: Mapping[str, Any]) -> list[str]:
    mismatches: list[str] = []
    verdicts = {v["key"]: v for v in [*document["escalations"], *document["umbrellas"]]}
    for key, case in sorted(variant.get("cases", {}).items()):
        where = f"{variant['name']}:{key}"
        verdict = verdicts.get(key)
        if verdict is None:
            mismatches.append(f"{where}: no verdict")
            continue
        for field in ("tier", "sub_state", "recommended_status", "keeps_status", "confidence"):
            if field in case:
                _expect(mismatches, where, verdict[field] == case[field], f"{field} {verdict[field]!r} != {case[field]!r}")
        gate = verdict.get("next_gate") or {}
        if "next_gate" in case:
            actual = gate.get("key") if gate.get("key") else gate.get("role")
            _expect(mismatches, where, actual == case["next_gate"], f"next gate {actual!r} != {case['next_gate']!r}")
        if "next_gate_unassigned" in case:
            _expect(mismatches, where, gate.get("unassigned") == case["next_gate_unassigned"], "next gate assignment differs")
        if "gate_chain" in case:
            _expect(mismatches, where, list(verdict["gate_chain"]) == case["gate_chain"], f"gate chain {verdict['gate_chain']}")
        gating = sorted(item["key"] for item in verdict["evidence"] if item["gates"])
        if "gating" in case:
            _expect(mismatches, where, gating == sorted(case["gating"]), f"gating evidence {gating}")
        evidence = {item["key"]: item for item in verdict["evidence"]}
        for excluded, reason in case.get("excluded", {}).items():
            item = evidence.get(excluded)
            _expect(
                mismatches,
                where,
                item is not None and not item["gates"] and str(item.get("excluded_reason") or "").startswith(reason),
                f"{excluded} should be excluded as {reason!r}",
            )
        for context in case.get("context_includes", []):
            _expect(mismatches, where, context in evidence and not evidence[context]["gates"], f"{context} should be context")
        for found, methods in case.get("discovered", {}).items():
            actual = list((evidence.get(found) or {}).get("discovered_by", []))
            _expect(mismatches, where, actual == methods, f"{found} discovered by {actual}, expected {methods}")
        keys = [item["key"] for item in verdict["evidence"]]
        _expect(mismatches, where, len(keys) == len(set(keys)), "evidence lists a ticket twice")
        if "link_proposals" in case:
            targets = sorted(item["target"] for item in verdict["link_proposals"])
            _expect(mismatches, where, targets == sorted(case["link_proposals"]), f"link proposals {targets}")
        for flag in case.get("flags_include", []):
            _expect(mismatches, where, any(f == flag or f.startswith(flag + ":") for f in verdict["flags"]), f"missing flag {flag}")
        for flag in case.get("flags_exclude", []):
            _expect(mismatches, where, not any(f == flag or f.startswith(flag + ":") for f in verdict["flags"]), f"unexpected flag {flag}")
        for veto in case.get("vetoes_include", []):
            _expect(mismatches, where, any(v.startswith(veto) for v in verdict["vetoes"]), f"missing veto {veto}")
        for prefix in case.get("needs_decision_prefixes", []):
            _expect(mismatches, where, any(n.startswith(prefix) for n in verdict["needs_decision"]), f"missing decision item {prefix}")
        if case.get("needs_decision_empty"):
            _expect(mismatches, where, not verdict["needs_decision"], f"unexpected decision items {verdict['needs_decision']}")
        if "not_tier" in case:
            _expect(mismatches, where, verdict["tier"] != case["not_tier"], f"must not reach tier {case['not_tier']}")
        for field, value in case.get("umbrella", {}).items():
            actual = (verdict.get("umbrella") or {}).get(field)
            if isinstance(value, list):
                actual = list(actual or [])
            _expect(mismatches, where, actual == value, f"umbrella {field} {actual!r} != {value!r}")
    for field, value in variant.get("totals", {}).items():
        actual = document["totals"].get(field)
        _expect(mismatches, f"{variant['name']}:totals", actual == value, f"{field} {actual!r} != {value!r}")
    return mismatches


def command_selftest(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    fixture = Path(os.path.abspath(args.fixture_dir)) if args.fixture_dir else root.joinpath(*GOLDEN_FIXTURE)
    snapshot = load_snapshot(fixture / "snapshot.json", root)
    expectations = read_json(fixture / "expectations.json")
    config = load_config(root)
    as_of = _as_of(expectations.get("as_of"), captured_at(snapshot))
    mismatches: list[str] = []
    variants = []
    with tempfile.TemporaryDirectory(prefix="eng-uat-triage-selftest-") as scratch:
        for variant in expectations.get("variants", []):
            ledger_name = variant.get("ledger")
            outcome = classify_and_render(
                snapshot,
                plugin_root=root,
                config=config,
                ledger=Ledger.load(fixture / ledger_name) if ledger_name else Ledger(),
                as_of=as_of,
                run_id=f"selftest-{variant['name']}",
                out_dir=Path(scratch) / variant["name"],
                include_pre_dev=False,
                keys=(),
                previous=None,
                render=RenderOptions(None, DEFAULT_CANVAS_NAME, "all", 6),
            )
            found = benchmark_mismatches(outcome.document, variant)
            variants.append({"cases": len(variant.get("cases", {})), "mismatches": len(found), "name": variant["name"]})
            mismatches.extend(found)
    payload = {"command": "selftest", "exit_code": 0 if not mismatches else 4, "mismatches": mismatches, "variants": variants}
    if mismatches:
        _emit(args, payload, [f"mismatch {item}" for item in mismatches])
        raise SelftestMismatch(f"{len(mismatches)} benchmark expectations failed")
    _emit(args, payload, [f"selftest passed: {item['name']} ({item['cases']} cases)" for item in variants])
    return EXIT_OK


def _fingerprint_from_run(state: StatePaths, run: str | None, key: str) -> str | None:
    if run is None:
        return None
    try:
        run_id = _resolve_run(state, run)
    except OperationalError:
        return None
    path = state.run_dir(run_id) / "triage.json"
    if not path.is_file():
        return None
    document = read_json(path)
    for verdict in [*document.get("escalations", []), *document.get("umbrellas", [])]:
        if verdict["key"] == key:
            return verdict.get("evidence_fingerprint")
    return None


def command_record_decision(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    state = resolve_state_paths(args.state_dir, root)
    key = parse_key_list(args.key)
    if len(key) != 1:
        raise UsageError("--key takes exactly one issue key")
    parse_decision(args.decision)
    at = parse_date(args.at)
    if at is None or len(args.at.strip()) != 10:
        raise UsageError("--at must be a YYYY-MM-DD date")
    if not args.by.strip() or not args.rationale.strip():
        raise UsageError("--by and --rationale must not be empty")
    entry = DecisionEntry(
        key=key[0],
        decision=args.decision.strip(),
        by=args.by.strip(),
        at=at,
        rationale=args.rationale.strip(),
        fingerprint=_fingerprint_from_run(state, args.run, key[0]),
        recorded_at=utc_now(),
    )
    ledger_path = Path(os.path.abspath(args.ledger)) if args.ledger else state.ledger
    append_entry(ledger_path, entry)
    payload = {"command": "record-decision", "entry": entry.to_json(), "exit_code": EXIT_OK, "ledger": str(ledger_path)}
    fingerprint = "with" if entry.fingerprint else "without"
    _emit(args, payload, [f"recorded {entry.decision} for {entry.key} ({fingerprint} an evidence fingerprint) in {ledger_path}"])
    return EXIT_OK


def command_diff(args: argparse.Namespace, runtime: Runtime) -> int:
    root = _plugin_root()
    state = resolve_state_paths(args.state_dir, root)
    before_id = _resolve_run(state, args.from_run)
    after_id = _resolve_run(state, args.to_run)
    before = read_json(state.run_dir(before_id) / "triage.json")
    after = read_json(state.run_dir(after_id) / "triage.json")
    changes = diff_reports(before, after)
    payload = {"changes": to_jsonable(changes), "command": "diff", "exit_code": EXIT_OK, "from": before_id, "to": after_id}
    lines = [f"diff {before_id} -> {after_id}"]
    lines += [f"added {key}" for key in changes.added]
    lines += [f"removed {key}" for key in changes.removed]
    lines += [f"{item.key} {item.field}: {item.before} -> {item.after}" for item in changes.changed]
    if len(lines) == 1:
        lines.append("no verdict changes")
    _emit(args, payload, lines)
    return EXIT_OK


def _add_common(parser: argparse.ArgumentParser, *, state: bool = True) -> None:
    parser.add_argument("--format", choices=("text", "json"), default="text", help="stdout format (default text)")
    if state:
        parser.add_argument("--state-dir", help="state directory (default %%USERPROFILE%%\\.eng-uat-triage)")


def _add_render(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--canvas-dir", help="write <dir>/<canvas-name>.canvas.tsx (the workspace canvases folder)")
    parser.add_argument("--canvas-name", default=DEFAULT_CANVAS_NAME, help="canvas file stem (default eng-uat-triage)")
    parser.add_argument(
        "--teams-section",
        choices=("all", *TEAMS_SECTIONS),
        default="all",
        help="render one Teams section into teams.txt (default all)",
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="audit_pipeline.py",
        description=(
            "Read-only ENG/UAT escalation triage: traces dev fixes through customer-scoped QA and "
            "deployment gates and classifies each escalation on a verification ladder. Requires Python 3.10+."
        ),
        epilog=(
            "Exit codes: 0 ok; 1 auth, network, budget, lock, or incomplete data (nothing rendered); "
            "2 usage or config error; 3 finished with data-quality items to review; 4 selftest mismatch."
        ),
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    commands = parser.add_subparsers(dest="command", required=True)

    run = commands.add_parser("run", help="collect from Jira, snapshot, classify, and render")
    _add_common(run)
    _add_render(run)
    run.add_argument("--keys", help="comma-separated escalation keys to re-check")
    run.add_argument("--include-pre-dev", action="store_true", help="also classify escalations still in triage or review")
    run.add_argument("--window-days", type=int, help="delivery index window in days (default from policy)")
    run.add_argument("--stale-days", type=int, help="days without activity before a gate is stalled")
    run.add_argument("--env-file", help="KEY=VALUE file with ATLASSIAN_SITE, ATLASSIAN_EMAIL, ATLASSIAN_API_TOKEN")
    run.add_argument("--refresh", action="store_true", help="bypass catalog, version, and comment caches")
    run.add_argument("--no-comments", action="store_true", help="skip comment collection")
    run.add_argument("--max-requests", type=int, help="request budget for this run (default from policy)")
    run.add_argument("--as-of", help=argparse.SUPPRESS)
    run.add_argument("--run-id", help=argparse.SUPPRESS)
    run.set_defaults(handler=command_run)

    replay = commands.add_parser("replay", help="re-classify a saved snapshot without network access")
    _add_common(replay)
    _add_render(replay)
    replay.add_argument("--run", default="latest", help="run id to replay (default latest)")
    replay.add_argument("--as-of", help="classification time (default: the snapshot capture time)")
    replay.add_argument("--ledger", help="decision log path (default state decisions.jsonl)")
    replay.add_argument("--run-id", help=argparse.SUPPRESS)
    replay.set_defaults(handler=command_replay)

    classify = commands.add_parser("classify", help="classify any snapshot file offline")
    _add_common(classify)
    _add_render(classify)
    classify.add_argument("--snapshot", required=True, help="snapshot.v1 JSON file")
    classify.add_argument("--ledger", help="decision log to apply (default none)")
    classify.add_argument("--as-of", help="classification time (default: the snapshot capture time)")
    classify.add_argument("--out-dir", help="output directory (default a new run under the state directory)")
    classify.add_argument("--keys", help="treat these keys as explicitly requested")
    classify.add_argument("--include-pre-dev", action="store_true", help="also classify pre-development escalations")
    classify.add_argument("--run-id", help="run id recorded in the outputs")
    classify.set_defaults(handler=command_classify)

    doctor = commands.add_parser("doctor", help="preflight: packaging, config, state, credentials, Jira catalogs")
    _add_common(doctor)
    doctor.add_argument("--env-file", help="KEY=VALUE credentials file")
    doctor.add_argument("--offline", action="store_true", help="skip Jira calls and treat missing credentials as a warning")
    doctor.set_defaults(handler=command_doctor)

    selftest = commands.add_parser("selftest", help="classify the bundled golden benchmark and compare")
    _add_common(selftest, state=False)
    selftest.add_argument("--fixture-dir", help=argparse.SUPPRESS)
    selftest.set_defaults(handler=command_selftest)

    record = commands.add_parser("record-decision", help="append a human decision to decisions.jsonl")
    _add_common(record)
    record.add_argument("--key", required=True)
    record.add_argument("--decision", required=True, help="close | keep | ignore-evidence:<KEY> | scope:<CODE,CODE>")
    record.add_argument("--by", required=True)
    record.add_argument("--at", required=True, help="decision date YYYY-MM-DD")
    record.add_argument("--rationale", required=True)
    record.add_argument("--run", default="latest", help="run whose evidence fingerprint to bind (default latest)")
    record.add_argument("--ledger", help="decision log path (default state decisions.jsonl)")
    record.set_defaults(handler=command_record_decision)

    diff = commands.add_parser("diff", help="compare two runs")
    _add_common(diff)
    diff.add_argument("--from", dest="from_run", required=True)
    diff.add_argument("--to", dest="to_run", default="latest")
    diff.set_defaults(handler=command_diff)
    return parser


def main(
    argv: Sequence[str] | None = None,
    *,
    transport: Transport | None = None,
    environ: Mapping[str, str] | None = None,
    sleep: Callable[[float], None] | None = None,
) -> int:
    if sys.version_info < (3, 10):
        sys.stderr.write("error: eng-uat-triage requires Python 3.10 or newer\n")
        return EXIT_OPERATIONAL
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure is not None:
            try:
                reconfigure(encoding="utf-8")
            except (ValueError, OSError):
                pass
    parser = build_parser()
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return int(exc.code or 0)
    runtime = Runtime(transport=transport, environ=os.environ if environ is None else environ, sleep=sleep)
    try:
        return int(args.handler(args, runtime))
    except TriageError as exc:
        sys.stderr.write(f"error: {exc}\n")
        if getattr(args, "format", "text") == "json" and not isinstance(exc, SelftestMismatch):
            sys.stdout.write(
                stable_json_text({"command": args.command, "error": str(exc), "exit_code": exc.exit_code}, compact=True)
                + "\n"
            )
        return exc.exit_code
