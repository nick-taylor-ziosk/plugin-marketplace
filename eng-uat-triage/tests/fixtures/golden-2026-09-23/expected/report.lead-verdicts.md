# ENG/UAT escalation triage

As of 2026-09-23T19:00:00Z (snapshot 2026-09-23T19:00:00Z, source fixture). Scope: open ENG and UAT tickets in Send To Development, Ready For Regression, or Ready for Deployment.

Tier 1: 1 | Tier 2: 3 | Tier 3: 0 | Tier 4: 0 | Umbrellas: 1 | Needs a decision: 2 | Count-only: pre-dev 0, waiting 0

## Needs a decision

- **ENG-704** (2A): override contradicted close (UAT/ENG lead, 2026-09-23)
- **ENG-790** (1B): version date conflict PLAT-7741 (resolved 2026-09-11 after zConnect 2.36 shipped 2026-09-09; release notes SDM-1070 file it under Fixed In Release - October 2026); open follow up PLAT-7764 (Backlog)

## Gates by owner

| Gate | Role | Status | Owner | Stalled | Unblocks | Detail |
|---|---|---|---|---|---|---|
| QA-5393 | qa | Backlog | UNASSIGNED (QA) | since 2026-09-02 | UAT-1776 | waiting on QA regression |
| QA-5396 | qa | To Do | UNASSIGNED (QA) | no | ENG-704 | waiting on QA regression |
| QA-5410 | qa | Backlog | QA Engineer B | no | ENG-798 | waiting on QA regression |
| - | confirmation | - | Support Lead B | no | ENG-790 | escalation owner confirms the close |

## Tier 1B - close after confirmation (1)

### ENG-790 - RRAN0387 - Devices did not update

- Status: Send To Development -> Closed
- Tier 1B, rung R6, confidence medium; scope RRAN0387, RRAN
- Next gate: (no ticket) - escalation owner confirms the close; owner Support Lead B
- Evidence chain:
  1. PLAT-7741 (dev, Closed) - Fixed 2026-09-11; in zConnect 2.36 (released 2026-09-09)
  2. QA-5388 (qa, Closed) - success
- Context: PLAT-7764 (dev, Backlog); SDM-1070 (release-notes, Done)
- Flags: version-doubt:PLAT-7741, saas-inference, unconfirmed-customer:RRAN
- Changes when: the escalation owner confirms the close, and PLAT-7764 is confirmed not required

## Tier 2A - waiting on QA regression (3)

### ENG-704 - Field Issue - Digisite device did not successfully swap tables

- Status: Ready For Regression -> Ready For Regression (keep)
- Tier 2A, rung R4, confidence medium; scope DEAPP9868, DEAPP
- Next gate: QA-5396 - waiting on QA regression; owner UNASSIGNED (QA)
- Evidence chain:
  1. FE-13687 (dev, Closed) - Fixed 2026-09-01; in 7.2.32.66 (released 2026-08-31)
  2. QA-5396 (qa, To Do) - UNASSIGNED; not linked; found by key-text
  3. CRM-11601 (deployment, Backlog) - Release Coordinator B; not linked; found by version-text, delivery-link
- Not gating: QA-5390 (umbrella QA activity never gates); QA-5409 (other-customer: IHOP)
- Context: ZROS-124671 (incident, Closed)
- 1 other-customer tickets mention 7.2.32.66: CRM-11695
- Hard stops: open-in-scope-deployment:CRM-11601, open-in-scope-qa:QA-5396
- Flags: unlinked-evidence, status-note-stale
- Decision: close by UAT/ENG lead on 2026-09-23 (contradicted): Lead said ENG-704 can be closed and informed the release manager.
- Changes when: QA-5396 closes as Fixed, then CRM-11601 reaches Done

### ENG-798 - Field Issue - STTX0001 - Device Has Flashing Screen

- Status: Ready For Regression -> Ready For Regression (keep)
- Tier 2A, rung R3, confidence high; scope STTX0001, STTX
- Next gate: QA-5410 - waiting on QA regression; owner QA Engineer B
- Evidence chain:
  1. RNFE-1699 (dev, Closed) - Fixed 2026-09-17; in 8.0.1.28 (unreleased)
  2. QA-5410 (qa, Backlog) - QA Engineer B
- Context: ZROS-125001 (incident, Closed); ZROS-125002 (incident, Closed); ZROS-125003 (incident, Closed); ZROS-125004 (incident, Closed)
- Hard stops: open-in-scope-qa:QA-5410, slipped-build:RNFE-1699@8.0.1.28, unreleased-build:RNFE-1699@8.0.1.28
- Flags: missing-deployment-ticket:STTX
- Decision: keep by UAT/ENG lead on 2026-09-23 (recorded): Lead said ENG-798 needs regression.
- Changes when: 8.0.1.28 is released, then QA-5410 closes as Fixed, then a deployment ticket for STTX reaches Done

### UAT-1776 - TOGBH - Seats are disappearing in the middle of a check

- Status: Ready For Regression -> Ready For Regression (keep)
- Tier 2A, rung R4, confidence high; scope TOGBH
- Next gate: QA-5393 - waiting on QA regression; owner UNASSIGNED (QA)
- Evidence chain:
  1. RNFE-1576 (dev, Closed) - Fixed 2026-08-17; in 8.0.1.27 (released 2026-08-20)
  2. QA-5393 (qa, Backlog) - UNASSIGNED; stalled since 2026-09-02
  3. CRM-11519 (deployment, Backlog) - Release Coordinator A; stalled since 2026-08-24
  4. IM-34 (implementation, Pending) - Implementation Lead A; stalled since 2026-09-01
- Hard stops: open-in-scope-deployment:CRM-11519, open-in-scope-implementation:IM-34, open-in-scope-qa:QA-5393
- Flags: delivered-via-setting-change:CRM-11519, stalled-gate:QA-5393
- Decision: keep by UAT/ENG lead on 2026-09-23 (recorded): Lead said UAT-1776 needs regression.
- Changes when: QA-5393 closes as Fixed, then CRM-11519 reaches Done, then IM-34 reaches Done

## Umbrella trackers

- **UAT-1476** DRIOG zMini Pilot Feedback (Epic, owner Program Manager A): 25 of 25 child issues closed; declined DA-711; linked dev CT-10682

## Link proposals

- Link ENG-704 to CRM-11601 (version-text via 7.2.32.66; delivery-link via QA-5396)
- Link ENG-704 to QA-5396 (key-text via FE-13687)

Proposals are text only. Applying them is a separate, approved Jira write.

## Jira filters

- QA gates: https://example.atlassian.net/issues/?jql=key%20in%20(QA-5393%2CQA-5396%2CQA-5410)
- Ready to close: https://example.atlassian.net/issues/?jql=key%20in%20(ENG-790)
- Needs a decision: https://example.atlassian.net/issues/?jql=key%20in%20(ENG-704)
- Umbrella trackers: https://example.atlassian.net/issues/?jql=key%20in%20(UAT-1476)
