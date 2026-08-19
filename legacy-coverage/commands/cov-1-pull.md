# /cov-1-pull — Pull branch-aware Cobertura coverage from ADO

Download the most recent successful Cobertura coverage result for the **current branch** into the
temp working dir, then initialize the run's v1 traceability manifest. Build/artifact discovery uses
the Azure DevOps MCP (`user-azure-devops`); the actual artifact download uses the ADO REST API to
disk (see "Artifact download" below).

## Constants (confirmed via dry run 2026-06-29)
- Project: `ZioskNow.Frontend`  ·  repo `frontend`  ·  org `ziosk`.
- Coverage pipeline: **`zApp CI`, definition/pipeline id `532`** (runs
  `.azure-pipelines/android-main-ci.yml`, `UnitTests` stage). Don't rely on the
  `yamlFilename` filter — it returned empty. Resolve by listing definitions or by
  inspecting recent branch builds' `definition.name`.
- Coverage artifact name: `Code Coverage Report_<buildId>` (an ADO **Container** artifact
  produced by `PublishCodeCoverageResults@2`). The raw `cobertura.xml` is NOT a standalone
  pipeline artifact; it lives inside this container.
- Temp dir: `.coverage-tmp/`.

## Artifact download: use REST, not the MCP download tool (verified working)
`pipelines_download_artifact` does NOT surface files to the workspace: with
`destinationPath` it writes to the MCP runtime's sandbox, and the base64 mode truncates
at the agent channel's 50 MB cap (the HTML coverage container is ~60 MB). Instead,
**download the artifact zip over the ADO REST API straight to disk**, which has no size
limit, then extract just the Cobertura XML.

### Auth (verified)
The PAT lives in the **User-scope** env var `ADO_MCP_PAT` (the same one the ADO MCP uses).
It is already a **base64-encoded Basic credential** — use it verbatim as
`Authorization: Basic <value>`; do NOT base64-encode it again. It is NOT visible in the
agent shell's Process-scope env, so read it explicitly from User scope. Never print it.

```powershell
$tok = [Environment]::GetEnvironmentVariable('ADO_MCP_PAT','User').Trim()
$headers = @{ Authorization = "Basic $tok" }
```

## Steps
0. **Run the tooling/setup preflight.** If invoked directly, perform `/cov-test`'s required
   cache-aware discovery now:
   - resolve `scripts/covtrace.py` and `coverage-findings.template.md` from the same installed
     `legacy-coverage` plugin root (search the Cursor plugin cache when direct lookup fails; prefer
     sibling plugin version `0.2.0`, and stop on an ambiguous/older match);
   - select Python 3.10+ (`python`, with Windows fallback `py -3`, or `python3` where appropriate),
     run `<PYTHON> <COVTRACE> --version`, and retain that exact launcher/script pair;
   - seed `.cursor/coverage/coverage-findings.md` only when absent and never overwrite it.
   Run from the target workspace root and pass `--workspace "."` to every covtrace call.
   Confirm the exact target folder and stable filename-safe target slug if `/cov-test` did not.
1. Determine the branch: run `git rev-parse --abbrev-ref HEAD`. The ADO ref is
   `refs/heads/<branch>`.
2. Create `.coverage-tmp/` if missing. (It is gitignored — confirm with `git check-ignore
   .coverage-tmp`; if not ignored, stop and tell the user.)
3. Coverage pipeline definition id is **532** (`zApp CI`). To re-verify, call
   `pipelines_get_build_definitions` and match `name == "zApp CI"`, or inspect a recent
   branch build's `definition.id`. (The `yamlFilename` filter returns empty — don't use it.)
4. Find the build: call `pipelines_get_builds` with
   `project="ZioskNow.Frontend"`, `definitions=[<id>]`,
   `branchName="refs/heads/<branch>"`, `resultFilter=2` (Succeeded; use
   `succeededOrFailed`-equivalent only if no success exists — coverage runs on
   `succeededOrFailed`), `queryOrder="FinishTimeDescending"`, `top=5`. Pick the newest
   build that actually produced a coverage artifact (verify in step 5 before trusting it).
   - **Coverage is opt-in (`runCoverage` parameter, default `false`).** Auto CI/PR builds now
     skip coverage, so the newest build usually has **no** `Code Coverage Report_<buildId>`
     artifact. Pick the newest build that was queued *with* coverage; if none exists, queue one
     with `runCoverage=true` (see `/cov-5-diff` step 2 for the Pipelines-runs-API call) and wait
     for it, or tell the user.
   - If there is **no** build for this branch, tell the user and offer to either pull from
     the parent branch (e.g. `develop`/`main`) for a baseline, or wait for a CI run.
5. List artifacts: `pipelines_list_artifacts` with that `buildId`. Choose the artifact
   whose name matches `/coverage/i` (typically `Code Coverage Report_<buildId>`).
