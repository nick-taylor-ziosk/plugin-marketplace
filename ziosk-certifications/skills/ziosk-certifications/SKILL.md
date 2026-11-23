---
name: ziosk-certifications
description: Reference for Ziosk payment certifications, covering EMVCo L1 and L2, Mastercard TQM, PCI PTS, L3 card-brand certification and LOAs with Fiserv (Rapid Connect, Datawire), FreedomPay (Freeway), Chase, WorldPay, TSYS and NCR Connected Payments. Also covers the Jira CERTS project, the Confluence CER space, and how certification test cases run on Z600 and Z700 tablets through the Certification Tests menu (PayCertify), the payment service and the POS Agent. Use when working on certification tickets, test plans or scripts, test case passes (TCFP), EMV tags or TLV data, receipts, processor findings such as t3 "Host Log Missing", certification baselines, LOAs, or certification tooling.
---

# Ziosk Certifications

Durable context for Ziosk payment-certification work. Load only the reference file you need. This skill never stores current status; look status up live (see `live-status.md`).

Last verified: 2026-10-29 (research); code references re-checked 2026-11-23.

## Mental model

- **Certification is layered.** EMVCo L1 covers the card reader and L2 covers the EMV kernel. Together with Mastercard TQM, these device-level approvals have been in the hardware vendor Xcheng's name for the Z600 since 2024–2025 ([XCHENG-612](https://myziosk.atlassian.net/browse/XCHENG-612)). Ziosk runs L3 card-brand certifications for each processor or gateway. Each one ends in a processor letter and per-brand letters of approval (LOAs). See `lifecycle.md`.
- **The tablet reads the card; the POS Agent authorizes.**
  - On the Z600, the payment service runs the Xcheng kernel in Quick Chip mode, declines locally, and hands the chip data and encrypted card data to zapp. It contains no processor code.
  - zapp's PayCertify module then pays the selected POS check through the back-office POS Agent, which talks to the gateway.
  - See `device-test-execution.md`.
