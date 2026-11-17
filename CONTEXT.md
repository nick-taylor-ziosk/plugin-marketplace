# CONTEXT.md

Frontend team's Cursor plugin marketplace. The registry is `.cursor-plugin/marketplace.json`; each plugin is a folder with its own `.cursor-plugin/plugin.json`.

## ziosk-repro-env

**Sync unit**:
One CLI invocation that takes an exact site code and group name to a verified depot entry (`ready` or `cached`). Emulator setup and ticket-to-site resolution are outside the sync unit, layered on after the core is reliable.
_Avoid_: repro pipeline, full repro

**Resolved site**:
A site code and group name matched exactly through the JetStream lookup API to the site UUID and group IRIS ID the tablet database stores. The lookup key is read from the tablet into memory only — never logged, persisted, or printed.
_Avoid_: site search, guessed site

- Location `ziosk-repro-env/`; CLI `scripts/repro.py` (Python 3.10+, stdlib only); tests `py -m unittest discover -s tests` from the plugin folder.
- Pinned sync tablet `544741BE82F7` (Z600, Android 10 user build, JetStream Agent 1.4.2). The second attached tablet `54474155CB49` is never used.
- Depot entries `C:\system_depot\sync_<SITE>_<GROUP>_<manifest8>` with `sync-provenance.json`; per-user state `%LOCALAPPDATA%\ziosk-repro-env`.
- Emulator handoff worktrees `C:\devInvestigate\<KEY>\worktrees\frontend-<zapp>` and `rnzapp-<rnzapp>`; record `C:\devInvestigate\<KEY>\repro-env.json`.
- Sync runner subagent `ziosk-sync-agent` in `%USERPROFILE%\.cursor\agents\` (GLM 5.3 Flash); canonical copy `ziosk-repro-env/templates/ziosk-sync-agent.agent.md`.
- Appium compat patch for legacy DUI: Core PR 14518, branch `feature/legacy-appium-runtime-neutral`, gated by `debug.ziosk.a11y`.

## Decisions

- [ADR-0001](docs/adr/0001-lab-mode-through-agent-ui.md): drive Lab Mode through the Agent UI with Appium, never by editing JetStream files.
- [ADR-0002](docs/adr/0002-sync-unit-and-standing-approval.md): main agent / `ziosk-sync-agent` / `repro.py sync` split, with standing approval on the pinned tablet.
- [ADR-0003](docs/adr/0003-immutable-verified-depot-entries.md): one immutable, manifest-verified depot entry per site, group, and manifest.
