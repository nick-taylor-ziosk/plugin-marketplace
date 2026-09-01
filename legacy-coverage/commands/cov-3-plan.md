# /cov-3-plan — Test plan: targets, seams, and a seam spike 🛑

Combine the ratified scenario manifest and unit-testing standards into a concrete, reviewable test
plan. The plan keeps its rich human narrative; canonical marker blocks bind that narrative to
manifest outcome/target/test IDs. No test code yet—the chosen seam spike is planned here and first
compiled in `/cov-4-implement`.

## Inputs
- `.coverage-tmp/<Target>.traceability.v1.json` in valid `scenarios` phase, with the user's
  decisions recorded as structured status/answer/disposition/evidence.
- `.coverage-tmp/<Target>.scenarios-qa.md`, freshly generated from that manifest. Only the
  `Status` / `Note` lines are human-editable, and only after `apply-answers` do they become
  authority.
- Rules: `.cursor/rules/test-generation-standards.mdc` and
  `.cursor/rules/spec-sheet-methodology.mdc`.

## Steps
0. **Resolve and prevalidate tooling/state.** If invoked directly, perform `/cov-test`'s
   cache-aware discovery: resolve the installed plugin version `0.2.2`
   `scripts/covtrace.py`, require Python 3.10+, run `--version`, and retain the same
   `<PYTHON> <COVTRACE>` pair. Work from the target workspace root and pass `--workspace "."`.

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
   <PYTHON> <COVTRACE> render-scenarios --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --output ".coverage-tmp/<Target>.scenarios-qa.md"
   ```

   Stop if validation/rendering fails, if the manifest is not in `scenarios`, or if phase-2
   ratification/findings write-back is incomplete. Questionnaire prose is a projection; do not treat
   unapplied `Status`/`Note` edits as authority.
1. Use **status and disposition** to decide what may be tested:
   - `RATIFIED` (confirmed/answered, including confirmed `PROPOSED` items) → a `[spec]` test
     (expected value comes from the ratified answer).
   - `CONFIRM-OBSERVED` → a `[characterization]` test, explicitly labeled (locks current
     behavior; not a requirement). Only include if the user opted to lock it.
   - `OPEN`/`PROPOSED` → `DEFER` / `unanswered`, no label and no test.
   - `BUG` → `DEFER` / `bug`, no label and no auto-spec test.
   - A ratified/confirmed outcome may remain `DEFER` only for a supported `seam`, `unreachable`,
     `boilerplate`, or `compiler-noise` reason.
2. **Build the planned manifest graph while keeping `workflowPhase: "scenarios"` and
   `planApproval: null`.** This is the valid pre-approval state.
   - Reconfirm `MOVE` versus `LOCK`. Use `MOVE` only when this plan can freeze one exact class-line
     aggregate increase; use `LOCK` when the test locks behavior without a coverage-increase claim.
     Do not infer a missing true/false direction from Cobertura.
   - For every unique target referenced by any `MOVE`, set one expectation with the exact baseline
     `(covered,total)` from the parent line and exact expected after `(covered,total)`. Totals must
     match and expected covered must increase. Overshoot will be `NOT_MET`, not silently accepted.
     Targets with no `MOVE` reference have `expectation: null`.
   - Add one manifest `tests` record per atomic case. Bind it to exactly one semantic outcome, set
     the approved `[spec]`/`[characterization]` label and exact planned repository/file/name, and
     leave `actual`/`execution` null. Every `MOVE`/`LOCK` outcome needs at least one planned test;
     `DEFER` outcomes must have none.
   - Resolve shared seams to `available`, `planned`, `blocked`, or `unavailable` with a concrete
     resolution/blocker and evidence. A blocked/unavailable requirement becomes a supported seam
     deferral rather than an imaginary test.
   - Preserve immutable IDs and canonical deterministic ordering. Planned path/name changes after
     approval are plan changes.
3. For each planned test case, author the human narrative with:
   - `Title` (DAMP, behavior-describing) and `[spec]`/`[characterization]` label.
   - **`Target branch aggregate`** — manifest target ID, exact physical `file:line`, baseline
     covered/total, and frozen after value for `MOVE` (or an explicit `LOCK` no-movement claim).
     This names an aggregate only; it does not claim which direction or test caused movement.
   - Source scenario and semantic-outcome IDs plus expected behavior from ratified intent, never
     copied from the `.cpp`.
   - `AAA sketch`: Arrange (real domain objects; only mock external boundaries per Protocol B),
     Act (one direct call naming the production method), Assert (observable outcome — state over
     interaction). Per the updated AAA rule, sketch the phases without literal
     `// Arrange`/`// Act`/`// Assert` labels. Do not plan a PMF table or `DYNAMIC_SECTION` loop
     over sibling methods: one `SECTION`/`TEST_CASE` per method, direct call (Protocol I).
   - `Boundary category` per Protocol F: Null/Zero/Empty, Max/Negative/Overflow, Malformed
     Input, Post-Mutation Aliasing. Mark `N/A — reason` where one genuinely doesn't apply.
   - `INFO()` messages planned for any non-obvious assertion (Protocol C).
   - Exact test repository/file/name matching the manifest planned binding and
     `TEST_CASE`/`SECTION` placement in the existing `<module>/Test/Source/...` layout.
