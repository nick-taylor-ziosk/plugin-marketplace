# Coverage Traceability Contract

This document defines version 1 of the machine-readable traceability contract used by the
`legacy-coverage` workflow. It is the normative companion to:

- `schemas/traceability-manifest.v1.schema.json`
- `schemas/coverage-analysis.v1.schema.json`

The schemas are checked-in interchange contracts. The bundled dependency-free Python validator is
the runtime authority for the cross-record and phase-specific invariants below.
JSON Schema validation alone is not sufficient because JSON Schema cannot compare referenced
records, file digests, or integer fields in different objects.

## Artifacts and authority

One run uses these versioned files:

- `.coverage-tmp/<Target>.traceability.v1.json` — editable machine authority for scenarios,
  ratification, coverage targets, test bindings, evidence, and seams.
- `.coverage-tmp/<Target>.coverage-analysis.v1.json` — deterministic analyzer result.
- `.coverage-tmp/<Target>.scenarios-qa.md` — generated human view. Only the `Status` and `Note`
  lines under each question are human-editable.
- `.coverage-tmp/<Target>.testplan.md` — human-authored plan whose marker-delimited traceability
  blocks are validated against the manifest.
- `.coverage-tmp/<Target>.diff.md` — generated, read-only human view of the analysis.

At the scenario gate, humans fill the `Status` and `Note` lines in the generated questionnaire
(or answer in chat as a fallback). `covtrace apply-answers` writes those two lines into the
manifest, validates it, and re-renders the questionnaire. Questionnaire prose is a projection;
**only** those two answer lines are human-editable, and only after `apply-answers` do they become
authority.

All v1 JSON documents contain integer `schemaVersion: 1`. Readers must reject an unsupported
version rather than attempting a best-effort interpretation. A future incompatible contract gets a
new schema and artifact suffix; v1 fields and enums are not silently repurposed.

The manifest is authoritative for traceability, not for semantic truth. A valid manifest proves
that declarations are complete and internally consistent. It does not prove that a predicate,
branch kind, expected behavior, seam, or test is correct.

These run artifacts remain temporary. Before cleanup, unresolved, bug, seam-blocked, unreachable,
and other durable findings are promoted to `.cursor/coverage/coverage-findings.md`. A finding
restates its repository/file/line, behavior, evidence, and reason and never depends on an ephemeral
manifest ID for meaning.

## Manifest structure

The manifest keeps semantic records separate from physical coverage records:

| Collection | Purpose |
|---|---|
| `repositories` | Stable namespaces and workspace-relative roots for repository-relative paths. |
| `scenarios` | Human question, observed behavior, authority, status, and answer. |
| `semanticOutcomes` | Manifest-authored predicate and outcome plus disposition and references. |
| `coverageTargets` | Unique physical Cobertura aggregate lines and frozen MOVE expectations. |
| `tests` | Planned and actual test bindings plus phase-4 execution evidence. |
| `evidence` | Structured citations for code, contracts, ratification, coverage, and test runs. |
| `seams` | Complete test-seam requirements and their resolution state. |

Relationships use immutable IDs. A semantic outcome belongs to one scenario and may reference
multiple coverage targets. Each atomic test binds exactly one outcome; an outcome may have multiple
tests. Multiple outcomes and tests may reference one coverage target, but that physical target is
counted only once.

`semanticOutcomes[].entryPoint` names the public method or interface shown in human artifacts, while
`semanticOutcomes[].source` identifies its source location. The source may differ from
`coverageTargets[].locator`, which is the exact aggregate line found in Cobertura. Keeping them
separate prevents a public entry point or behavioral source citation from being mistaken for the
coverage denominator.

## IDs and ordering

IDs use the prefixes enforced by the schema:

- `REPO-`, `MAP-`, `SCN-`, `OUT-`, `CT-`, `TST-`, `EVD-`, and `SEAM-`
- Analysis diagnostics use `DIAG-`.

IDs are opaque. Assign one once, never renumber or derive a new ID from mutable prose, line numbers,
or array position. Gaps are valid. IDs are unique across the entire manifest, including across
collections; the prefixes make accidental cross-type reuse visible.

Writers sort entity collections and ID-reference arrays lexicographically by ID. Path-based output
is sorted by `(repositoryId, file, line)`. Validators reject duplicate IDs, duplicate reference
tuples, and duplicate physical locators. They do not normalize prose to guess that two scenarios,
predicates, or outcomes mean the same thing.

