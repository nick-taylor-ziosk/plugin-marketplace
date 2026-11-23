# Frontend Plugin Marketplace

Home for the Frontend team's experimental and personal Cursor plugins and skills.

A marketplace surfaces plugins that can be installed in Cursor. Installing a plugin exposes the skills, commands, and rules bundled with that plugin.

## Add the marketplace in Cursor

1. Clone this repository:

```powershell
git clone "https://dev.azure.com/ziosk/AI%20PlayPen/_git/frontend-plugin-marketplace"
```

2. Open Cursor and select **Customize**.
3. Choose **Add Plugins from Folder** and select the cloned `frontend-plugin-marketplace` repository.
4. Cursor loads `.cursor-plugin/marketplace.json` and displays the available plugins under `frontend-plugin-marketplace`.
5. Install the plugin you want. Its bundled skills then appear in **Customize → Skills** and are available from Agent chat.

## Available plugins

### Checkpoint

Checkpoint preserves durable project context before chat compaction, then rehydrates it after.

- `/checkpoint` writes durable, effort-scoped context to `.agent-notes/`, renames the chat tab, and requires `/summarize` then `/resume`.
- `/checkpoint <focus>` limits the sweep to a specific bucket.
- `/checkpoint promote <item>` promotes one accepted fact, gotcha, or decision into tracked project documentation.
- `/resume` reads `AGENTS.md` and `.agent-notes/<effort-key>.md`, binds them as ground truth, renames the chat tab, and continues from Progress → Next.

Loop after installing the Checkpoint plugin:

```text
/checkpoint
/summarize
/resume
```

`/summarize` is a Cursor harness command (not bundled). `/handoff` and `/loop` remain companion workflows and are not bundled with this plugin.

### Ziosk Platform Context

Read-only context for the Ziosk tablet, BOH, JetStream, device content, and layout publication pipeline. Install it alongside an operational Ziosk plugin to establish the common terminology and source-versus-generated artifact boundaries.

### Ziosk Certifications

Read-only reference for Ziosk payment certifications. It covers:

- certification layers and the lifecycle;
- processor and gateway paths;
- how test cases run on the Z600 Certification Tests menu;
- EMV tags and receipts;
- where test material and tools live;
- troubleshooting playbooks and a glossary.

Agents load `/ziosk-certifications` automatically for certification work. The skill never stores current status; it gives live Jira and Confluence lookups instead.

### Ziosk Device Content

Provides targeted inspection, pull, and push workflows for explicitly requested `/data/ziosk` content.

It discovers the selected device and exact paths before proposing an AI-generated operation plan. The user can modify or explicitly approve that plan before any transfer runs. It does not infer a full-device mirror or transfer large or sensitive content by default.

### Ziosk Content Workflow

Guides iterative edits to a deployed `Layout.xml`, then stops when the user accepts the tested behavior for publication.

It keeps device content separate from LayoutComposer `.layx` source, generated artifacts, and SVN working copies. Use it with Ziosk Device Content when an approved test requires a targeted transfer.

### Ziosk Content Publishing

Publishes a tested layout change through two guarded SVN commits:

1. Update and commit the checked-out `.layx` source.
2. After the user manually generates LayoutComposer output, validate, stage, review, and commit the approved generated artifacts with the same commit message.

The user is prompted to review or modify every AI-generated operational plan. Exact diffs, file lists, and commit messages require separate approval. LayoutComposer, BuildTool, and customer-config publication remain manual or out of scope.

### Legacy Coverage

Legacy Coverage 0.2.2 turns branch-aware Cobertura coverage into ratified, non-tautological
Catch2/Trompeloeil tests through a five-phase, manifest-driven workflow.

- `/cov-test` orchestrates `/cov-1-pull` → `/cov-2-scenarios-qa` → `/cov-3-plan` →
  `/cov-4-implement` → `/cov-5-diff`, with human gates for scenario ratification, plan approval,
  failing assertions, and cleanup.
- A cache-aware Python 3.10+ stdlib CLI validates v1 manifests and rich test-plan marker blocks,
  then analyzes exact class-line Cobertura counts without claiming direction or test attribution.
- Bundles schemas, contract documentation, governing rules, and a persistent-findings template.

After installing the plugin, invoke the orchestrator; it seeds the findings tracker when absent
and never overwrites an existing one:

```text
/cov-test
```

### Ticket Tests

Ticket Tests generates a review-gated test suite for a Jira ticket, story, or the current work
item. It reconciles the ticket's acceptance criteria against the current branch's implemented
changes — via Atlassian MCP and a git diff, not Cobertura coverage — so it complements Legacy
Coverage rather than duplicating it: Legacy Coverage backfills uncovered legacy branches, Ticket
Tests proves new/changed behavior on active work is actually implemented as intended.

