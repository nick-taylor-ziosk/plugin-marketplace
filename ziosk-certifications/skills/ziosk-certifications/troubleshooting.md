# Certification troubleshooting playbooks

Symptom-first playbooks for failures that recur during payment certification, with where to look, the usual causes (with dated example tickets), and whom to involve.

Last verified: 2026-10-29 (research); re-checked 2026-11-23

Example tickets show what happened at the time; check their current state live (`live-status.md`). Paths are described in `processors.md`, tag and receipt rules in `emv-and-receipts.md`, the tablet procedure in `device-test-execution.md`, and people in `people-and-roles.md`.

**General rules.** Compare the same transaction at every hop (device, POS Agent, outbound request, gateway, processor) before you blame any one of them. Never paste credentials, store or terminal IDs, keys, KSNs, track data or full tag dumps into Jira, chat or public decoders. Quote only the tag you are discussing.

## 1. t3 shows "Host Log Missing!"

**Symptom.** After "Send Results for Validation", t3 Project Tests lists a case as "Host Log Missing!" instead of Passed or Failed.

**Where to look.** t3 Project Tests for the brand and the ICC tool's local result. The POS Agent log for that run: time, auth code or decline, and on the FreedomPay path the Freeway transaction ID. The per-brand tracker, to see whether the case was already reported.

**Likely causes.**