`scenarios[].priority` is a positive, mutable display rank. Human questionnaire sections order by
priority and then ID without changing immutable identity.

## Paths, scope, and Cobertura mapping

Every manifest filesystem or repository path is relative, POSIX-style, and canonical:

- `/`, `C:/`, UNC, and other absolute paths are invalid.
- Backslashes, empty segments, repeated `/`, `.` segments, and `..` segments are invalid.
- `.` is allowed only for a path-mapping repository root or identity prefix; the analysis scope is
  always a non-root target folder.
- Paths are case-sensitive on every host.

`scope.repositoryId + scope.root` defines the raw-rate scope. Source, target, test, and repository
evidence paths are relative to their referenced repository.
`repositories[].workspaceRoot` resolves that namespace from the workspace (`.` for the workspace
repository, or a safe relative path such as `Core` for a nested repository).
Repository workspace roots are unique; joining a root and repository-relative file must remain
inside that root.
When a semantic source location includes `endLine`, it must be greater than or equal to `line`.
Every physical coverage target is in the scope repository and its file starts with
`scope.root + "/"` on a segment boundary. Semantic source and test bindings may use another
declared repository when the behavior or test harness crosses a repository boundary.

Cobertura has no repository identity. Each run therefore declares `pathMappings`. A mapping removes
one `coberturaPrefix` and prepends one `repositoryPrefix` in the named repository. Prefixes match
whole path segments only:

```json
{
  "id": "MAP-CORE",
  "coberturaPrefix": "Core",
  "repositoryId": "REPO-CORE",
  "repositoryPrefix": "."
}
```

For a class filename `Core/WebServices/Source/Foo.cpp`, this mapping yields
`REPO-CORE + WebServices/Source/Foo.cpp`.

The analyzer must map paths as follows:

1. Normalize separators in the XML namespace only.
2. If `<class filename>` is relative, use it as the mapping candidate.
3. If it is absolute, derive candidates only by removing an XML `<source>` value that is its exact
   segment-boundary ancestor. Absolute XML source values are input data and are never copied into
   the manifest or output.
4. Reject a candidate with empty, `.`, or `..` segments rather than resolving traversal.
5. Apply mappings only when the candidate equals `coberturaPrefix` or starts with
   `coberturaPrefix + "/"`; `.` is the identity prefix.
6. Require exactly one resulting `(repositoryId, repository-relative file)` locator.

There is no basename matching, suffix guessing, case folding, or "closest" mapping. No mapping,
multiple XML source candidates, or multiple applicable mappings makes the affected record
inconclusive. Two XML names mapping to one physical locator are handled by the duplicate rules
below.

## Run and input bindings

`run.id` is stable for the life of the run and contains no generated timestamp.
`run.source` records the checked-out commit and the phase-1 commit-match decision:

- `matched` requires `lineNumbersVerified: true`.
- `mismatch-accepted` and `mismatch-blocked` require `lineNumbersVerified: false`.
- `mismatch-blocked` is structurally valid for diagnostics but blocks scenario mining and every
  later workflow phase.

When mismatch is accepted, generated human artifacts show an unverified-line warning at the run
level and on every source-bearing scenario or finding.

The baseline and after reports are bound by relative path, lowercase SHA-256, repository, build ID,
and source version. Their v1 paths are fixed as `.coverage-tmp/cobertura.baseline.xml` and
`.coverage-tmp/cobertura.after.xml`. `coverageInputs.after` is `null` until phase 5 acquires it.
Runtime validation checks that:

- all repository IDs exist;
- baseline and after report repository IDs equal `run.source.repositoryId`;
- manifest and analysis filenames use `run.target.slug` and their v1 artifact suffixes;
- baseline `sourceVersion` equals `run.source.headCommit` exactly when `commitMatch` is `matched`;
- a mismatch status is used when those commits differ;
- each file's computed digest equals its declared digest before it can be analyzed.

Digest mismatch is not a failed coverage target. It makes analysis inconclusive because the
declared inputs were not analyzed.
The analyzer may still emit a deterministic diagnostic analysis with `digestMatches: false` and
inconclusive MOVE verdicts, but that document cannot satisfy the workflow's analysis gate.
In a stable manifest, `coverageInputs.after` is non-null only for the `analysis` profile. Returning
to implementation clears the stale after binding before another pipeline run.

