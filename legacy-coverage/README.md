# Legacy Coverage

A five-phase, coverage-driven unit-test generation workflow for the legacy C++ codebase (Catch2 +
Trompeloeil). It turns **branch-aware Cobertura coverage** into **high-quality, non-tautological
unit tests** — the goal is never coverage for its own sake, but testing real, ratified behavior
and catching bugs in the process.

## What's bundled

- **Commands** (`commands/`) — the `/cov-*` pipeline:
  - `/cov-test` — orchestrator; read this first, confirm the target folder, then run the phases below in order.
  - `/cov-1-pull` — pull branch-aware Cobertura coverage from Azure DevOps.
  - `/cov-2-scenarios-qa` — mine uncovered logic into a normative questionnaire; stops for human ratification. 🛑
  - `/cov-3-plan` — turn ratified answers into a concrete test plan with a seam spike. 🛑
  - `/cov-4-implement` — implement, build, and run the approved plan as Catch2/Trompeloeil tests. 🛑
  - `/cov-5-diff` — re-run ADO coverage, diff against the baseline, and refine.
- **Rules** (`rules/`) — governing standards the commands rely on:
  - `spec-sheet-methodology.mdc` — separates code-evidence from owner-ratified spec; defines the
    `OPEN`/`PROPOSED`/`CONFIRM-OBSERVED`/`RATIFIED`/`BUG` status vocabulary.
  - `test-generation-standards.mdc` — Catch2/Trompeloeil conventions: AAA structure, DAMP, state-
    over-interaction, boundary categories, and other anti-pitfall protocols.
- **`coverage-findings.template.md`** — a clean template for the persistent findings tracker the
  workflow reads/writes across runs (see Setup below).

## Prerequisites

This workflow is specific to the legacy C++ codebase's toolchain:

- Azure DevOps MCP (`user-azure-devops`) for build/artifact discovery, plus the ADO REST API for
  artifact download (see `/cov-1-pull` for the exact auth and endpoint details).
- A Cobertura-producing coverage pipeline (branch-aware, opt-in coverage).
- The project's existing Catch2/Trompeloeil unit-test tree and CMake test targets.

## Setup

`/cov-test` (and `/cov-1-pull`, if invoked directly) automatically seed the persistent findings
tracker the first time you run the workflow in a workspace: if `.cursor/coverage/coverage-findings.md`
doesn't exist yet, it's copied verbatim from this plugin's bundled `coverage-findings.template.md`.
An existing tracker is never overwritten. No manual step is required in the common case.

If the automatic seeding ever can't locate the bundled template (e.g. an unusual install layout),
copy it yourself:

```powershell
New-Item -ItemType Directory -Force .cursor/coverage | Out-Null
Copy-Item legacy-coverage/coverage-findings.template.md .cursor/coverage/coverage-findings.md
```

The `/cov-*` commands read and write `.cursor/coverage/coverage-findings.md` directly, so it must
exist at that path in the workspace you run the workflow against.

## Usage

Invoke the orchestrator from Agent chat and follow its phase table:

```text
/cov-test
```

Confirm the target folder (a sub-module, not a whole top-level module) and branch, then run
`/cov-1-pull` → `/cov-2-scenarios-qa` → `/cov-3-plan` → `/cov-4-implement` → `/cov-5-diff` in
order. Phases marked 🛑 stop for human review before continuing.

## Non-negotiable guardrails

1. **Logic only** — target uncovered branches/decision logic; skip serialization, trivial
   getters/setters/ctors, logging, and generated code.
2. **Spec-first, not code-first** — assertions come from ratified expected behavior, never from
   reading the `.cpp`.
3. **Public surface only** — exercise private/internal logic transitively.
4. **Failures are signal** — a genuine `[spec]` assertion failure is a probable code bug; never
   edit a test to make it pass.
5. **Temp is temp** — intermediate artifacts live in `.coverage-tmp/` and are deleted once a run is
   accepted.
6. **Ratified behavior persists** — via existing `[spec]`/`[characterization]` tests and
   `.cursor/coverage/coverage-findings.md`, so later runs never re-derive what a prior run already settled.
