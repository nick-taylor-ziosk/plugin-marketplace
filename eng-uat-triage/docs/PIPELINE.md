# ENG/UAT triage pipeline contract

This document is the authority for how `eng-uat-triage` turns Jira into verdicts. The code in
`skills/eng-uat-triage/scripts/eng_uat_triage/` implements it; the published shapes live in
`schemas/`; the tunables live in `config/`.

## 1. Why this exists

A first, naive pass (2026-09-22) followed one link from each ENG/UAT escalation to its dev ticket
and called five escalations closable because their dev tickets were `Closed`. The UAT/ENG lead
corrected it: two needed regression, one was an Epic, and the one "close" still had open work.
The failures, and the rule that now prevents each:

| Blind spot | Rule |
|---|---|
| Querying only Send To Development lost tickets that moved to Ready For Regression | Q1 scans every open ENG/UAT status |
| A dev-project allowlist dropped directly linked QA, CRM, and IM tickets | Every project has a role; unknown projects are reported, never dropped |
| Epic children were never read | Umbrellas (Epic, Initiative) get a child rollup and skip the ladder |
| Regression and deployment tickets existed but were not linked | Exact dev-key text, build-version text, and one delivery hop |
| Another brand's release train looked like a blocker | Two-Track Rule with customer scope |
| "Released" in Jira was treated as "on the tablets" | Delivery channels; R4 (shipped) is not R6 (deployed) |
| Jira's Done category was treated as success | Resolution classes; only success resolutions pass |

## 2. Pipeline

```text
Jira REST v2 --> collector --> snapshot.json (immutable, replayable)
  --> normalize --> link graph --> resolver (links, dev hops, key text, version text, delivery hop)
  --> customer scope --> Track 1 / Track 2 --> verification ladder (+ decision log)
  --> triage.json --> report.md, teams.txt, <canvases>/eng-uat-triage.canvas.tsx
```

Everything after the snapshot depends only on the snapshot, the config, the decision log, and the
as-of time. That is what makes `replay`, `classify`, fixtures, and golden tests possible. Every age
("stalled since", soak windows, drift) is computed from the as-of time, never the wall clock.

## 3. Project roles and delivery channels

`config/projects.json` assigns each Jira project a role:

| Role | Projects (seed) | Meaning |
|---|---|---|
| `escalation` | ENG, UAT | The tickets being triaged |
| `dev` | FE, RNFE, RNOE, RNST, RNPATT, POS, AA, A1, PA, MA, TAPPL, TRAY, DA, PLAT, CT, ZCO, PNCHH, SPARKFLY, EAL, CHEET | Dev fixes |
| `qa` | QA | Regression gate |
| `deployment` | CRM | Customer release package |
| `implementation` | IM | Per-site rollout |
| `incident` | ZROS | Recurrence and site scope |
| `release-notes` | SDM | Release-notes buckets (context and version doubt only) |
| `program` | INIT, RM3, PRI | Program context |

Issue types can override the project role (`Regression Test` is `qa`, `CRM Intake` is
`deployment`, `Implementation` is `implementation`). A linked ticket from an unknown project is
kept as context and reported as a data-quality item.

Each dev project also has a delivery **channel**:

| Channel | "Released" means | How it reaches the customer |
|---|---|---|
| `tablet-build` | The build exists | Customer QA, then a customer CRM/IM package |
| `boh-build` | The build exists | Customer QA, then a customer CRM/IM package |
| `saas` | Live for everyone | Released implies deployed unless an in-scope activation ticket exists |
| `content` | No build at all | Done implies deployed, at medium confidence |
| `unverified` | Unknown | Treated like a build channel, plus a needs-a-decision item |

## 4. Query plan

Queries run in a fixed order. Every search is a `POST /rest/api/2/search/jql` body ending in
`ORDER BY key ASC`, so long `OR` lists never hit URL limits and moving statuses cannot reorder
pages.