## Status, label, and disposition

Scenario status comes from `spec-sheet-methodology.mdc`. Disposition is attached to each semantic
outcome so different outcomes may share one physical aggregate without pretending they are one
branch direction.

| Scenario status | Allowed disposition | `expectedTestLabel` | Required defer reason |
|---|---|---|---|
| `OPEN` | `DEFER` | `null` | `unanswered` |
| `PROPOSED` | `DEFER` | `null` | `unanswered` |
| `BUG` | `DEFER` | `null` | `bug` |
| `RATIFIED` | `MOVE` or `LOCK` | `[spec]` | N/A |
| `RATIFIED` | `DEFER` | `null` | `seam`, `unreachable`, `boilerplate`, or `compiler-noise` |
| `CONFIRM-OBSERVED` | `MOVE` or `LOCK` | `[characterization]` | N/A |
| `CONFIRM-OBSERVED` | `DEFER` | `null` | `seam`, `unreachable`, `boilerplate`, or `compiler-noise` |

The dispositions mean:

- `MOVE` — the test locks ratified behavior and makes one exact aggregate coverage-count claim.
- `LOCK` — the test locks ratified behavior but makes no coverage-increase claim.
- `DEFER` — no test is bound. The outcome remains explicit with one reason:
  `unanswered`, `bug`, `seam`, `unreachable`, `boilerplate`, or `compiler-noise`.

At the `plan` phase and later:

- every `MOVE` or `LOCK` outcome is referenced by at least one planned test;
- every bound test label equals the outcome's expected label;
- no test references a `DEFER` outcome;
- every target referenced by any `MOVE` outcome has exactly one frozen expectation;
- a target not referenced by a `MOVE` has no expectation, unless the same physical target is also
  shared by a MOVE outcome.

A `MOVE` target expectation records exact integer `(covered, total)` pairs for both baseline and
after. Runtime validation requires `0 <= covered <= total`, equal baseline/after totals, and
`after.covered > baseline.covered`. It never predicts exact line hit counts.
After phase-3 approval, those values are protected by `planApproval` and cannot be changed without
invalidating the approval and returning to the plan gate.

## Scenario answer invariants

- `OPEN`: `proposedBehavior` and `answer` are `null`.
- `PROPOSED`: `proposedBehavior` is nonempty and `answer` is `null`.
- `CONFIRM-OBSERVED`, `RATIFIED`, and `BUG`: `answer` is nonempty.
- Every scenario has evidence and at least one semantic outcome.
- Every semantic outcome has a nonempty public entry point, predicate, outcome, source location,
  evidence, and at least one coverage target.
- For `BUG`, `observedBehavior` is the actual behavior and `answer` is the expected behavior.
  Validation proves both are present but cannot determine whether the mismatch is truly a defect.

The runtime validator rejects dangling references and orphan scenario, outcome, target, test,
evidence, or seam records.

## Evidence and seams

Evidence is structured but deliberately does not claim authority it cannot establish. A citation is
one of:

- repository-relative `repositoryId + file + line`;
- an absolute HTTP(S) URI;
- a stable external record reference;
- a test-run command and integer exit code.

`test-run` evidence must use a test-run citation. Runtime validation also checks appropriate
citations for other evidence kinds: source and existing-test evidence use repository citations;
inference names its repository or record basis; ratification and findings use stable record
references or URIs.
Test-run commands are recorded in a stable workspace-relative form; absolute workspace paths,
credentials, and environment-specific values are omitted or replaced with a fixed placeholder.

Each semantic outcome and coverage target has evidence. Every referenced evidence ID exists.
Evidence text may explain a classification, but validation only proves the citation is present and
well formed.

A seam record always states the requirement, status (`available`, `planned`, `blocked`, or
`unavailable`), and a nonempty resolution or blocker explanation. `DEFER` with reason `seam`
requires at least one seam reference. Other defer reasons require evidence that supports the stated
condition. A blocked or unavailable seam must have evidence when an external constraint is cited.
`compiler-noise` outcomes reference only `exception-edge` targets or mixed targets containing that
kind; `boilerplate` outcomes similarly reference only `boilerplate` or mixed-boilerplate targets.

