# Getting live certification status

How to find the current status of a Ziosk payment certification from Jira and Confluence at the time of asking; this file deliberately records no status, phase or result.

Last verified: 2026-10-29 (research); re-checked 2026-11-23

Status changes daily and Jira often trails the team's stand-up notes, so never answer a status question from memory or from another reference file. Run the lookups below, read the sources, and cite what you read with its date.

## Access

- Jira site: `https://myziosk.atlassian.net`. Projects: CERTS (delivery), PRI (roadmap), and the defect projects POS, FE, FUL, RNFE and XCHENG.
- Confluence space CER ("Certification") holds the project pages and the stand-up pages.
- Use any read-only Jira or Confluence search: the Jira UI, the REST API (JQL search; CQL content search), or an Atlassian MCP server. Status lookups are read-only; do not comment, transition or edit.
- Tickets, comments and test plans in these projects contain credentials and test identifiers in clear text. Never copy those values into an answer, a file or a log.

## Jira recipes

Each query was run once on 2026-11-23 to confirm it parses. Replace `<KEY>` with an issue key.

| Question it answers | JQL |
|---|---|
| Which certification epics are open? | `project = CERTS AND issuetype = Epic AND statusCategory != Done ORDER BY updated DESC` |
| What tasks and stories sit under an epic? | `parent = <KEY> ORDER BY key ASC` |
| What is planned or filed under the tooling epics? | `parent in (CERTS-131, CERTS-167) ORDER BY updated DESC` |
| What is linked to an epic (defects, blockers, roadmap, related epics)? | `issue in linkedIssues("<KEY>") ORDER BY updated DESC` |
| Which open development issues are linked to an epic or task? | `issue in linkedIssues("<KEY>") AND project in (POS, FE, XCHENG, RNFE, FUL) AND statusCategory != Done` |
| What blocks an execution task (one defect per failing case)? | `issue in linkedIssues("<KEY>", "is blocked by")` |
| What changed in CERTS this week? | `project = CERTS AND updated >= -7d ORDER BY updated DESC` |
| Which open CERTS items are blocked? | `project = CERTS AND statusCategory != Done AND (status = Blocked OR issueLinkType = "is blocked by") ORDER BY updated DESC` |
| Which "Done" epics were actually cancelled or never run? | `project = CERTS AND issuetype = Epic AND resolution in ("Won't Do", "Won't Fix") ORDER BY resolved DESC` |
| Which roadmap item implements an epic? | `project = PRI AND issue in linkedIssues("<KEY>")` |
| Which certification roadmap items are open? | `project = PRI AND statusCategory != Done AND (summary ~ "certification" OR summary ~ "cert*") ORDER BY updated DESC` |
| Where else is a processor project or solution name mentioned? | `text ~ "<name or number>" ORDER BY updated DESC` |

Notes:

- The "updated" field is a weak activity signal: a bulk change on 2026-10-27 reset it on 72 CERTS issues. Read comment dates instead.
- Epic custom fields "Project Health" and "Progress Status" are set by hand and have gone stale for weeks at a time; treat them as dated opinions.
- Some efforts have been discussed only in the stand-up notes without a CERTS epic (in October 2026, a Fiserv pinless-debit project and a Fulcrum, ToastPay and Worldpay effort). Search the stand-up pages as well as Jira.

## Confluence

### Certification POD stand-up pages

- Hub: [CER 5897977857](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5897977857). The stand-up is daily, recorded on one child page per week; pages have been titled "\<YYYY-MM-DD\> - Weekly Meeting Update" (seen 2026-11-23).
- Newest weekly page (CQL): `ancestor = 5897977857 ORDER BY created DESC` with a limit of 1. Read that page's last day, then the previous page if the week has just started.
- CER pages changed in the last week (CQL): `space = CER AND type = page AND lastmodified >= now("-7d") ORDER BY lastmodified DESC`.
- Pages list no attendees; people named are those mentioned, quoted or owning an action. Each day's text is often copied forward from the previous day, so a sentence can be older than the page date. Look for the first day a statement appears.

### Project pages by certification

The project page is the index of record for evidence: milestones, test plan, artifact table, archives and letters. Milestone cells are updated by hand and can lag.

