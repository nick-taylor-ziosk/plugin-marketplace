---
name: eng-uat-triage
description: >-
  Read-only audit of active ENG and UAT escalation tickets. Traces each ticket's dev fix
  through customer-scoped QA regression and CRM/IM deployment, including unlinked tickets
  found by dev-key and build-version text, applies the two-track rule (shared-code health
  vs. the customer's own rollout gate), classifies every escalation on a five-tier
  verification ladder, and produces a Teams message, report, and canvas grouped by the next
  blocking gate and owner. Use when the user invokes /eng-uat-triage, asks which ENG or UAT
  tickets can close, wants to drive down the Send To Development queue, asks what is
  blocking escalations, or asks for regression or deployment status of ENG/UAT tickets.
---

# ENG/UAT Triage

Single entry point. Invoke as:

```text
/eng-uat-triage
/eng-uat-triage ENG-704 UAT-1776
```

## Contract

- **Read-only.** The engine only reads Jira. It never transitions, comments on, links, labels,
  or edits any issue. This skill depends on no other plugin.
- **The engine decides tiers.** A deterministic, stdlib-only Python engine collects Jira into an
  immutable snapshot, then classifies offline. The agent presents results; it never edits
  `triage.json`, `report.md`, `teams.txt`, or canvas data to change a verdict.
- Outputs stay outside every repository: `%USERPROFILE%\.eng-uat-triage\runs\<run-id>\` plus
  one canvas file in the workspace `canvases` folder.

## How requests map to commands

| The user says | Run |
|---|---|
| `/eng-uat-triage`, "run the ENG/UAT triage", "which ENG/UAT tickets can close" | `run` |
| `/eng-uat-triage ENG-704 UAT-1776` | `run --keys ENG-704,UAT-1776` |
| "include tickets still in triage" | `run --include-pre-dev` |
| "just the closable ones for Teams" | `replay --run latest --teams-section close` |
| "re-render without calling Jira" | `replay --run latest` |
| "what changed since last time" | `diff --from <older-run> --to latest` |
| "the lead says ENG-704 can close" | Decision flow (🛑 step 10) |
| "is the plugin healthy" | `doctor`, then `selftest` |

Teams sections for `--teams-section`: `all` (default), `qa`, `deployment`, `close`, `decision`,
`dev`, `umbrella`.

## 1. Plugin root (required before any script)

Cursor loads this skill from an **absolute `SKILL.md` path**. That path is the only supported
start. Do not assume the shell is at the plugin root and do not invent environment variables.

1. Take the absolute path of **this** `SKILL.md`. Collapse `.` / `..` before walking; do not
   follow reparse points.
2. Walk parent directories until `.cursor-plugin/plugin.json` exists. Use the **first** manifest
   found. Parse it; `name` must be exactly `eng-uat-triage`. If it differs, **stop** — do not
   walk into a marketplace or another plugin.
3. Confirm these files exist under that directory (`<plugin-root>`):
   - `skills\eng-uat-triage\scripts\audit_pipeline.py`
   - `config\projects.json`
   - `templates\triage.canvas.template.tsx`
4. Invoke the engine only by absolute path:
   `"<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py"`.

If step 2 or 3 fails, **stop**. Tell the user:

> eng-uat-triage is not installed as a complete Marketplace plugin (a standalone `SKILL.md` copy
> has no engine, config, or templates). Reinstall **eng-uat-triage** from **Customize → Plugins →
> frontend-plugin-marketplace**, then reload this skill.

## 2. Python

Run `python --version`. If it is missing or older than 3.10, use `py -3` instead. Call the chosen
interpreter `<PYTHON>` below. The engine uses only the Python standard library.

## 3. Preflight

```powershell
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" doctor --format json
```

- `exit_code` 0: continue.
- Credentials missing (exit 2): name the three variables — `ATLASSIAN_SITE` (subdomain only),
  `ATLASSIAN_EMAIL`, `ATLASSIAN_API_TOKEN` — and the two ways to supply them: environment
  variables, or `--env-file <path>` with `KEY=VALUE` lines. Users who already keep an Atlassian
  `.env` (for example `%USERPROFILE%\.zl3\.env`) can pass that path. **Never open, read, or print
  the env file or any credential value.**
- Exit 1 (auth or network): show the redacted error and stop.
- Exit 3 (custom field or status drift): show the warnings, then continue only if the user agrees.

## 4. Canvas folder

- Derive it from the Terminals folder path in your environment: use its sibling `canvases`
  folder (`...\.cursor\projects\<workspace>\canvases`).
- If that path is not available, list `%USERPROFILE%\.cursor\projects\` and pick the current
  workspace's folder.
- If it is still ambiguous, skip the canvas (omit `--canvas-dir`) and say so.
- Read the Cursor canvas skill before touching any `.canvas.tsx` file.

## 5. Run

```powershell
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" run --format json --canvas-dir "<canvases-dir>"
```

Add `--keys K1,K2` for specific escalations, `--include-pre-dev` to classify triage/review
statuses too, and `--teams-section <name>` for one Teams section. Allow up to 5 minutes; a cold
full run is roughly 100–150 requests with 200 ms pacing and bounded retries.

stdout is one JSON summary object: `run_id`, `exit_code`, `totals`, `needs_decision`,
`data_quality`, and absolute `outputs` paths (`triage_json`, `report_md`, `teams_txt`, `canvas`).

## 6. Exit codes

| Code | Meaning | Do |
|---|---|---|
| 0 | Finished | Present (step 8). |
| 1 | Auth, network, budget, lock, or incomplete pagination; nothing rendered | Stop. **Never report from partial data.** Show the error. |
| 2 | Usage or config error | Show the validation messages. |
| 3 | Finished, with data-quality items | Present the data-quality items first, then offer an exact config change (🛑). Prefer a plugin PR; a local overlay in `%USERPROFILE%\.eng-uat-triage\config\<file>.json` is the alternative. Write nothing without explicit approval. |
| 4 | Selftest mismatch | The engine no longer matches its benchmark; report it and do not trust new runs. |

## 7. Canvas TypeScript check

When a canvas was written, make exactly one StrReplace edit on its **first line** only, appending
` | checked` to `// eng-uat-triage canvas | run <run-id> | as of <timestamp>`. The edit result
reports the IDE's Canvas TypeScript check. If it reports errors, drop the canvas from the answer
and rely on the report. Never hand-edit the embedded data.

## 8. Present, in this order

1. A two-to-three-sentence summary (tier counts, the biggest bottleneck).
2. The "needs a decision" items.
3. The Teams message, copied **verbatim** from `teams.txt` into a `text` block. Read it with the
   Read tool, not `Get-Content`.
4. The canvas as a markdown link to its absolute path.
5. The `report.md` path for full evidence chains.

## 9. Comments and judgment

You may summarize quoted comment snippets for Tier 1B and decision items, but you may never change
a tier. If you disagree with a verdict, add a reviewer note and propose a decision-log entry.

## 10. Recording decisions 🛑

When the user relays a human verdict (for example "the lead says ENG-704 can close"):

1. Show the exact command you will run:

   ```powershell
   <PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" record-decision --key ENG-704 --decision close --by "<who>" --at <YYYY-MM-DD> --rationale "<why>" --format json
   ```

   Decisions: `close`, `keep`, `ignore-evidence:<KEY>`, `scope:<CODE,CODE>`.
2. Write it only after an explicit yes on that exact entry.
3. Then run `replay --run latest --format json --canvas-dir "<canvases-dir>"` and present the
   changes. A `close` that hits a hard stop becomes a "needs a decision" item; it never forces a
   close.

## 11. Proposals

Link and transition proposals (for example "link ENG-704 to QA-5396") are text only. Applying them
is a separate Jira write under the user's own review rules; this skill never performs it.

## 12. Other commands

```powershell
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" replay --run latest --format json
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" classify --snapshot <snapshot.json> --out-dir <dir> --format json
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" diff --from <run-id> --to latest --format json
<PYTHON> "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" selftest --format json
```

`replay` and `classify` never open a network connection. `selftest` classifies the bundled golden
benchmark (ENG-704, ENG-790, ENG-798, UAT-1776, UAT-1476) and exits 4 on any mismatch.

## Guardrails

- Never call an escalation closable without its evidence chain.
- Unknown is never a pass; missing evidence never produces Tier 1.
- Never undo redaction: security-sensitive tickets stay masked in Teams, report, and canvas.
- Never edit `triage.json`, `report.md`, `teams.txt`, or canvas data to change a verdict.
- Never print credentials or the env file; never write outputs into a product repository.
- Never transition, comment on, link, or label Jira issues from this skill.