## Planned, actual, and executed tests

Tests separate intent from what phase 4 actually created:

- `planned` contains the planned repository, file, and test name.
- `actual` is `null` until the test exists, then records its real repository, file, and name.
- `execution` is `null` until the relevant phase-4 run, then records `passed` or `failed` and one or
  more `test-run` evidence IDs. Passed execution has `failureKind: null`; failed execution records
  `assertion`, `build-or-setup`, or `execution`.

`execution` requires `actual`. At `implementation` and `analysis`, every test bound to a MOVE or
LOCK outcome has both an actual binding and execution evidence. A failing `[spec]` remains failed
evidence; it is never converted to a pass by weakening the expected behavior.
The actual repository, file, and name must equal the approved planned binding. A placement or name
change is a plan change and returns to the approval gate.
Every execution reference resolves to `test-run` evidence. Passed execution requires zero exit
codes; failed execution requires at least one nonzero exit code.

Semantic verification is derived only from these records:

- `bound-failed` if any actual test bound to the outcome has failed with `failureKind: assertion`;
- otherwise `unverified` if there is no actual binding, any bound test lacks execution evidence, or
  a bound test failed to build, set up, or execute far enough to evaluate its assertion;
- otherwise `bound-and-passed` when at least one actual test is bound and every actual bound test
  has passed.

Coverage movement never changes semantic verification and never identifies which test or semantic
outcome caused an aggregate count to move.

## Workflow validation profiles

`workflowPhase` selects the minimum complete validation profile. It describes the current artifact,
not an irreversible state machine; the phase-5 refine loop may return it to `implementation`.

| Phase | Additional requirements |
|---|---|
| `baseline` | Run, repository, scope, mapping, and baseline binding are complete; `after` and `planApproval` are `null`. Semantic collections may be empty. |
| `scenarios` | Scenario, outcome, target, evidence, and seam references are complete. Human answers may still be provisional. Planned test bindings are not required yet. |
| `plan` | The status/disposition/label matrix, frozen MOVE expectations, planned test bindings, and current plan approval all pass. |
| `implementation` | Actual test bindings and phase-4 execution evidence are complete for MOVE/LOCK outcomes. |
| `analysis` | Both input digests are bound, plan approval and implementation invariants still pass, and `run.source.commitMatch` is not `mismatch-blocked`. |

The manifest advances a phase only after the corresponding profile validates. Derived Markdown is
rendered only from a valid manifest. Phase-3 narrative remains human-authored, but its traceability
blocks must contain the exact outcome/scenario/test IDs, labels, target references, and test
associations from the valid manifest. Planned repository/file/name bindings remain in the manifest
projection and human-reviewed narrative; the approval hashes bind both without claiming that the
marker parser understands free-form prose.

### Plan approval binding

`planApproval` is `null` until the user approves phase 3. Approval records:

- `projectionSha256` — SHA-256 of a canonical JSON projection containing `schemaVersion`, `run`,
  `repositories`, `scope`, `pathMappings`, the baseline report binding, complete scenarios,
  semantic outcomes, coverage targets, seams, non-execution evidence, and each test's
  `id`/`label`/`semanticOutcomeIds`/`planned` fields;
- `testPlanSha256` — SHA-256 of the exact LF-normalized approved test-plan bytes;
- `evidenceId` — a `ratification` evidence record with a stable reference to the user's approval.

The projection omits `workflowPhase`, `planApproval` itself, the after report binding, actual test
bindings, executions, and `test-run` evidence so expected later-phase updates do not
invalidate approval. It uses the deterministic JSON rules in this document.

Only the explicit user-approval action may create or replace `planApproval`. Before implementation
and analysis, the validator recomputes both hashes. Any plan-relevant change clears approval,
returns validation to the plan profile, and requires review again. The hashes prevent accidental
drift; they do not replace the human gate or make a self-authored approval trustworthy.

## Test-plan traceability blocks

The hand-authored test plan contains one non-nested v1 block for every manifest semantic outcome.
The machine payload is a compact JSON projection; prose, AAA sketches, boundary analysis, `INFO()`
notes, file placement, seam-spike rationale, and pre-flight review stay between or around blocks for
human review.

