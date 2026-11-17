"""Command-line entry: every command prints one JSON document that carries a final_state."""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import zipfile
from dataclasses import asdict
from pathlib import Path
from typing import Any, Callable

from . import __version__
from .config import load_config
from .device import Device
from .emulator import load_emulator_config, setup_emulator
from .decide import sync_baseline_of
from .errors import EXIT_OK, ReproError, UsageError
from .form_driver import Station
from .helpers import check_agent_ui, ensure_helpers, helper_statuses
from .jobs import Job, JobStore
from .locks import TabletLock
from .paths import installed_plugin_root, resolve_state_paths
from .serialization import read_json
from .sync import (
    Context,
    await_sync,
    confirm_applied,
    lookup,
    plan,
    pull_and_publish,
    resolve_ticket,
    run_form,
    run_sync,
    selection_json,
    status,
)
from .tablet_state import read_selection, read_sync_state
from .ticket import load_brands, ticket_facts


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="repro.py", description="Ziosk sync-tablet repro environment tooling.")
    parser.add_argument("--version", action="version", version=__version__)
    parser.add_argument("--state-dir", help="per-user state folder (default %%LOCALAPPDATA%%\\ziosk-repro-env)")
    parser.add_argument("--depot-root", help="override config depot_root (default C:\\system_depot)")
    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("status", help="read-only snapshot of the sync tablet")
    commands.add_parser("verify-device", help="read-only preflight: tablet, helpers, Agent UI bundle")

    plan_parser = commands.add_parser("plan", help="read-only preview of what sync would do")
    _add_request(plan_parser)
    _add_max_age(plan_parser)

    resolve_parser = commands.add_parser("resolve", help="ticket JSON -> exact Lab Mode site and ranked groups (no submit)")
    resolve_parser.add_argument("--ticket", required=True, help="Jira issue JSON saved from the Atlassian MCP")
    _add_lock_wait(resolve_parser)

    lookup_parser = commands.add_parser("lookup", help="search Lab Mode sites (and a site's groups) without submitting")
    lookup_parser.add_argument("--query", help="site code prefix, at least 3 characters, e.g. TXRHLAB")
    lookup_parser.add_argument("--site", help="exact site code: also list its groups")
    _add_lock_wait(lookup_parser)

    helpers_parser = commands.add_parser("ensure-helpers", help="install the Ziosk-signed Appium helpers if missing")
    _add_helpers(helpers_parser)
    _add_lock_wait(helpers_parser)

    select_parser = commands.add_parser("select", help="switch the tablet to SITE / GROUP through Lab Mode")
    _add_request(select_parser)
    _add_station(select_parser)
    select_parser.add_argument("--dry-run", action="store_true", help="choose SITE / GROUP, then close without Update Settings")
    _add_helpers(select_parser)
    _add_lock_wait(select_parser)

    await_parser = commands.add_parser("await-sync", help="wait for the tablet to finish syncing SITE / GROUP")
    _add_request(await_parser)
    _add_budget(await_parser)
    _add_lock_wait(await_parser)

    pull_parser = commands.add_parser("pull", help="pull, verify, and publish the tablet's current sync of SITE / GROUP")
    _add_request(pull_parser)
    _add_lock_wait(pull_parser)

    sync_parser = commands.add_parser("sync", help="the sync unit: switch if needed, wait, pull, verify, publish")
    _add_request(sync_parser)
    _add_station(sync_parser)
    _add_budget(sync_parser)
    _add_max_age(sync_parser)
    _add_helpers(sync_parser)
    _add_lock_wait(sync_parser)

    emulator_parser = commands.add_parser(
        "setup-emulator", help="main agent: tag worktrees + compat patch, then ziosk-emulator Setup for a depot entry"
    )
    emulator_parser.add_argument("--entry", required=True, help="depot entry published by sync, e.g. sync_TXRHLAB9090_...")
    emulator_parser.add_argument("--ticket", help="Jira issue JSON: names the worktree folder and cross-checks versions")
    emulator_parser.add_argument("--key", help="folder name under the worktree root when no --ticket is given")
    emulator_parser.add_argument("--zapp-version", help="build this zapp tag instead of the site's version")
    emulator_parser.add_argument("--no-compat", action="store_true", help="skip the Appium compat patch")
    emulator_parser.add_argument("--plan-only", action="store_true", help="create worktrees, then run Setup -PlanOnly")
    emulator_parser.add_argument("--emulator-plugin", help="path to the ziosk-emulator plugin root")
    return parser


