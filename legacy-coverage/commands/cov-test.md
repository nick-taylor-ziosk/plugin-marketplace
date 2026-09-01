# /cov-test — Coverage-driven unit-test generation (orchestrator)

This is the entry point for a five-phase workflow that turns branch-aware Cobertura coverage into
high-quality, non-tautological unit tests. The editable v1 traceability manifest is the
machine-readable authority; generated Markdown is a review view except the questionnaire
`Status` / `Note` lines, which become authority only after `covtrace apply-answers`. The goal is
not coverage for its own sake, but testing ratified behavior and surfacing bugs.

Confirm the target, run the phases in order, and **stop at every gate marked 🛑**. A valid manifest
does not replace human ratification or prove that an agent-authored classification is semantically
correct.

**Success metric:** use the analyzer's exact `MOVE` target verdicts as the coverage authority.
Addressable and raw rates are context. Cobertura aggregate counts cannot identify true/false
directions or attribute movement to a particular test or semantic outcome.

## Governing rules (always apply)
- `.cursor/rules/test-generation-standards.mdc` — Catch2/Trompeloeil, AAA, DAMP, boundary
  categories, state-over-interaction, and anti-pitfall protocols.
- `.cursor/rules/spec-sheet-methodology.mdc` — code evidence versus owner-ratified spec;
  `CONFIRM-OBSERVED`/`RATIFIED`/`OPEN`/`PROPOSED`/`BUG`; `[characterization]` versus `[spec]`.
- The bundled `docs/TRACEABILITY.md` and v1 schemas publish the interchange contract. The bundled
  Python validator is runtime authority for cross-record and phase-specific invariants.

## Required tooling preflight (every invocation)
Run from the target workspace root. Resolve the installed plugin files before any phase does work:

1. Prefer the `legacy-coverage` plugin root that supplied this command. In a marketplace checkout,
   that is the `legacy-coverage/` folder.
2. If its path is not directly available, search for candidate plugin manifests using the cache's
   plugin-name/revision layout:
   - macOS/Linux:
     `~/.cursor/plugins/cache/*/legacy-coverage/*/.cursor-plugin/plugin.json`
   - Windows:
     `%USERPROFILE%\.cursor\plugins\cache\*\legacy-coverage\*\.cursor-plugin\plugin.json`
   Treat each manifest's plugin root (the parent of `.cursor-plugin`) as a candidate. Use one only
   when its version is `0.2.2` and that same root contains `scripts/covtrace.py`, this command, and
   `coverage-findings.template.md`. This shape excludes nested marketplace copies packaged under a
   different plugin. Do not silently select an older or ambiguous candidate.
3. Call the resolved file by absolute path as `<COVTRACE>`. Do not copy it into the workspace.
4. Use Python 3.10 or newer. Try `python`; on Windows fall back to `py -3` (or use `python3` on
   macOS/Linux when that is the available Python 3 launcher). Record the working launcher as
   `<PYTHON>`.
5. Run `<PYTHON> <COVTRACE> --version`. Stop if discovery or the version check fails. Every later
   call is mandatory, uses this same script/launcher pair, and passes `--workspace "."`.

The plugin version (`0.2.2`), manifest schema version (`1`), and covtrace program version are
separate version domains.

## Setup (automatic, once per workspace)
Before collecting inputs, ensure `.cursor/coverage/coverage-findings.md` exists:

1. Never overwrite an existing tracker.
2. Otherwise copy `coverage-findings.template.md` verbatim from the same resolved plugin root,
   creating `.cursor/coverage/` if needed.
3. If the template cannot be found, stop and point the user to this plugin's `README.md`; never
   fabricate the tracker or proceed without it.
4. Report whether the tracker was seeded or already present.

`/cov-2-scenarios-qa`, `/cov-4-implement`, and `/cov-5-diff` preserve durable findings there before
temporary artifacts are removed.

