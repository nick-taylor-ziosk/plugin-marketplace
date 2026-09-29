# 0002: Sync unit split and standing approval on the pinned tablet

Status: accepted, 2026-09-29.

## Context

A worker agent fixing a ticket needs the ticket's site content and matching app versions on an emulator. Syncing takes minutes and produces long logs. One physical tablet serves every request.

## Options

1. The worker agent drives the tablet and the emulator itself, with a permission prompt per site switch.
2. A subagent drives the tablet by hand through Appium.
3. A prebuilt script is the sync unit, a thin subagent only runs it, and the worker agent keeps the ticket and the emulator.

## Decision

Option 3. `repro.py sync --site --group` decides, switches, waits, pulls, verifies, and publishes; it returns one JSON document. `ziosk-sync-agent` runs that command and returns the JSON verbatim. The main agent resolves the ticket (`repro.py resolve`), confirms the group with the user, and runs `repro.py setup-emulator`. Site switches and helper installs on the pinned tablet `544741BE82F7` need no per-run approval; every job records the previous site and group. A host lock per serial makes a second request wait or return `cached`.

## Why

- A script follows the same path every time and ends in a named state; a model tapping through Appium would vary run to run.
- The subagent keeps the long wait and logs out of the main agent's context.
- The tablet is dedicated to syncing, so switching it is routine; the audit trail replaces the prompt.

## Consequences

- The user must add `ziosk-sync-agent` to the allowed-subagent rule. Until then the main agent runs `sync` in a background shell.
- Direct Appium control is only for diagnosing a failed run, and only when the user asks.