6. Download the artifact **zip to disk via REST** (no size cap), then extract only the
   Cobertura XML (it lives at `Code Coverage Report_<buildId>/Summary_*/cobertura.xml` —
   there may be two identical `Summary_*` copies; either works):

   ```powershell
   $bid = <buildId>
   $enc = [uri]::EscapeDataString("Code Coverage Report_$bid")
   $url = "https://dev.azure.com/ziosk/ZioskNow.Frontend/_apis/build/builds/$bid/artifacts?artifactName=$enc&api-version=7.1&`$format=zip"
   $zip = ".coverage-tmp\cc.zip"
   [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
   Invoke-WebRequest -Uri $url -Headers $headers -OutFile $zip -TimeoutSec 600 -UseBasicParsing
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   $z = [IO.Compression.ZipFile]::OpenRead((Resolve-Path $zip).Path)
   $entry = $z.Entries | Where-Object { $_.FullName -match '(?i)cobertura.*\.xml$' } | Select-Object -First 1
   [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, "$PWD\.coverage-tmp\cobertura.baseline.xml", $true)
   $z.Dispose(); Remove-Item $zip -Force
   ```
7. Sanity-check by parsing `.coverage-tmp/cobertura.baseline.xml`: confirm the root
   `<coverage>` element, print overall `line-rate`/`branch-rate`, and confirm the target
   folder's sources appear as `<class filename=...>`. Report the buildId + finish time.
8. **Commit-match guard (required — prevents mining against stale line numbers).** Record the
   chosen build's `sourceVersion` (its commit SHA) and the checked-out `HEAD`. Compare it against
   the code that later phases will actually read:
   - Run `git rev-parse HEAD`. If it matches `sourceVersion`, proceed normally.
   - If it does **not** match, the coverage report's `file:line` positions may not correspond
     to the current working-tree source (lines shift with any intervening edit). **Warn the
     user explicitly** with both SHAs and the delta (`git log --oneline <sourceVersion>..HEAD`
     for the target folder). Then either:
     - (preferred) trigger a fresh build with `runCoverage=true` on the current HEAD (see
       `/cov-5-diff` step 2 for the Pipelines-runs-API call) and wait for it, or
     - if the user accepts the risk, proceed but flag every scenario/finding in later phases as
       **"line numbers unverified against HEAD."**
   - If the user has not explicitly accepted the mismatch, record it as blocked and stop after
     manifest initialization below. Never silently mine `file:line` from a mismatched commit as if
     it were exact.
   - An accepted mismatch permits evidence gathering but cannot produce a conclusive `MOVE`
     analysis: covtrace will return `INCONCLUSIVE` while `lineNumbersVerified` is false.
9. **Initialize the manifest after the baseline and mismatch decision exist (mandatory).**
   - Use `.coverage-tmp/<Target>.traceability.v1.json`, where `<Target>` is the unchanged slug.
   - Choose one stable lowercase run ID for the life of this run (for example a normalized target
     slug plus the first 12 characters of the checked-out commit). Do not use a timestamp or random
     value.
   - Inspect class filenames and XML `<source>` values to declare an explicit segment-boundary path
     mapping. For the normal single-repository report whose filenames are already workspace
     relative, use `REPO-FRONTEND`, `MAP-ROOT`, and `.` → `.`. Never guess by basename/suffix or
     case-fold paths. If one mapping is not sufficient, initialize first and then add the required
     repositories/mappings according to `docs/TRACEABILITY.md` before validation.
   - Set `--commit-match` to exactly one of:
     - `matched` only when `sourceVersion == HEAD`;
     - `mismatch-accepted` only after the user explicitly accepts differing commits;
     - `mismatch-blocked` for an unaccepted mismatch.

   Invoke the installed CLI (PowerShell wrapping/quoting may differ):

   ```text
   <PYTHON> <COVTRACE> init --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json" --baseline ".coverage-tmp/cobertura.baseline.xml" --run-id "<stable-run-id>" --target-name "<confirmed-target-folder>" --target-slug "<Target>" --branch "<branch>" --repository-id "REPO-FRONTEND" --repository-name "frontend" --repository-workspace-root "." --scope-root "<confirmed-target-folder>" --head-commit "<HEAD>" --commit-match "<matched|mismatch-accepted|mismatch-blocked>" --baseline-build-id "<buildId>" --baseline-source-version "<sourceVersion>" --mapping-id "MAP-ROOT" --cobertura-prefix "." --repository-prefix "."
   ```

   `init` computes and binds the baseline SHA-256 and derives `lineNumbersVerified` from the
   commit-match status. Do not hand-edit those values.
10. **Validate the baseline profile (mandatory):**

    ```text
    <PYTHON> <COVTRACE> validate-manifest --workspace "." --manifest ".coverage-tmp/<Target>.traceability.v1.json"
    ```

    Any nonzero result stops the workflow. A valid `mismatch-blocked` baseline is diagnostic state,
    not permission to start phase 2. If a fresh matched baseline replaces it, rerun `init` before
    scenario records exist, then validate again.

> Verified 2026-06-29 against build 74871: 13.6 MB cobertura.xml, 1804 classes, overall
> 49.88% line / 23.62% branch.

## Output contract
- `.coverage-tmp/cobertura.baseline.xml` exists and parses.
- `.coverage-tmp/<Target>.traceability.v1.json` exists, has `workflowPhase: "baseline"`, binds the
  exact baseline digest/build/source, and passes runtime validation.
- Report: buildId, branch, finish time, overall line/branch rate, whether the target folder
  is present in the report, and the **commit-match result** (`sourceVersion` vs. `HEAD`).

## Guardrails
- Never write coverage files outside `.coverage-tmp/`.
- Do not fabricate coverage. If the artifact can't be found or parsed, stop and report —
  do not proceed to phase 2 with guessed data.
- Do not create scenarios in this phase. Preserve the initialized run ID, target slug, source state,
  baseline binding, scope, and mappings for the remainder of the run.