def _add_request(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--site", required=True, help="exact JetStream site code, e.g. TXRHLAB9090")
    parser.add_argument("--group", required=True, help="exact group name, e.g. Dining_zMini_UAT")


def _add_station(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--center", required=True, help="Center number for Lab Mode, e.g. 1")
    parser.add_argument("--table", required=True, help="Table number for Lab Mode, e.g. 12")
    parser.add_argument("--pos-ip", required=True, help="POS IP address for Lab Mode, e.g. 192.168.0.1")


def _station(args: argparse.Namespace) -> Station:
    return Station(center=args.center, table=args.table, pos_ip=args.pos_ip)


def _add_budget(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--budget-minutes", type=float, default=120, help="how long to wait for the sync (default 120)")


def _add_max_age(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--max-age-hours", type=float, default=24,
        help="reuse a verified entry this young without switching the tablet (default 24, 0 = always check)",
    )


def _add_helpers(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--helpers", help="zip or folder of the Ziosk-signed Appium helper APKs")


def _add_lock_wait(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--lock-wait-minutes", type=float, default=0, help="wait this long for a busy tablet")


def make_context(args: argparse.Namespace) -> Context:
    root = installed_plugin_root()
    config = load_config(root, depot_root=args.depot_root)
    state = resolve_state_paths(args.state_dir, root)
    device = Device(config.serial, pinned_serial=config.serial, su_path=config.su_path)
    device.require_online()
    return Context(config=config, device=device, state=state, jobs=JobStore(state.jobs))


def helpers_source(ctx: Context, raw: str | None) -> Path | None:
    """An explicit --helpers is copied into the state folder so later runs can reinstall without it."""

    cached = ctx.state.root / "helpers"
    if raw:
        source = Path(raw)
        if not source.exists():
            raise UsageError(f"--helpers {source} does not exist")
        cached.mkdir(parents=True, exist_ok=True)
        if source.is_file():
            with zipfile.ZipFile(source) as archive:
                archive.extractall(cached)
        else:
            for apk in source.rglob("*.apk"):
                shutil.copy2(apk, cached / apk.name)
        return cached
    return cached if cached.is_dir() and any(cached.rglob("*.apk")) else None


def _locked(ctx: Context, job: Job, args: argparse.Namespace, work: Callable[[], dict[str, Any]]) -> dict[str, Any]:
    lock = TabletLock(ctx.state.locks, ctx.config.serial, owner={"job_id": job.job_id, "command": args.command})
    with lock.acquire(wait_seconds=args.lock_wait_minutes * 60, poll_seconds=ctx.config.timeouts.poll_seconds):
        try:
            result = work()
        except ReproError as error:
            job.final_state = error.final_state
            job.result = error.to_json()
            ctx.jobs.save(job)
            raise
    job.final_state = result.get("final_state")
    job.result = result
    ctx.jobs.save(job)
    return {**result, "job_id": job.job_id}


def _request_job(ctx: Context, args: argparse.Namespace) -> Job:
    return ctx.jobs.latest_open(args.site, args.group) or ctx.jobs.new(args.site, args.group)


def _select(ctx: Context, job: Job, args: argparse.Namespace) -> dict[str, Any]:
    job.previous_selection = selection_json(read_selection(ctx.device))
    job.sync_baseline = sync_baseline_of(read_sync_state(ctx.device))
    job.record("helpers", **ensure_helpers(ctx.device, ctx.config, helpers_source(ctx, args.helpers)))
    job.record("agent_ui", **check_agent_ui(ctx.device, ctx.config, ctx.state.root / "cache"))
    station = _station(args)
    result = run_form(ctx, job, args.site, args.group, station, submit=not args.dry_run)
    if args.dry_run:
        return {
            "final_state": "dry_run",
            "site": result.site.label if result.site else None,
            "group": args.group,
            "station": asdict(station),
            "groups": result.groups,
            "timings": result.timings,
            "selection": job.previous_selection,
        }
    job.submitted_at_device = result.submitted_at_device
    job.record(
        "submitted",
        site=result.site.label if result.site else None,
        groups=result.groups,
        station=asdict(station),
        timings=result.timings,
    )
    ctx.jobs.save(job)
    applied = confirm_applied(ctx, args.site, args.group)
    return {
        "final_state": "in_progress",
        "selection": selection_json(applied),
        "previous_selection": job.previous_selection,
        "submitted_at_device": job.submitted_at_device,
    }


def _await(ctx: Context, job: Job, args: argparse.Namespace) -> dict[str, Any]:
    snapshot = await_sync(ctx, job, args.site, args.group, budget_seconds=args.budget_minutes * 60)
    return {"final_state": "synced", "manifest_id": snapshot.sync.manifest_current, "sync_status": snapshot.sync.status}


def _setup_emulator(args: argparse.Namespace) -> dict[str, Any]:
    root = installed_plugin_root()
    config = load_config(root, depot_root=args.depot_root)
    facts = ticket_facts(read_json(Path(args.ticket)), load_brands(root)) if args.ticket else None
    return setup_emulator(
        root,
        load_emulator_config(root),
        config.depot_root,
        args.entry,
        ticket_key=(facts.key if facts else None) or args.key,
        ticket_versions=facts.versions if facts else [],
        zapp_override=args.zapp_version,
        compat=not args.no_compat,
        plan_only=args.plan_only,
        emulator_plugin=args.emulator_plugin,
    )


def run_command(args: argparse.Namespace) -> dict[str, Any]:
    if args.command == "setup-emulator":
        return _setup_emulator(args)
    ctx = make_context(args)
    if args.command == "status":
        return status(ctx)
    if args.command == "verify-device":
        return {
            **status(ctx),
            "final_state": "device_ok",
            "helpers": [asdict(helper) | {"ok": helper.ok} for helper in helper_statuses(ctx.device, ctx.config)],
            "agent_ui": check_agent_ui(ctx.device, ctx.config, ctx.state.root / "cache"),
        }
    if args.command == "plan":
        return plan(ctx, args.site, args.group, max_age_hours=args.max_age_hours)
    if args.command == "resolve":
        facts = ticket_facts(read_json(Path(args.ticket)), load_brands(installed_plugin_root()))
        job = ctx.jobs.new(facts.key or "ticket", "resolve")
        return _locked(ctx, job, args, lambda: resolve_ticket(ctx, job, facts))
    if args.command == "lookup":
        if not args.site and not (args.query and len(args.query) >= 3):
            raise UsageError("lookup needs --query with at least 3 characters, or --site")
        job = ctx.jobs.new(args.site or args.query, "lookup")
        return _locked(ctx, job, args, lambda: lookup(ctx, job, args.query or "", args.site))
    if args.command == "ensure-helpers":
        job = ctx.jobs.new("helpers", "ensure")
        return _locked(
            ctx, job, args,
            lambda: {"final_state": "helpers_ok", **ensure_helpers(ctx.device, ctx.config, helpers_source(ctx, args.helpers))},
        )
    job = _request_job(ctx, args)
    if args.command == "select":
        return _locked(ctx, job, args, lambda: _select(ctx, job, args))
    if args.command == "await-sync":
        return _locked(ctx, job, args, lambda: _await(ctx, job, args))
    if args.command == "pull":
        return _locked(ctx, job, args, lambda: pull_and_publish(ctx, args.site, args.group, job))
    if args.command == "sync":
        return _locked(
            ctx, job, args,
            lambda: run_sync(
                ctx, job, args.site, args.group, _station(args),
                budget_seconds=args.budget_minutes * 60,
                max_age_hours=args.max_age_hours,
                helpers_source=helpers_source(ctx, args.helpers),
            ),
        )
    raise AssertionError(f"unhandled command {args.command}")


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        result, exit_code = run_command(args), EXIT_OK
    except ReproError as error:
        result, exit_code = error.to_json(), error.exit_code
    print(json.dumps(result, indent=2, sort_keys=True, ensure_ascii=False))
    sys.stdout.flush()
    return exit_code
