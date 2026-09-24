# ENG/UAT Triage

ENG/UAT Triage 0.1.0 audits every open ENG and UAT escalation and shows which can close, which are
waiting on QA regression or CRM deployment, and which ticket and owner block each one. It follows
each fix past "dev closed" into the customer's own QA, CRM, and IM tickets — including unlinked
ones that name the dev key or build version — and ignores other brands' release-train noise unless
the shared code itself has a defect.

## What's bundled

- **Skill** (`skills/eng-uat-triage/SKILL.md`) — `/eng-uat-triage` runs the full workflow:
  plugin-root discovery, preflight, run, canvas check, and presentation, with review gates for
  config changes and recorded decisions.
- **Engine** (`skills/eng-uat-triage/scripts/audit_pipeline.py`) — a Python 3.10+ standard-library
  CLI with `run`, `replay`, `classify`, `doctor`, `selftest`, `record-decision`, and `diff`.
- **Config** (`config/`) — project roles and delivery channels, status and resolution maps,
  customer codes, custom field IDs, and policy (windows, definition of done, sensitivity).
- **Schemas** (`schemas/`) — `snapshot.v1` and `triage-report.v1` interchange contracts.
- **Canvas template** (`templates/triage.canvas.template.tsx`) — imports only `cursor/canvas`.
  Click a table header to sort by that column; click again to reverse, and a third time to
  restore the engine's order.
- **Docs** — `docs/PIPELINE.md` (the contract) and `docs/BENCHMARKS.md` (the five golden cases).

## Prerequisites

- Python 3.10 or newer (`python`, or `py -3` on Windows).
- A Jira Cloud API token: `ATLASSIAN_SITE` (subdomain only), `ATLASSIAN_EMAIL`, and
  `ATLASSIAN_API_TOKEN`, in the environment or a `KEY=VALUE` file passed with `--env-file`.
  Values are never printed or logged.

## Usage

```text
/eng-uat-triage
/eng-uat-triage ENG-704 UAT-1776
```

The skill resolves the installed plugin root from its own `SKILL.md` path and calls the engine by
absolute path. The engine can also run directly:

```powershell
python "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" doctor
python "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" run --format json --canvas-dir "<workspace-canvases-dir>"
python "<plugin-root>\skills\eng-uat-triage\scripts\audit_pipeline.py" replay --run latest --teams-section close
```

Each run writes `%USERPROFILE%\.eng-uat-triage\runs\<run-id>\` with the raw responses, an
immutable `snapshot.json`, `triage.json`, `report.md`, and `teams.txt`, plus
`eng-uat-triage.canvas.tsx` in the canvases folder when `--canvas-dir` is given.

## Five-tier verification ladder

| Tier | Meaning | Recommended status |
|---|---|---|
| 1A / 1B | Deployed to the affected customer; 1B needs a human confirmation | Closed |
| 2A / 2B / 2C | Code complete; waiting on QA, QA not requested, or ready for deployment | Ready For Regression / Ready for Deployment |
| 3 | Dev in flight | Send To Development |
| 4 | Dev not started, no dev ticket, or dev declined | Send To Development |
| 5 | Epic or Initiative umbrella | Owner review |

Hard stops (an open in-scope QA/CRM/IM ticket, a shared-code defect, an unreleased build, a
rollback, a recurrence) always block Tier 1. Unknown is never a pass.

## Guardrails

- Read-only: never transitions, comments on, links, or labels Jira issues. Link and transition
  proposals are listed for a human.
- Never renders from partial data: incomplete pagination or an exhausted request budget exits 1.
- Security-sensitive tickets are masked in every rendered output.
- State lives in `%USERPROFILE%\.eng-uat-triage\`, never in the plugin folder or a repository.

## Development verification

From the marketplace repository root:

```powershell
python -m unittest discover -s eng-uat-triage/tests -v
```

The suite is offline: Jira is replaced by a fake transport, and the golden benchmark runs from
`tests/fixtures/golden-2026-09-23/`. Regenerate generated fixtures after an intentional change with
`python eng-uat-triage/tests/_generate_goldens.py` and review the diff; `expectations.json` is
hand-authored.