- **Testers run cases from the Certification Tests menu.** It is a dynamic UI layout titled "Stingray Test DUI", built from the LayoutComposer project ZMiniTestUI. The CMS group TTMPAYCERT 1 delivers it to the device ([CERTS-132](https://myziosk.atlassian.net/browse/CERTS-132)), and `frontend: Features/PayCertify` implements it.
- **The processor's systems are the record.** Fiserv's t3Cert portal, FreedomPay's certification tickets and NCR's reviews decide pass or fail. Jira CERTS tracks phases, not per-case results. See `processors.md`.
- **Test inputs come from processors and card-brand test tools,** such as ICC test suites and UL BTT projects. They live as Confluence or Jira attachments, in processor portals or in email, never in code repos. See `artifacts-and-tools.md`.

## Facts agents get wrong

- **"L3" in ziosk-payment-service code** means the card reader's MSR encryption level, not EMV Level 3.
- **"Test CLEmv"** on the Certification Tests menu injects contact EMV data, because its contactless handler is not wired (`frontend: Features/PayCertify/Source/PayCertifyServiceHandler.cpp`).
- **Original Refund, Last Refund and Card Verify** only log their own names. Refunds, voids and completions run from back-office tools such as the Payment Utility and AgentTester.
- **The receipt image** is `/data/ziosk/receipt_check_<checkNumber>.png`. It is written only after a successful payment, and the next test on the same check overwrites it.
- **`uiautomator dump`** returns no text for dynamic UI screens. Read the layout XML or take a screenshot instead.
- **"Done" in CERTS** does not mean certified. It also covers work closed as Won't Do or cancelled ([CERTS-14](https://myziosk.atlassian.net/browse/CERTS-14), [CERTS-65](https://myziosk.atlassian.net/browse/CERTS-65)).
- **A tag reported missing** in a processor finding, for example "tag 9F53 is not present", was often removed between the device and the processor, by a POS Agent per-gateway filter or by the gateway itself. These filters differ by Agent branch and release, so check the build installed in the lab. See `emv-and-receipts.md`.
- **One EMV tag number can mean different things per brand.** `9F6E` is Visa's form factor indicator but Amex's enhanced contactless reader capabilities.
- **The `Settings_Developer.xml` template** in the frontend repo turns on developer logging, which can print cardholder data. Never copy it onto a certification device.
- **The acronym TCSP** is not used at Ziosk. The Jira task template says "Test Case Second Pass".

## Safety and PCI rules

- **Never copy sensitive values** into chat, notes, Jira, Confluence or repos. That covers credentials, API keys, merchant, terminal, store and Datawire IDs, keys and KSNs, card numbers, track data and PIN data. Some tickets, test plans and Agent tool files contain such values pasted in clear text. Do not repeat them; point the owner to the location instead.
- **Do not open credentials or device configs.** That includes the CER page "1a. Express Credentials", and attachments that look like credentials or device configs (for example `*MID_TID*`, `*config.txt`, `Settings*.xml`, `zminiconfig*.json`).
- **Mask EMV data.** Never print the values of 5A, 57, 56, 9F6B, 5F20, 5F24, 9F1F, 9F20, encrypted DF blocks such as DF47, or KSNs; report only that they are present and their length. Never paste chip data into public web decoders.
- **Device access is read-only by default.** Any push, setting change, restart or tap on a certification device needs a written plan that the user approves; use the `ziosk-device-content` plugin. Never drive a physical tablet with UI automation.
- **Ziosk-side checks are working copies.** Processor portals and certification letters stay authoritative. Never present a Ziosk check as a certification result.
- **Logs and receipts can contain cardholder data.** Pull only what the task needs, and keep raw copies out of repos and tickets.

## Where to find what

| Question | Read |
|---|---|
| Certification types, phases, the Jira template, owners, typical durations, starting a new certification | `lifecycle.md` |
| How a specific processor or gateway certifies, and the evidence it expects | `processors.md` |
| How a test case runs on the Z600, the Certification Tests menu, configs and settings, where receipts and logs land, Z600 Pro and Z700 differences | `device-test-execution.md` |
| EMV tags and TLV decoding, Ziosk's proprietary DF tags, POS Agent tag filters, receipt fields, masking | `emv-and-receipts.md` |
| Where test plans, scripts, results, letters, builds and tools live, and how to get access | `artifacts-and-tools.md` |
| Diagnosing a failure: Host Log Missing, a tag reported missing, receipt fields, swipe or fallback failures, approvals stopping, baseline drift | `troubleshooting.md` |
| A term or acronym | `glossary.md` |
| Who owns what | `people-and-roles.md` |
| Anything about current status: active certifications, phases, blockers | `live-status.md` |

## Current status

Never answer status questions from memory or from this skill. Run the lookups in `live-status.md`, then cite the issue key or page and its date. Jira often lags the Certification POD stand-up notes, so check both.

## Answering

- Cite the source of each certification fact (a Jira key, Confluence page or code path) and say how current it is.
- Label inferences as inferences.
- Distinguish a Ziosk-side check from the processor's result.
- If a question touches a known unknown, say it is unknown and name who to ask (see `people-and-roles.md`).

## Known unknowns

These were unknown as of the last verification:

- Who holds the Z600 PCI PTS approval, and where it and the "family letter" are stored.
- Whether Fiserv's t3Cert portal can export per-case results.
- How go-live is run and tracked after the LOAs arrive. No procedure exists in CERTS or the CER space.
- Who owns certification end to end across all phases.
- Where the 2025–2026 card-brand LOAs are stored.

## Related plugins and work

- `ziosk-platform-context`: Ziosk system and content-pipeline terminology.
- `ziosk-device-content`: review-gated device inspection, pulls and pushes.
- `ticket-closeout`: review-gated Jira closeout comments.
- [CERTS-167](https://myziosk.atlassian.net/browse/CERTS-167): the planned Certification Workbench desktop tool for evidence capture, EMV verification and baseline checks.
- [CERTS-131](https://myziosk.atlassian.net/browse/CERTS-131): requests for on-device certification tooling.
