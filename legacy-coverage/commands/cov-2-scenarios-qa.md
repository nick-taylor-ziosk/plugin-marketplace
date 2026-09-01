# /cov-2-scenarios-qa — Mine uncovered logic, ask, ratify (logic only) 🛑

Mine `.coverage-tmp/cobertura.baseline.xml` for the target folder, write the evidence and candidate
behavior into the v1 traceability manifest, render the deterministic questionnaire, and stop for
human ratification. Mining and questioning are the same mental motion (find a gap → ask what it
should do). This is descriptive evidence-gathering plus ratification, **not yet a test plan**.

The manifest is editable authority. `<Target>.scenarios-qa.md` is a generated projection except the
`Status` and `Note` lines under each question. Fill those two lines in the file, then apply them
with `covtrace apply-answers`. Chat remains a fallback. Only after `apply-answers` do those answers
become manifest authority.

## Inputs
- `.coverage-tmp/cobertura.baseline.xml`.
- `.coverage-tmp/<Target>.traceability.v1.json` in validated `baseline` phase, including the
  baseline digest/build/source, commit-match decision, scope, and path mappings from `/cov-1-pull`.
- Target folder (confirmed in `/cov-test`), e.g. `Core/WebServices/Source/POSAgent`.
- Existing `[spec]`/`[characterization]` tests in the target module's `Test/Source/...` tree.
- **`.cursor/coverage/coverage-findings.md`** — the persistent findings tracker.
- Governing rule: `.cursor/rules/spec-sheet-methodology.mdc`.

## Step 0 — Preconditions
- Perform `/cov-test`'s required cache-aware covtrace discovery when this command is invoked
  directly. Resolve `scripts/covtrace.py` from the installed `legacy-coverage` plugin (version
  `0.2.2`; search the Cursor plugin cache when needed), require Python 3.10+, run `--version`, and
  use the same `<PYTHON> <COVTRACE>` pair with `--workspace "."` throughout.
- Validate the input before reading coverage:

  ```text
  <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
  ```

  Stop on any nonzero result. Confirm the manifest target/scope match the user's target, the
  baseline file still exists, and its freshly computed SHA-256 equals the manifest baseline
  binding. `validate-manifest` checks the binding shape/references but does not read the coverage
  file; a changed baseline must be reacquired/reinitialized, not mined under a stale digest.
- If `/cov-1-pull` flagged a commit mismatch that the user did not accept, **stop** — do not mine
  against unverified line numbers. `mismatch-blocked` can validate only as baseline diagnostic
  state. For `mismatch-accepted`, retain the run-level and per-source "line numbers unverified
  against HEAD" warning; never upgrade it to `matched`.
