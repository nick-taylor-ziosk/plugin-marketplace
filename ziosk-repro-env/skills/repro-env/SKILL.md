---
name: repro-env
description: Turn a Jira ticket into a ready repro environment. Resolves the ticket's JetStream site and group, syncs them on the dedicated sync tablet through Lab Mode (via the ziosk-sync-agent runner), publishes verified content to C:\system_depot, then builds version-matched x86 APKs and sets up the ziosk-emulator. Use when the user says "set up a repro environment", "repro env for FE-1234", "sync the site for this ticket", "get the content for this ticket", or "pull the site's content onto the emulator".
---

# Repro environment for a ticket

The main agent owns the ticket and the emulator. The sync tablet work is one unit, `repro.py sync`.

## Plugin root

Start from the absolute path of this `SKILL.md`. Walk up to the first `.cursor-plugin/plugin.json` whose `name` is `ziosk-repro-env`; that folder is `<plugin-root>`. The CLI is `<plugin-root>\scripts\repro.py`. Run it with `py` by absolute path from any directory. Every command prints one JSON document with a `final_state`.

## Workflow

1. **Ticket.** Fetch the issue with the Atlassian MCP `jira_get_issue` (`fields: "*all"`, `use_display_names: true`, `comment_limit: 20`). Use the saved JSON file path as `<ticket.json>`.
2. **Resolve the site and groups** (read-only Lab Mode search, about a minute):

   ```powershell
   py "<plugin-root>\scripts\repro.py" resolve --ticket "<ticket.json>"
   ```

   - `resolved`: `site.code` is exact. `groups` is ranked by ticket hints and `suggested_group` is set only when one group clearly leads.
   - `site_not_found` / `site_ambiguous`: show `searched` to the user and ask. Explore with `lookup --query <code prefix>` (at least 3 characters; the search matches code prefixes only and returns at most 10 results).
   - Always confirm the group with the user in one AskQuestion (recommended option = `suggested_group`). The tool never guesses a group.
3. **Preview (optional, read-only):** `py "<plugin-root>\scripts\repro.py" plan --site <SITE> --group <GROUP>` shows the current tablet selection, whether it will switch, and matching depot entries.
4. **Sync.** `sync` fills every Lab Mode field, so it also needs Center, Table, and POS IP Address. Ask the user for them when they are not given; `status` shows the tablet's current center and table. Run the command in a background shell and wait for it:

   ```powershell
   py "<plugin-root>\scripts\repro.py" sync --site <SITE> --group <GROUP> --center <CENTER> --table <TABLE> --pos-ip <POS_IP>
   ```

   To check the form steps without switching the tablet, run `select` with the same arguments plus `--dry-run`: it fills the form and closes it without pressing Update Settings (`final_state: dry_run`).

   `ready` or `cached` returns `entry`, `path`, and `provenance` (`sync-provenance.json`: site, group, manifest, verification, app versions).
5. **Emulator.** Build version-matched APKs and set up the emulator from the entry:

   ```powershell
   py "<plugin-root>\scripts\repro.py" setup-emulator --entry <entry> --ticket "<ticket.json>" --plan-only
   py "<plugin-root>\scripts\repro.py" setup-emulator --entry <entry> --ticket "<ticket.json>"
   ```

   It creates detached worktrees at the site's zapp and rnzapp tags under `C:\devInvestigate\<KEY>\worktrees\`, applies the Appium compat patch (Core PR 14518) when it applies cleanly (`--no-compat` to skip), then runs `ziosk-emulator` `-Profile Setup -DepotEntry <entry>`. The record is `C:\devInvestigate\<KEY>\repro-env.json`. `restart_required` means zapp was already running: ask the user before running ziosk-emulator `-Profile StartZapp`.
6. **Report** the site and group, manifest ID, versions, depot entry, `repro-env.json`, and every warning.

## Final states

| final_state | Meaning | Next |
|---|---|---|
| `ready` | Content pulled, hash-verified, published | Use `entry` |
| `cached` | A verified entry for this site, group, and manifest exists (or one under `--max-age-hours`, default 24) | Use `entry` |
| `in_progress` / `busy` | Sync still running, or another run holds the tablet | Rerun the same command; it resumes |
| `site_not_found` / `site_ambiguous` / `group_not_found` | Needs a human choice (exit 3) | Ask the user; see `details` |
| `selection_not_applied` / `sync_failed` / `verify_failed` | Tablet did not reach the requested state, or content does not match the manifest | Report with `job_id`; evidence is under `%LOCALAPPDATA%\ziosk-repro-env\evidence\<job_id>` |
| `helpers_invalid` | Signed Appium helpers missing | `ensure-helpers --helpers <zip of Ziosk-signed APKs>` once |
| `agent_ui_changed` | JetStream Agent update changed the Lab Mode page | Stop; the form driver needs review |
| `appium_error` / `form_failed` / `device_offline` / `emulator_failed` | Tooling failure | Report the error and log path |

## Safety

- Only the pinned sync tablet `54474126EF7E` (`serial` in `config/sync-tablet.json`) is used; the tool refuses any other serial. Never run adb against `54474155CB49`.
- Site switches and helper installs on the pinned tablet have standing approval. Each job records the previous site and group.
- The tool sets all five Lab Mode fields (Site, Group, Center, Table, POS IP Address) and nothing else. Do not edit JetStream files and do not call the JetStream API directly.
- Do not drive the tablet by hand (Appium, uiautomator, taps) during a run. Direct control is for diagnosing a failed run, and only when the user asks.
- Depot entries do not include `jetstream`. Never print `jetstream/configuration.data` from the tablet (it holds the Agent API key).
