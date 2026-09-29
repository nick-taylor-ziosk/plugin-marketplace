"""Pure mapping from tablet state, depot cache, and job state to the next sync step."""

from __future__ import annotations

from dataclasses import dataclass

from .tablet_state import Snapshot, SyncState

WAIT_ONLINE = "wait_online"
SELECT = "select"
AWAIT_SYNC = "await_sync"
PULL = "pull"
CACHED = "cached"


@dataclass(frozen=True)
class Decision:
    step: str
    reason: str
    manifest_id: str | None = None


def sync_done(sync: SyncState, submitted_at_device: str | None) -> bool:
    if sync.in_progress or not sync.settled:
        return False
    return submitted_at_device is None or (sync.completed_at or "") >= submitted_at_device


def decide(
    site_code: str,
    group_name: str,
    snapshot: Snapshot,
    *,
    cached_manifests: frozenset[str],
    fresh_cached_manifest: str | None,
    submitted_at_device: str | None,
) -> Decision:
    """fresh_cached_manifest is the newest verified entry young enough to reuse without switching."""

    if not snapshot.online or not snapshot.boot_completed or snapshot.selection is None or snapshot.sync is None:
        return Decision(WAIT_ONLINE, "tablet is offline or still booting")
    selection, sync = snapshot.selection, snapshot.sync
    on_request = selection.matches(site_code, group_name)
    if not on_request:
        if fresh_cached_manifest:
            return Decision(CACHED, "a recent verified entry exists; the tablet was not switched", fresh_cached_manifest)
        return Decision(SELECT, f"tablet is on {selection.site_code} / {selection.group_name}")
    if not sync_done(sync, submitted_at_device):
        return Decision(AWAIT_SYNC, f"sync_status={sync.status!r}; waiting for a completed sync of the current manifest")
    if sync.manifest_current in cached_manifests:
        return Decision(CACHED, "the depot already has this manifest", sync.manifest_current)
    return Decision(PULL, "tablet is synced on the requested site and group", sync.manifest_current)