## Inputs you must collect first
- **Target folder** (required): a narrow sub-module folder, for example
  `Core/WebServices/Source/POSAgent`. Do not run against a whole top-level module. Confirm the exact
  folder with the user.
- **Target slug**: a canonical filename-safe slug, for example `WebServices-POSAgent`. Keep it
  unchanged for the run.
- **Branch**: defaults to the current Git branch.

## Project constants
- ADO project: `ZioskNow.Frontend` (org `ziosk`), repo `frontend`.
- Coverage pipeline: `zApp CI` (definition id `532`), `.azure-pipelines/android-main-ci.yml`
  → `UnitTests` stage.
- Artifact download uses ADO REST `?$format=zip`; see `/cov-1-pull`. Never print credentials.
- `.coverage-tmp/` is gitignored temporary state and is removed only after the user accepts phase 5.

## Run artifacts
For `<Target>` equal to the confirmed slug:

- `.coverage-tmp/cobertura.baseline.xml` and `.coverage-tmp/cobertura.after.xml` — bound inputs.
- `.coverage-tmp/<Target>.traceability.v1.json` — editable machine authority for the run.
- `.coverage-tmp/<Target>.scenarios-qa.md` — generated questionnaire; only `Status` / `Note` are human-editable.
- `.coverage-tmp/<Target>.testplan.md` — rich human-authored plan with validated covtrace blocks.
- `.coverage-tmp/<Target>.coverage-analysis.v1.json` — generated analysis authority.
- `.coverage-tmp/<Target>.diff.md` — generated, read-only analysis view.

Use UTF-8, LF, canonical workspace-relative POSIX paths, immutable IDs, and deterministic ordering
in the manifest. Never put timestamps, absolute paths, credentials, or host-specific values in it.

## Phases
| # | Command | Mandatory manifest/CLI transition | Gate |
|---|---|---|---|
| 1 | `/cov-1-pull` | `init` → `baseline`; `validate-manifest` | — |
| 2 | `/cov-2-scenarios-qa` | edit → `scenarios`; `render-scenarios`, user fills `Status`/`Note`, `apply-answers` | 🛑 user ratifies |
| 3 | `/cov-3-plan` | author narrative + rendered blocks; `validate-test-plan`; after approval bind digests → `plan` | 🛑 user approves plan |
| 4 | `/cov-4-implement` | prevalidate; record actual bindings/test-run evidence → `implementation`; revalidate | 🛑 review failing asserts |
| 5 | `/cov-5-diff` | bind after report → `analysis`; `analyze` and `validate-analysis`; refine or clean up | 🛑 user accepts cleanup |

Never advance `workflowPhase` until that phase's complete data is present. Treat any covtrace
operational/validation failure as a stop condition. Phase 5 additionally interprets analyzer exit
code `3` as conclusive `NOT_MET` and `4` as `INCONCLUSIVE`; those are verdicts, not permission to
ignore the generated report.

## Non-negotiable guardrails
1. **Logic only.** Target uncovered decision/error-handler logic; classify compiler edges,
   boilerplate, mixed aggregates, and unclassified aggregates honestly.
2. **Spec-first.** Assertions come from ratified expected behavior. `OPEN`/`PROPOSED` and `BUG`
   outcomes are deferred, not auto-tested.
3. **Public surface only.** Exercise private/internal logic transitively.
4. **Coverage and semantics stay separate.** Coverage movement never proves which outcome ran;
   only phase-4 test execution evidence establishes semantic verification.
5. **Failures are signal.** Never weaken a failing `[spec]` assertion to match code.
6. **Plan approval is bound.** A plan-relevant manifest or test-plan change clears approval and
   returns through the plan gate; placement/name drift is a plan change.
7. **Findings persist without ephemeral IDs.** Durable entries restate repository/file/line,
   behavior, evidence, and reason in `.cursor/coverage/coverage-findings.md`.
8. **Temp is temp.** Do not commit run artifacts. Delete `.coverage-tmp/` only after findings are
   promoted and the user accepts the result.
