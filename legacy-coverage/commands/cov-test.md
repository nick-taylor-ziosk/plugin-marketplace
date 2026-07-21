# /cov-test — Coverage-driven unit-test generation (orchestrator)

This is the entry point and map for a five-phase workflow that turns **branch-aware
Cobertura coverage** into **high-quality, non-tautological unit tests**. The goal is
NOT coverage for its own sake — it is to test real, ratified behavior and catch bugs
in the process.

Read this file, confirm the target with the user, then run the phases in order. Each
phase is its own command and writes an artifact the next phase consumes. **Stop for
human review at the gates marked 🛑.**

**Success metric:** measure progress by the **specific decision branches that flip**
from uncovered to covered and the **addressable branch-rate** (covered decision branches
÷ total decision branches in scope) — not the raw Cobertura line/branch-rate. The raw
rate is diluted by compiler exception-unwind edges and boilerplate that can never be
100% (see `.cursor/coverage/coverage-findings.md` finding `T1`), and has observed run-to-run
noise on byte-identical code. It's context, not the verdict.

## Governing rules (always apply)
- `.cursor/rules/test-generation-standards.mdc` — Catch2/Trompeloeil, AAA, DAMP,
  boundary categories, state-over-interaction, anti-pitfall protocols.
- `.cursor/rules/spec-sheet-methodology.mdc` — CODE-evidence vs. owner-ratified spec;
  `CONFIRM-OBSERVED`/`RATIFIED`/`OPEN`/`PROPOSED`/`BUG`; `[characterization]` vs. `[spec]` tests.

## Setup (automatic, once per workspace)
Before collecting inputs, ensure the persistent findings tracker exists in **this** workspace —
`/cov-2-scenarios-qa`, `/cov-4-implement`, and `/cov-5-diff` all read/write it, and it is what lets
one run consult what a prior run already found instead of re-deriving it.
1. Check whether `.cursor/coverage/coverage-findings.md` already exists in the workspace root. If
   so, do nothing — never overwrite an existing tracker.
2. If it does not exist, locate this plugin's bundled `coverage-findings.template.md` (it ships
   alongside this command) and copy it **verbatim** to `.cursor/coverage/coverage-findings.md`
   (creating the `.cursor/coverage/` folder if needed). Plugins are cached outside the open
   workspace, so if a direct relative lookup fails, search for it — e.g.
   `**/legacy-coverage/coverage-findings.template.md` under the Cursor plugins cache
   (`~/.cursor/plugins/` on macOS/Linux, `%USERPROFILE%\.cursor\plugins\` on Windows).
3. If the template genuinely can't be found (plugin not installed as expected, running from a raw
   checkout, etc.), tell the user and point them at this plugin's `README.md` Setup section for
   the manual copy step. Do not fabricate the tracker's content or proceed without it.
4. Report whether the tracker was newly seeded or already present, then continue.

## Inputs you must collect first
- **Target folder** (required): a sub-module folder to keep scope tight, e.g.
  `Core/WebServices/Source/POSAgent`. Do NOT run against a whole top-level module at
  once. Confirm the exact folder with the user before proceeding.
- **Branch**: defaults to the current git branch. Coverage is pulled for this branch.

## Project constants
- ADO project: `ZioskNow.Frontend` (org `ziosk`), repo `frontend`.
- Coverage pipeline: `zApp CI` (definition id `532`), `.azure-pipelines/android-main-ci.yml`
  → `UnitTests` stage → publishes a Cobertura container artifact named like
  `Code Coverage Report_<buildId>` (Cobertura XML at `Summary_*/cobertura.xml` inside it).
- Artifact download: ADO **REST** `?$format=zip` to disk, auth via the User-scope env var
  `ADO_MCP_PAT` used verbatim as `Authorization: Basic <value>`. The MCP
  `pipelines_download_artifact` tool does NOT surface files to the workspace — see
  `/cov-1-pull`. Never print the token.
- Temp working dir: `.coverage-tmp/` (gitignored; created in phase 1, removed at the end).

## Phases
| # | Command | Produces | Gate |
|---|---------|----------|------|
| 1 | `/cov-1-pull` | `.coverage-tmp/cobertura.baseline.xml` (+ commit-match check) | — |
| 2 | `/cov-2-scenarios-qa` | `.coverage-tmp/<Target>.scenarios-qa.md` | 🛑 user ratifies |
| 3 | `/cov-3-plan` | `.coverage-tmp/<Target>.testplan.md` (+ seam spike choice) | 🛑 user approves plan |
| 4 | `/cov-4-implement` | new/updated tests + green build | 🛑 review failing asserts |
| 5 | `/cov-5-diff` | `.coverage-tmp/<Target>.diff.md` + refine loop | — |

`<Target>` = a slug of the target folder, e.g. `WebServices-POSAgent`.

## Non-negotiable guardrails (carry through every phase)
1. **Logic only.** Target uncovered *branches/decision logic*. Skip serialization,
   trivial getters/setters/ctors, logging, and generated code — never write tests just
   to color those lines.
2. **Spec-first, not code-first.** Assertions come from ratified expected behavior, not
   from reading the `.cpp`. Unanswered (`OPEN`) questions → no test.
3. **Public surface only.** Exercise private/internal logic transitively.
4. **Failures are signal.** A genuine assertion failure against ratified behavior is a
   probable code bug — report it; never edit a test to make it pass. Only fix tests for
   genuine compilation/setup issues.
5. **Temp is temp.** All intermediate artifacts live in `.coverage-tmp/` and are deleted
   when the run is accepted. Do not commit them.
6. **Ratified behavior persists — without new files.** Never re-derive from scratch what a
   prior run already settled. Persistence happens through two things that already exist,
   not a new spec-file class: (a) an existing `[spec]`/`[characterization]` test **is** the
   durable record of a ratified decision — `/cov-2-scenarios-qa` only mines what's still
   uncovered, so a tested decision naturally won't resurface; (b) anything ratified but
   **not yet tested** (deferred, needs a seam, confirmed-intended, or a suspected bug) is
   written to `.cursor/coverage/coverage-findings.md`, and the next run must consult it before
   asking the human again.
