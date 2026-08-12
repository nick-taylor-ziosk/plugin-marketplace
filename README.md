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

Checkpoint preserves durable project context before chat compaction or handoff.

- `/checkpoint` writes durable, effort-scoped context to `.agent-notes/`.
- `/checkpoint <focus>` limits the sweep to a specific bucket.
- `/checkpoint promote <item>` promotes one accepted fact, gotcha, or decision into tracked project documentation.

After installing the Checkpoint plugin, invoke the skill from Agent chat:

```text
/checkpoint
```

The references to `/resume`, `/summarize`, `/handoff`, and `/loop` are companion workflows and are not bundled with this plugin.

### Ziosk Platform Context

Read-only context for the Ziosk tablet, BOH, JetStream, device content, and layout publication pipeline. Install it alongside an operational Ziosk plugin to establish the common terminology and source-versus-generated artifact boundaries.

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

Legacy Coverage turns branch-aware Cobertura coverage into ratified, non-tautological Catch2/Trompeloeil unit tests for the legacy C++ codebase, via a five-phase pipeline.

- `/cov-test` is the orchestrator — read it first, confirm the target folder, then run the phases in order.
- `/cov-1-pull` → `/cov-2-scenarios-qa` → `/cov-3-plan` → `/cov-4-implement` → `/cov-5-diff`, with human review gates (🛑) at the scenario-ratification, plan-approval, and failing-assertion-review steps.
- Bundles two governing rules (`spec-sheet-methodology.mdc`, `test-generation-standards.mdc`) and a `coverage-findings.template.md` to seed the persistent findings tracker.

After installing the Legacy Coverage plugin, seed the findings tracker once per workspace (see the plugin's own `README.md` for details), then invoke the orchestrator from Agent chat:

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