| Epic | Certification | CER project page | Roadmap item |
|---|---|---|---|
| [CERTS-66](https://myziosk.atlassian.net/browse/CERTS-66) | Fiserv 2026 kernel certification, Z600 through FreedomPay Freeway to Fiserv | [CER 5591662594](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594) | [PRI-469](https://myziosk.atlassian.net/browse/PRI-469) |
| [CERTS-69](https://myziosk.atlassian.net/browse/CERTS-69) | Fiserv Rapid Connect direct full EMV recertification, Z600 | [CER 5054824449](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449) | [PRI-20](https://myziosk.atlassian.net/browse/PRI-20) carries status copies; the formal link goes to [PRI-245](https://myziosk.atlassian.net/browse/PRI-245) (pinless debit) |
| [CERTS-68](https://myziosk.atlassian.net/browse/CERTS-68) | NCR Connected Payments, Z600 | [CER 5904072737](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5904072737) | [PRI-330](https://myziosk.atlassian.net/browse/PRI-330) |
| [CERTS-70](https://myziosk.atlassian.net/browse/CERTS-70) | WorldPay 2026 kernel certification, with WorldPay, TSYS and Chase legs | None known | [PRI-470](https://myziosk.atlassian.net/browse/PRI-470) |
| [CERTS-67](https://myziosk.atlassian.net/browse/CERTS-67) | Fulcrum (Cloud Agent 2.0) to FreedomPay and Chase | [CER 5255004202](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202) (Fulcrum live doc) | [PRI-466](https://myziosk.atlassian.net/browse/PRI-466) |
| [CERTS-54](https://myziosk.atlassian.net/browse/CERTS-54), [CERTS-56](https://myziosk.atlassian.net/browse/CERTS-56) | Fulcrum FreedomPay Freeway gateway certification; Fulcrum to Fiserv | [CER 5255004202](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202) | [PRI-466](https://myziosk.atlassian.net/browse/PRI-466), [PRI-467](https://myziosk.atlassian.net/browse/PRI-467) |
| [CERTS-127](https://myziosk.atlassian.net/browse/CERTS-127) | Z700 L3 with Fiserv Rapid Connect | [CER 5999034392](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5999034392) | None known |
| [CERTS-140](https://myziosk.atlassian.net/browse/CERTS-140) | Canada payments investigation, Z700 | None known | None; context in [PRI-489](https://myziosk.atlassian.net/browse/PRI-489), [PRI-492](https://myziosk.atlassian.net/browse/PRI-492) |
| [CERTS-131](https://myziosk.atlassian.net/browse/CERTS-131) | Certification tooling enhancements (device menus, receipts) | None | None known |
| [CERTS-167](https://myziosk.atlassian.net/browse/CERTS-167) | Certification Workbench desktop tool (evidence, EMV verification, baseline checks) | Unknown | Unknown |
| [CERTS-147](https://myziosk.atlassian.net/browse/CERTS-147) (task) | Frozen software baseline per certification | Baselines are recorded on each project page | None |

Other pages:

- [Certification Planning, CER 5898633225](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5898633225): created 2026-09-18 and not updated afterwards in the research window; do not use it for status.
- [RN Certification Test App, page 5883559948](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5883559948): the Z700 device tool, not a status source.
- Older status tables ([CER 3493167510](https://myziosk.atlassian.net/wiki/spaces/CER/pages/3493167510)) date from July 2024 and copy Z500 rows into later devices; treat them as historical.

New epics appear over time; the first recipe finds them. If an epic has no project page in this table, search CER for its processor or device name.

## Before stating status

1. Open the epic: status, resolution, and the date and gist of its latest comment. Treat "Done" as unproven until the resolution says Fixed and a letter or approval is cited; "Done" has included Won't Do, Won't Fix and gateway-only letters.
2. List its children. Template tasks are often left To Do while work is recorded in epic comments, and execution tasks hold no per-case results.
3. List linked issues, especially open POS, FE, XCHENG, RNFE and FUL defects marked "blocks". Some blockers have been linked to a tooling epic instead of the certification epic, so also check [CERTS-131](https://myziosk.atlassian.net/browse/CERTS-131) and [CERTS-167](https://myziosk.atlassian.net/browse/CERTS-167).
4. Read the newest stand-up entry that mentions the epic key or the processor. Jira often lags the stand-up notes; when they disagree, prefer the newer dated statement and say that the sources disagree.
5. Check the CER project page's milestones and newest attachments for letters and test-plan revisions.
6. Check the linked PRI item last; PRI status lags CERTS and may be impossible for the tester to close.

When answering:

- Cite the issue key or page and the date of the statement you relied on, for example "per the CERTS-66 comment of 2026-10-22" or "per the stand-up page for the week of 2026-10-26".
- Separate what a source says from your inference, and label the inference.
- Say what you could not see. Per-case pass and fail live in processor systems (Fiserv t3Cert, the ICC test tool, FreedomPay workbooks) that agents usually cannot reach, and some test inputs (NCR's BTT plans, later Fiserv feedback sheets) exist only in email.
- Do not record the answer in this skill's files.

## Known gaps

- Unknown: an authoritative single tracker. The stand-up pages, epics, PRI items and project-page milestones overlap and drift.
- Unknown: where externally received scripts, plans and feedback sheets are stored with versions.
- Unknown: whether go-live after LOAs is tracked anywhere; it is not tracked in CERTS (see `lifecycle.md`).
- Restricted or credentials-type CER pages exist; do not open them for status work.
