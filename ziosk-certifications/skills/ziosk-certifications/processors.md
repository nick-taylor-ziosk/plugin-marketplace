# Processor and gateway certification paths

How each processor or gateway path that Ziosk certifies is structured: the transaction route, the phases, the tools, the test-case sources, the evidence each one expects, and typical waits.

Last verified: 2026-10-29 (research); re-checked 2026-11-23

For current status, look it up live (see `live-status.md`). The lifecycle shared by all paths is in `lifecycle.md`, how to run a case on a tablet is in `device-test-execution.md`, and receipt rules are in `emv-and-receipts.md`.

## Paths at a glance

| Path | Route | Ziosk-side middleware | Typical CER page |
|---|---|---|---|
| Fiserv Rapid Connect direct | Tablet, then POS Agent (Rapid Connect gateway), then Datawire Secure Transport, then Fiserv | Windows POS Agent on the back-of-house (BOH) PC | [RZI004 project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449); [Z700 project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5999034392) |
| FreedomPay to Fiserv | Tablet, then POS Agent (FreedomPay gateway), then FreedomPay Freeway, then Fiserv (no Datawire) | Windows POS Agent | [TFP113 project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594) |
| FreedomPay Freeway direct (Fulcrum) | Z600 Pro running rnzapp, then Cloud Agent 2.0, then Fulcrum, then Freeway (a simulator store) | Fulcrum cloud payment service | [Fulcrum live doc](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202); [5. FreedomPay](https://myziosk.atlassian.net/wiki/spaces/CER/pages/4609245221) |
| NCR Connected Payments | Tablet, then POS Agent (`NcrVoyixGateway`), then NCR WebEPS, then a back-end host | Windows POS Agent with the NCR Aloha plugin | [NCR project page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5904072737) |
| WorldPay / Vantiv | Tablet, then POS Agent (Express gateway), then Worldpay Express (formerly Element), then Worldpay | Windows POS Agent | [1. Vantiv (now Worldpay)](https://myziosk.atlassian.net/wiki/spaces/CER/pages/102236232) |
| Chase / Paymentech | Historically through Element; in 2025 through FreedomPay Freeway, then the Chase Tandem host | Windows POS Agent | [3. Chase/Paymentech](https://myziosk.atlassian.net/wiki/spaces/CER/pages/102301818) |
| TSYS, Canada | No completed Ziosk path in the sources | — | None |

## Fiserv Rapid Connect direct over Datawire (RZI00x)

**Path.** The tablet's certification menu sends the payment to the BOH POS Agent. The agent's Rapid Connect gateway builds Fiserv's GMF XML (UMF specification) and sends it over Datawire Secure Transport to the Rapid Connect host. The gateway settings live in `ZioskPlugin.config` on the BOH. Fiserv registers the application as "Ziosk Payment Service 7.0.0", which is an application identifier, not the APK version (inference) ([POS-2327](https://myziosk.atlassian.net/browse/POS-2327)). Restaurant and Retail modes use separate credential sets and different MCCs.

**Phases.** Phase 1 has to finish before EMV starts ([Z700 page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5999034392)).

| Phase | What happens | Result |
|---|---|---|
| 1a. MSR | A development pass in Restaurant and Retail modes against Fiserv's Excel script, then a rerun with certification credentials | Verbal approval (RZI004: 2026-01-08) ([CERTS-51](https://myziosk.atlassian.net/browse/CERTS-51)) |
| 1b. Datawire compliance | Part 1 is Fiserv's compliance form, answered with screenshots and log proof and reviewed by the Secure Transport analyst. Part 2 is a scheduled live test: Datawire deactivates the account, transactions and SRS must fail without automatic retries, and about six MSR sales then alternate between two accounts | "Completion of the Secure Transport Re-Certification Test" letter ([POS-2336](https://myziosk.atlassian.net/browse/POS-2336)); re-issued for TLS 1.3 ([POS-2345](https://myziosk.atlassian.net/browse/POS-2345)) |
| 1c. Timeout reversals (TOR) | Fiserv's test host "holds the line" on designated cases. The agent times out after 35 seconds, sends a TOR, and retries it up to three times | Confirmation, with no letter on the page |
| 1d. TransArmor (Z700) | End-to-end encryption and tokenization check that Fiserv required before it would certify the Z700; not brand testing ([CER weekly 2026-10-06](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5955223621)) | Approval |
| 2a. EMV intake | Intake forms on Fiserv's t3Cert portal, which open ICC Solutions TSE Online: "Client Extra Questions" plus one questionnaire per brand. Upload them as zips; Fiserv QA approves them | Per-brand `.tse` suites released |
| 2b. Open testing | Run every case in the ICC tool, then "Send Results for Validation" per brand | Fiserv feedback sheet, then rounds of reruns |
| 2c. Implementation testing | Per brand: a connectivity test with the analyst, then all cases again, uploaded the same day | — |
| 2d. Validation | Fiserv QA validates every result | EMV certification letter |

**Tools and portals.** Fiserv t3Cert (intake, Project Files, Project Tests). ICC Solutions TSE Online (intake). ICCSimTMat (Fiserv edition), the ICC test tool, with programmable ICCSim chip cards and an OMNIKEY reader; it needs a licensed seat and authenticator sign-in. The Fiserv Rapid Connect portal ("View Sandbox") shows MSR packets. On the BOH: AgentTester runs every MSR credit refund (so POS entry mode 902 is sent), the Payment Utility runs voids and refunds, and end-of-day sends completions. Physical B2 test cards cover some cases. Fiserv's 2024 intake form says new certifications must use ICCSimTMat, so UL BTT and CertPro are not used for Fiserv any more (inference) ([CER CertPro page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/118652962)).

**Test-case sources and formats.**

- MSR script: a Fiserv Excel template with MANDATORY and NON-MANDATORY sheets, 42 columns (about 12 used) and 12-digit Fiserv test case numbers. It has no pass/fail column. The RZI004 script shrank from about 1,042 cases (August 2025) to 226 swipe-only cases ([CERTS-29](https://myziosk.atlassian.net/browse/CERTS-29), [CERTS-51](https://myziosk.atlassian.net/browse/CERTS-51)).
- `TestTransactions_<RZI>.xlsx`: one sample GMF request per test case, machine-generated by Fiserv ([CERTS-28](https://myziosk.atlassian.net/browse/CERTS-28)).
- EMV: per-brand EMVCo L3 packages (`<BRAND>_EMVCoL3_<nn>_<timestamp>.zip`; 01 Amex, 02 Discover, 04 Mastercard, 06 Visa, 90 Client Extra Questions), opened in the ICC tool as projects. Case ID families: `VISA.TC.nnnn[a]`, `M-TIPnn.Test.nn.Scenario.nn[f]`, `MCDnn…`, `COMnn…`, `DGN_DPAS_L3_CT_nnn` and `DGN_DPAS_L3_CL_nnn` (Discover, JCB, UnionPay), `AXP CT-QCnnn`, `AXP CTL-CPTnnn` and `AXP CTL-EPnnn`.
- Ziosk's own per-brand trackers ("RapidConnect EMV <brand>.xlsx"): one sheet per brand, split into contact and contactless sections that state the CVM limit. Status is free text.

**Requirements and quirks.**

- Datawire: the User-Agent must name the registered application; HealthCheck is off; there is no retry on AccessDenied or AuthenticationError; ClientTimeout is 35 seconds. Store-and-forward must be off for the fake-URL test, and only one lab may run a given RZI project at a time ([POS-2336](https://myziosk.atlassian.net/browse/POS-2336), [POS-2345](https://myziosk.atlassian.net/browse/POS-2345)).
- Every credential change (development, certification, open testing, implementation) means editing `ZioskPlugin.config` with the Datawire ID keys blank and restarting the POS Agent to trigger SRS registration. `PaymentGatewayAuthorizationRequestType` selects Sale or Authorization and also needs a restart.
- Fiserv rejects `Track2Data` in a gift TOR (errors RE005 and RE008). Its only offered workaround was to send the embossed account number instead ([POS-2362](https://myziosk.atlassian.net/browse/POS-2362)).
- Fiserv does not support 19-digit PANs (Z700 test plan).
- Visa mandates: SQI (Spend Qualified Indicator, host tag SQ / `SpendQInd`, Visa V-2.13) and Account Funding Source (`AcctFundingSrc`) must be echoed unchanged in voids, completions and settlement. Fiserv runs them as separate scripts or projects ([POS-2325](https://myziosk.atlassian.net/browse/POS-2325), [CERTS-65](https://myziosk.atlassian.net/browse/CERTS-65), [CERTS-135](https://myziosk.atlassian.net/browse/CERTS-135), [CERTS-139](https://myziosk.atlassian.net/browse/CERTS-139)). Under the older GMF v10.02 (RZI003), Account Funding Source in voids hit schema limits.
- PINless debit is a separate, non-brand Fiserv project with its own cards, script, credentials and letter. Fiserv decided on 2025-08-25 that RZI004 would finish without it ([PRI-245](https://myziosk.atlassian.net/browse/PRI-245)).
- Mastercard requires cardholder application selection (M-TIP08 and M-TIP15 "f" cases). In Oct 2026 Mastercard declined a waiver, citing Ziosk's 2017 commitment (MCW_2533), so the cases had to pass ([CER weekly 2026-10-26](https://myziosk.atlassian.net/wiki/spaces/CER/pages/6019776514); [FE-13327](https://myziosk.atlassian.net/browse/FE-13327)).
- Keyed entry is out of scope; merchants keep their own certified POS-EDC for keyed transactions.

**Evidence and how results go back.** For MSR, the tester appends "check #, auth code, STAN, date/time" to each row's Description cell and returns the workbook; Fiserv checks the packets in its portal. For EMV, "Send Results for Validation" uploads each brand to t3, where Project Tests shows Passed, Failed or "Host Log Missing!" for each case. The tester emails the analyst the auth code for each Host Log Missing case, and the full case set also goes under t3 Project Files. Fiserv's feedback workbook has tabs for setup, open-testing and implementation findings, with up to eight rounds of "Client Comment" and "Analyst Comment" columns ([TFP113 page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594)). Ziosk saves receipts and logs per case and opens a Jira bug for every failure.

**Typical waits (2025–2026 examples).**

| Step | Observed |
|---|---|
| Datawire form review | Submitted 2026-01-28, reviewed the next day, letter 2026-02-10 |
| Open testing execution | 6 to 7 working days |
| Fiserv review of open testing | 2026-05-21 to the feedback sheet on 07-27, and a pass on 09-25 (RZI004) |
| Implementation | About one working day per brand, after a connectivity test |
| Test cases and cards from Fiserv | Requested 2026-06-11, escalated 06-18, received about 09-24 ([CERTS-84](https://myziosk.atlassian.net/browse/CERTS-84)) |

## FreedomPay to Fiserv (TFP113)

**Path.** Tablet, then BOH POS Agent with `PaymentGatewayType=FreedomPay`, then FreedomPay Freeway XML, then Fiserv's Nashville front end, with no Datawire. EMV data travels as base64 TLV in `chipData` ([TFP113 page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594); [POS-2461](https://myziosk.atlassian.net/browse/POS-2461)). The device uses the FreedomPay encryption profiles (`freedompay_tdes_dukpt` for EMV, `freedompay_legacy_test_2024` for MSR).

**Phases.** These are Fiserv's EMV phases (intake on t3, open testing, feedback rounds, implementation, validation, letter), with two FreedomPay-specific steps. First, a connectivity check: in July 2026 Freeway approved transactions that Fiserv declined, and a FreedomPay and Fiserv configuration meeting fixed it ([CERTS-96](https://myziosk.atlassian.net/browse/CERTS-96)). Second, a live MSR regression with a TOR test scheduled by Fiserv ([CERTS-66](https://myziosk.atlassian.net/browse/CERTS-66)).

**Why a kernel re-certification.** Brand L3 approval is tied to the terminal's declared L1/L2 approvals and configuration. A new payment kernel in a BSP, or expiring LOAs, therefore means a new L3 on each acquirer path (inference) ([CERTS-66](https://myziosk.atlassian.net/browse/CERTS-66), [PRI-469](https://myziosk.atlassian.net/browse/PRI-469)). The same TFP113 identifier was used for the 2024 Z600 run ([QA-4651](https://myziosk.atlassian.net/browse/QA-4651)).

**Tools.** The same Fiserv chain as Rapid Connect direct (t3Cert, TSE Online, ICCSimTMat), plus the Freeway specification and FreedomPay's Integration Support desk for escalations.

**Quirks.**

- The POS Agent applies a FreedomPay-only EMV tag allowlist (`supportedTags` in `GetDataFromTagStream`; Agent: `Common/ZioskCardManager/ZioskCardManager/ZioskMagneticCard.cs`), added for Chase in [POS-2265](https://myziosk.atlassian.net/browse/POS-2265). Tags missing from it never reach Freeway: 9F53 ([POS-2461](https://myziosk.atlassian.net/browse/POS-2461)) and 9F7C ([POS-2510](https://myziosk.atlassian.net/browse/POS-2510)).
- Freeway itself may not forward a tag to Fiserv. 9F7C for VISA.TC.2117 needed a FreedomPay change in Oct 2026 ([POS-2510](https://myziosk.atlassian.net/browse/POS-2510)).
- Freeway hard-declined 19-digit PANs to Nashville, and Fiserv's trace once showed four reversals for one agent TOR ([POS-2540](https://myziosk.atlassian.net/browse/POS-2540)).
- FreedomPay TDES format: start and end sentinels on tracks 1 and 2, an LRC after the end sentinel, null byte stuffing, and the pre-encryption track lengths ([FreedomPay L3 TDES page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/3248390149); [XCHENG-557](https://myziosk.atlassian.net/browse/XCHENG-557)). On the device these map to the `enable_lrc` flag in `emv_rkiconfig.json` and to `disable_base64`, which makes the kernel return raw encrypted tags instead of base64 for FreedomPay (ziosk-payment-service: `Core/MsrInterface/Source/Msr/MsrSettings.hpp`). The Fiserv DUKPT profile sets `enable_track_sentinels`.
- Some agent fixes are deliberately FreedomPay-only, so a pass on one path does not prove the other.
- The intake answers decide which cases Fiserv issues. A form that declared Amex Expresspay produced `AXP CTL-EPnnn` cases instead of pre-tap ones, which meant rerunning Amex ([CER weekly 2026-10-26](https://myziosk.atlassian.net/wiki/spaces/CER/pages/6019776514)).

**Evidence.** As for Fiserv EMV, plus a "FreedomPay Ziosk Z600 EMV cert - PR######## – <symptom>" POS bug for each failing case, carrying the case, the expected and actual tag, a packet snippet, versions and repro steps. The fix loop is: a POS Agent feature release (`ZioskAgent_105.18.5.x`) attached to the bug, installed on the lab BOH, then the case is rerun.

**Waits (2026).** Intake took about five weeks (submitted 06-08, approved 07-15). Open testing ran 07-21 to 08-03. Waivers and disputes took 2 to 6 weeks each.

## FreedomPay Freeway direct for Fulcrum / Cloud Agent (CER-####)

**Path.** A check opened in a Toast front-of-house emulator is paid on a Z600 Pro through the normal rnzapp guest flow (PAY NOW, PAY IN FULL, PROCEED TO PAY, card, tip 0.00, PAY), not the PayCertify menu (inference). Cloud Agent 2.0 passes it to Fulcrum, which sends a Freeway SOAP `Submit` to a FreedomPay simulator store ([Fulcrum live doc](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202)). FreedomPay issues one credential set per "store processor": Simulator, Fiserv and Chase ([CERTS-72](https://myziosk.atlassian.net/browse/CERTS-72)).

**Phases.** FreedomPay certifies the gateway integration first; only after that can a processor project open ([PRI-154](https://myziosk.atlassian.net/browse/PRI-154)).

1. Scope and contract. Agree which transactions and entry methods are needed; FreedomPay then generates the script. Contract approvals took 6 to 8 months and a PCI SSS report has a 30-business-day SLA (PRI-154, Feb 2026).
2. FreedomPay delivers the per-project "Direct To Freeway Cert template" for a CER-#### ticket.
3. Script runs against the simulator. Declines and host behaviors come from trigger amounts and FreedomPay test cards.
4. Review rounds by email, with FreedomPay answering in the workbook's Feedback column.
5. A dry run, then a live run witnessed by FreedomPay, which captures every packet and receipt.
6. The certification letter (CER-3454 in Sep 2026). It certifies the gateway integration ("Direct to Device"), not card-brand L3 or a processor (inference).

**Tools.** The Ziosk Payment Terminal (also called the Ziosk Payment Utility), a Windows tool on Fulcrum's ListPayments API: void, refund, View Trace, EMV tags, View Receipt and Save PNG, and gift balance. The Toast BOH sandbox and FOH emulator. FileZilla for device settings.

**Test-case sources.** FreedomPay's generic Test Case Index (366 cases in 67 sections, each with a reference request/response packet and FreedomPay decision and reason codes) and the per-project template (sheets: Title Page, Servers and MerchantIDs, Test Cards, Transaction Test Cases; columns include SOAP Request, SOAP Response, Request ID and Feedback). Ziosk runs the in-scope subset and marks the rest "not supported".

**Quirks.** FreedomPay asked for the PAN masked to the last four digits on receipts and for an L3 item `taxAmount` above zero; Ziosk does not support L3 data. The gateway reviewer's receipt rules differ from the card brands' rules ([FUL-116](https://myziosk.atlassian.net/browse/FUL-116), [FUL-127](https://myziosk.atlassian.net/browse/FUL-127)). Ziosk cannot force a TOR on its own: it needs FreedomPay to hold the line, and Fulcrum's 60-second window had to be raised to 75 seconds to separate the TOR case from the slow-approval case ([FUL-141](https://myziosk.atlassian.net/browse/FUL-141)). The tablet produces no receipts on this path ([RNFE-1147](https://myziosk.atlassian.net/browse/RNFE-1147)). zminiconfig must match the BSP ([RNFE-1472](https://myziosk.atlassian.net/browse/RNFE-1472)).

**Evidence.** For each row, request and response traces with the request ID are pasted into the workbook. A Word document per test holds the packet, the EMV tag table and the receipt PNGs. Everything goes by email, then the witnessed live run.

**Wait (2026).** Script delivered 04-02, letter dated 09-25: about six months, mostly spent on product defects that certification exposed ([CERTS-54](https://myziosk.atlassian.net/browse/CERTS-54)).

## NCR Connected Payments

**Path.** Tablet (PayCertify menu) against an Aloha check, then the POS Agent's `NcrVoyixGateway` (Agent: `Common/ZioskPaymentAuthorization/ZioskPaymentAuthorization/NcrVoyixGateway/`, developed under [POS-2377](https://myziosk.atlassian.net/browse/POS-2377)), then NCR Voyix WebEPS v1.4, then a back-end host. The host is probably Worldpay (Vantiv/Fifth Third), judging by the Vantiv-branded intake form (inference). Each Agent instance is one NCR "registered device"; NCR does not see the tablets.

**Phases.**

1. Onboarding: NCR's integration package, then a test-environment review of sample calls that sets the format requirements.
2. Initial testing with NCR's integration contact, using Ziosk's physical MSR and EMV cards; results by email; a letter from that contact.
3. Intake: the ICC Data Collection Form (Vantiv variant).
4. Pre-certification in Ziosk's lab with NCR's UL BTT `.tpp` plans, received by email.
5. Formal card-brand certification on site at NCR: Ziosk ships a configured device and an Aloha lab is set up at NCR. NCR runs the cases in its own network, which allows no outside access.
6. NCR's certification letter.

**Requirements** (NCR test-environment review, June 2026; [POS-2377](https://myziosk.atlassian.net/browse/POS-2377)).

- Track 1, a 0x1C separator, and Track 2, encrypted together as one TDES block. The separator must be inserted before encryption by the reader ([XCHENG-648](https://myziosk.atlassian.net/browse/XCHENG-648) firmware; [FE-13974](https://myziosk.atlassian.net/browse/FE-13974) payment-service profile `ncr_voyix_tdes_dukpt` with `enable_track_separator`).
- `EncryptedValue` in Base64, not hex. The full 20-hex-character KSN, because a partial one is rejected. A Ziosk-specific NCR test key injected by IDTech.
- EMV tags in `DataElements`, including 9F6E and 9F66 for the relevant brands ([POS-2554](https://myziosk.atlassian.net/browse/POS-2554), [POS-2553](https://myziosk.atlassian.net/browse/POS-2553)).
- Contactless entry mode `EMVToContactless`. Voids use `ReverseTransaction`.
- Receipt fields mapped from the response: AuthorizationCode, AuditId (TRN ID), the RetrievalReferenceNumber, NET and MODE, a TID and masking agreed with NCR ([POS-2516](https://myziosk.atlassian.net/browse/POS-2516)).
- Signing: HMAC-SHA256 with the client API key and secret only for `RegisterMobileDevice`; RSA-SHA256 with the device key pair for every call after registration (`NcrVoyixRestClient`).

**Tools.** UL BTT for `.tpp` plans. `NcrVoyixForceTimeoutReversalMode` (Off, Arrived, NotArrived) simulates TOR. The BOH Ziosk Payment Utility (`AgentRefundUtility`) handles voids. Agent log blocks between `[NcrVoyixRestClient] === Outgoing Request ===` and `=== Incoming Response ===`, plus the daily PaymentEvents XML, are the packet evidence.

**Quirks.** NCR adjusted its plans instead of issuing waivers once told that Ziosk has no manual application selection and does not collect signatures ([CER weekly 2026-10-19](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5994479627)). The plugin request type must be 1 (Sale). On-site work runs into NCR's network change freezes ([CER weekly 2026-10-26](https://myziosk.atlassian.net/wiki/spaces/CER/pages/6019776514)). NCR staff may operate the device, so receipts must be retrievable without adb or FileZilla ([CERTS-151](https://myziosk.atlassian.net/browse/CERTS-151)).

**Waits (2026).** Initial testing took about four weeks: the first transactions ran 08-27, and everything except MSR was complete on 09-24. Intake approval took more than five weeks after submission on 09-23 ([CERTS-68](https://myziosk.atlassian.net/browse/CERTS-68)).

## WorldPay / Vantiv

**Historical path.** The POS Agent's Express gateway (`PaymentGatewayType=Express`, `ExpressAllowEncryptedEMV=true`), then Element Express (now Worldpay Express, inference), then Worldpay. Certified for zPay (2017), the Z500 (2018) and the Z600 (2022–2023; [CERTS-11](https://myziosk.atlassian.net/browse/CERTS-11), [CERTS-12](https://myziosk.atlassian.net/browse/CERTS-12)). The Z600 used a 3DES DUKPT encrypted-EMV format that reuses the MSR key ([CERTS-13](https://myziosk.atlassian.net/browse/CERTS-13), [CERTS-20](https://myziosk.atlassian.net/browse/CERTS-20); [Express Gateway Payments](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=4915363856)).

**Tool: ICC Hosted VIABLE** ("Vantiv In A Box Leveraging EMV"), with a soft licence from the ICC helpdesk. There is one project per brand: Visa ADVT, Amex and Discover import an ICC test list, and Mastercard M-TIP imports a `.tsez`. An optional Open Testing project comes first, then per-brand Validation Testing; only failed suites are revalidated. When all pass, a one-week certification window opens with a Certification Number. Results go through Tools, then Send Results for Validation (a confirmation email is expected within 10 minutes), or by manual upload of the results zip to ICC ([Hosted VIABLE Kit](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177614), [Hosted VIABLE Projects](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177613), [Upload results to ICC](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177615)). The Express certification endpoint relays to Hosted VIABLE as the host simulator (inference) ([CERTS-25](https://myziosk.atlassian.net/browse/CERTS-25)). Intake used Vantiv's ICC Data Collection Form.

**2026 kernel certification (what is durable).** The scope is Z600 and Z600 Pro on the new 8.0.9.x BSP kernels, through the WorldPay gateway to WorldPay, TSYS and Chase ([CERTS-70](https://myziosk.atlassian.net/browse/CERTS-70), [PRI-470](https://myziosk.atlassian.net/browse/PRI-470)). The Z700 MVP excludes Worldpay and RSA ([Z700 Remaining Work](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5593169921)). No source mentions triPOS. Separate Worldpay legs exist under NCR Connected Payments and Fulcrum/ToastPay. Unknown: whether 2026 runs use Hosted VIABLE, and whether these Worldpay legs share one Worldpay relationship.

## Chase / Paymentech

- **Historical (Z500, 2018–2021).** UL Brand Test Tool ("Collis"), one project per brand: Visa ADVT, Amex AEIPS, Mastercard M-TIP and Discover's acquirer build. Paperwork: Chase's Tandem terminal profile questionnaire and per-brand configuration sheets. The path ended in a "Direct to Tandem EMV" letter ([UL BTT page](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177612); [BTT projects](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177611)).
- **2025 AgentNOW via FreedomPay** ([CERTS-31](https://myziosk.atlassian.net/browse/CERTS-31)). Per-brand BTT `.tpp` projects plus agreed device configuration forms (DCFs). Results went back as the `.tpp` files with execution results, plus receipts that identify each test case, "by encrypted email or via SCD Portal". FreedomPay confirmed ChaseNet routing from a test Visa request ID.
- **Chase LOAs.** On 2025-11-14 Chase issued an LOA for Visa (with ChaseNet) and Amex, EMV contact and contactless. Mastercard and Discover/JCB/UnionPay were dropped to meet a customer timeline ([PRI-320](https://myziosk.atlassian.net/browse/PRI-320)).
- A `.tpp` is a ZIP-based UL BTT project archive: import, run, then export with the results.

## TSYS and Canada

- **TSYS.** Historically "on hold" or "TBD" behind Element ([zPay certifications](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177587), [Z500 certifications](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177597)). [CERTS-15](https://myziosk.atlassian.net/browse/CERTS-15) was closed without evidence, so TSYS through Express was probably never completed (inference).
- **Canada.** Interac certification needs bilingual support on the device. Whether that covers the whole guest experience or only payment is undecided, and Quebec may need French first ([PRI-489](https://myziosk.atlassian.net/browse/PRI-489)). Canada needs Interac and PIN debit ([Shift4 discovery](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5575278599)), and Chip and PIN development is tracked apart from certification ([PRI-492](https://myziosk.atlassian.net/browse/PRI-492)). A 2021 Z600 Interac certification was put on hold ([XCHENG-294](https://myziosk.atlassian.net/browse/XCHENG-294)). The current US Z700 plan declares no PIN, no debit and no on-device prompting, so Interac needs capabilities that plan rules out (inference). Unknown: the Canadian processor; Global Payments via Shift4 and Fiserv Rapid Connect are both mentioned.

## Evidence each processor expects

| Path | Submitted | Channel | Final artifact |
|---|---|---|---|
| Fiserv MSR | Fiserv script with check #, auth code, STAN, date/time per row; packets visible in the Rapid Connect portal | Workbook returned to the analyst (email, inference) | Verbal approval |
| Fiserv Datawire | Compliance form with screenshot and log proofs; live deactivation test | Form, then a scheduled call | Secure Transport letter |
| Fiserv EMV (direct or via FreedomPay) | ICC results per brand; auth codes for Host Log Missing cases; answers in the feedback sheet | t3 "Send Results for Validation", Project Files, email | EMV certification letter |
| FreedomPay Freeway (CER-####) | Workbook with SOAP request, response and request ID; a Word document per test with tags and receipts | Email, then a witnessed live run | CER certification letter |
| NCR Connected Payments | Phase 1 results and receipts checked against agent logs; phase 2 run by NCR | Email and meetings; NCR on site | Contact's letter, then NCR's letter |
| Chase via UL BTT | `.tpp` files with execution results; receipts labelled per test case | Encrypted email or the SCD Portal | Chase LOA |
| Worldpay via Hosted VIABLE | Per-brand VIABLE results with receipt images labelled by test name | Send Results for Validation, or the ICC uploads portal | Vantiv/Worldpay letter and brand LOAs |

## Identifiers

- **RZI###** is a Fiserv Rapid Connect solution identifier (TPP ID) for one of Ziosk's direct integrations. Each RZI has its own GMF version and intake profile, and cases or projects under one RZI do not carry over to another (for example, RZI003 work redone under RZI004).
- **TFP###** is Fiserv's identifier for a gateway solution that reaches Fiserv through a third party, here FreedomPay (inference). It is reused across years.
- **PR########** (older form **PRJ-######**) is a Fiserv project number for one certification effort under an RZI or TFP identifier. The two digits after "PR" appear to be the year (inference). Fiserv's feedback sheets and Ziosk's bug titles carry it.
- **CER-####** is a FreedomPay certification ticket, one per certification, with its own template workbook and letter. FreedomPay also uses **IS-#####** service-desk tickets for integration projects and escalations.
- **CERTS-###** is Ziosk's Jira project for certification work. CER is the Confluence space. Neither is a processor identifier.
- Merchant, terminal, store, lane, device and Datawire IDs belong to credential sets. Do not copy them into notes, tickets or chat.
