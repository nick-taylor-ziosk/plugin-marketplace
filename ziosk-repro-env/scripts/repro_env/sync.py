"""Orchestrates one sync request on the pinned tablet: select, wait, pull, verify, publish."""

from __future__ import annotations

import shutil
import sys
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable

from . import __version__
from .appium_client import Session, wait_until
from .appium_server import AppiumServer
from .config import TabletConfig
from .decide import AWAIT_SYNC, CACHED, PULL, SELECT, WAIT_ONLINE, decide, sync_baseline_of, sync_done
from .device import Device
from .errors import (
    DeviceError,
    DeviceOfflineError,
    FormError,
    SelectionNotAppliedError,
    SiteAmbiguousError,
    SiteNotFoundError,
    SyncFailedError,
    SyncStillRunning,
    UsageError,
    VerifyError,
)
from .form_driver import (
    SERVER_RESULT_LIMIT,
    Evidence,
    FormResult,
    LabModeForm,
    Station,
    fill_lab_mode,
    lookup_matching,
    lookup_sites,
    parse_site_option,
)
from .ticket import TicketFacts, rank_groups, suggested_group
from .helpers import check_agent_ui, ensure_helpers, helper_statuses
from .jobs import Job, JobStore, utc_now
from .manifest import MANIFEST_DB, load_manifest
from .paths import StatePaths
from .publish import DepotEntry, entry_name, find_entries, publish, staging_dir
from .pull import plan_members, pull_to_staging
from .tablet_state import Selection, Snapshot, read_selection, read_snapshot, read_sync_state
from .verify import verify_tree
from .versions import site_versions


def stderr_log(message: str) -> None:
    print(f"[repro-env {utc_now()}] {message}", file=sys.stderr, flush=True)


@dataclass
class Context:
    config: TabletConfig
    device: Device
    state: StatePaths
    jobs: JobStore
    log: Callable[[str], None] = stderr_log


def selection_json(selection: Selection | None) -> dict[str, Any] | None:
    if selection is None:
        return None
    return {
        "site_code": selection.site_code,
        "site_name": selection.site_name,
        "site_id": selection.site_id,
        "group_name": selection.group_name,
        "group_id": selection.group_id,
    }


def status(ctx: Context) -> dict[str, Any]:
    snapshot = read_snapshot(ctx.device)
    return {"final_state": "status", "serial": ctx.config.serial, "tablet": snapshot.to_json()}


def require_synced_on(snapshot: Snapshot, site_code: str, group_name: str) -> None:
    if snapshot.selection is None or snapshot.sync is None:
        raise UsageError("tablet state is unreadable; is it online and booted?")
    if not snapshot.selection.matches(site_code, group_name):
        raise UsageError(
            f"tablet is on {snapshot.selection.site_code} / {snapshot.selection.group_name}, "
            f"not {site_code} / {group_name}; run sync instead of pull"
        )
    if not snapshot.sync.settled:
        raise SyncFailedError(f"tablet has not finished syncing (sync_status={snapshot.sync.status!r})")


def _load_staged_manifest(ctx: Context, staging: Path, manifest_id: str):
    staged = staging / "jetstream" / "ManifestModel.db"
    if not staged.is_file():
        staged = staging.parent / f"{staging.name}.ManifestModel.db"
        staged.write_bytes(ctx.device.read_protected(MANIFEST_DB))
    return load_manifest(staged, manifest_id)