| Id | Query | Purpose |
|---|---|---|
| P0 | `GET /myself`, `GET /field`, `GET /project/{ENG,UAT}/statuses` | Auth, custom-field and status catalogs (cached 7 days) |
| Q1 | `project in (ENG, UAT) AND statusCategory != Done` (or `key in (...)` with `--keys`) | Open escalations |
| Q2.n | `parent in (<Epic/Initiative keys>)`, 50 keys per query | Umbrella children |
| Q3 | `POST /issue/bulkfetch` of every key linked from an escalation | First hop |
| Q4 | Bulk fetch of every key linked from a dev fix | Second hop |
| Q5 | `project in (CRM, IM, QA) AND (updated >= -180d OR statusCategory != Done)` | Local delivery index |
| Q6.n | `project in (CRM, IM, QA) AND (text ~ "\"FE-13687\"" OR ...)`, 20 terms per batch | Server-side key mentions |
| Q7.n | `issuetype = Bug AND (text ~ "\"FE-13687\"" OR ...)` | Track 1 defects |
| Q4.2 | Bulk fetch of any key the resolver references but the snapshot lacks | Delivery hops and late references |
| Q8 | `GET /project/{key}/versions` per dev project involved (cached 6 hours) | Released flag and release dates |
| Q9 | `GET /issue/{key}/comment` for code-complete candidates and unconfirmed Q6 hits (cached by `updated`) | Comment signals |

Q4.2 runs the same resolver the classifier uses, so the snapshot always contains every ticket
classification will reference.

### Pagination, retries, and budget

- Loop only on `nextPageToken`; never trust `total` (the API returns `-1`).
- A repeated token or the page cap marks the query incomplete. An incomplete snapshot is never
  classified: the run exits 1 and nothing is rendered.
- Keys are de-duplicated across pages.
- Requests run one at a time, at least 200 ms apart.
- Retry 429, 502, 503, 504, and connection resets. Honor `Retry-After` (seconds or an HTTP date,
  capped at 60 s); otherwise back off 1, 2, 4, 8, 16 s with up to 25 % jitter, at most 5 retries.
- Never retry 400, 401, 403, or 404.
- Every attempt counts against the request budget (default 400). Exceeding it aborts the run.
- Error messages never include the `Authorization` header, the token, or an email address.
- Bulk-fetch keys that do not come back are recorded as `unreadable`: a visibility gap, not
  missing evidence.

### Caches and state

