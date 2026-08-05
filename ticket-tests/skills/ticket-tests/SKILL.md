---
name: ticket-tests
description: >-
  Generates a review-gated, traceable test suite for a Jira ticket or the current work item by
  reconciling its acceptance criteria against the branch's implemented changes. Use when the user
  invokes /ticket-tests, asks to write tests for a Jira ticket / story / work item / current
  branch's changes, or wants test coverage that proves a ticket's intended behavior was actually
  implemented (as opposed to backfilling coverage on unrelated legacy code).
---

# Ticket Tests

Single entry point for the plugin. Invoke as:

```text
/ticket-tests FE-12345
/ticket-tests
```

If no key is given, infer it from the current branch name or recent commit messages; ask the user
to confirm only if inference is ambiguous or fails.

Read `rules/work-item-test-methodology.mdc` and `rules/test-generation-standards.mdc` (bundled
with this plugin) before classifying anything or writing a test — they define the status
vocabulary, escalation litmus, and generation protocols this workflow relies on.

## Setup (once per run)

1. Resolve the issue key (argument → branch name → recent commit trailer → ask).
2. Create `.cursor/test-runs/<ISSUE-KEY>.md` from this plugin's bundled
   `templates/test-run.template.md` if it does not already exist. If a run for this key already
   exists, resume from its last completed section instead of restarting — report what is already
   filled in.
