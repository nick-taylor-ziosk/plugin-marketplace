# 0003: Immutable, manifest-verified depot entries

Status: accepted, 2026-09-29.

## Context

Emulator setup loads a `C:\system_depot` folder. A repro needs to know exactly which content it is running, and several agents may read the depot while a new pull lands.

## Options

1. One folder per site and group, overwritten on each pull.
2. One folder per site, group, and manifest, never modified after publish.

## Decision

Option 2. Name `sync_<SITE>_<GROUP>_<manifest8>`. The pull streams into `C:\system_depot\.repro-env-staging\<job>`, every manifest-listed file is SHA-256-checked (the Agent-rewritten `settings/Settings_Global.xml` is checked for presence only), and the folder is published by one rename with `sync-provenance.json`. An existing verified entry for the same manifest is reused; any other folder with that name is never overwritten.

## Why

- An entry name identifies its content, so `cached` is exact and a running emulator setup never sees a folder change under it.
- Publishing by rename on the same volume is atomic; a failed or partial pull never looks like an entry.

## Consequences

- Old entries accumulate (about 650 MB each for a TXRH lab site) and need occasional manual pruning.
- `--max-age-hours` (default 24) lets `sync` return a recent entry without switching the tablet; `0` forces a live check.