- `/ticket-tests <ISSUE-KEY>` (or `/ticket-tests` on a branch already tied to a ticket) is the
  single entry point — a bundled skill runs the full workflow end to end.
- Loads Jira/Confluence context directly through Atlassian MCP, with a pasted/`@`-referenced
  fallback when MCP is unavailable; never depends on another plugin's context manager.
- Stops for human review (🛑) at genuine clarifications (conflicts, under-specified or high-stakes
  items only), plan approval, and any failing `[spec]` assertion.
- Bundles two governing rules (`work-item-test-methodology.mdc`, `test-generation-standards.mdc`)
  and a resumable per-ticket run-file template that is deleted once the final traceability report
  is accepted.

Invoke it from Agent chat:

```text
/ticket-tests
```

### Ticket Closeout

Ticket Closeout drafts a finished-ticket write-up (root cause, fix, unit tests, device
verification, conclusion) from the current branch and optional device evidence, then posts it
as one review-gated Jira comment. It complements Ticket Tests rather than duplicating it:
Ticket Tests generates the tests; Ticket Closeout writes the engineer closeout after the work
is done.

- `/ticket-closeout <ISSUE-KEY>` (or `/ticket-closeout` on a branch already tied to a ticket)
  is the single entry point — a bundled skill runs the full workflow end to end.
- Loads Jira directly through Atlassian MCP, with a pasted-ticket fallback when MCP is
  unavailable; never depends on zl3, Checkpoint, or another plugin's context manager.
- Stops for human review (🛑) on the exact comment body; Jira is written only after an
  explicit yes. A failed post leaves the approved markdown in chat to paste.
- The durable artifact is the Jira comment. No tracking file is written into the product repo.

Invoke it from Agent chat:

```text
/ticket-closeout
```

### ENG/UAT Triage

ENG/UAT Triage audits every open ENG and UAT escalation and shows which can close, which are
waiting on QA regression or CRM deployment, and which ticket and owner block each one. It follows
the fix past "dev closed" into customer-scoped QA, CRM, and IM tickets — including unlinked ones
that mention the dev key or build version — and ignores other brands' release-train noise unless
the shared code itself has a defect.

- `/eng-uat-triage` runs the full audit; `/eng-uat-triage ENG-704 UAT-1776` re-checks specific tickets.
- Five-tier ladder (close, waiting on regression or deployment, in flight, not started, umbrella),
  each with an evidence chain and confidence level.
- Produces a copy-paste Teams message grouped by the next blocking gate and owner, a full report,
  and an interactive canvas.
- Read-only: it never transitions, comments on, or links Jira issues; proposals are listed for a human.
- Requires Python 3.10+ and a Jira API token (`ATLASSIAN_SITE`, `ATLASSIAN_EMAIL`,
  `ATLASSIAN_API_TOKEN` in the environment or an `--env-file`).

Invoke it from Agent chat:

```text
/eng-uat-triage
```

### Ziosk Emulator

Named-profile Plan/Apply/Verify workflows for a stock AOSP Ziosk emulator. Primary path is `-Profile Setup -DepotEntry <entry>` (Boot, ensure APKs, Install, LoadContent, StartZapp, Verify). Focused operations: `Boot`, `LoadContent`, `Build`, `Install`, `-Profile StartZapp`, `VerifyEnvironment`, plus two-phase RN proof. StartZapp is the approval gate. Preview with `-PlanOnly`.

Scriptless-install health check (no emulator/ADB): `scripts\Test-ZioskEmulatorInstall.ps1`.

### Ziosk Repro Env

Turns a Jira ticket into a repro environment on the emulator, using one dedicated sync tablet.

- `/repro-env` resolves the ticket's JetStream site and ranked groups through a read-only Lab Mode search, and confirms the group with you.
- The `ziosk-sync-agent` subagent runs `repro.py sync`: it switches the sync tablet through Lab Mode with Appium when needed, waits for JetStream to finish, and publishes `C:\system_depot\sync_<SITE>_<GROUP>_<manifest>` with every manifest file SHA-256-verified and a `sync-provenance.json`.
- `repro.py setup-emulator` creates worktrees at the site's zapp and rnzapp tags, applies the Appium compat patch when it applies, and runs ziosk-emulator Setup. The result is recorded in `repro-env.json`.
- Only the pinned sync tablet is ever used. Requires Python 3.10+, adb, Appium 3, and the Ziosk-signed Appium helper APKs.

Invoke it from Agent chat:

```text
/repro-env
```
