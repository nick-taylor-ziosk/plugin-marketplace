# Ticket Test Run — <ISSUE-KEY>

> Temporary, resumable working file for the `/ticket-tests` workflow. Lives at
> `.cursor/test-runs/<ISSUE-KEY>.md` in the target workspace, is gitignored, and is deleted once
> the user accepts the final traceability report. If the run is interrupted, resume from whichever
> section was last completed instead of restarting.

## 1. Work item

- **Key:** <ISSUE-KEY>
- **Summary:**
- **Parent / epic:**
- **Linked Confluence / specs:**
- **Attachments read:**
- **Sources that failed to load (and why):**
- **Context mode:** `atlassian-mcp` | `pasted` | `mixed`

## 2. Branch / diff context

- **Branch:**
- **Merge base:**
- **Changed production files:**
- **Changed/added test files (already present):**
- **Detected test framework(s) and conventions:**
- **Relevant run commands:**

## 3. Acceptance-criterion / change matrix

One row per acceptance criterion or notable changed behavior. Status is one of `RATIFIED`,
`IMPLEMENTATION-GAP`, `OBSERVED-ONLY`, `CONFLICT`, `OPEN`, `ALREADY-TESTED`, `OUT-OF-SCOPE` (see
`work-item-test-methodology.mdc`).

| ID | Source (AC / diff) | Requirement or observed behavior | Diff evidence (`file:line`) | Existing coverage | Status | Notes |
|----|---------------------|-----------------------------------|------------------------------|--------------------|--------|-------|
|    |                     |                                   |                              |                    |        |       |

## 4. Clarifications requested

Only items that failed the escalation litmus (conflict, under-specification, high stakes, scope
creep, or genuine ambiguity). Do not list routine `RATIFIED` items here.

### <ID> — <short title>

- **Question:**
- **Why it needs review:** <litmus reason(s)>
- **Answer:**

## 5. Approved test plan

🛑 Gate — do not implement until this section is approved by the user.

| ID | Title | Level (unit/component/integration/e2e) | Target file | AAA sketch | Boundary category | Seam/fixture needed |
|----|-------|------------------------------------------|--------------|------------|--------------------|----------------------|
|    |       |                                           |              |            |                    |                       |

- **Seam spike (write/run first):**
- **Shared fixtures needed:**

## 6. Implementation & verification log

- **Seam spike result:**
- **Tests implemented:**
- **Run command(s) used:**
- **Pass/fail summary:**
- **Suspected implementation gaps or bugs surfaced (`[spec]` failures):**

## 7. Traceability report (final output)

| AC / ID | Status | Test(s) | Result |
|---------|--------|---------|--------|
|         |        |         |        |

- **Deferred (`OPEN`) items:**
- **Implementation gaps:**
- **Conflicts still unresolved:**
- **Sources that could not be loaded:**

---
Once the user accepts this report, delete this file. The durable record is the committed tests,
the ticket, and the PR — not this working file.
