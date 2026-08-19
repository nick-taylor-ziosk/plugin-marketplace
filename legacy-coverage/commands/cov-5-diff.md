# /cov-5-diff — Re-run ADO coverage, diff vs. baseline, refine

Re-measure coverage on a fresh ADO pipeline run, bind the exact after report, and use covtrace's
deterministic analysis as the coverage authority. Then refine any conclusive miss without
conflating aggregate coverage movement with semantic test execution.

## Constants
- Project `ZioskNow.Frontend`; coverage pipeline definition resolved in `/cov-1-pull`.
- Temp dir `.coverage-tmp/`. Baseline: `.coverage-tmp/cobertura.baseline.xml`.
- Manifest: `.coverage-tmp/<Target>.traceability.v1.json`; approved plan:
  `.coverage-tmp/<Target>.testplan.md`.

## Steps
0. **Resolve and prevalidate traceability state.** If invoked directly, perform `/cov-test`'s
   cache-aware discovery: resolve the installed plugin version `0.2.0`
   `scripts/covtrace.py` (search the Cursor plugin cache when needed), require Python 3.10+, run
   `--version`, and retain the same `<PYTHON> <COVTRACE>` pair. Work from the target workspace root
   and pass `--workspace "."`.

   Before queuing anything, require a valid `implementation` manifest and unchanged approved plan:

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   <PYTHON> <COVTRACE> validate-test-plan --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   ```

   Stop on any nonzero result. Do not queue coverage for stale markers, stale approval, incomplete
   execution evidence, a blocked baseline mismatch, or plan drift.
1. **Pre-req:** the phase-4 tests must be committed and pushed to the current branch (the
   pipeline builds the branch's committed state). Verify with `git status` and
   `git log origin/<branch>..HEAD`; if anything is unpushed, tell the user and stop.
2. Trigger a run of `zApp CI` (pipeline id `532`) on the branch via the ADO REST API
   (verified working 2026-06-30). Use the **User-scope env var `ADO_Pipeline_PAT`** — it is a
   build **read & execute** credential and, like `ADO_MCP_PAT`, is already a base64-encoded
   Basic value: use it **verbatim** as `Authorization: Basic <value>` (do NOT re-encode it as
   `:PAT`; re-encoding yields a 203 sign-in redirect that parses as an empty/blank build). Read
   it explicitly from User scope; never print it.

   > **REQUIRED — coverage is opt-in.** The pipeline's `runCoverage` parameter defaults to
   > **`false`** (auto CI/PR builds skip coverage to save ~2x build time). A build queued without
   > it produces **no Cobertura** and the diff is impossible. You **must** pass the runtime
   > parameter, so this phase queues via the **Pipelines runs API** (which reliably honors
   > `templateParameters`) rather than the bare build-queue body:

   ```powershell
   $pat = [Environment]::GetEnvironmentVariable('ADO_Pipeline_PAT','User').Trim()
   $headers = @{ Authorization = "Basic $pat"; "Content-Type" = "application/json" }
   $body = '{"templateParameters":{"runCoverage":"true"},"resources":{"repositories":{"self":{"refName":"refs/heads/<branch>"}}}}'
   $url  = "https://dev.azure.com/ziosk/ZioskNow.Frontend/_apis/pipelines/532/runs?api-version=7.1"
   [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
   $resp = Invoke-WebRequest -Uri $url -Headers $headers -Method Post -Body $body -UseBasicParsing
   ($resp.Content | ConvertFrom-Json).id   # this is the run/build id
   ```

   After it starts, **confirm coverage actually ran** — the build must contain the
   `Generate C++ coverage (gcovr)` step as *executed* (not skipped) and ultimately publish a
   `Code Coverage Report_<buildId>` artifact. If those are skipped, `runCoverage` did not take —
   re-queue with the parameter set.

   > NOTE: `ADO_MCP_PAT` remains build-**READ only** (POST returns 401), and a branch push does
   > not auto-trigger a build — so use `ADO_Pipeline_PAT` to queue. The older bare build-queue
   > body (`POST _apis/build/builds` with `{"definition":{"id":532},"sourceBranch":...}`) still
   > works for queuing but does **not** pass `runCoverage`, so it now yields a coverage-less build.
3. Poll `pipelines_get_build_status` (and/or `pipelines_get_run`) until the build
   completes. This is a long build — poll patiently, report status, don't busy-wait.
4. When done, get the new Cobertura. **Caveat (verified 2026-06-29 on build 75339):**
   `PublishCodeCoverageResults@2` does NOT reliably publish a downloadable
   `Code Coverage Report_<buildId>` artifact (75339 → 404), and the Code Coverage REST API
   (`/test/codecoverage?buildId=`) returns only an aggregate **Lines** total — no branches,
   no per-file — so a file-level branch diff is impossible from such a run. **Prereq for a
   real diff:** the pipeline must publish the raw cobertura as its own artifact via
   `PublishPipelineArtifact@1` (artifact `cobertura-xml`, targetPath
   `build/coverage/cobertura.xml`). When that artifact exists, download + extract it with the
   **same REST-to-disk mechanism as `/cov-1-pull`** (ADO REST `?$format=zip` with the
   `ADO_MCP_PAT` Basic header) into `.coverage-tmp/cobertura.after.xml`. If only the legacy
   `Code Coverage Report_<id>` container exists, use `Summary_*/cobertura.xml` from it. Do not
   use `pipelines_download_artifact` (sandbox/size limits).
   Verify that the selected build's `sourceVersion` is the pushed commit containing the phase-4
   tests. If it is not, stop and requeue/select the correct build. Also compare production files in
   the manifest scope between the baseline source and after source. A target-source line change
   invalidates the phase-1 line-location premise; do not silently relabel the old baseline as
   matched—rebaseline/restart or report the run as inconclusive.
5. **Bind the after input and advance to analysis.**
   - Parse `.coverage-tmp/cobertura.after.xml` and confirm it contains mapped class-level records
     in scope.
   - Compute the file's lowercase SHA-256 without modifying it.
   - Set `coverageInputs.after` to the fixed path
     `.coverage-tmp/cobertura.after.xml`, exact digest, the same source repository ID, build ID, and
     selected build `sourceVersion`.
   - Set `workflowPhase` to `analysis`. Preserve the baseline binding, source commit-match state,
     plan approval, planned/actual bindings, and phase-4 execution evidence.

   Validate before analysis:

   ```text
   <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   <PYTHON> <COVTRACE> validate-test-plan --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md"
   ```

   Any validation failure stops the run. Digest mismatch is not a coverage miss.
6. **Generate and validate the authoritative analysis (mandatory).**

   ```text
   <PYTHON> <COVTRACE> analyze --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md" --output ".coverage-tmp/<Target>.coverage-analysis.v1.json" --markdown ".coverage-tmp/<Target>.diff.md"
   <PYTHON> <COVTRACE> validate-analysis --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --test-plan ".coverage-tmp/<Target>.testplan.md" --analysis ".coverage-tmp/<Target>.coverage-analysis.v1.json"
   ```

   Capture the `analyze` exit code; codes `3` and `4` intentionally produce artifacts. Run
   `validate-analysis` whenever those artifacts exist and stop if it fails:
   - `0` — coverage verdict is `MET` or `NOT_APPLICABLE`; inspect the JSON summary rather than
     assuming a movement claim existed.
   - `3` — conclusive `NOT_MET`; the exact after count differed from the frozen expectation,
     including an overshoot.
   - `4` — `INCONCLUSIVE`; inspect digest/source/mapping/duplicate/malformed/denominator
     diagnostics. Never report it as an uncovered branch.
   - `1`/`2` — operational, usage, or validation failure; stop.

   The generated JSON is machine authority and `<Target>.diff.md` is its read-only view. Do not
   hand-edit either. Report exact target verdicts, semantic verification, raw/addressable rates,
   denominator additions/removals/changes, deferred reasons, compiler-noise exclusions, and
   diagnostics from the analysis. Keep these limits explicit:
   - only unique class-level records count;
   - a physical target is counted once even when outcomes/tests share it;
   - parent exact covered/total counts are authoritative, not rounded percentages;
   - Cobertura does not identify direction or attribute movement to a test/outcome;
   - phase-4 execution evidence, not coverage, determines `bound-and-passed`/`bound-failed`/
     `unverified`.
7. **Refine loop:**
   - Conclusive `NOT_MET` → inspect why (missing input, unreachable path, or inadequate approved
     test). If a change stays within the approved test binding/behavior, clear the after binding,
     return the manifest to `implementation`, remove stale generated analysis/diff, and rerun
     `/cov-4-implement` evidence plus a fresh after build. Adding/renaming/moving a test or changing
     an expectation/disposition is a plan change and must return through `/cov-3-plan` approval.
   - `INCONCLUSIVE` → repair or reacquire the declared input/mapping evidence; do not contort a test
     to satisfy uncertainty. A path-mapping, baseline-binding, source, or target change is
     plan-relevant and requires the appropriate earlier gate/rebaseline.
   - Genuinely unreachable/dead or seam-blocked behavior → keep it deferred and write a
     self-contained finding.
   - New high-value behavior → return through `/cov-2-scenarios-qa` and all later gates, or persist
     it for the next run. Never append an unreviewed test to the approved plan.
   - Residual boilerplate/compiler gaps → leave uncovered by design and report their classification.

## Output contract
- `.coverage-tmp/<Target>.coverage-analysis.v1.json` produced and successfully checked by
  `validate-analysis`.
- `.coverage-tmp/<Target>.diff.md` generated from that analysis and left read-only.
- A chat summary of the analyzer verdicts and any refine actions/findings; do not add narrative to
  generated artifacts.

Promote any durable findings (unreachable-without-a-seam branches, suspected bugs, behavior needing
owner ratification, tooling limitations) into **`.cursor/coverage/coverage-findings.md`** before
cleanup. Restate repository/file/line, behavior, evidence, and reason; never depend on ephemeral
manifest/outcome/target IDs. The generated diff is deleted during cleanup, so findings left only
there are lost.

## Cleanup 🛑
Present the analyzer result and promoted-findings summary, then wait for the user to accept the
run. Only after acceptance, remove the entire `.coverage-tmp/` directory so no baseline, manifest,
plan, after report, analysis, or generated Markdown lingers. Confirm `git status` shows only the
intended test/source and persistent-findings changes. Do not delete the findings tracker.
