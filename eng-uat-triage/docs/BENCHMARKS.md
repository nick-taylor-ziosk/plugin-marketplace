# Golden benchmarks

Five escalations define correct behavior for `eng-uat-triage`. Each one exposed a blind spot in
the naive 2026-09-22 pass that the UAT/ENG lead corrected on 2026-09-23.

- **Capture date:** 2026-09-23, classified as of 2026-09-23 19:00 UTC.
- **Fixture:** `tests/fixtures/golden-2026-09-23/` — `snapshot.json` (hand-reconstructed REST v2
  payloads, pseudonymized), `decisions.jsonl` (the lead's verdicts), `expectations.json` (the
  hand-authored contract), `expected/` (byte-stable Teams and report renders). See
  `PROVENANCE.md` there.
- **Run:** `audit_pipeline.py selftest` (exit 4 on any mismatch) and
  `python -m unittest discover -s eng-uat-triage/tests -v` from the marketplace root.

## Expected results

| Case | Tier | Recommended status | Next gate | Confidence |
|---|---|---|---|---|
| ENG-704 | 2A, waiting on QA | Ready For Regression (keep) | QA-5396, To Do, unassigned | medium |
| ENG-790 | 1B, close after confirmation | Closed | Escalation owner confirms | medium |
| ENG-798 | 2A, waiting on QA | Ready For Regression (keep) | QA-5410, Backlog | high |
| UAT-1776 | 2A, waiting on QA | Ready For Regression (keep) | QA-5393, Backlog, unassigned | high |
| UAT-1476 | 5, umbrella | Owner review | Owner (Epic) | - |

Totals: 4 reported escalations (1 in Tier 1, 3 in Tier 2); UAT-1476 is counted as an umbrella,
never in tier totals.

## What each case proves

### ENG-704 — unlinked evidence and cross-brand noise

The lead said "can be closed". Jira says otherwise: QA-5396 ("DEAPP - Regression Testing for
FE-13687", To Do, unassigned) and CRM-11601 ("DEAPP - Implement Device Manager & FE Build
7.2.32.66 & Table Sync", Backlog) are open for the same customer, and neither is linked to ENG-704
or FE-13687.

- Must show: QA-5396 found by `key-text` via FE-13687; CRM-11601 found by `version-text` via
  7.2.32.66 and `delivery-link` via QA-5396; QA-5409 excluded as `other-customer: IHOP` with
  Track 1 clean; QA-5390 as context (umbrella QA activity); two link proposals; the
  `status-note-stale` flag (Progress Status Updated June 5, fix completed September 1).
- With the lead's verdict recorded: an `override-contradicted: close` decision item; the tier stays
  2A.
- Must not: reach Tier 1, or treat QA-5409 (blocked by IHOP's Tray POS item POS-2527) as a blocker.
- Blind spots proved: unlinked tickets; release-train noise from another brand.

### ENG-790 — SaaS fix with conflicting dates

PLAT-7741 is in zConnect 2.36, which shipped September 9, but PLAT-7741 was resolved September 11
and SDM-1070 files it under October 2026. Follow-up PLAT-7764 (daylight saving) is open.

- Must show: Tier 1B with medium confidence; `saas-inference`; `version-doubt`; decision items for
  the version/date conflict and the open follow-up; QA-5388 ("zConnect 2.36 | Regression") gates
  as a global SaaS regression but does not count as a clean pass.
- Must not: reach 1A; drop to Tier 2 because of SDM-1070 (release notes are context only).
- Blind spot proved: "released" means live only for SaaS, and even then dates can disagree.

### ENG-798 — slipped build, missing deployment ticket

RNFE-1699 is Closed/Fixed in RNZAPP 8.0.1.28, which was planned for September 17 and is still
unreleased. QA-5410 ("STTX - RNZAPP Regression") is in Backlog; no STTX CRM ticket exists.

- Must show: `slipped-build:RNFE-1699@8.0.1.28` and `open-in-scope-qa:QA-5410` hard stops;
  `missing-deployment-ticket:STTX`; QA-5410 listed once although found two ways
  (`direct-link`, `dev-link`); the four STTX0001 ZROS incidents as context.
- With the lead's verdict ("needs regression") recorded: a consistent `keep`, no decision items.
- Must not: reach Tier 1.
- Blind spot proved: dev-done is not release-done.

### UAT-1776 — released build still waiting on QA and deployment

RNFE-1576 is Closed/Fixed in RNZAPP 8.0.1.27 (released August 20), but Benihana is still waiting
on QA-5393 (Backlog, unassigned) and CRM-11519 (Backlog since August 24), then IM-34 (Pending).

- Must show: gate chain QA-5393 → CRM-11519 → IM-34; the RNFE-1576 / QA-5393 / CRM-11519 link loop
  with each ticket listed once; `delivered-via-setting-change:CRM-11519` (its description says the
  issue was resolved through an updated ZAPP setting); stalled CRM-11519 in the Teams deployment
  section.
- With the lead's verdict ("needs regression") recorded: a consistent `keep`.
- Must not: reach Tier 1 or duplicate evidence.
- Blind spot proved: Jira "released" is not "on the restaurant's tablets"; the allowlist, not the
  hop count, dropped CRM-11519 and IM-34.

### UAT-1476 — an Epic, not a bug

UAT-1476 ("DRIOG zMini Pilot Feedback") is an Epic with 25 child issues, all closed (DA-711 as
Won't Fix). Its only linked dev ticket is CT-10682.

- Must show: Tier 5; a 25-of-25 child rollup; DA-711 as declined; CT-10682 as the only linked dev
  ticket; `all-children-closed`.
- Must not: reach Tier 1 or be counted in tier totals.
- Blind spot proved: issue-type blindness; epic children were never read.

## Lead verdicts (2026-09-23)

| Escalation | Lead said | Recorded as | Effect |
|---|---|---|---|
| ENG-704 | Can be closed | `close` | Contradicted: open DEAPP QA and CRM gates |
| ENG-798 | Needs regression | `keep` | Consistent |
| UAT-1776 | Needs regression | `keep` | Consistent |
| UAT-1476 | Epic, check with the owner | none | Tier 5 owner review |

## Live validation log

No live run has been recorded yet. When one runs, record the date, `run_id`, request count,
duration, and any difference from the expectations above together with the `diff` output that
explains it (Jira drift versus a rule change).