3. Confirm the merge-base branch (default: the repo's primary branch, e.g. `main`/`master`) if it
   is not obvious.

## Phase 1 — Load ticket context (Atlassian MCP)

1. Discover the available Atlassian/Jira MCP tools (server names and tool names vary by
   installation — search for `atlassian`/`jira`/`confluence` tools rather than assuming a fixed
   name).
2. If found and authenticated: load the issue, its parent (if a subtask), linked issues relevant
   to scope, linked Confluence pages, and readable text attachments. Treat the **parent** as
   authoritative for subtasks — do not scope work to the subtask title alone. Treat linked
   Confluence as authoritative spec, not "nice to have."
3. If the MCP server needs authentication, attempt it once; if that does not resolve it, or no
   Atlassian MCP is available at all, **do not fabricate ticket content**. Ask the user to either
   paste the ticket's description/acceptance criteria or `@`-reference a file/page containing it.
   Record which context mode was used (`atlassian-mcp` / `pasted` / `mixed`) in the run file.
4. Record every source loaded and every source that failed to load in the run file's
   **Work item** section — do not silently proceed past a failed mandatory source without noting
   it.
5. Extract acceptance criteria as discrete, numbered items. If the ticket has no explicit
   acceptance criteria, derive candidate criteria from the description and flag them as
   ticket-inferred (lower confidence) rather than treating them as equivalent to explicit AC.

## Phase 2 — Inspect the branch diff

1. Determine the merge-base between the current branch and the confirmed base branch.
2. List changed production files and changed/added test files since that merge-base.
3. For each changed production file, identify the public/exported entry points that changed.
4. Search for existing tests already touching those entry points (anywhere in the repo, not just
   changed files) — this feeds `ALREADY-TESTED` classification and avoids duplicate work.
5. Detect the repository's test framework, assertion style, file layout/naming convention, and
   the command(s) used to run a narrow test selection vs. the full affected package/target. Do
   this by reading existing test files and config (e.g. `package.json` scripts, `jest.config`,
   `vitest.config`, `CMakeLists.txt`, `*.csproj`) — never assume a specific framework.
6. Fill in the run file's **Branch / diff context** section.

## Phase 3 — Build the acceptance-criterion / change matrix

Follow `work-item-test-methodology.mdc` for the full classification rules. Summary:

1. Pair every acceptance criterion with diff evidence (or its absence).
2. Also flag changed behavior with no matching acceptance criterion (`OBSERVED-ONLY`) — do not
   only look ticket → code; also look code → ticket.
3. Classify every pairing: `RATIFIED`, `IMPLEMENTATION-GAP`, `OBSERVED-ONLY`, `CONFLICT`, `OPEN`,
   `ALREADY-TESTED`, `OUT-OF-SCOPE`.
4. Apply the escalation litmus to decide what needs user review vs. what can be classified
   directly.
5. Write the full matrix to the run file's **Acceptance-criterion / change matrix** section.
6. Report `IMPLEMENTATION-GAP` and `CONFLICT` items prominently in your response — these mean the
   ticket is not actually done or not actually understood, which is often the most valuable
   finding of the run.

## Phase 4 — Clarify (only when needed) 🛑

1. Ask focused questions **only** for items that failed the escalation litmus (conflict,
   under-specification, high stakes, scope creep, genuine ambiguity). Do not ask about routine
   `RATIFIED` items.
2. Batch all questions into one round-trip when possible.
3. Record answers in the run file's **Clarifications requested** section, and update the matrix
   status accordingly (an answered `OPEN`/`CONFLICT` becomes `RATIFIED`, stays `OPEN` if still
   unresolved, or is confirmed as an intentional `OBSERVED-ONLY`).

## Phase 5 — Plan 🛑

1. For every `RATIFIED` item (and any `OBSERVED-ONLY` item the user explicitly opts to lock),
   choose the lowest test level that actually proves the requirement (unit / component /
   integration / e2e) — see the methodology rule's "Test-level selection" section.
2. For each planned test, specify: title, level, target file/location following existing
   conventions, AAA sketch (no literal phase-comment labels), boundary category from Protocol F,
   and any shared fixture/seam it needs.
3. Order boundary/error cases before happy path (Protocol E).
4. Choose the **seam spike** — the single planned case that most exercises a new fixture or mock
   boundary — to write and run first in Phase 6.
5. Write the plan to the run file's **Approved test plan** section and present it to the user.
6. **Stop.** Do not implement until the user approves the plan, the spec/characterization split,
   and the seam spike choice.

## Phase 6 — Implement 🛑

1. Write only the seam-spike case first; get it compiling/running before authoring the rest of
   the batch (Protocol G). If it reveals a broken harness assumption, fix the harness before
   continuing.
2. Implement the remaining planned cases exactly as approved, following
   `rules/test-generation-standards.mdc`.
3. Run the narrow test selection first (fast loop), then the affected package/target, then
   available lint/type checks.
4. Triage failures per Protocol H: fix setup/compilation issues; never weaken a `[spec]` assertion
   to match current behavior — report it as a probable implementation gap instead.
5. If any `[spec]` test fails against ratified behavior, **stop** and review it with the user
   before treating the phase as done.
6. Log results to the run file's **Implementation & verification log** section.

## Phase 7 — Report

1. Produce the final AC-to-test traceability report (run file section 7): every acceptance
   criterion mapped to its test(s) and result, plus deferred/`OPEN` items, implementation gaps,
   unresolved conflicts, and any context sources that failed to load.
2. Present this report to the user as the response, not just written to the file.
3. Once the user accepts the report, delete `.cursor/test-runs/<ISSUE-KEY>.md` — the durable
   record is the committed tests, the ticket, and the PR, not this working file.

## Guardrails

- Never write a test for an `OPEN`, `CONFLICT`, or `IMPLEMENTATION-GAP` item.
- Never derive assertions from reading the implementation — derive them from the ratified
  acceptance criterion; use the implementation only to know how to invoke the entry point.
- Never force every requirement into a unit test if it can only be proven at a higher test level.
- Never assume a specific test framework, CI provider, or coverage tool — detect them from the
  repository.
- Never fabricate ticket content when Atlassian MCP is unavailable; ask for pasted/`@`-referenced
  context instead.
- This plugin does not depend on, call, or reference any other plugin's skills, context managers,
  or credentials. Context loading is done directly against Atlassian MCP or user-provided text.