- Routine: Fiserv has not yet matched its host log to the ICC card log. In Oct 2026, 7 RZI004 cases came back Host Log Missing and 3 of them had to be rerun ([CER weekly 2026-10-06](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5955223621)).
- The transaction never reached Fiserv's host. In Jul 2026 on TFP113, Freeway approved but Fiserv declined, until a FreedomPay and Fiserv configuration meeting fixed the routing ([CERTS-96](https://myziosk.atlassian.net/browse/CERTS-96)).
- Fiserv tracing was switched off. This was found on 2026-07-27; two days of testing were lost and all Visa cases were redone ([CERTS-66](https://myziosk.atlassian.net/browse/CERTS-66), [CERTS-97](https://myziosk.atlassian.net/browse/CERTS-97)).

**Who to involve.** The certification analyst who ran the case. Fiserv's certification analyst. The Certifications Project Manager, if it repeats or blocks a brand. FreedomPay's certification contact on the FreedomPay path.

**Notes.** Email the analyst one line per case: case ID, auth code (or "Declined"), date and time, and the gateway transaction ID if there is one ([RZI004 project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449)). Rerun only when the analyst asks, because a rerun creates a second host record. Record the status in the tracker.

## 2. The processor says an EMV tag is missing

**Symptom.** t3 reports a tag "not present" (9F53 and 9F7C in 2026). NCR reports a tag absent from `DataElements` (9F6E and 9F66). Or a brand case rejects on a TTQ, TVR or CVM check.

**Where to look.** Decode the chip data at three points and find the first hop where the tag disappears:

1. Device: payment-service logcat (`zPayMini*` tags), and MTK or `messages` logs when presence is in doubt.
2. POS Agent: the EMV tag list in the activity log.
3. Outbound request:
   - FreedomPay: base64 TLV in `chipData`. Decode it first; a plain-text search for "9F53" finds nothing ([POS-2461](https://myziosk.atlassian.net/browse/POS-2461)).
   - NCR: hex pairs in `DataElements` between `[NcrVoyixRestClient] === Outgoing Request ===` and `=== Incoming Response ===`.
   - Rapid Connect: the GMF XML.

The POS Agent filters tags per gateway and per brand in `GetDataFromTagStream` (Agent: `Common/ZioskCardManager/ZioskCardManager/ZioskMagneticCard.cs`):

- a FreedomPay-only `supportedTags` allowlist ([POS-2265](https://myziosk.atlassian.net/browse/POS-2265));
- per-brand removals for Amex, Mastercard and Visa that apply to every gateway ([POS-1037](https://myziosk.atlassian.net/browse/POS-1037));
- DF-tag removal for Rapid Connect (`IsDfTagToFilter`).

The lists differ between branches, so read the build installed on the lab BOH.

**Likely causes.**

| Cause | Example |
|---|---|
| Agent allowlist dropped the tag | 9F53 for JCB contactless, Aug 2026 ([POS-2461](https://myziosk.atlassian.net/browse/POS-2461)); 9F7C for VISA.TC.2117, Sep 2026 ([POS-2510](https://myziosk.atlassian.net/browse/POS-2510)) |
| Brand filter written for one processor stripped a tag another needs | The POS-1037 Amex filter removed 9F6E for NCR, Oct 2026 ([POS-2554](https://myziosk.atlassian.net/browse/POS-2554)); wrong or missing 9F66 fixed by an agent release ([POS-2470](https://myziosk.atlassian.net/browse/POS-2470), [POS-2474](https://myziosk.atlassian.net/browse/POS-2474)) |
| Tag lost between device and agent, cause not yet found | 9F66 in the device log but not in `DataElements` ([POS-2553](https://myziosk.atlassian.net/browse/POS-2553)) |
| Gateway did not forward the tag | Freeway did not pass 9F7C to Fiserv until FreedomPay changed it, Oct 2026 ([POS-2510](https://myziosk.atlassian.net/browse/POS-2510)) |
| Processor-side false positive | t3 said 9F53 was missing for DGN_DPAS_L3_CL_052 although it was in the EMV data; Fiserv accepted or overrode it ([POS-2417](https://myziosk.atlassian.net/browse/POS-2417), [POS-2469](https://myziosk.atlassian.net/browse/POS-2469)) |
| Kernel or BSP value wrong or absent | The kernel loaded the wrong JCB 9F53 although zminiconfig was right, on a device with different secure firmware ([POS-2462](https://myziosk.atlassian.net/browse/POS-2462)); a 9F6E fix missed the BSP release package ([XCHENG-634](https://myziosk.atlassian.net/browse/XCHENG-634)); 9F09 and TTQ handling ([XCHENG-640](https://myziosk.atlassian.net/browse/XCHENG-640)) |

**Who to involve.** POS Agent developers for filters and mapping. The embedded firmware engineer for device, kernel and BSP evidence. Kernel-side defects become XCHENG tickets for Xcheng. Ask the processor's analyst to confirm which tags they expect.

**Notes.** Scope a filter fix to one gateway, so that one certification does not regress another. For example, in Oct 2026 9F6E was kept for NcrVoyix only, and Fiserv kept its filter (POS-2554). Ask the processor whether neighbouring tags (for example 9F6D or 9F53) are also expected before closing.

## 3. Receipt is missing EMV fields or shows the wrong fields

**Symptom.** The receipt lacks AID, TVR, TSI, ARC, TRN SEQ, RRN, TID, NET or MODE. Or it shows the wrong entry method ("Swipe" on an EMV sale, "Swipe" instead of "FSwipe" on fallback), the wrong transaction label ("Purchase"), a misaligned label and amount, or missing disclaimer or MERCHANT/CUSTOMER COPY lines.

**Where to look.** The receipt PNG. The POS Agent response fields mapped to each receipt line (for NCR: AuthorizationCode to Auth Code, AuditId to TRN ID, ReferenceId to RRN; tags 50, 9F06, 95, 9B, 8A and 9F41). The entry mode the device sent. `ZioskPlugin.config` header, footer and request type. The POS tender configuration.

**Likely causes.**

- Gateway mapping gaps. In Oct 2026 on NCR, the entry method and EMV tags printed only after agent 105.18.5.423; NET and MODE were not filled from the returned card type; Ziosk's own request reference printed instead of NCR's RRN; and the TID needed NCR's definition ([POS-2516](https://myziosk.atlassian.net/browse/POS-2516)). Earlier, the NCR purchase mapper never filled the receipt information, so EMV receipts printed "Swipe" ([POS-2509](https://myziosk.atlassian.net/browse/POS-2509)).
- Lab configuration, from the same POS-2516 analysis:
  - request type 2 (Authorization) printed "Purchase";
  - an Aloha tender not flagged as credit misaligned the label and amount;
  - the merchant address, disclaimer and copy lines come from site and plugin configuration, not code.
  - Only one lab printed the disclaimer and copy lines in 2026 ([POS-2388](https://myziosk.atlassian.net/browse/POS-2388)).
- Device input. A "fallback" case printed Swipe because the device sent `PaymentEntryMode=Swipe`. It closed with no change because the case was really MSR ([POS-2478](https://myziosk.atlassian.net/browse/POS-2478)).
- Reviewer-specific rules. FreedomPay's gateway review and the card brands want different fields, and FreedomPay asked for last-four PAN masking ([FUL-116](https://myziosk.atlassian.net/browse/FUL-116), [FUL-127](https://myziosk.atlassian.net/browse/FUL-127), [CERTS-54](https://myziosk.atlassian.net/browse/CERTS-54)).

**Who to involve.** The POS Agent developer for the gateway's receipt mapping. The lab administrator for tender and request-type settings. The processor contact for field definitions (TID, NET, MODE, masking).

**Notes.** Header and footer changes mean editing `ZioskPlugin.config` and restarting the agent; [CERTS-154](https://myziosk.atlassian.net/browse/CERTS-154) asks for a menu. Get the processor's field definitions before you write code.

## 4. Swipe (MSR) or fallback failures

**Symptom.** An MSR sale ends in Payment Failure. NCR returns HTTP 500 sub-error 201 ("InvalidOrMissingEncryptionInformation") or 600 ("Encryption error"). A fallback swipe sends an empty encrypted value. After a fallback sale the reader will not read the next chip card. A fallback case is routed as debit.

**Where to look.** The agent's swipe-parse log lines. The device profiles chosen by `emv.rkisetting` and `global.msr.configuration` (`emv_rkiconfig.json`, `msr_rkiconfig.json`) and their format flags: sentinels, LRC, `disable_base64`, `enable_track_separator`. The raw swipe frame before parsing, and the firmware log, to see whether the separator is enabled.

**Likely causes.**

- **Wrong swipe format for the processor.** POS-2507 (Aug to Oct 2026, NCR) had several layers ([POS-2507](https://myziosk.atlassian.net/browse/POS-2507)):
  - the IdTech Enhanced parser never set the encrypted Track 2;
  - it then read the wrong regions as the KSN and ciphertext;
  - it estimated ciphertext length from masked track lengths, the same class of bug fixed only for the Original format in [POS-2450](https://myziosk.atlassian.net/browse/POS-2450);
  - Enhanced encrypts each track separately, while NCR needs one TDES block of Track 1, 0x1C and Track 2 ([XCHENG-648](https://myziosk.atlassian.net/browse/XCHENG-648), [FE-13974](https://myziosk.atlassian.net/browse/FE-13974)).
- **Reboot needed after a fallback sale.** The reader does not read the next chip card until the tablet reboots ([CERTS-133](https://myziosk.atlassian.net/browse/CERTS-133)). The root cause is probably in the SDK, kernel or BSP (inference).
- **Host routing.** In Oct 2026, Fiserv saw Amex fallback case AXP CT-QC005 routed to debit after mapping ([CERTS-69](https://myziosk.atlassian.net/browse/CERTS-69)).
- **Z700 and React Native front ends.** A chip card's swipe can bypass chip-first handling ([FE-13900](https://myziosk.atlassian.net/browse/FE-13900)), and the RN pay-at-the-table flow submitted fallback swipes as ordinary swipes ([RNFE-1709](https://myziosk.atlassian.net/browse/RNFE-1709)).

**Who to involve.** The embedded firmware engineer (reader format, separator, decryption proof), the payment-service developer (profile flags), the POS Agent gateway developer (the parser), and IDTech (key injection and whitelisting).

**Notes.** Plan one reboot after every fallback case. To prove a format, decrypt a test swipe offline and share only the conclusion, never the decrypted track. The firmware engineer noted on POS-2507 that sending only the encrypted Track 2, as EMV already does, avoids the combined-block problem.

## 5. Approvals stop, or every request is rejected

**Symptom.** After a run of approvals, everything declines or fails: "Client Signature is invalid for request", FreedomPay reason 234 (invalid merchant credentials), Freeway approving while Fiserv declines, or Datawire failures after a credential change.

**Where to look.** The agent log around registration and signing. The agent gateway settings: mode, registration flag and key fields (do not copy values). What changed in the lab since the last approval. The processor's view, which you get by asking its contact.

**Likely causes.**

- **NCR registration or signing state.** HMAC is used only for `RegisterMobileDevice` and RSA for everything after it (`NcrVoyixRestClient`). On 2026-08-31 the first payment after registration failed with an invalid signature, then passed on 09-04 with no code change ([POS-2511](https://myziosk.atlassian.net/browse/POS-2511)). On 2026-10-27 approvals stopped: NCR suspected HMAC signing instead of RSA, while the agent developer suspected the lab ([CERTS-148](https://myziosk.atlassian.net/browse/CERTS-148)).
- **Gateway store configuration.** Reason 234 blocked the Fulcrum dry run on 2026-09-10 until FreedomPay fixed the store ([CERTS-54](https://myziosk.atlassian.net/browse/CERTS-54)). Freeway-to-Fiserv routing failed in the TFP113 connectivity check ([CERTS-96](https://myziosk.atlassian.net/browse/CERTS-96)).
- **Datawire.** Two labs running the same RZI project at once broke Datawire. After a credential swap, SRS needs the Datawire ID keys blanked and a POS Agent restart ([RZI004 project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449)).

**Who to involve.** The POS Agent gateway developer. The processor's integration contact. The lab team. The gateway vendor's certification analyst.

**Notes.** Before re-registering, write down every lab change since the last good transaction. Re-registration follows the steps in the project's test plan (blank key fields, registration flag false, restart the services).

## 6. Z700 transactions fail with "Unknown error"

**Symptom.** Make Payment ends in "Agent Failure Reason: Unknown Error" or "MSR head upgrade failed". Live swipes do nothing, and tap or insert shows "Retry". A Z600 in the same lab approves.

**Where to look.** The rnzapp log for the endpoint it called; a 404 on `/pos/v6/payments` means the legacy path. The shared-database MSR security level (`msrsecuritylevel`) and `global.msr.allowupgrade`. The payment-service RKI log, for the "KeyAlreadyPresent" path (ziosk-payment-service: `ZMiniUtil/src/main/java/com/ttm/zminiutil/rki/MsrRkiOrchestrator.kt`, `MsrRkiOrchestrator`).

**Likely causes.** In Oct 2026 ([CERTS-141](https://myziosk.atlassian.net/browse/CERTS-141)):

- The database still said LEVEL1, so rnzapp took the non-P2PE legacy endpoint, which the agent does not expose. The 404 is shown as "Unknown error".
- The level stayed LEVEL1 because the payment service skipped the database update when the key was already present. A workaround was to inject a different test key, forcing the full RKI flow.
- Live encrypted swipe on the Z700 was not built at the time ([FE-13743](https://myziosk.atlassian.net/browse/FE-13743)).
- Writing the receipt file hit a permission error.

**Who to involve.** The React Native front-end lead, the payment-service developer, the embedded firmware engineer for RKI, and the Certification POD lead.

**Notes.** The agent's "DataAggregator… no endpoint listening" line appeared in every report and was not the cause. "Test Swipe" and "Test CLEmv" inject canned data and are not valid TransArmor evidence.

## 7. Baseline drift or the wrong build

**Symptom.** A case passes on one device and fails on another, a fixed defect comes back, Discover contact fails with an empty candidate list, or the kernel uses a value that differs from zminiconfig.

**Where to look.** Compare each device and lab against the certification's baseline record: BSP, FE, payment service, zminiconfig, POS Agent and plugin builds, and secure firmware. Check whether the payment service was side-loaded and whether the BSP and zminiconfig versions are a valid pair.

**Likely causes.**

- Mid-cycle installs. The 2026 Fiserv baseline recorded seven agent installs between 05-28 and 09-04 and a payment service side-loaded with confusing version pairing ([CERTS-149](https://myziosk.atlassian.net/browse/CERTS-149)).
- zminiconfig and BSP mismatch, Jun to Sep 2026. v01.02.00.14 is required from BSP 8.0.9.3_0625 and v01.02.00.12 applies below it. A missing Discover AID was fixed by hand-pushing a corrected file ([RNFE-1472](https://myziosk.atlassian.net/browse/RNFE-1472), [FUL-126](https://myziosk.atlassian.net/browse/FUL-126)).
- A device with a different secure-firmware build ([POS-2462](https://myziosk.atlassian.net/browse/POS-2462), [POS-2469](https://myziosk.atlassian.net/browse/POS-2469)). BSP packages that shipped without their intended fixes ([XCHENG-634](https://myziosk.atlassian.net/browse/XCHENG-634), [XCHENG-637](https://myziosk.atlassian.net/browse/XCHENG-637)).

**Who to involve.** The program owner (VP of Solutions Engineering) for the baseline. The embedded firmware engineer for BSP and zminiconfig pairing. The POS Agent team for feature releases.

**Notes.** The rule since [CERTS-147](https://myziosk.atlassian.net/browse/CERTS-147) (2026-10-28) is that each certification freezes a baseline and changes it only for a required fix, with the change recorded. Rerun a smoke set (one swipe, one dip, one tap) after any agent install.

## 8. Timeout-reversal (TOR) disputes

**Symptom.** The processor says TOR failed, or that it received several reversals. Ziosk's and the processor's logs disagree.

**Where to look.** The POS Agent log: authorization sent, the 35-second timeout, TOR sent, retries. The gateway's logs (ask early). The processor's trace. Line up the timestamps.

**Likely causes.**

- **Between the gateway and the host.** In Sep 2026 on TFP113, the agent sent one authorization, timed out and sent one TOR, which FreedomPay accepted. Fiserv's trace showed a sub-second decline that never reached the agent, plus four identical reversals from FreedomPay. Fiserv waived the test on 2026-10-06 ([POS-2540](https://myziosk.atlassian.net/browse/POS-2540)).
- **Processor message rules.** Fiserv rejects `Track2Data` in a gift TOR ([POS-2362](https://myziosk.atlassian.net/browse/POS-2362)).
- **Trigger confusion.** On Fulcrum the slow-approval trigger was first taken for the TOR case. The timeout went from 60 to 75 seconds to separate them ([FUL-141](https://myziosk.atlassian.net/browse/FUL-141)).

**Who to involve.** The POS Agent developer (Nick Taylor analysed the 2026 TFP113 TOR logs). The gateway vendor. The processor's analyst.

**Notes.** Ziosk cannot force a TOR on Fiserv or FreedomPay paths; the host has to "hold the line". NCR has `NcrVoyixForceTimeoutReversalMode`. PayCertify's "No Retries" affects only EMV initiate and complete calls and QuickPay, not swipe add-payment retries (inference from code). The Agent's ProxyBuddy can simulate a Rapid Connect TOR, but no certification source used it.

## 9. Receipts slow to appear, or missing

**Symptom.** The receipt PNG does not show up in FileZilla; there is no receipt for a refund, void, completion or decline; a rerun replaced the earlier receipt; or the Z600 Pro on Fulcrum produces no receipt at all.

**Where to look.** `/data/ziosk/receipt_check_<checkNumber>.png`, zapp logcat ("Saving Receipt", "Image save success"), and the FileZilla listing after a manual refresh.

**Likely causes.**

- Listing lag: up to 10 minutes in Sep 2026, worked around with a right-click refresh ([CERTS-132](https://myziosk.atlassian.net/browse/CERTS-132)). [CERTS-151](https://myziosk.atlassian.net/browse/CERTS-151) asks for retrieval without adb or FileZilla.
- By design: PayCertify writes an image only after a successful payment (frontend: `Features/PayCertify/Source/PSH/PayCertifyPSH.cpp`, `PSH::SaveReceiptImage`), and the test plans keep only original sale and authorization receipts, one copy each. The file name is per check, so a rerun on the same check overwrites it (inference).
- Fulcrum path: there are no device receipts; use the Ziosk Payment Terminal's View Receipt and Save PNG ([RNFE-1340](https://myziosk.atlassian.net/browse/RNFE-1340), [RNFE-1147](https://myziosk.atlassian.net/browse/RNFE-1147)).
- Z700: writing the file failed on permissions ([CERTS-141](https://myziosk.atlassian.net/browse/CERTS-141)).

**Who to involve.** The tester. The front-end owner of PayCertify. The Ziosk Payment Terminal owner for the Fulcrum path.

**Notes.** Use a fresh check per case, and rename the receipt and log with the case ID straight away (`receipt_check_<n> <case ID>.png`).

## 10. Certification Tests buttons that do nothing

**Symptom.** Original Refund, Last Refund or Card Verify does nothing, and the screen may stay on "Performing Task". The Auth Amnt buttons do not change the displayed amount, and every read uses $10. "Test CLEmv" behaves like a dip, not a tap.

**Where to look.**

- In frontend: `Features/PayCertify/Source/PayCertifyServiceHandler.cpp`. `OnActionOriginalRefund`, `OnActionLastRefund` and `OnActionCardVerify` only log their names. `OnActionAuthAmountDefault`, `OnActionAuthAmountCheck` and `OnActionAuthAmountZero` set `pay.authpaymentamount`; the logcat line is "New Auth Amount".
- `CSettingsManager` logs "Requested setting was not found: pay.authpaymentamount" when the device settings do not define it (frontend: `Core/Platform/Source/Settings/SettingsManager.cpp`; it was under `Core/UI/` in older Core revisions).

**Likely causes.**

- The refund and verify buttons are stubs by design. Real voids and refunds were requested in [FE-13481](https://myziosk.atlassian.net/browse/FE-13481), and the React Native app shows "Not implemented" for the same buttons ([RN Certification Test App](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5883559948)).
- `pay.authpaymentamount` is undefined in the device's settings, so the write goes nowhere.
- "Auth Amnt from Check" was pressed with no check selected, which `OnActionAuthAmountCheck` silently ignores.
- "Test CLEmv" is subscribed to the contact-EMV handler (`HandleTestEmv`), so it injects contact data.

**Who to involve.** The front-end owner of PayCertify, and the tester for workarounds.

**Notes.** Run voids and refunds in the BOH Payment Utility, completions through end-of-day, and MSR credit refunds through AgentTester. Make sure the certification settings define `pay.authpaymentamount`, and select a check before pressing "Auth Amnt from Check". The Amex pre-tap case needs a fixed amount across two checks ([CERTS-152](https://myziosk.atlassian.net/browse/CERTS-152)).
