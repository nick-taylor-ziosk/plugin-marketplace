# /cov-5-diff — Re-run ADO coverage, diff vs. baseline, refine

Confirm the new tests actually exercised the targeted logic by re-measuring coverage on a
fresh ADO pipeline run and diffing against the baseline. Then loop on any high-value
branches that are still uncovered.

## Constants
- Project `ZioskNow.Frontend`; coverage pipeline definition resolved in `/cov-1-pull`.
- Temp dir `.coverage-tmp/`. Baseline: `.coverage-tmp/cobertura.baseline.xml`.

## Steps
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
5. **Diff** baseline vs. after, scoped to the target folder. Lead with the metric that a test can
   actually move, not the noisy raw one:
   - **Headline: branches flipped.** For each `Target branch` named in `<Target>.testplan.md`,
     check its exact `condition-coverage` before vs. after and mark it `now covered` / `still
     uncovered` / `partially covered (a/b → a'/b')`. Report the count of branches that flipped
     out of the count targeted — this is the real signal.
   - **Headline: addressable branch-rate** (from `/cov-2-scenarios-qa`'s summary) before vs.
     after, computed the same way on both reports.
   - **Secondary, with a caveat:** the raw Cobertura line/branch-rate before vs. after. Coverage
     measurement on this toolchain has run-to-run noise on byte-identical code (observed ~1.8pp
     branch-rate wobble between two runs of the same commit) — do not treat a small raw-rate
     change as meaningful on its own; only the per-branch flip list and the addressable rate are
     load-bearing.
6. **Refine loop:**
   - Targeted-but-still-uncovered → inspect why (unreachable without a new mock/seam,
     missing input, dead code). If reachable and behavior is ratified, add the missing
     test (back to `/cov-4-implement` for those cases). If genuinely unreachable/dead,
     note it as a finding — do not contort a test to reach it.
   - New high-value uncovered branches surfaced by the diff → feed back into
     `/cov-2-scenarios-qa` for the next iteration (Step 0's consult-first will avoid re-deriving
     what's already in findings).
   - Residual boilerplate gaps → leave uncovered by design; state this explicitly.

## Output contract — write `.coverage-tmp/<Target>.diff.md`
Per-branch flip table (keyed to each planned test's `Target branch`), addressable-rate and raw
Cobertura rate before/after (with the nondeterminism caveat), the refine actions taken, and any
unreachable/dead-code or suspected-bug findings.

Promote any durable findings (unreachable-without-a-seam branches, suspected bugs, behavior
needing owner ratification, tooling limitations) into **`.cursor/coverage/coverage-findings.md`** before
cleanup — the `.coverage-tmp/<Target>.diff.md` is deleted in the Cleanup step, so findings left
only there are lost.

## Cleanup
When the user accepts the result, remove `.coverage-tmp/` (e.g. delete the directory) so
no coverage artifacts or working files linger. Confirm `git status` shows only the
intended test/source changes.
