# /cov-4-implement — Seam spike, then implement, build, and run 🛑

Implement the approved test plan as Catch2/Trompeloeil tests, then build and run them.

## Inputs
- `.coverage-tmp/<Target>.testplan.md` (approved in `/cov-3-plan`), including its `Shared
  fixtures/seams` section and the chosen **seam spike**.
- Rules: `.cursor/rules/test-generation-standards.mdc` (follow exactly, including the AAA
  phase-comment rule — no `// Arrange`/`// Act`/`// Assert` labels).

## Steps
0. **Seam spike first (fail fast on the harness).** Before authoring the rest of the batch, write
   ONLY the plan's chosen seam-spike case and get it to **compile and link** (it does not need to
   pass yet, but it must build against the real SUT + any new shared fixture). This is a single,
   cheap build cycle that catches a wrong harness assumption — e.g. a seam the SUT reads via an
   internal singleton (`CPOSAgent::Instance()` in this module broke test authoring because the
   test agent wasn't registered as the singleton) — before the cost is multiplied across every
   planned case. If the spike reveals the seam doesn't work as planned, fix the harness (and, if
   the fix changes shared-fixture behavior other cases rely on, note it) before continuing.
1. Place tests in the module's existing test tree (e.g.
   `Core/WebServices/Test/Source/POSAgent/...`), matching the existing file/`TEST_CASE`
   conventions. Add new files to the relevant `Test/CMakeLists.txt` if needed (the project
   uses `define_test` / `define_multiple_tests` from `Core/CMake/test.cmake`).
2. Write each case exactly as planned: blank-line-separated AAA phases **without** `//
   Arrange`/`// Act`/`// Assert` labels (rely on the `TEST_CASE`/`SECTION` name + `INFO()` for
   intent; a phase comment only where genuinely non-obvious, explaining *why* not restating the
   phase), DAMP self-contained setup, `[spec]`/`[characterization]` tag in the `TEST_CASE`
   name/tags, `INFO()` for non-obvious asserts, descriptive constants instead of magic numbers,
   real domain objects with mocks only at external boundaries.
3. Build and run only what's relevant first (fast loop). The unit-test build runs in the
   container image `ziosk/frontend-unit-tests:ccache`. The image entrypoint runs
   `cmake -G Ninja ... /build/source` then `exec "$@"`, so pass a command that builds just
   the target test exe and runs your cases by Catch name filter.

   ### Local build on Windows (verified 2026-06-29)
   The CI's `docker compose run unit-tests` (`ninja && ctest`) **fails on Docker Desktop /
   Windows** with `stat(...): Value too large for defined data type` — the 32-bit toolchain's
   `stat()` overflows on the FUSE bind-mount's 64-bit inodes (cmake is 64-bit so *configure*
   works, but `ninja` chokes). Fix: build from **ext4 named volumes**, not Windows binds.
   One-time per source change, copy the tree into a volume (cmake reads `git`/`version.txt`;
   excluding `.git` is fine):

   ```powershell
   docker volume create ziosk_ut_src; docker volume create ziosk_ut_build; docker volume create ziosk_ut_ccache
   # populate source volume (re-run after editing tests)
   docker run --rm -v C:/Users/<you>/Repos/frontend:/hostsrc:ro -v ziosk_ut_src:/build/source `
     --entrypoint bash ziosk/frontend-unit-tests:ccache `
     -c 'cd /hostsrc && tar -cf - --exclude=.git --exclude=build --exclude=.coverage-tmp . | (cd /build/source && tar -xf -)'
   ```
   Then build the scoped target + run by filter (put the script in a **LF** file and mount it
   to dodge PowerShell→docker arg word-splitting):

   ```powershell
   # .coverage-tmp/run-ws-tests.sh (LF):
   #   set -e; ninja Test_WebServices; EXE=$(find /build/build -name Test_WebServices -type f | head -1); "$EXE" "*GetPosAddress*" --reporter console
   docker run --rm -v ziosk_ut_src:/build/source -v ziosk_ut_build:/build/build -v ziosk_ut_ccache:/ccache `
     -v C:/Users/<you>/Repos/frontend/.coverage-tmp/run-ws-tests.sh:/run.sh:ro `
     -e CMAKE_BUILD_TYPE=Release -e CMAKE_TEST_GENERATE_OPTIONS= --user 0:0 `
     ziosk/frontend-unit-tests:ccache bash /run.sh
   ```
   Target/exe names: `define_test(WebServices ...)` → target & ctest name `Test_WebServices`,
   exe at `/build/build/output/bin/Test_WebServices`. Filter by Catch test-name wildcard
   (tags are in `[...]`). Skip `--coverage` flags locally (phase 5 measures coverage via ADO).
4. Triage results with the **failure protocol**:
   - **Compilation / setup error** → fix it (missing include, wrong type, fixture/data
     path). This is the only kind of "make it pass" allowed.
   - **`[spec]` assertion fails** → the code likely violates ratified behavior. Do **NOT**
     change the assertion to match the code. Record it under "Suspected bugs" with
     `file:line`, the ratified expectation, and the actual behavior, and surface it to the
     user.
   - **`[characterization]` assertion fails** → your captured "observed" value was wrong. Re-read
     the evidence and correct the captured value — **unless** the actual value is surprising or
     looks undesirable (e.g. a silent empty/default return where an error would be expected). In
     that case, do **not** just silently lock the corrected value: log it to
     `.cursor/coverage/coverage-findings.md` as a finding (flagged `⚠`/`🔒` as appropriate) so an owner can
     decide whether it's acceptable, and still correct the test to match reality (a
     `[characterization]` test's job is to document what is, not to editorialize).
5. Re-run until the suite compiles and every test either passes or is an intentionally
   surfaced suspected bug.

## Output contract
- New/updated test sources committed to the module test tree (workspace, not
  `.coverage-tmp/`).
- A short run report: tests added, pass/fail, and the suspected-bug list (if any).
- **Log findings to `.cursor/coverage/coverage-findings.md`** (persistent; survives `/cov-5-diff` cleanup),
  organized by `Submodule › Folder`: suspected bugs, behavior needing owner ratification, any
  branch that needs a new seam/fixture to test, and any surprising characterization value (step
  4). Use that file's entry template + status legend.

## Gate 🛑
If any `[spec]` test fails, STOP and review the suspected bug(s) with the user before
treating the phase as done. Never leave a `[spec]` test weakened just to go green.

## Note for phase 5
`/cov-5-diff` re-runs the **ADO** coverage pipeline on this branch, so the new tests must
be committed and pushed before running it.
