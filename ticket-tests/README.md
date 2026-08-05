# Ticket Tests

A review-gated workflow that generates a test suite for a Jira ticket, story, or the current work
item. It reconciles the ticket's acceptance criteria against the current branch's implemented
changes, then writes tests that prove the ticket's **intended** behavior is actually implemented —
rather than tests that merely mirror the branch as-written.

This plugin is complementary to, and fully independent of, [Legacy Coverage](../legacy-coverage):
Legacy Coverage backfills tests for uncovered branches in stable legacy code using Cobertura
coverage as the discovery source; Ticket Tests generates tests for **new/changed behavior on
active work**, using the ticket and branch diff as the discovery source. Neither plugin depends on
the other, and this plugin does not depend on any other plugin, skill, or credential store — it
talks to Atlassian MCP directly.

## What's bundled

- **Skill** (`skills/ticket-tests/SKILL.md`) — the single entry point and full seven-phase
  workflow: resolve the ticket → load context → inspect the branch diff → build an
  acceptance-criterion/change matrix → clarify only when needed → plan → implement → report.
- **Rules** (`rules/`) — governing standards the skill relies on:
  - `work-item-test-methodology.mdc` — separates ticket-authority from diff-evidence; defines the
    `RATIFIED`/`IMPLEMENTATION-GAP`/`OBSERVED-ONLY`/`CONFLICT`/`OPEN`/`ALREADY-TESTED`/
    `OUT-OF-SCOPE` status vocabulary and the escalation litmus for when to ask the user.
  - `test-generation-standards.mdc` — framework-neutral generation protocols: AAA, DAMP, state-
    over-interaction, boundary categories, seam spikes, and failure triage. Detects the
    repository's actual test framework instead of assuming one.
- **Template** (`templates/test-run.template.md`) — seeds the per-ticket resumable run file.

## Prerequisites

- An Atlassian (Jira/Confluence) MCP server configured and authenticated in Cursor. If none is
  available, the workflow falls back to pasted or `@`-referenced ticket text — it never fabricates
  ticket content.
- Git, with the current branch containing the changes to be tested and a resolvable merge-base
  against the repository's primary branch.
- The target repository's existing test tooling (whatever it is — Jest, Vitest, xUnit, Catch2,
  pytest, etc.). The workflow detects this from existing tests and config; nothing extra to
  install for this plugin.

No manual setup step is required — the skill seeds its own per-ticket run file on first use.

## Usage

Invoke the skill from Agent chat:

```text
/ticket-tests FE-12345
```

Or, from a branch already named or committed with the ticket key:

```text
/ticket-tests
```

The workflow stops for your review at three points (🛑):

1. **Clarifications** — only for conflicting, under-specified, or high-stakes items; routine
   ratified criteria are not re-asked.
2. **Plan approval** — before any test code is written.
3. **Failing `[spec]` assertions** — treated as a probable implementation gap, never silently
   fixed by weakening the test.

## Artifacts

- **Temporary:** `.cursor/test-runs/<ISSUE-KEY>.md` — one resumable working file per ticket,
  gitignored, deleted once the final report is accepted. If a run is interrupted, re-invoking
  `/ticket-tests <ISSUE-KEY>` resumes from the last completed section instead of restarting.
- **Durable:** the committed tests themselves, plus the ticket and PR — this plugin does not
  introduce any other persistent tracking file.

## Non-negotiable guardrails

1. **Ticket-first, not code-first** — assertions come from ratified acceptance criteria, never
   from reading the implementation.
2. **No test for unresolved items** — `OPEN`, `CONFLICT`, and `IMPLEMENTATION-GAP` items get no
   test; they are reported, not resolved by guessing.
3. **Lowest proving test level** — a requirement is tested at the level that actually proves it
   (unit/component/integration/e2e), never forced into a unit test with excessive mocking.
4. **Failures are signal** — a genuine `[spec]` assertion failure against ratified behavior is a
   probable implementation gap; never edit the test to make it pass.
5. **Self-contained** — no dependency on another plugin's skills, context managers, or
   authentication; Atlassian context is loaded directly via MCP, with a pasted-context fallback.