4. Order cases boundary/error-first, then happy path (Protocol E).
5. **Identify shared fixtures/seams before authoring.** Scan the planned cases for any harness
   need that more than one case will use, or that isn't already proven to work in this module's
   existing tests (e.g. registering the SUT as a singleton via `Testing::MockSingleton<...>`,
   a response-capture helper, a way to inject a loaded cipher/key, a version-override subclass).
   List each shared seam once, with what it's for and which planned cases depend on it. If a
   scenario from `/cov-2-scenarios-qa` flagged "needs a seam/fixture not yet available," resolve
   the seam here — don't defer it silently into `/cov-4-implement`.
6. **Pick the seam spike.** Choose the single planned case that most exercises the riskiest new
   seam (or, if all seams are already proven by existing tests in this module, the first planned
   case in ranked order). This is the case `/cov-4-implement` must write and compile **first**,
   before authoring the rest of the batch — catching a broken harness assumption (e.g. a singleton
   the SUT reads internally, as happened with `CPOSAgent::Instance()` in this module) in one build
   cycle instead of after the whole batch is written.
7. Cross-check the Pre-flight Checklist (rule §7): every public method in scope is either
   covered or explicitly justified as out of scope; mocks limited to external boundaries;
   no magic numbers; deep-copy tests include post-mutation independence (Protocol G); AAA
   phases are blank-line-separated without phase-label comments; no PMF tables,
   `(obj.*pmf)`, or `std::invoke(pmf, ...)` in Catch2 tests, and `DYNAMIC_SECTION` only when
   the name cannot be a string literal (Protocol I).
8. **Render and embed canonical traceability blocks.** First validate the pre-approval scenarios
   profile after all planned records/expectations/seams are present:

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
   <PYTHON> <COVTRACE> render-plan-blocks --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
   ```

   Create `.coverage-tmp/<Target>.testplan.md` with the sections below. Insert exactly one rendered,
   unmodified block for **every** semantic outcome, including deferred outcomes, adjacent to its
   narrative entry. Prose belongs outside the three marker lines; never hand-author or edit a
   payload. Then run:

   ```text
   <PYTHON> <COVTRACE> validate-test-plan --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   ```

   Missing, duplicate, unknown, nested, malformed, noncanonical, or stale blocks; mismatched IDs;
   stale outcome/test associations; and an invalid manifest stop the phase. Planned file/name
   bindings are protected by the manifest projection and must also match the human-reviewed
   narrative.

## Output contract — write `.coverage-tmp/<Target>.testplan.md`
Sections: `Shared fixtures/seams` (with the chosen seam spike called out), `Planned tests` (full
per-case narrative above), `Deferred (by reason)`, `Suspected bugs to raise`, and a `Pre-flight
self-check`. Include every covtrace marker block while preserving the richer AAA, boundary,
`INFO()`, placement, seam-spike, deferred, and bug rationale.

## Gate 🛑
Present the validated plan and STOP for explicit user approval before `/cov-4-implement`. Confirm
scope, spec-versus-characterization split, exact MOVE expectations, LOCK/DEFER decisions, planned
file/name bindings, seam spike, and suspected-bug list.

If the user requests changes, keep the manifest in pre-approval `scenarios` phase, revise it and the
narrative, rerender the affected/all blocks, revalidate, and present the plan again. Do not create
approval data yet.

Only after explicit approval:

1. Add a `ratification` evidence record with a stable record citation for this specific plan
   approval, and reference it from the semantic outcomes it approves so the evidence is not orphaned
   while the manifest is still in `scenarios`. Do not use a timestamp or claim approval the user did
   not give.
2. Re-run `validate-test-plan`, then obtain the canonical hashes:

   ```text
   <PYTHON> <COVTRACE> approval-digests --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   ```

3. Copy the returned `projectionSha256` and `testPlanSha256` exactly into `planApproval`, reference
   the approval evidence ID, set `workflowPhase` to `plan`, and change nothing else.
4. Gate the transition with both commands:

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   <PYTHON> <COVTRACE> validate-test-plan --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   ```

Do not proceed unless both succeed. Any later plan-relevant manifest edit or LF-normalized test-plan
content change invalidates approval. To revise, clear `planApproval`, clear stale
actual/execution/after data and orphaned test-run evidence as applicable, return to
`workflowPhase: "scenarios"`, regenerate blocks, and repeat this human gate—never refresh hashes
without review.