- **Consult before mining (avoid re-asking what's already answered):**
  1. Skim the target module's existing `[spec]`/`[characterization]` `TEST_CASE`s. A branch an
     existing durable test already exercises is not "missing behavior" even if Cobertura still
     shows its aggregate partial/uncovered for unrelated reasons (e.g. an untested sibling outcome
     on the same line)—note this so step 2 does not re-scenario it.
  2. Read the `## Submodule: <name> / ### <folder>` section of `.cursor/coverage/coverage-findings.md` for
     this target. For each existing finding whose location is still uncovered:
     - `RESOLVED` with a test now present → skip (already handled).
     - `OPEN` / `NEEDS-RATIFICATION` / `BUG` / `RATIFIED` / `CONFIRM-OBSERVED` without a completed
       test → **carry it forward** as a scenario below, reusing its `Finding`/`Location` text as
       evidence. Preserve an already ratified/confirmed/bug status only when the durable finding
       contains its owner decision; do not ask the human to re-derive it.
  - Report how many candidate branches were skipped/carried-forward this way before mining fresh
    ones — this is a measure of the workflow compounding instead of repeating work.

## Steps
1. Filter the Cobertura report to mapped class filenames under the manifest scope. Apply only the
   manifest's explicit segment-boundary path mappings. If a filename has zero or multiple mappings,
   do not guess; record the problem and stop or defer it as inconclusive evidence.
2. Build the inventory from **class-level `<class><lines><line>` records only**. Never count method
   projections, because gcovr may repeat a source line under both methods and classes. Canonicalize
   an identical repeated class record once; conflicting duplicates are unresolved, not averaged.
   For each unique aggregate, segment two ways.

   **(a) By coverage status** (drives priority):
   - **Fully uncovered** — lines with `hits="0"`, and branches with
     `condition-coverage="0% (0/b)"` (no aggregate condition covered). These are genuinely missed:
     a reachable approved test may support an exact `MOVE` expectation.
   - **Partially covered** — branches with `condition-coverage="X% (a/b)"` where `0 < a < b`
     (some aggregate conditions covered). The uncovered portion can point to behavior worth
     pinning, but the XML does not identify which direction is missing. These lines are often
     already hit transitively, so a new test may lock the contract without a safe movement claim.

   Read exact covered/total integers only from the parent line's
   `condition-coverage="… (covered/total)"`. Percentages and nested `<condition>` attributes are
   diagnostics; they do not reveal true/false directions.

   **(b) By branch kind** (manifest-authored; classify each retained aggregate as exactly one of
   `decision`, `error-handler`, `exception-edge`, `boilerplate`, `mixed`, or `unclassified`):
   - **decision** — a real behavioral choice (`if`/`switch`/ternary/`&&`/`||`, loop guard, version
     or feature gate). Scenario these.
   - **exception-edge** — a compiler-generated throw/no-throw landing-pad pair on a potentially
     throwing call (`sprintf`/`Serialize`/`Post`/`<<`/string ops); not a decision. Retain a
     classified deferred record when it is needed to explain an exclusion; never treat it as an
     addressable direction.
     Note: the CI gcovr run's `--exclude-throw-branches --exclude-unreachable-branches` flags are
     currently a **no-op** under this toolchain (clang + `llvm-cov gcov` doesn't emit the labels
     gcovr needs — see finding `T1`), so these edges are still present in every report. Recognize
     and skip them by inspection (an `N/2`+ partial on a line whose only content is a call to a
     potentially-throwing function, with no visible `if`/`&&`/`||`/ternary on that line).
   - **boilerplate** — branches inside the excluded code from step 4 (URI builders,
     `return GetResponse(...) == OK;` wrappers). Retain a classified deferred record when needed;
     do not plan a coverage-padding test.
   - **error-handler** — branches inside `catch` blocks, retry/give-up/backoff paths, and
     response-status handlers. **Real logic — target these** (see step 5); they are the most
     commonly missed real branches.
   - **mixed** — one physical Cobertura aggregate combines at least two of
     `decision`/`error-handler`/`exception-edge`/`boilerplate`; record all component kinds but do
     not split counts or invent direction attribution.
   - **unclassified** — evidence is insufficient for a safer classification. Exclude it from the
     addressable rate and make the uncertainty explicit.
3. Map every uncovered/partial item back to the real source `file:line` and read the
   surrounding code as **evidence only** (per `spec-sheet-methodology.mdc`: code is
   descriptive, not the source of assertions).
4. **Exclude boilerplate from test-seeking scenarios**:
   - serialization/deserialization plumbing, `to/fromJson`, stream operators used only
     for I/O of plain data,
   - trivial getters/setters, trivial/defaulted constructors, simple pass-through
     wrappers,
   - logging/tracing statements,
   - generated code and third-party/`External`/`duktape` files.
   If an uncovered aggregate exists only inside such code, retain only the concise
   scenario/outcome/target records required to classify it as `boilerplate`, capture the reason as
   evidence, and defer it. Never create a test merely to color it.
5. **Enumerate error and handler paths explicitly — they are first-class scenarios, not
   afterthoughts.** Walk the target's source and, for each item below that has an uncovered or
   partial *decision* branch, ensure it gets its own scenario (Protocol E: error/boundary before
   happy path). Do **not** assume a happy-path test transitively covers these—the uncovered
   aggregate often reflects error-side behavior, but only source/contract evidence can identify a
   semantic outcome.
   - **Every `catch` block** — what should happen when the wrapped operation throws or parses
     malformed/external input (swallow + default? rethrow? log + no-op)?
   - **Every retry / give-up / backoff branch** — what happens when retries are exhausted, and what
     re-arms the retry?
   - **Every response-status handler / `*Rsp` method that contains a real branch** (i.e. more than
     `return GetResponse(...) == OK;`) — e.g. demo-mode acceptance overrides, deserialize-only-on-OK,
     fatal-vs-nonfatal classification. If several sibling methods share the same branch shape, log
     each (or one scenario explicitly noting it applies to the named siblings) — don't silently
     cover one and skip the rest.
   - **Every guard asserting the *absence* of behavior** — early-return / "send no request" paths
     (e.g. empty-input guards). Absence is observable and must be pinned.
   Note any of these that need a **test seam/fixture** not yet available (e.g. a loaded cipher, a
   way to invoke a response handler with a crafted body) so `/cov-3-plan` can plan it — including
   the seam spike — rather than silently leaving the branch uncovered.
6. Populate the manifest first. Follow `docs/TRACEABILITY.md` and the schema; assign immutable,
   globally unique IDs and keep ID arrays/collections sorted. At minimum:
   - One `coverageTargets` record per unique physical
     `(repositoryId, repository-relative POSIX file, line)` aggregate. Store branch kind separately
     from the raw baseline count; never duplicate a locator for multiple outcomes.
   - One or more `semanticOutcomes` per meaningful behavior, each with the public `entryPoint`,
     source location, manifest-authored predicate/outcome, target IDs, and evidence. Multiple
     outcomes may share a target without multiplying its denominator.
   - One `scenarios` record per normative question, with `observedBehavior` (the mechanical
     **Does**), one sharp `question` (**Should?**), authority, flags, and evidence. Newly mined,
     unratified behavior starts only as `OPEN` or `PROPOSED`; both require outcomes to be `DEFER`
     with reason `unanswered`, `expectedTestLabel: null`, and no test binding. Preserve a
     carried-forward canonical status only with its durable owner-decision evidence.
   - Structured `evidence` for source, existing tests, contracts/inference, carried-forward
     findings, and baseline coverage. Repository citations use exact file/line; finding/coverage
     records must be stable and self-explanatory.
   - `seams` for every known fixture/harness requirement, including status and a concrete
     resolution/blocker. Reference a seam from every affected outcome.

   Keep the source on the public method that reaches the behavior, not a private helper. The
   `coverageTarget.locator` remains the exact class-level Cobertura aggregate and may differ.

   For pre-answering:
   - **Evidence-based pre-answering (shrinks the human gate):** before leaving it `OPEN`, look
     for an authoritative answer already in the codebase:
     - `TEST` — an existing test (anywhere in the repo) that already asserts this exact behavior
       or an adjacent/sibling case.
     - `VENDOR`/`contract` — header/doc comments describing the wire contract, a linked spec, or
       comments citing a ticket (e.g. `FE-11893`) that explain *why* the code does this.
     - `INFERRED` — strongly implied by a sibling method's already-`RATIFIED` behavior (e.g. if
       one `*Rsp` method's demo-override was ratified, a sibling with the identical branch shape
       can be proposed the same way).
     - If a confident, cited answer is found this way, set `status: "PROPOSED"` and
       `proposedBehavior` with that evidence — the human only needs to confirm or override it.
     - If no such evidence exists, leave it `OPEN` (code evidence only, explicitly not
       confirmed) as before.
   - Apply the escalation litmus (normativity / ownership / stakes / boundary / externality /
     absence) and set `authority` (`code`/`contract`/`policy`) and flags (`high-stakes`,
     `likely-bug`).
   Write a scenario for every behavior that matters; size is never a reason to prune one.
   Excluded compiler/boilerplate classifications may be grouped only when each unique physical
   target and the exact applicability are still represented.