```markdown
<!-- covtrace:v1:begin OUT-001 -->
<!-- covtrace:v1:{"coverageTargetIds":["CT-001"],"deferReason":null,"disposition":"MOVE","expectedTestLabel":"[spec]","outcomeId":"OUT-001","scenarioId":"SCN-001","testIds":["TST-001"]} -->
<!-- covtrace:v1:end OUT-001 -->
```

The payload has exactly these keys. `deferReason` is `null` for MOVE/LOCK and the manifest reason
for DEFER. `testIds` is empty for DEFER. Keys are lexicographically ordered and ID arrays are
lexicographically sorted.

Plan validation rejects a missing, duplicate, nested, unterminated, unknown, stale, or modified
three-line block (including blank or prose lines inside it); a begin/end ID mismatch; malformed or
noncanonical payload JSON; any payload value that differs from the manifest projection; and any
manifest outcome without exactly one block. The validator does not infer IDs from headings or
prose and does not claim that the surrounding test design is good.

## Cobertura observation contract

The analyzer builds its inventory only from class-level `<class><lines><line>` records. It never
counts method-level line projections, because gcovr may repeat the same source line under methods
and classes.

For a branch line:

- `hits` comes from the parent line.
- The raw parent `condition-coverage` string is retained.
- Exact `covered` and `total` integers are parsed only from its `(covered/total)` suffix.
- Percentages and nested `<condition>` attributes are diagnostics only.

Missing counts, non-integers, `total <= 0`, or `covered < 0`/`covered > total` make the observation
`malformed`. A rounded or inconsistent percentage never replaces or adjusts valid exact counts; it
is retained only as a diagnostic.

Nested condition numbers, types, and percentages do not establish true/false, taken/not-taken,
fallthrough/throw, compiler/decision kind, predicate, semantic outcome, or test attribution. The
manifest is the only source of predicate, outcome, and branch kind. `mixed` and `unclassified` are
valid when the aggregate cannot support a more precise claim.

`branchKind: mixed` requires `mixedKinds` to name at least two distinct manifest-authored component
kinds from `decision`, `error-handler`, `exception-edge`, and `boilerplate`. Every other branch kind
has `mixedKinds: null`. This records why an aggregate is excluded without assigning any component
to a direction or count.

After path mapping, records with the same physical locator are handled as follows:

- Byte-equivalent canonical observations are counted once; `occurrences` records how many were
  found and an informational duplicate diagnostic is emitted.
- Conflicting observations are `conflicting-duplicate` and inconclusive.
- Missing, malformed, or mapping-colliding observations are inconclusive.

Targets match only the exact `(repositoryId, file, line)` locator. A moved line is reported as a
missing target plus added/removed denominator contributors; there is no context, basename, or fuzzy
line matching.

The analysis schema intentionally has no direction field.

## Target verdicts

Each physical target appears once in `targets`, even when several outcomes or tests reference it.
`baseline` and `after` preserve exact hits, raw condition coverage, exact covered/total integers,
nested-condition diagnostics, occurrence count, and match status.

Observation shape is deterministic:

- `matched` has `occurrences >= 1` and non-null hits, raw condition coverage, covered, and total;
  occurrences greater than one means equivalent records were canonicalized;
- `missing` has zero occurrences, null scalar observations, and no nested conditions;
- `conflicting-duplicate` has at least two occurrences and null parsed counts; diagnostics retain
  the conflicting raw values;
- `mapping-collision` and `malformed` have at least one occurrence, null ambiguous counts, and raw
  text only where it was unambiguous.

`delta` is non-null only when both observations are matched and equals after minus baseline for
hits, covered, and total.

A target referenced by any MOVE outcome is:

- `INCONCLUSIVE` when source line numbers were not verified, an input digest does not match, either
  observation is not a usable match, the observed baseline does not equal the frozen baseline, an
  observed denominator differs from its frozen denominator, or baseline and after denominators
  differ;
- `MET` when the inputs match, both observations are usable, the baseline exactly equals its frozen
  pair, the denominator is unchanged, and after exactly equals its frozen pair;
- `NOT_MET` when all prerequisites are conclusive but after `covered` is lower or higher than the
  exact frozen value.

Over-shooting is not accepted as MET: an unexpected extra branch movement may be noise or an
unplanned behavior and needs review.

