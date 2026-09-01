# Legacy Coverage

Legacy Coverage 0.2.2 is a five-phase, coverage-driven unit-test workflow for the legacy C++
codebase (Catch2 + Trompeloeil). It combines human-ratified behavior with a versioned traceability
manifest and deterministic Cobertura analysis. The goal is not coverage for its own sake; it is to
lock real behavior, expose bugs, and make every coverage claim auditable.

## What's bundled

- **Commands** (`commands/`) — `/cov-test` orchestrates:
  - `/cov-1-pull` — acquire the baseline, enforce commit-match handling, initialize the manifest.
  - `/cov-2-scenarios-qa` — mine/classify into the manifest and render the questionnaire. 🛑
  - `/cov-3-plan` — author a rich plan with canonical marker blocks and bind approval digests. 🛑
  - `/cov-4-implement` — prevalidate, implement the approved tests, and record execution evidence. 🛑
  - `/cov-5-diff` — bind after coverage, generate/validate analysis, refine, and clean up. 🛑
- **Rules** (`rules/`) — spec authority/ratification and Catch2/Trompeloeil test-generation
  standards, including MSVC-safe Catch2 invocation (no pointer-to-member tables inside
  section macros).
- **Traceability CLI** (`scripts/covtrace.py`) — dependency-free, installed-layout-safe Python
  entry point for manifest validation, deterministic rendering, questionnaire answer application,
  marker validation, approval digests, and exact Cobertura analysis.
- **Published schemas** (`schemas/*.v1.schema.json`) — v1 interchange shapes for manifests and
  analyses.
- **Contract documentation** (`docs/TRACEABILITY.md`) — cross-record invariants, path mapping,
  phase profiles, exact-count verdict rules, and deterministic serialization.
- **`coverage-findings.template.md`** — template for persistent, self-contained findings that
  survive run cleanup.

## Prerequisites

- Python 3.10 or newer. Use `python`; on Windows use `py -3` when `python` is unavailable or not
  Python 3.10+. On macOS/Linux, `python3` is also suitable.
- Azure DevOps MCP (`user-azure-devops`) for build/artifact discovery and the ADO REST API for
  artifact download.
- An opt-in, branch-aware Cobertura pipeline.
- The existing Catch2/Trompeloeil test tree and CMake targets.

The traceability tooling uses only the Python standard library.

## Installed/cache-aware setup

The `/cov-*` commands resolve both the CLI and findings template from the installed
`legacy-coverage` plugin root. In a marketplace checkout that root is this folder. Installed
plugins are cached outside the open workspace under a revision directory. If direct lookup fails,
search for candidate plugin manifests at:

- macOS/Linux: `~/.cursor/plugins/cache/*/legacy-coverage/*/.cursor-plugin/plugin.json`
- Windows:
  `%USERPROFILE%\.cursor\plugins\cache\*\legacy-coverage\*\.cursor-plugin\plugin.json`

The candidate root is the parent of `.cursor-plugin`. Use the root whose manifest is version
`0.2.2` and that also contains `scripts/covtrace.py`, the invoked command, and
`coverage-findings.template.md`. This plugin-name/revision shape avoids accidentally selecting a
nested marketplace copy bundled under another plugin. Do not choose an arbitrary stale cache entry
when multiple candidates remain. Invoke the resolved script by absolute path and pass `--workspace`
for the target repository:

```text
<PYTHON> <absolute-plugin-root>/scripts/covtrace.py --version
<PYTHON> <absolute-plugin-root>/scripts/covtrace.py --workspace "<workspace>" <command> ...
```

The commands automatically seed `.cursor/coverage/coverage-findings.md` from the same plugin root
when the tracker is absent. They never overwrite an existing tracker. If automatic discovery fails,
stop rather than fabricating the template or continuing without covtrace.

For a raw marketplace checkout, the manual findings setup is:

```powershell
New-Item -ItemType Directory -Force .cursor/coverage | Out-Null
Copy-Item legacy-coverage/coverage-findings.template.md .cursor/coverage/coverage-findings.md
```

## Usage and lifecycle

Invoke the orchestrator in Agent chat:

```text
/cov-test
```

Confirm a narrow target folder and stable target slug, then run the phases in order. Human review
is mandatory for scenario ratification, plan approval, failing `[spec]` assertions, and final
cleanup.

One accepted run uses:

- `.coverage-tmp/cobertura.baseline.xml`
- `.coverage-tmp/<Target>.traceability.v1.json` — editable machine authority
- `.coverage-tmp/<Target>.scenarios-qa.md` — generated view; only `Status` / `Note` are human-editable
- `.coverage-tmp/<Target>.testplan.md` — human-authored narrative with validated marker blocks
- `.coverage-tmp/cobertura.after.xml`
- `.coverage-tmp/<Target>.coverage-analysis.v1.json` — generated machine authority
- `.coverage-tmp/<Target>.diff.md` — generated read-only view

The manifest progresses through `baseline` → `scenarios` → `plan` → `implementation` → `analysis`.
Every transition is runtime-validated. Plan-relevant changes invalidate approval and return through
the plan gate; hashes never replace explicit approval. Temporary artifacts are deleted only after
durable findings are promoted and the user accepts the result.

## Authority and coverage limits

The JSON Schemas are published interchange contracts. The stdlib validator is runtime authority for
schema-equivalent, referential, phase, digest-binding, marker, and approval invariants. Structural
validity does not prove that a human/agent classification or expected behavior is true.

The analyzer:

- inventories only unique class-level `<lines>` records, never duplicated method projections;
- reads exact covered/total integers from the parent `condition-coverage` value;
- maps paths only through declared segment-boundary prefixes;
- counts a physical target once even when several outcomes/tests share it;
- requires an exact frozen `MOVE` count—under- and overshoot are both `NOT_MET`;
- reports digest/source/mapping/duplicate/denominator uncertainty as `INCONCLUSIVE`;
- keeps coverage verdicts separate from phase-4 semantic execution evidence.

Cobertura aggregates do **not** reveal true/false directions, compiler-edge identity, or which test
or semantic outcome caused movement. Percentages and nested condition attributes are diagnostic,
not attribution evidence. Raw and addressable rates remain context around exact target verdicts.

## Development verification

From the marketplace repository root:

```powershell
python -m unittest discover -s legacy-coverage/tests -v
```

On Windows, use `py -3 -m unittest discover -s legacy-coverage/tests -v` when needed. Golden
determinism and full end-to-end CLI verification belong to the dedicated test phase.

## Non-negotiable guardrails

1. Target real decision/error-handler logic; classify or defer boilerplate/compiler noise honestly.
2. Derive assertions from ratified behavior, never implementation alone.
3. Test through public surfaces.
4. Never weaken a failing `[spec]` assertion to match code.
5. Treat generated scenario/diff Markdown as a projection. Only the questionnaire `Status` / `Note`
   lines are human-editable, and only after `covtrace apply-answers` do they become authority.
   Validate every test-plan marker.
6. Preserve unresolved, bug, seam, unreachable, and tooling findings in
   `.cursor/coverage/coverage-findings.md` without ephemeral manifest IDs.
7. Never commit `.coverage-tmp/`; remove it only after accepted cleanup.
