# /cov-2-scenarios-qa — Mine uncovered logic, ask, ratify (logic only) 🛑

Mine `.coverage-tmp/cobertura.baseline.xml` for the target folder, turn the genuinely-missed
behavior into a **normative questionnaire**, and stop for the human to ratify it — in one pass.
Mining and questioning are the same mental motion (find a gap → ask what it should do). 
Target **real behavior**, and prioritize **genuinely-missed branches** (the ones lacking coverage)
so the work both tests behavior and moves coverage where it's
actually absent.This is descriptive evidence-gathering + ratification —
NOT yet a test plan.

## Inputs
- `.coverage-tmp/cobertura.baseline.xml` and its recorded `sourceVersion`/commit-match result
  (from `/cov-1-pull`).
- Target folder (confirmed in `/cov-test`), e.g. `Core/WebServices/Source/POSAgent`.
- **Existing `[spec]`-tagged tests** in the target module's `Test/Source/...` tree.
- **`.cursor/coverage/coverage-findings.md`** — the persistent findings tracker.
- Governing rule: `.cursor/rules/spec-sheet-methodology.mdc`.

## Step 0 — Preconditions
- If `/cov-1-pull` flagged a commit mismatch that the user did not accept, **stop** — do not mine
  against unverified line numbers.
- **Consult before mining (avoid re-asking what's already answered):**
  1. Skim the target module's existing `[spec]` `TEST_CASE`s. A branch a `[spec]` test already
     exercises is not "missing behavior" even if Cobertura still shows it partial/uncovered for
     unrelated reasons (e.g. an untested sibling branch on the same line) — note this so step 2
     doesn't re-scenario it.
  2. Read the `## Submodule: <name> / ### <folder>` section of `.cursor/coverage/coverage-findings.md` for
     this target. For each existing finding whose location is still uncovered:
     - `RESOLVED` with a test now present → skip (already handled).
     - `OPEN` / `NEEDS-RATIFICATION` / `BUG` → **carry it forward** as a scenario+question below,
       reusing its `Finding`/`Location` text as evidence (mark it "carried forward from `F<n>`" so
       the human isn't asked to re-derive something already logged).
  - Report how many candidate branches were skipped/carried-forward this way before mining fresh
    ones — this is a measure of the workflow compounding instead of repeating work.

## Steps
1. Filter the Cobertura report to classes whose `filename` is under the target folder.
2. For each class/method, **segment two ways**.

   **(a) By coverage status** (drives priority):
   - **Fully uncovered** — lines with `hits="0"`, and branches with
     `condition-coverage="0% (0/b)"` (no direction taken). These are genuinely missed: a new
     test here tests real behavior **and moves the coverage number**.
   - **Partially covered** — branches with `condition-coverage="X% (a/b)"` where `0 < a < b`
     (some directions taken). The missing direction is still real behavior worth pinning, but
     these lines are often already hit transitively by other tests, so a new test may **not**
     move the coverage number even though it locks the contract.

   **(b) By branch KIND** (drives what is even worth logging — classify every uncovered/partial
   branch into exactly one kind; only *decision* and *error-handler* become scenarios):
   - **decision** — a real behavioral choice (`if`/`switch`/ternary/`&&`/`||`, loop guard, version
     or feature gate). Scenario these.
   - **exception-edge** — a compiler-generated throw/no-throw landing-pad pair on a potentially
     throwing call (`sprintf`/`Serialize`/`Post`/`<<`/string ops); **not a decision — ignore.**
     Note: the CI gcovr run's `--exclude-throw-branches --exclude-unreachable-branches` flags are
     currently a **no-op** under this toolchain (clang + `llvm-cov gcov` doesn't emit the labels
     gcovr needs — see finding `T1`), so these edges are still present in every report. Recognize
     and skip them by inspection (an `N/2`+ partial on a line whose only content is a call to a
     potentially-throwing function, with no visible `if`/`&&`/`||`/ternary on that line).
   - **boilerplate-builder / trivial-wrapper** — branches inside the excluded code from step 4 (URI
     builders, `return GetResponse(...) == OK;` wrappers). Exclude (count once under Excluded).
   - **error-handler** — branches inside `catch` blocks, retry/give-up/backoff paths, and
     response-status handlers. **Real logic — target these** (see step 5); they are the most
     commonly missed real branches.
3. Map every uncovered/partial item back to the real source `file:line` and read the
   surrounding code as **evidence only** (per `spec-sheet-methodology.mdc`: code is
   descriptive, not the source of assertions).
4. **Exclude boilerplate** — do not log scenarios for:
   - serialization/deserialization plumbing, `to/fromJson`, stream operators used only
     for I/O of plain data,
   - trivial getters/setters, trivial/defaulted constructors, simple pass-through
     wrappers,
   - logging/tracing statements,
   - generated code and third-party/`External`/`duktape` files.
   If an uncovered branch exists only inside such code, note it once under "Excluded
   (boilerplate)" with a one-line reason and move on.
5. **Enumerate error and handler paths explicitly — they are first-class scenarios, not
   afterthoughts.** Walk the target's source and, for each item below that has an uncovered or
   partial *decision* branch, ensure it gets its own scenario (Protocol E: error/boundary before
   happy path). Do **not** assume a happy-path test transitively covers these — the missing
   direction is usually the error side.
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
6. For each remaining uncovered/partial branch/path, write **one condensed scenario+question
   entry** in the 5-line `Where`/`Does`/`Should?`/`Tags`/`Answer` shape (see Output contract) —
   this folds in what used to be a separate Q&A pass and a longer per-field breakdown:
   - **Where** — the public entry point + `file:line` (append the branch `a/b` if not
     0/b), keeping the entry on the method that reaches it, not a private helper.
   - **Does** — one line merging the mechanical fact (what the code does, i.e. the old
     `Condition` + `Evidence` + `observed candidate`) — this *is* the evidence, cited inline by
     its own `file:line`, so no separate evidence line is needed.
   - **Should?** — a single sharp normative question: "When `<condition>`, what **should**
     `<entry point>` do?"
   - **Evidence-based pre-answering (shrinks the human gate):** before leaving it `OPEN`, look
     for an authoritative answer already in the codebase:
     - `TEST` — an existing test (anywhere in the repo) that already asserts this exact behavior
       or an adjacent/sibling case.
     - `VENDOR`/`contract` — header/doc comments describing the wire contract, a linked spec, or
       comments citing a ticket (e.g. `FE-11893`) that explain *why* the code does this.
     - `INFERRED` — strongly implied by a sibling method's already-`RATIFIED` behavior (e.g. if
       one `*Rsp` method's demo-override was ratified, a sibling with the identical branch shape
       can be proposed the same way).
     - If a confident, cited answer is found this way, mark the entry `PROPOSED` with a
       **`Proposed:`** line + citation — the human only needs to confirm or override it.
     - If no such evidence exists, leave it `OPEN` (code evidence only, explicitly not
       confirmed) as before.
   - Apply the escalation litmus (normativity / ownership / stakes / boundary / externality /
     absence) and tag: **Authority** (`code`/`contract`/`policy`), **Status**
     (`PROPOSED`/`OPEN`), **Flags** (`🔒` high-stakes, `⚠` looks like a bug).
   Write a scenario+question for **every** behavior that matters — do **not** drop, merge, or skip
   an important one just to keep the log short. Only step-4 boilerplate and genuine duplicates are
   omitted; size is never a reason to prune a real behavioral item.
7. **Reduce tautology aggressively** (this is what keeps the human gate small even though nothing
   important is pruned):
   - Drop items whose answer is a purely deterministic, low-stakes internal transform (data shape,
     enum mapping). Batch these under "Code-authoritative (bulk-ratify)".
   - Merge duplicate/near-duplicate questions.
   - Remove any question that can only be answered by reading the implementation — reframe it as
     a behavioral contract question or drop it.
   - This step reduces **only** for tautology/duplication — never to shorten the list at the cost
     of a real behavioral decision.
8. Rank so the most valuable work surfaces first. The objective is always **real behavior**;
   coverage-movement is the tiebreaker that pushes genuinely-missed, high-stakes gaps to the top:
   - **Primary — genuinely-missed behavior:** fully-uncovered branches / `hits=0` logic, highest-
     stakes first (`🔒` money/auth/PII), boundary/error paths before happy paths (Protocol E).
   - **Secondary — partially-covered behavior:** the missing direction of a partial branch;
     include whenever it pins an important contract or could catch a bug.

## Output contract — write `.coverage-tmp/<Target>.scenarios-qa.md`

### Per-entry schema (condensed — 5 lines; 6 for Proposed)
Every scenario, in **both** "Needs an answer" and "Proposed answers", uses this shape:

```
### <ID> — <short title>  <flags> <seam>
- **Where:** `<Class>::<Method>` — `<file>:<lines>` (+ branch `a/b` if not `0/b`)
- **Does:** <the single merged mechanical fact — condition, current behavior, and its
  file:line citation if not already in Where>
- **Should?:** <one sharp normative question>
- **Proposed:** <answer> — `TEST`/`VENDOR`/`INFERRED` citation   ← Proposed-answers section only
- **Tags:** `<Authority: code/contract/policy>` · `<Status: OPEN/PROPOSED>` · <flags> · seam
  <🟢/🟡/🔴 + what's needed, if any>
- **Answer:**
```

State the target's default `Coverage status` (`uncovered (0/b)`) once in the doc's top matter;
only call it out per-entry in **Where** when an entry differs (e.g. `partial 1/2`). Do not
repeat a `file:line` in more than one field — cite it once, in **Where** (or inline in **Does**
if the location differs from the entry point, e.g. a helper it calls into).

### Sections, in this order
- **Needs an answer** — genuinely open/normative/`🔒`/`⚠` items with no confident evidence-based
  answer (`Status: OPEN`, no `Proposed:` line). Order `🔒`/`⚠`/`contract`/`policy` first.
- **Proposed answers (confirm or override)** — same schema, plus the `Proposed:` line. The human
  writes `confirm` or their own override on the `Answer:` line.
- **Code-authoritative (bulk-ratify)** — a short list the user can confirm in one go.
- **Excluded (boilerplate)**, plus a coverage summary with **both** a raw and an *addressable*
  view: raw total branches / fully-uncovered / partial counts and the Cobertura line/branch-rate;
  branch-kind counts (`decision`/`exception-edge`/`boilerplate-builder`/`error-handler`); and the
  **addressable branch-rate** = covered decision branches ÷ total decision branches in scenarized
  functions. Also report how many items were skipped or carried forward per Step 0.

## Gate 🛑
After writing the file, STOP. Ask the user to fill in `Answer:` lines in **Needs an answer**,
confirm/override **Proposed answers**, and confirm the **bulk-ratify** list. Do not proceed to
`/cov-3-plan` until answered. When they respond, promote each per the canonical status set
(`.cursor/rules/spec-sheet-methodology.mdc`):
- An answer that locks current behavior as-is → `CONFIRM-OBSERVED` (→ `[characterization]` test).
- An answer that asserts a required contract → `RATIFIED` (→ `[spec]` test).
- Unanswered ones stay `OPEN` (these get **no** test).
- Keep `⚠` items flagged — never silently turn a suspected bug into a requirement; if the user
  confirms it as a genuine bug, mark it `BUG` (not `RATIFIED`/`CONFIRM-OBSERVED`).
- **Write back to `.cursor/coverage/coverage-findings.md`** before moving on: any `OPEN`/deferred item, any
  `⚠` the user confirms as a bug, and any `RATIFIED`/`CONFIRM-OBSERVED` decision that still has
  no test planned yet (e.g. because it needs a seam — see `/cov-3-plan`). This is what lets the
  *next* run over this module consult instead of re-deriving these from scratch (Step 0).

## Guardrails
- Logic only. If, after exclusions, the only uncovered code is boilerplate, say so plainly and
  recommend NOT generating tests rather than padding the log.
- Cite `file:line` for every entry so `/cov-3-plan` can verify against source.
- A `PROPOSED` answer is still provisional until the human confirms it — never skip the gate for
  `PROPOSED` items, even when the evidence looks solid.
