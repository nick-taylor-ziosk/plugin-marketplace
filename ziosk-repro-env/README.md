# Ziosk Repro Env

Turns a Jira ticket into a repro environment. It resolves the ticket's JetStream site and group, has the dedicated sync tablet sync them through JetStream Lab Mode, pulls and verifies the content against the JetStream manifest into `C:\system_depot`, then builds version-matched x86 APKs and runs `ziosk-emulator` Setup. Version **0.1.0**.

Install **ziosk-repro-env** from **Customize → Plugins → frontend-plugin-marketplace**, together with **ziosk-emulator**. The skill is `repro-env`.

## How the work is split

- **Main agent**: owns the ticket. Runs `resolve`, confirms the group with the user, dispatches the sync, then runs `setup-emulator`.
- **`ziosk-sync-agent`** (user-defined subagent, `templates/ziosk-sync-agent.agent.md`, installed in `%USERPROFILE%\.cursor\agents\`): runs `repro.py sync` and returns its JSON verbatim. Add it to your allowed-subagent rule. The template does not yet pass `--center`, `--table`, and `--pos-ip`, so until it is updated the main agent runs `sync` itself.
- **`repro.py sync`**: the unit. Input `--site <code> --group <name> --center <n> --table <n> --pos-ip <address>`, all required. Output `C:\system_depot\sync_<SITE>_<GROUP>_<manifest8>` with `sync-provenance.json`.

## Requirements

- Python 3.10+ (stdlib only), `adb` on PATH, and the sync tablet `54474126EF7E` attached (`serial` in `config/sync-tablet.json`).
- Node.js with Appium 3 and `appium-uiautomator2-driver` 8.x under `~/.appium`. The tool starts its own server on port 4725 (`appium`, else `npx --yes appium`).
- The three Ziosk-signed Appium helper APKs (UiAutomator2 server 10.3.3, its test APK, Appium Settings 8.0.1). Run `ensure-helpers --helpers <zip>` once; the APKs are cached under `%LOCALAPPDATA%\ziosk-repro-env\helpers` and reinstalled automatically if they go missing. Each APK's certificate SHA-256 must match `helper_signer_sha256` in `config/sync-tablet.json`.
- For `setup-emulator`: the frontend and react-native-zapp repos named in `config/emulator.json`, plus everything `ziosk-emulator` needs.

## Commands

Run `py "<plugin-root>\scripts\repro.py" <command>`. Every command prints one JSON document with `final_state`.

| Command | Touches the tablet | Purpose |
|---|---|---|
| `status` | read | Current site, group, manifests, `sync_status`, app versions |
| `verify-device` | read | `status` plus helper and Agent UI bundle checks |
| `plan --site --group` | read | What `sync` would do next, and matching depot entries |
| `resolve --ticket <json>` | form, no submit | Ticket candidates → exact Lab Mode site and ranked groups |
| `lookup --query <prefix>` / `--site <code>` | form, no submit | Search sites; list a site's groups |
| `ensure-helpers [--helpers <zip>]` | install | Install missing or mismatched signed helpers |
| `select --site --group --center --table --pos-ip [--dry-run]` | switch | Fill every Lab Mode field, press Update Settings, confirm. `--dry-run` fills the form and closes it without Update Settings |
| `await-sync --site --group` | read | Wait for a completed sync of the current manifest |
| `pull --site --group` | read | Pull, verify, and publish the tablet's current sync |
| `sync --site --group --center --table --pos-ip` | switch if needed | The unit: decide, select, wait, pull, verify, publish |
| `setup-emulator --entry` | none (host) | Tag worktrees, compat patch, `ziosk-emulator` Setup, `repro-env.json` |

Exit codes: 0 success, 1 failure, 2 usage, 3 needs a human choice, 4 still in progress or tablet busy (rerun to resume).

## How the Lab Mode form is filled

`select` and `sync` set all five fields; none keeps the tablet's old value. `--center` and `--table` must be whole numbers and `--pos-ip` an IPv4 or IPv6 address, checked before the tablet is touched.

1. Tap the clear (X) button beside Site, then confirm Site and Group are both empty. Without this, a group name carried over from the previous site is deselected when it is picked again.
2. Type the site code, pick the exact match, open the group list, and pick the group.
3. Tap Center, Table, and POS IP Address in turn and type each value. The inputs leave the accessibility tree once a list has been opened and return only when their field is tapped.
4. Press the keyboard's enter key after POS IP Address to close the keyboard, then press Update Settings.

Submitting the site and group the tablet is already synced to does not start a new sync.

## Depot entries

Entries are immutable: one folder per site, group, and manifest, published by an atomic rename from `C:\system_depot\.repro-env-staging\`. The layout matches `pull-device-content` (`content`, `settings`, `databases`, `csvFile`, `liveDownloads`, `localData`, `Settings_Developer.xml`) plus `sync-provenance.json`. Every file listed in the manifest is SHA-256-checked; `settings/Settings_Global.xml` is checked for presence only because the Agent rewrites it with the tablet's table, center, and POS address.

The pull skips `jetstream` entirely (no certs, system, temp, or Agent files, so no Agent API key lands in the entry); `ManifestModel.db` is read straight from the tablet. Do not share entries outside the team anyway.

## State

`%LOCALAPPDATA%\ziosk-repro-env\`: `locks\<serial>.lock` (one queue per tablet), `jobs\<job_id>.json` (request, previous selection, submit time, events, result), `evidence\<job_id>\` (form page sources and screenshots), `logs\appium-4725.log`, `cache\agent-<versionCode>.apk`.

## How the tablet is read

- Site: `jetstream/configuration.data` (`SiteName`, `SiteID`, `SiteServerInfo.hostname`, `GroupMap`). Group: `settings_global.data` (`groupName`, `group`). The `site` field in `settings_global.data` and all of `lab_mode.data` are not updated by Lab Mode and are ignored.
- Sync: `ziosk.db` `shared_memory` row `sync_status` (`In Progress`, `Completed on <device time>`), `manifest.current.data` vs `sync.data`, and `lab_mode_done.data` (`Setup <epoch ms>` at submit). Completion is detected as a change from the sync state captured just before the submit, not by comparing clock strings, because the sync can move the tablet to the site's timezone. The Agent does not always show the sync on screen, so nothing is read from the UI.
- Content files are symlinks into `jetstream/files`; the pull streams one `su 0 tar -ch` so links are dereferenced and protected files such as `ManifestModel.db` are readable.
- When two packages ship the same path, the later manifest row wins, as on the tablet; `sync-provenance.json` lists these overrides.

## Tests

```powershell
py -m unittest discover -s tests
```

From this plugin folder. The suites use fakes only (scripted adb runner, simulated Lab Mode form, local fake WebDriver server, in-memory tar); they never touch a device.