def pull_and_publish(ctx: Context, site_code: str, group_name: str, job: Job) -> dict[str, Any]:
    snapshot = read_snapshot(ctx.device)
    require_synced_on(snapshot, site_code, group_name)
    manifest_id = snapshot.sync.manifest_current
    name = entry_name(ctx.config.entry_prefix, site_code, group_name, manifest_id)
    existing = find_entries(ctx.config.depot_root, site_code=site_code, group_name=group_name, manifest_id=manifest_id)
    if existing:
        job.record("cached", entry=existing[0].name)
        return cached_result(existing[0].name, existing[0].path, existing[0].provenance)

    staging = staging_dir(ctx.config.depot_root, job.job_id)
    for leftover in staging.parent.glob(f"*_{site_code}_{group_name}"):
        shutil.rmtree(leftover, ignore_errors=True)
    members = plan_members(ctx.device, ctx.config)
    ctx.log(f"pulling {len(members)} trees/files into {staging}")
    job.record("pull_started", members=members, staging=str(staging))
    pull_report = pull_to_staging(ctx.device, members, staging)
    ctx.log(f"pulled {pull_report.files} files, {pull_report.bytes} bytes; verifying")

    after = read_sync_state(ctx.device)
    if after.manifest_current != manifest_id or not after.settled:
        raise VerifyError(
            "the tablet's manifest changed while pulling; rerun sync",
            before=manifest_id,
            after=after.manifest_current,
            staging=str(staging),
        )
    manifest = _load_staged_manifest(ctx, staging, manifest_id)
    verification = verify_tree(staging, manifest, localized_paths=ctx.config.localized_paths)
    job.record("verified", **verification.to_json(limit=5))
    if not verification.ok:
        raise VerifyError(
            f"{len(verification.missing)} missing and {len(verification.mismatched)} mismatched files vs manifest {manifest_id}",
            verify=verification.to_json(),
            staging=str(staging),
        )

    provenance = {
        "tool_version": __version__,
        "created_at": utc_now(),
        "job_id": job.job_id,
        "tablet": {
            "serial": ctx.config.serial,
            "build": snapshot.build,
            "device_time": snapshot.device_time,
        },
        "selection": selection_json(snapshot.selection),
        "previous_selection": job.previous_selection,
        "sync": {
            "manifest_id": manifest_id,
            "manifest_prior": snapshot.sync.manifest_prior,
            "status": snapshot.sync.status,
            "completed_at_device": snapshot.sync.completed_at,
            "submitted_at_device": job.submitted_at_device,
            "submit_marker_ms": snapshot.sync.submitted_at_ms,
        },
        "versions": site_versions(manifest, snapshot.versions),
        "manifest": {
            "files": len(manifest.files),
            "unpathed_rows": manifest.unpathed_rows,
            "overrides": [asdict(override) for override in manifest.overrides],
        },
        "pull": pull_report.to_json(),
        "verify": verification.to_json(),
    }
    path, published_now = publish(staging, ctx.config.depot_root, name, provenance)
    job.record("published" if published_now else "cached", entry=name, path=str(path))
    if not published_now:
        return cached_result(name, path, provenance)
    return {
        "final_state": "ready",
        "entry": name,
        "path": str(path),
        "provenance": str(path / "sync-provenance.json"),
        "selection": provenance["selection"],
        "manifest_id": manifest_id,
        "versions": provenance["versions"],
        "verify": {key: provenance["verify"][key] for key in ("expected", "matched", "localized", "ok")},
    }


def session_capabilities(config: TabletConfig) -> dict[str, Any]:
    return {
        "platformName": "Android",
        "appium:automationName": "UiAutomator2",
        "appium:udid": config.serial,
        "appium:skipServerInstallation": True,
        "appium:noReset": True,
        "appium:newCommandTimeout": 180,
    }


def run_form(
    ctx: Context, job: Job, site_code: str, group_name: str, station: Station, *, submit: bool, attempts: int = 2
) -> FormResult:
    with AppiumServer(ctx.config, ctx.state.logs):
        for attempt in range(1, attempts + 1):
            evidence = Evidence(ctx.state.evidence(job.job_id) / f"form-{attempt}")
            with Session.create(ctx.config.appium_url, session_capabilities(ctx.config)) as session:
                form = LabModeForm(session, ctx.device, ctx.config, evidence)
                try:
                    return fill_lab_mode(form, site_code, group_name, station, submit=submit)
                except FormError as error:
                    job.record("form_failed", attempt=attempt, error=str(error), evidence=str(evidence.directory))
                    ctx.jobs.save(job)
                    if form.result.submitted or attempt == attempts:
                        raise
    raise AssertionError("unreachable")


def lookup(ctx: Context, job: Job, query: str, site_code: str | None) -> dict[str, Any]:
    with AppiumServer(ctx.config, ctx.state.logs):
        evidence = Evidence(ctx.state.evidence(job.job_id) / "lookup")
        with Session.create(ctx.config.appium_url, session_capabilities(ctx.config)) as session:
            result = lookup_sites(LabModeForm(session, ctx.device, ctx.config, evidence), query, site_code=site_code)
    options = [option for option in map(parse_site_option, result.site_options) if option]
    return {
        "final_state": "lookup",
        "query": site_code or query,
        "sites": [{"code": option.code, "name": option.name} for option in options],
        "possibly_truncated": bool(options) and options[0].total >= SERVER_RESULT_LIMIT,
        "groups": result.groups if site_code else None,
    }