7. **Reduce tautology aggressively** (this is what keeps the human gate small even though nothing
   important is pruned):
   - Do not create test-seeking questions for purely deterministic, low-stakes internal transforms
     (data shape, enum mapping). Where a retained aggregate needs a manifest classification, keep a
     concise record and batch it as code-authoritative for confirmation in chat.
   - Merge duplicate/near-duplicate questions.
   - Remove any question that can only be answered by reading the implementation — reframe it as
     a behavioral contract question or drop it.
   - This step reduces **only** for tautology/duplication — never to shorten the list at the cost
     of a real behavioral decision.
8. Rank so the most valuable work surfaces first. The objective is always **real behavior**;
   coverage-movement is the tiebreaker that pushes genuinely-missed, high-stakes gaps to the top:
   - **Primary — genuinely-missed behavior:** fully-uncovered branches / `hits=0` logic, highest-
     stakes first (`🔒` money/auth/PII), boundary/error paths before happy paths (Protocol E).
   - **Secondary — partially-covered behavior:** a candidate behavior associated with the
     uncovered aggregate portion; include whenever it pins an important contract or could catch a
     bug without claiming XML direction attribution.
9. Set `workflowPhase` to `scenarios` only after the scenario/outcome/target/evidence/seam graph is
   complete. Keep `coverageInputs.after` and `planApproval` null; do not add planned tests yet.
   Canonically serialize the manifest, then run both commands:

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
   <PYTHON> <COVTRACE> render-scenarios --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --output ".coverage-tmp/<Target>.scenarios-qa.md"
   ```

   Rendering is forbidden after a validation failure. The CLI owns the output path and rewrites the
   generated file. After rendering, the only human-authored edits in that file are the `Status` and
   `Note` lines under each question.

## Output contract
- A valid `.coverage-tmp/<Target>.traceability.v1.json` in `scenarios` phase.
- A generated `.coverage-tmp/<Target>.scenarios-qa.md` containing the run warning,
  question/`Status`/`Note` blocks, semantic outcomes, and physical target inventory. Only the
  `Status` and `Note` lines are human-editable.
- In the chat handoff, separately report raw baseline context, class-level branch-kind counts,
  skipped existing-test items, carried-forward findings, boilerplate/compiler exclusions, and
  mapping/duplicate uncertainties. These are evidence summaries, not substitutes for manifest
  records or analyzer rates.

## Gate 🛑
After rendering, present the generated questionnaire and STOP. Ask the user to fill `Status` and
`Note` under each question in `.coverage-tmp/<Target>.scenarios-qa.md`. Chat remains a fallback
when the user answers here instead of in the file.

When the user has filled the file (or supplied equivalent answers in chat that you then write into
those two lines), run:

```text
<PYTHON> <COVTRACE> apply-answers --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
```

`apply-answers` writes `Status`/`Note` into the manifest, inherits outcome dispositions so
`validate-manifest` still passes, adds shared `EVD-QA-ANSWERS` ratification evidence, validates,
and re-renders the questionnaire. The re-rendered view is the confirmation. Stop on any
validation error.

Status meanings:

- An answer that locks current behavior as-is → `CONFIRM-OBSERVED` (→ `[characterization]` test).
- An answer that asserts a required contract → `RATIFIED` (→ `[spec]` test).
- Blank or unchanged `OPEN` / `PROPOSED` `Status` is a no-op. Both remain `DEFER` / `unanswered`
  with no label or test.
- Keep `⚠` items flagged — never silently turn a suspected bug into a requirement; if the user
  confirms it as a genuine bug, mark `Status` `BUG` with a nonempty `Note`, which becomes
  `DEFER` / `bug` and does not bind a test.
- `apply-answers` sets `LOCK` (or classified `DEFER` for boilerplate / compiler-noise) for
  confirmed scenarios. Do not invent `MOVE` counts here; `/cov-3-plan` can still upgrade `LOCK`
  to `MOVE`.
- `Note` maps to `scenarios[].answer`. For `CONFIRM-OBSERVED` / `RATIFIED` with an empty `Note`,
  the answer defaults to `proposedBehavior` if set, otherwise `observedBehavior`.

**Write back to `.cursor/coverage/coverage-findings.md`** before moving on: any `OPEN`/deferred
item, any `⚠` the user confirms as a bug, and any `RATIFIED`/`CONFIRM-OBSERVED` decision already
known to remain without a phase-3 test (for example a blocked seam). This lets the *next* run over
this module consult instead of re-deriving these from scratch (Step 0).

Do not proceed to `/cov-3-plan` until the user decisions have been applied, durable findings have
been written, and the rerendered manifest view is valid.

## Guardrails
- Logic only. If, after exclusions, the only uncovered code is boilerplate, say so plainly and
  recommend NOT generating tests rather than padding the log.
- Keep every source/evidence path repository-relative and cite exact lines so `/cov-3-plan` can
  verify them.
- A `PROPOSED` answer is still provisional until the human confirms it — never skip the gate for
  `PROPOSED` items, even when the evidence looks solid.
- Structural validation proves references and lifecycle invariants, not the truth of predicates,
  outcomes, branch kinds, or human decisions.
