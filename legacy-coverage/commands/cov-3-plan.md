# /cov-3-plan — Test plan: targets, seams, and a seam spike 🛑

Combine the merged scenario+Q&A doc and the unit-testing standards into a concrete, reviewable
test plan. No test code yet — except the tiny seam spike sketch (see below), which is planned
here but only compiled in `/cov-4-implement`.

## Inputs
- `.coverage-tmp/<Target>.scenarios-qa.md` (from `/cov-2-scenarios-qa`, with the user's answers).
- Rules: `.cursor/rules/test-generation-standards.mdc` and
  `.cursor/rules/spec-sheet-methodology.mdc`

## Steps
1. Use **status** to decide what may be tested:
   - `RATIFIED` (confirmed/answered, including confirmed `PROPOSED` items) → a `[spec]` test
     (expected value comes from the ratified answer).
   - `CONFIRM-OBSERVED` → a `[characterization]` test, explicitly labeled (locks current
     behavior; not a requirement). Only include if the user opted to lock it.
   - `OPEN` → **no test**. List it under "Deferred (unanswered)".
   - `⚠` confirmed as a bug (`BUG`) → **no auto-spec**. List under "Suspected bugs to raise"
     with the mismatch between observed and expected.
2. For each planned test case, specify:
   - `Title` (DAMP, behavior-describing) and `[spec]`/`[characterization]` label.
   - **`Target branch`** — the exact `file:line` (+ branch a/b) from the scenario this test is
     meant to flip from uncovered/partial to covered. This is what makes `/cov-5-diff` a pure
     audit ("did the branches I named here actually flip?") instead of exploratory re-analysis —
     important because there is no local coverage loop; the only feedback is a full CI run.
   - `Source scenario/Q&A reference` and the **expected behavior** (from ratified intent, never
     copied from the `.cpp`).
   - `AAA sketch`: Arrange (real domain objects; only mock external boundaries per Protocol B),
     Act (one call), Assert (observable outcome — state over interaction). Per the updated AAA
     rule, sketch the phases without literal `// Arrange`/`// Act`/`// Assert` labels.
   - `Boundary category` per Protocol F: Null/Zero/Empty, Max/Negative/Overflow, Malformed
     Input, Post-Mutation Aliasing. Mark `N/A — reason` where one genuinely doesn't apply.
   - `INFO()` messages planned for any non-obvious assertion (Protocol C).
   - Target test file + `TEST_CASE`/`SECTION` placement within the existing
     `<module>/Test/Source/...` layout.
3. Order cases boundary/error-first, then happy path (Protocol E).
4. **Identify shared fixtures/seams before authoring.** Scan the planned cases for any harness
   need that more than one case will use, or that isn't already proven to work in this module's
   existing tests (e.g. registering the SUT as a singleton via `Testing::MockSingleton<...>`,
   a response-capture helper, a way to inject a loaded cipher/key, a version-override subclass).
   List each shared seam once, with what it's for and which planned cases depend on it. If a
   scenario from `/cov-2-scenarios-qa` flagged "needs a seam/fixture not yet available," resolve
   the seam here — don't defer it silently into `/cov-4-implement`.
5. **Pick the seam spike.** Choose the single planned case that most exercises the riskiest new
   seam (or, if all seams are already proven by existing tests in this module, the first planned
   case in ranked order). This is the case `/cov-4-implement` must write and compile **first**,
   before authoring the rest of the batch — catching a broken harness assumption (e.g. a singleton
   the SUT reads internally, as happened with `CPOSAgent::Instance()` in this module) in one build
   cycle instead of after the whole batch is written.
6. Cross-check the Pre-flight Checklist (rule §7): every public method in scope is either
   covered or explicitly justified as out of scope; mocks limited to external boundaries;
   no magic numbers; deep-copy tests include post-mutation independence (Protocol G); AAA
   phases are blank-line-separated without phase-label comments.

## Output contract — write `.coverage-tmp/<Target>.testplan.md`
Sections: `Shared fixtures/seams` (with the chosen seam spike called out), `Planned tests` (full
per-case detail including `Target branch`), `Deferred (unanswered/OPEN)`, `Suspected bugs to
raise`, and a `Pre-flight self-check` table.

## Gate 🛑
Present the plan and STOP for user approval before `/cov-4-implement`. Confirm scope,
spec-vs-characterization split, the seam spike choice, and the suspected-bug list.