def resolve_ticket(ctx: Context, job: Job, facts: TicketFacts) -> dict[str, Any]:
    if not facts.site_candidates:
        raise SiteNotFoundError("the ticket names no site code or lab this tool recognizes; pass --site", ticket=facts.to_json())
    searched = []
    with AppiumServer(ctx.config, ctx.state.logs):
        for index, candidate in enumerate(facts.site_candidates, start=1):
            evidence = Evidence(ctx.state.evidence(job.job_id) / f"resolve-{index}")
            with Session.create(ctx.config.appium_url, session_capabilities(ctx.config)) as session:
                form = LabModeForm(session, ctx.device, ctx.config, evidence)
                options, result = lookup_matching(form, candidate.query, candidate.matches)
            hits = [option for option in options if candidate.matches(option.code)]
            searched.append({
                "candidate": candidate.to_json(),
                "matches": [option.label for option in hits],
                "possibly_truncated": bool(options) and options[0].total >= SERVER_RESULT_LIMIT,
                "groups": result.groups if len(hits) == 1 else [],
                "site": hits[0] if len(hits) == 1 else None,
            })
    resolved = [item for item in searched if item["site"] is not None]
    report = [{key: value for key, value in item.items() if key != "site"} for item in searched]
    if not resolved:
        raise SiteNotFoundError("no ticket candidate matched exactly one Lab Mode site", searched=report, ticket=facts.to_json())
    if len({item["site"].code for item in resolved}) > 1:
        raise SiteAmbiguousError("the ticket matches more than one Lab Mode site", searched=report, ticket=facts.to_json())
    site = resolved[0]["site"]
    ranked = rank_groups(resolved[0]["groups"], facts.group_hints)
    return {
        "final_state": "resolved",
        "site": {"code": site.code, "name": site.name},
        "groups": ranked,
        "suggested_group": suggested_group(ranked),
        "ticket": facts.to_json(),
        "searched": report,
    }


def confirm_applied(ctx: Context, site_code: str, group_name: str) -> Selection:
    def applied() -> Selection | None:
        current = read_selection(ctx.device)
        return current if current.matches(site_code, group_name) else None

    selection = wait_until(applied, timeout=ctx.config.timeouts.applied_seconds, interval=2)
    if selection is None:
        raise SelectionNotAppliedError(
            f"Update Settings was pressed but the tablet does not report {site_code} / {group_name}",
            observed=selection_json(read_selection(ctx.device)),
        )
    return selection


def await_sync(ctx: Context, job: Job, site_code: str, group_name: str, *, budget_seconds: float) -> Snapshot:
    deadline = time.monotonic() + budget_seconds
    offline_since: float | None = None
    last_status: str | None = None
    while True:
        try:
            snapshot = read_snapshot(ctx.device, with_versions=False)
        except DeviceError:
            snapshot = Snapshot(False, False, None, None, None, None, {}, None)
        if not snapshot.online or not snapshot.boot_completed or snapshot.sync is None:
            offline_since = offline_since or time.monotonic()
            if time.monotonic() - offline_since > ctx.config.timeouts.offline_seconds:
                raise DeviceOfflineError("sync tablet stayed offline or booting past the offline limit")
        else:
            offline_since = None
            if not snapshot.selection.matches(site_code, group_name):
                raise SelectionNotAppliedError(
                    "tablet selection changed while waiting for the sync", observed=selection_json(snapshot.selection)
                )
            if snapshot.sync.status != last_status:
                last_status = snapshot.sync.status
                job.record("sync_status", status=last_status, manifest_current=snapshot.sync.manifest_current,
                           manifest_synced=snapshot.sync.manifest_synced)
                ctx.jobs.save(job)
                ctx.log(f"sync_status={last_status}")
            if sync_done(snapshot.sync, job.sync_baseline):
                return snapshot
        if time.monotonic() >= deadline:
            raise SyncStillRunning(
                f"sync not finished within {budget_seconds:.0f}s; rerun the same command to resume",
                sync_status=last_status,
            )
        time.sleep(ctx.config.timeouts.poll_seconds)


