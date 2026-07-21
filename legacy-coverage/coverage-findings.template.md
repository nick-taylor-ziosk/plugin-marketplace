# Coverage Workflow — Findings for Investigation

A running log of **findings** surfaced by the `/cov-test` coverage workflow (and any agent or
human running it). A "finding" is something noticed while building tests that is **not** a
ratified requirement and **not** an auto-fixable test bug — e.g. suspected latent bugs, behavior
that needs an owner to confirm, branches that can't be covered without a new seam, or
tooling/pipeline limitations. Log it here instead of silently dropping it.

> This file is intentionally **persistent** (not under `.coverage-tmp/`, which `/cov-5-diff`
> deletes). Agents: **consult this file at the start of `/cov-2-scenarios-qa`** (don't re-derive
> what's already logged), and append/update findings during `/cov-4-implement` and `/cov-5-diff`.
> Humans: triage, then resolve or confirm.

## Setup

Copy this template to `.cursor/coverage/coverage-findings.md` in the target workspace before
running `/cov-test` for the first time. The `/cov-*` commands reference that path directly.

## How to use

- **Organize by `Submodule › Folder`.** Add a new `## Submodule: <name>` and `### <folder>`
  section per target folder the workflow is run against.
- **One finding = one entry**, using the template below. Give it a stable ID (`F<n>` within its
  section, e.g. `Core/WebServices/POSAgent F2`).
- **Never delete** a finding; change its **Status** instead, and add a resolution note + date.
- Cite exact `file:line` (and the function) so it can be verified quickly.
- **Make every entry self-contained.** Do **not** reference ephemeral `.coverage-tmp` artifacts or
  their IDs (e.g. scenario `S#`, question `Q#`) — those files are deleted at the end of each run,
  so the IDs become meaningless. Restate the condition/behavior in the entry itself.
- Keep a **CI / Tooling** section for pipeline/tooling findings that aren't tied to a single
  source folder.

### Status legend
(canonical statuses per `spec-sheet-methodology.mdc`, plus two tracker-only states for findings
that haven't reached a status yet)
- `OPEN` — logged, not yet looked at.
- `INVESTIGATING` — someone is actively looking.
- `NEEDS-RATIFICATION` — behavior is unconfirmed; an owner must say what *should* happen before a
  test can be written.
- `CONFIRM-OBSERVED` — owner confirmed current behavior should be locked as-is → a
  `[characterization]` test (not a requirement).
- `RATIFIED` — owner confirmed a required contract → a `[spec]` test.
- `BUG` — confirmed defect; should get a ticket + fix (never a `[spec]`/`[characterization]` test).
- `RESOLVED` — fixed or otherwise closed (note how).

### Entry template
```
#### <ID> — <one-line title>  <flags 🔒/⚠ or none>
- **Status:** OPEN
- **Location:** `path/to/file.cpp:<lines>` — `Class::Method`
- **Finding:** what was observed (the mechanical fact).
- **Why it matters / risk:** the behavioral/▲stakes concern.
- **What may be needed:** to investigate, reproduce, or resolve (e.g. a seam/fixture, an owner
  decision, a ticket).
- **Discovered:** <date> · branch/build <ref> · by <agent/human>
- **Notes:** links, related scenarios (S#/Q#), resolution history.
```

---

## Submodule: <name>

### <folder>

<!-- Add findings for this folder here, using the entry template above. -->

---

## CI / Tooling

<!-- Add pipeline/tooling findings here, using the entry template above. -->