State lives in `%USERPROFILE%\.eng-uat-triage\` (never inside the plugin or a repository):
`cache\v1\` (catalogs, versions, comments), `runs\<run-id>\` (`raw\`, `snapshot.json`,
`triage.json`, `report.md`, `teams.txt`), `runs\latest.txt`, `state\decisions.jsonl`,
`state\run.lock`, optional `config\` overlays, and an optional `.env`. Searches are never cached.
`--refresh` bypasses the caches. `replay` and `classify` never open a network connection.

## 5. Discovery precedence

Evidence for one escalation is gathered in this order of trust. Each ticket appears once, with
every method that found it (`discovered_by`) and a per-method `trail` (for example
`key-text:FE-13687`).

1. **`direct-link`** — every link on the escalation, all projects and link types. Duplicate edges
   are merged; ENG-704 links FE-13687 as both "relates to" and "implements".
2. **`dev-link`** — one hop from each dev fix. Paths never revisit a node, so link loops
   (RNFE-1576 ↔ QA-5393 ↔ CRM-11519) cannot recurse or double count. Other escalations reached
   this way are ignored.
3. **`key-text`** — delivery-index tickets whose summary, description, or comments name the
   escalation key or a dev key. Pattern: `(?<![A-Za-z0-9])FE-13687(?!\d)`, which rejects
   `FE-136870` and `XFE-13687` and accepts `.../browse/FE-13687`. A Q6 server hit counts only if
   this regex confirms it on fetched text.
4. **`version-text`** — delivery-index tickets whose summary or description names a dev fix's
   build version. The numeric core must stand alone: `(?<![0-9.])7\.2\.32\.66(?!\.?\d)` rejects
   `17.2.32.66` and `7.2.32.660` and accepts `FE_7.2.32.66_`. Two-part versions (`2.36`) also
   need the product name within 12 characters (`zConnect 2.36`). A version-only match counts only
   when the customer matches; otherwise it is reported as "N other-customer tickets mention V".
5. **`delivery-link`** — one hop from each in-scope delivery ticket to delivery tickets at the
   same or a later pipeline stage (QA → CRM → IM). Hops never run backwards.
6. **Link proposals** — any gating ticket found only by steps 3–5 becomes a suggested Jira link
   (ENG-704 → QA-5396, ENG-704 → CRM-11601). Proposals are text only.

Linked tickets are classified by project role and issue type, never by link type: the same
relationship appears as Blocks, Relates, Post-Incident Reviews, or Resolution.

### QA ticket shapes

| Shape | Detected by | Gates? |
|---|---|---|
| `per-bug` | Summary names a key, or no other shape applies (QA-5393, QA-5396) | Yes, when in scope |
| `release-train` | 5+ inward Blocks links or a `Regression` summary pattern (QA-5409, QA-5410) | Yes, when in scope; its open blockers are listed |
| `umbrella-activity` | "QA Activities" / "Regression Coverage" (QA-5390) | Never |

Deployment tickets whose summary says rollback, roll back, or revert have shape `rollback`.

## 6. Customer scope

**Escalation scope**, in order of trust: site codes in Affected Sites (`customfield_13215`); site
codes or known customer codes in the summary; site codes in linked ZROS incidents; Brand &
Franchise (`customfield_10801`, brand-level only). Site codes look like `<CODE><store>`
(`DEAPP9868`) or `<CODE>LAB<n>`; a bare capitalized word counts only if it is a customer code in
`customers.json`, so `PATT` and `LAB` never become customers. A `scope:<CODES>` decision replaces
the extracted scope.

**Delivery scope**: summary prefix (`DEAPP - `, `[CODE]`), site or customer codes in the summary,
then JetStream paths in the description (`Root > IHOP > Corporate > LAB`), then site codes in the
description. Environment markers (`REDEPLOY TO UAT`, `UAT`, `LAB`, `PROD`) set the environment.

**Matching**:

| Case | Result |
|---|---|
| Same site code | `exact-site`, gates |
| Same customer code | `exact-code`, gates |
| Escalation has brand-only scope and brands match | `brand-only`, gates |
| Delivery has only a parent code (DRI, TOG) | `parent-only`, never gates |
| No customer on the ticket, linked directly to the escalation | `linked-no-scope`, gates |
| No customer, QA regression for a SaaS fix's version | `global-saas`, gates |
| Different codes, linked directly, any code unconfirmed | `linked-unconfirmed`, gates |
| Different, confirmed customer code | `other-customer`, excluded with the reason |
| Anything else | `unresolved`, context (needs a decision when open and strongly found) |

Parent companies never gate, so DEAPP, FGAPP, and IHOP stay separate even when they share a brand
or owner. An unconfirmed code never excludes a ticket linked directly to the escalation.

## 7. The Two-Track Rule

A shared fix can be blocked two different ways, and only one of them crosses brands.

**Track 1 — global code health, per dev fix.** The fix is dirty if, from any project or brand:

- the dev ticket was reopened (status `Reopened`, or a resolution on a non-Done status);
- an open Bug linked by a defect-type link (causes / is caused by) or naming the key was created
  after the fix was completed (escalation-project tickets are excluded; recurrence is tracked
  through ZROS);
- a QA ticket closed with a failure resolution (`Rejected`, `Failed`) names the key.

A dirty Track 1 blocks **every** customer. Open defect bugs become required dev work, so the rung
drops to R0 or R1. A release train's own status is **not** a Track 1 signal: QA-5409 is Blocked by
IHOP's Tray POS item POS-2527, not by FE-13687.

**Track 2 — customer rollout gate, per escalation.** Only in-scope QA, CRM, and IM tickets gate,
in pipeline order. Other customers' tickets are listed as excluded, with the reason.

ENG-704 (Applebee's, DEAPP9868) worked through:

| Ticket | Found by | Customer | Result |
|---|---|---|---|
| QA-5396 | key-text via FE-13687 | DEAPP | Gates |
| CRM-11601 | version-text via 7.2.32.66; delivery-link via QA-5396 | DEAPP | Gates |
| QA-5409 | dev-link via FE-13687 | IHOP | Excluded: other-customer |
| QA-5390 | dev-link via FE-13687 | none (DigiSite QA activity) | Context only |

## 8. Verification ladder

A rung passes only on positive evidence. Missing evidence is unknown, and unknown never passes.

| Rung | Passes when |
|---|---|
| R0 Not started | Dev status is To Do, Backlog, Awaiting Dev Approval, Blocked (Blocked adds a flag) |
| R1 In flight | In Progress, In Code Review, Ready for Test, In Testing, Awaiting QA Approval |
| R2 Code complete | Done with a success resolution, or Ready For Final Build. Won't Fix, Duplicate, Cannot Reproduce means dev declined: excluded from the rung, needs a decision |
| R3 In a build | A real fix version (not the `Unreleased` placeholder). Content fixes skip R3 and R4. Doubtful if the fix was completed more than 1 day after the version shipped, or linked release notes file it under a later month |
| R4 Build shipped | The version is released. Unreleased with a past release date is a slipped build |
| R5 QA passed | Every in-scope QA ticket is Done with a success resolution. None at all means "QA not requested" for build channels (a task, not a pass). SaaS and content infer R5 when no QA ticket exists; a SaaS regression pass does not count cleanly under a version doubt |
| R6 Deployed | Every in-scope CRM/IM ticket is done, at least one Done (not Rejected or Canceled) in the required environment, with no later rollback. SaaS: R4 implies R6 unless an in-scope activation ticket exists. Content: Done implies R6 at medium confidence |
| R7 Verified in the field | No in-scope ZROS incident after deployment, and either the soak window (14 days) passed, a deployed comment arrived after deployment, or a human `close` decision confirmed it |

Versions come from the project version catalog when present. With several fix versions, the one an
in-scope delivery ticket names wins; otherwise the earliest released one (flagged
`multiple-fix-versions`).

The required environment comes from `policy.definition_of_done`: ENG closes at R6 in production;
UAT closes at R6 in lab, UAT, or production. A deployment ticket without an environment marker is
treated as production.

An escalation's rung is the **lowest** rung across its required (non-declined) fixes plus any
Track 1 defect work.

## 9. Tiers and recommended status

| Tier | When | Recommended status |
|---|---|---|
| 5 | Epic or Initiative: skips the ladder, child rollup | Owner review |
| 4 | Rung R0, no dev fix linked (orphan), or every fix declined | Send To Development |
| 3 | Rung R1 | Send To Development |
| 2A | Rung R2–R5 with an open (or failed) in-scope QA ticket | Ready For Regression |
| 2B | Rung R2–R5, a build-channel fix, and no QA ticket | Ready For Regression |
| 2C | QA passed or inferred; deployment open or missing | Ready for Deployment |
| 1A | Rung at or above the close rung, no hard stop, every rung structured | Closed |
| 1B | Same, but something came from a SaaS or content inference, a version doubt, an open follow-up, a comment, an unreadable linked issue, an unverified channel, or a human decision | Closed, after confirmation |

The recommendation reads "(keep)" when it matches the current status. Stories that act as
umbrellas stay on the ladder with an `umbrella-story` flag; their sub-task escalations are nested
under them and not counted twice.

### Hard stops

Any of these blocks Tier 1: an open in-scope QA, CRM, or IM ticket; a dirty Track 1; an unreleased
or slipped build; a failed in-scope QA; a rollback after deployment; a new in-scope incident after
deployment; an open follow-up when `follow_up_policy` is `block`. A Tier 1 candidate with a hard
stop becomes Tier 2, keeps its current status, and gets a `close-blocked` decision item.

### Needs a decision

These leave the tier unchanged and add the escalation to a separate list: dev declined a fix; a
dev outcome is unknown; an unverified delivery channel; an open delivery ticket with unresolved
scope; an unmapped escalation status; a failed QA; Track 1 defects; recurrence or rollback; a
recorded decision that contradicts the evidence or is stale; and, for Tier 1 only, open follow-ups
(`follow_up_policy: confirm`) and version/date conflicts.

### Confidence

- **High**: every rung came from links, fields, or versions.
- **Medium**: any gating ticket was found only by key text, version text, or a delivery hop; or
  anything came from a SaaS or content inference, a version doubt, a comment, or an unreadable
  linked issue.
- **Low**: the escalation scope is brand-only or empty, or a fix has an unverified channel.

### Next gate, owner, stalled, drift

- The next gate is the first unmet in-scope ticket, or a missing one ("no STTX CRM ticket yet").
- The owner is that ticket's assignee, or `UNASSIGNED (QA)` / `UNASSIGNED (CRM)` / ...
- **Stalled**: an open ticket with no update for 14 days or more (`policy.stale_days`).
- **`status-note-stale`**: the escalation's Progress Status Updated (`customfield_13777`) is more
  than 14 days older than the newest fix completion (ENG-704: June 5 vs. September 1).
- **`status-drift`**: the recommendation differs from the current status and the newest fix
  completed more than 14 days ago.

## 10. Decision log

`state\decisions.jsonl` is append-only. Each entry records `key`, `decision`, `by`, `at`,
`rationale`, and an evidence **fingerprint** (a digest of fix statuses, resolutions, versions, and
every evidence ticket's status, state, and gating flag) taken from the run it was recorded
against.

- Decisions: `close`, `keep`, `ignore-evidence:<KEY>` (drop one evidence ticket for this
  escalation), `scope:<CODE,CODE>` (replace the extracted scope). The latest entry of each kind
  wins.
- A `close` or `keep` whose fingerprint no longer matches (or, without a fingerprint, that is older
  than the newest evidence) is **stale**: it is ignored and becomes a decision item.
- A `close` with no hard stop counts as field confirmation (R7) and removes the confirmation gate.
- A `close` on an escalation with no in-scope QA, CRM, or IM ticket, a clean Track 1, and code-complete
  fixes reaches Tier 1B (the "PM signed off" path).
- A `close` that hits a hard stop becomes `override-contradicted` (ENG-704 on 2026-09-23). A `keep`
  against a Tier 1 verdict is also contradicted.

## 11. Outputs and determinism

- `triage.json` (`schemas/triage-report.v1.schema.json`) is validated before it is written.
- JSON is UTF-8 with sorted keys and LF endings; tickets sort numerically by key (ENG-790 before
  ENG-798).
- `teams.txt` and `report.md` use ASCII punctuation only. Teams groups by gate (waiting on QA,
  waiting on deployment, ready to close, needs a decision, dev work by team, umbrellas); each
  section ends with one Jira filter link; local file paths never appear.
- Security-sensitive tickets (labels `security`, `pci`, or summaries mentioning terminal access,
  unencrypted data, or card numbers) show only the key and "security-sensitive, see Jira" in every
  rendered output.
- The canvas imports only `cursor/canvas`; the data is embedded through one typed marker
  (`const DATA: TriageData = ...`). Empty sections are omitted.

## 12. Exit codes

| Code | Meaning |
|---|---|
| 0 | OK |
| 1 | Auth, network, budget, lock, or incomplete pagination; nothing rendered |
| 2 | Usage or config error (including missing credentials) |
| 3 | Finished, with data-quality items to review |
| 4 | Selftest mismatch |

## 13. Known limits (v0.1)

- REST only; no MCP collector fallback yet.
- Reopen detection uses the current status, not the changelog.
- Build membership comes from Jira fix versions, not from git tags or ADO builds.
- Product lines inside one version list (RNFE's RNZAPP, RNGM, RNST) are not separated; several
  candidate versions only lower confidence.
- ZROS recurrence uses linked incidents only; there is no site-code search of ZROS.
- Customer codes other than DEAPP, STTX, TOGBH, DRIOG, and IHOP start unconfirmed.
- The golden fixture is hand-reconstructed from the 2026-09-23 review; a redacted live capture
  should replace it.