def fresh_entry(entries: list[DepotEntry], max_age_hours: float) -> DepotEntry | None:
    if max_age_hours <= 0 or not entries:
        return None
    newest = entries[0]
    created = datetime.strptime(newest.created_at, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    return newest if datetime.now(timezone.utc) - created <= timedelta(hours=max_age_hours) else None


def plan(ctx: Context, site_code: str, group_name: str, *, max_age_hours: float) -> dict[str, Any]:
    snapshot = read_snapshot(ctx.device)
    entries = find_entries(ctx.config.depot_root, site_code=site_code, group_name=group_name)
    fresh = fresh_entry(entries, max_age_hours)
    decision = decide(
        site_code, group_name, snapshot,
        cached_manifests=frozenset(entry.manifest_id for entry in entries),
        fresh_cached_manifest=fresh.manifest_id if fresh else None,
        sync_baseline=None,
    )
    return {
        "final_state": "plan",
        "request": {"site_code": site_code, "group_name": group_name},
        "next_step": decision.step,
        "reason": decision.reason,
        "current_selection": selection_json(snapshot.selection),
        "tablet_switch": decision.step == SELECT,
        "helpers": [asdict(status) for status in helper_statuses(ctx.device, ctx.config)],
        "depot_entries": [{"entry": entry.name, "manifest_id": entry.manifest_id, "created_at": entry.created_at} for entry in entries],
    }


def run_sync(
    ctx: Context,
    job: Job,
    site_code: str,
    group_name: str,
    station: Station,
    *,
    budget_seconds: float,
    max_age_hours: float,
    helpers_source: Path | None,
) -> dict[str, Any]:
    selected_this_run = False
    while True:
        snapshot = read_snapshot(ctx.device)
        entries = find_entries(ctx.config.depot_root, site_code=site_code, group_name=group_name)
        fresh = fresh_entry(entries, max_age_hours)
        decision = decide(
            site_code, group_name, snapshot,
            cached_manifests=frozenset(entry.manifest_id for entry in entries),
            fresh_cached_manifest=fresh.manifest_id if fresh else None,
            sync_baseline=job.sync_baseline,
        )
        job.record("decision", step=decision.step, reason=decision.reason)
        ctx.jobs.save(job)
        ctx.log(f"next step: {decision.step} ({decision.reason})")
        if decision.step == CACHED:
            entry = next(entry for entry in entries if entry.manifest_id == decision.manifest_id)
            return cached_result(entry.name, entry.path, entry.provenance)
        if decision.step == WAIT_ONLINE or decision.step == AWAIT_SYNC:
            await_sync(ctx, job, site_code, group_name, budget_seconds=budget_seconds)
            continue
        if decision.step == PULL:
            return pull_and_publish(ctx, site_code, group_name, job)
        if selected_this_run:
            raise SelectionNotAppliedError("the tablet left the requested selection after this run switched it")
        job.previous_selection = selection_json(snapshot.selection)
        job.sync_baseline = sync_baseline_of(snapshot.sync)
        job.record("helpers", **ensure_helpers(ctx.device, ctx.config, helpers_source))
        job.record("agent_ui", **check_agent_ui(ctx.device, ctx.config, ctx.state.root / "cache"))
        result = run_form(ctx, job, site_code, group_name, station, submit=True)
        job.submitted_at_device = result.submitted_at_device
        job.record(
            "submitted",
            site=result.site.label if result.site else None,
            groups=result.groups,
            station=asdict(station),
            previous=job.previous_selection,
            timings=result.timings,
        )
        ctx.jobs.save(job)
        confirm_applied(ctx, site_code, group_name)
        selected_this_run = True


def cached_result(name: str, path: Path, provenance: dict[str, Any]) -> dict[str, Any]:
    return {
        "final_state": "cached",
        "entry": name,
        "path": str(path),
        "provenance": str(path / "sync-provenance.json"),
        "selection": provenance.get("selection"),
        "manifest_id": (provenance.get("sync") or {}).get("manifest_id"),
        "versions": provenance.get("versions"),
        "created_at": provenance.get("created_at"),
    }