A target with no MOVE reference is `NOT_APPLICABLE`, although its incidental baseline/after
observations remain visible. At the semantic-outcome level, MOVE copies/aggregates its target
verdicts; LOCK and DEFER are always `NOT_APPLICABLE`. A MOVE outcome is MET only if all of its
targets are MET, INCONCLUSIVE if any target is inconclusive, and otherwise NOT_MET.

The analysis summary `coverageVerdict` is coverage-only and is:

1. `NOT_APPLICABLE` when there are no MOVE targets;
2. `INCONCLUSIVE` when any MOVE target is inconclusive;
3. `NOT_MET` when none is inconclusive and any is not met;
4. `MET` when every MOVE target is met.

It never incorporates or overrides `bound-failed` semantic verification; consumers report the two
dimensions separately.

## Scoped rates and denominator changes

Rates are recomputed from unique canonical class-level records; root/package/class percentage
attributes are not authoritative.

Raw scope:

- line numerator: canonical scoped lines with `hits > 0`;
- line denominator: all canonical scoped lines;
- branch numerator/denominator: sums of parent-line exact `covered/total` pairs;
- compiler noise and all other mapped records remain included.

Addressable scope:

- include each manifest target exactly once when its whole aggregate is classified `decision` or
  `error-handler`;
- exclude `exception-edge` and `boilerplate`;
- exclude and list every `mixed` and `unclassified` target explicitly;
- never multiply a numerator or denominator because several outcomes/tests share a target.

Every rate stores authoritative integer `covered` and `total` values. `percent` is a string computed
as `covered * 100 / total`, rounded to exactly two decimal places using decimal `ROUND_HALF_UP`.
For a zero denominator, `covered` is zero and `percent` is `null`.
When a rate snapshot is `inconclusive`, its integers include only usable unique contributors and
are partial observations, not a comparable rate; linked diagnostics identify every omitted record.

Added and removed canonical locators are listed with their line and branch contributions. A matched
locator whose denominator changes is listed in `changedContributors`, with before/after numerators
retained as context. `lineTotalDelta` and `branchTotalDelta` equal after minus baseline. These facts
are reported even when a target verdict is inconclusive; a changed target denominator is never
presented as a flip.
`denominatorChanges.status` is `inconclusive` when mapping, duplicate, or malformed records prevent
a complete inventory; in that case its deltas and contributor lists are partial and diagnostics
name the omissions.

Pure compiler-noise rates include only targets manifest-classified `exception-edge`, counted once.
Mixed targets whose `mixedKinds` include `exception-edge` are listed separately because their
compiler portion cannot be split from real decisions. Outcomes explicitly deferred as
`compiler-noise` are listed independently from target classification. Compiler-noise rate snapshots
are `inconclusive` when any included target lacks a usable observation; their diagnostics identify
the omitted records.

## Analysis consistency invariants

The runtime validator for `coverage-analysis.v1.json` checks:

- manifest and input paths/digests echo the analyzed files;
- each `digestMatches` value is true exactly when expected and actual SHA-256 values are equal;
- `sourceVerification` exactly echoes the manifest commit-match state;
- target and outcome IDs, scenario statuses, entry points, locators, classifications, expectations,
  labels, predicates, and outcome text agree with the manifest;
- each manifest target and outcome appears exactly once in analysis;
- target observations, deltas, and verdicts obey the rules above;
- summary counts equal the corresponding arrays;
- deferred totals equal the item list and fixed reason buckets;
- compiler-noise IDs have the declared manifest classifications/reasons;
- raw/addressable rates and denominator deltas recompute exactly from canonical observations;
- every diagnostic reference exists and every referenced diagnostic ID is present.

Structural validation never claims a human classification is semantically true.

## Deterministic serialization

Manifest writers, analysis writers, and Markdown renderers use:

- UTF-8 without BOM;
- LF line endings and exactly one final newline;
- two-space JSON indentation;
- lexicographically sorted object keys;
- ID collections and references sorted lexicographically, set-like scalar arrays sorted
  lexicographically, nested-condition diagnostics sorted by `(number, type, coverage)`, and
  path-based arrays sorted by `(repositoryId, file, line)`;
- integers for counts and decimal strings for displayed percentages;
- no timestamps, random IDs, hostnames, absolute paths, or environment-specific values.

Running analysis twice over byte-identical inputs must produce byte-identical JSON and Markdown.
