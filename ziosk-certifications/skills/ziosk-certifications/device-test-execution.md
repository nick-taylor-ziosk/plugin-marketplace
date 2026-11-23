# Running certification test cases on a Ziosk tablet

How a payment-certification test case runs on a Z600, from lab setup to evidence, and what the on-device test UI does.

Last verified: 2026-10-29 (research); code references re-checked 2026-11-23

Code is cited as `<repo>: <path>` plus the symbol name. Line numbers were checked on 2026-11-23 against each repo's
`origin/master`. `Core/` paths were checked in the local Core checkout, and ZPS `Core/` paths at ZPS master's Core
pointer. "ZPS" means the `ziosk-payment-service` repo. "(inference)" marks a conclusion that no source states outright.

## 1. Who does what

| Step | Component | What happens |
|---|---|---|
| Read the card | zapp, PayCertify | The test layout calls the PayCertify service handler, which starts a payment session with three cert plugins (EMV contact, contactless, MSR swipe) that subclass the production plugins |
| | Bridge | The plugins reach the payment service (`com.ttm.ziosk.payment`, built as StingPaymentService) through `JniPaymentManager` and Android Messenger IPC |
| | Payment service on the Z600 | Drives the Xcheng EMV kernel, which ships in the BSP firmware, in Quick Chip mode. It answers the kernel's online request with a denial, so the card declines locally, and returns the chip data (EMV tags) and encrypted card data to zapp |
| Pay the check | PayCertify | Pays the selected POS check through the back-office POS Agent's REST API over HTTP |
| Authorize | POS Agent (BOH PC) | Its gateway plugin authorizes with the processor's test host, directly or through a gateway, and its POS plugin applies the payment to the check |

No processor code runs on the device. Processor behavior lives in the POS Agent's gateway plugin (see processors.md).

Code: frontend: `ServiceHandlers/Source/FrontendServiceFactory.cpp:110` (`PayCertify` registered in every zapp build, with
no setting or flag gating it); frontend: `Features/PayCertify/Source/PSH/PayCertifyPSH.cpp:62` (`PSH::MakePlugins`);
frontend: `Core/ServiceInterfaces/PaymentServiceInterface/src/main/java/com/ttm/paymentserviceinterface/JniPaymentManager.java`
(`JniPaymentManager`); ZPS: `ZMiniUtil/src/main/java/com/ttm/zminiutil/ZMiniEmv.java:274-307`
(`onRequestOnlineProcess`, "Quickchip - online response is Denial").

## 2. Lab and back-office setup

- **POS lab.** A reserved pair of Windows PCs that stands in for a restaurant: a BOH PC running the POS back office and
  the Ziosk POS Agent, and a FOH PC where checks are opened. Testers need a lab that can open checks at arbitrary amounts.
  Aloha and DASH labs have been used; only Aloha prints the receipt disclaimer and the copy lines.
- **POS Agent gateway configuration.** Two files on the BOH, `ZioskPOSAgentService.exe.config` (`PaymentGatewayType`,
  `PaymentGatewayMode`) and `ZioskPlugin.config` (gateway credentials, `PaymentGatewayAuthorizationRequestType`). They are
  edited by hand and the agent is restarted (plus CtlSvr in Aloha labs) at every phase change, because processors
  issue a credential set per phase and merchant mode. Never copy values. Request-type meanings are in processors.md.
- **Datawire registration (Fiserv Rapid Connect).** Leave the Datawire ID keys blank in `ZioskPlugin.config` and restart
  the agent. The restart triggers self-registration (SRS), and the new IDs appear encrypted on the agent's
  `/pos/agent/settings` page. Run one lab per credential set at a time: two labs registering the same credentials
  broke Datawire.
- **Cards.** Physical brand test cards (for example B2, JCB, UnionPay, Amex, fallback and empty-candidate-list cards),
  or ICC Solutions' ICCSimTMat driving a programmable ICCSim card through an OMNIKEY reader. Cards are scarce; plan around them.
- **Who sets it up.** The QA analyst configures the agent, device and lab and runs every case. The Certifications
  Project Manager handles processor intake. A CMS administrator maps the certification site. The BSP engineer owns
  kernel configuration and key injection, with IDTech. The POS Agent team ships agent feature releases, and the lab
  team owns the machines. Names are in people-and-roles.md.

Sources: RZI004 test plan on [CER 5054824449](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449);
TFP113 test plan on [CER 5591662594](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594); NCR test plan on
[CER 5904072737](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5904072737); Z700 page
[CER 5999034392](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5999034392);
[POS-2388](https://myziosk.atlassian.net/browse/POS-2388).

## 3. Preparing the device

1. **Use the certification's frozen baseline.** When a certification starts, it fixes a baseline of BSP, zapp, payment
   service, `zminiconfig.json`, POS Agent and CMS site, and "the baseline does not change until we require fixes"
   ([CERTS-147](https://myziosk.atlassian.net/browse/CERTS-147)). Each certification records its own baseline (for
   example [CERTS-149](https://myziosk.atlassian.net/browse/CERTS-149)). Never assume versions; read live-status.md and
   the baseline issue.
2. **Get the builds.** BSPs come from `\\fs1\Releases\BSP\...` (approved builds under `\\fs1\Releases\BSP\_Approved\...`),
   zapp and the payment service from `\\fs1\Releases\FrontEnd\...`, and the POS Agent from
   `\\fs1\Releases\POSIntegration\ZioskAgent\...` or Azure DevOps published build artifacts. Agent fix builds come as zips
   attached to the Jira bug. The payment service is side-loaded with adb.
3. **Upload the configuration files.** `zminiconfig.json` goes to `/data/ziosk/content/zPay/`, `emv_rkiconfig.json` and
   `msr_rkiconfig.json` to `/data/ziosk/content/Common/PaymentConfigs/`, `Settings_Global.xml` to
   `/data/ziosk/settings/`, and `Settings_Developer.xml` to `/data/ziosk/` (NCR test plan). The kernel configuration must
   match the BSP ([RNFE-1472](https://myziosk.atlassian.net/browse/RNFE-1472)).
4. **Assign the CMS site.** The certification menu is pure content. Assigning the tablet to Root > TTM > Certifications
   > Payment Certifications > TTMPAYCERT 1 delivers it ([CERTS-132](https://myziosk.atlassian.net/browse/CERTS-132)).
   Groups below the site separate device types (Dining_Zmini for the Z600, Dining_ZEdge for the Z700).
5. **Point zapp at the lab agent.** `Settings_Developer.xml` loads after `Settings_Global.xml` and overrides it.
   `dev.posaddressoverride` wins over `global.posaddress` when zapp builds the POS Agent URL. The lab copies also carry
   the encryption profile settings (section 5).
6. **Set the table.** PayCertify lists only checks on the tablet's table (`global.table`). On a Z600, double-tap the table
   number, swipe the "4.2" unlock card, enter the password, change the table and restart. The alternative is editing
   `Settings_Developer.xml` ([POS-2472](https://myziosk.atlassian.net/browse/POS-2472);
   [CERTS-153](https://myziosk.atlassian.net/browse/CERTS-153) asks for a config menu).

Code: frontend: `Core/Platform/Source/Settings/SettingsManager.cpp:71-89` (`CSettingsManager::LoadGlobalDefaults`);
frontend: `Core/WebServices/Source/POSAgent/PosAgentWebService.cpp:41-51` (`PosAgentWebService::GetPosAddress`). As
of 2026-11-23, an unmerged frontend branch for CERTS-153 adds `LoadConfig`, `SavePosAddress` and `Reboot` actions to
PayCertify; check master before relying on them.

**The 2023 device-prep page.** "Z600 Device Preparation for Encrypted EMV Certification"
([CER 2807660558](https://myziosk.atlassian.net/wiki/spaces/CER/pages/2807660558)) unlocks the bootloader, patches the
Xcheng SDK into `/system`, and syncs a DMS CERT group. It is probably obsolete (inference). That DUKPT support was later
built into the BSP ([CER 3248390149](https://myziosk.atlassian.net/wiki/spaces/CER/pages/3248390149)), content now comes
from the CMS site, encryption is selected through the RKI config profiles, and unlocking wipes `/data/ziosk`. The
current procedure lives only in each project's test plan.

## 4. The Certification Tests menu

**Recognize it.** The home form is titled "Stingray Test DUI" and shows device IP, DMS and POS addresses, group, and
"Payment Mode". Its Certification Tests button opens the PayCertify forms. The layout is built from the LayoutComposer
project ZMiniTestUI, which lives in SVN, not the frontend repo, and DynamicUI always loads it from
`/data/ziosk/content/dynamicui/gui3D/Layout.xml`. Other buttons (Camera, VLC, LED Tests, PAY, Force PATT) are not
certification steps.

**Flow.** FormCertTests (choose an auth amount, refresh checks) > FormCertCheckSelect (pick a check) >
FormCertSwipeScreen (arm the read, choose a task) > FormCertDoTask (run the task and show `CertResultInfo`; leaving it
ends the card session). Every button sends the service handler `PayCertify` with an `Action` value.

Code below is in frontend: `Features/PayCertify/Source/PayCertifyServiceHandler.cpp` (shown as SH) and
`Features/PayCertify/Source/PSH/PayCertifyPSH.cpp` (shown as PSH).

| Form: button | Action | What the code does | Code |
|---|---|---|---|
| FormCertTests: on show | `Start` | Builds `CertCheckTable` from cached checks and turns off automatic check refresh | SH:179 `OnActionStart`, SH:385 `FillFullCheckTable` |
| FrmHome: on show | `Stop` | Turns automatic check refresh back on | SH:192 `OnActionStop` |
| Update Check Data | `UpdateChecks` | Drops closed checks and fetches the table's checks from the POS Agent. New checks appear only after this | SH:311 `OnActionUpdateChecks` |
| Select First Check / Pick Check | Layout only | Sets `CertCheckNumber`; the handler looks up sub-check 0 | SH `GetActiveCheck` |
| Auth Amnt $10 / from check / $0 | `AuthAmountDefault` / `AuthAmountCheck` / `AuthAmountZero` | Writes `pay.authpaymentamount` in memory. "From check" uses the remaining total and does nothing if no check is selected | SH:350, SH:360, SH:340 |
| Start Card Read | `StartCardRead` | Starts a session with all three plugins; EMV and contactless send `GET_TRACK_DATA` with the auth amount. Shows the fallback counter "n / 3" | SH:203 `OnActionStartCardRead`; PSH:73 `StartReadCard`, PSH:129 `CardReadFinish` |
| Make Payment | `MakePayment` | Requires a selected check ("No Valid Check Provided!"). Pays the check's `Total()` through the plugin that read the card, shows the agent status, and saves the receipt image on success | SH:237 `OnActionMakePayment`; PSH:219, PSH:259 `HandlePaySuccess` |
| Pay By Amount | `PayByAmount` | Amount entered in cents and divided by 100; $0 allowed; then the Make Payment path (a check is still required) | SH:257 `OnActionPayByAmount` |
| Original Refund / Last Refund / Card Verify | `OriginalRefund` / `LastRefund` / `CardVerify` | Stubs: log the function name only, never complete | SH:271, SH:279, SH:303 |
| Balance Inquiry | `BalanceInquiry` | SOAP `AuthorizeTransaction` (credit balance inquiry) to the agent on port 7726, not the REST API | SH:287 `OnActionBalanceInquiry`, SH:480 `HandleAuthResponse` |
| Use Retries / No Retries | `EnableRetries` / `DisableRetries` | Sets PayCertify's payment web service retry count to `Global.REST.RetryCount` or 0 ("For Timeout-Reversal (TOR) tests") | SH:322, SH:331; PSH:174, PSH:181-187 |
| Signature in Receipt / No Sig in Receipt | Layout sets `GlobalZ CertReceiptSig` | Only adds `autosignature.png` to the saved image; nothing changes in what goes to the host (inference) | PSH:360 `SaveReceiptImage`, PSH:376-382 |
| Test Swipe | DUI message `CertifyTestSwipe` | Injects a canned TransArmor swipe while a read is armed | SH:416 `HandleTestSwipe` |
| Test CLEmv | DUI message `CertifyTestCLEmv` | Injects canned **contact** EMV data, not contactless (see below) | SH:208-210; SH:528 `HandleTestEmv` |
| FormCertDoTask: leave (Back To Start) | `StopCardRead` | Ends the session; the EMV plugin sends a cleanup completion if a POS EMV payment was left open | SH:216 `OnActionStopCardRead`; PSH:103 `StopReadCard` |

Details that trip testers up:

- **Stubs.** For voids, refunds and card verification, use the BOH tools (section 6). Requirements for an on-device
  version were missing in [FE-13481](https://myziosk.atlassian.net/browse/FE-13481).
- **Test Swipe and Test CLEmv.** The `CertifyTestCLEMV` subscription is wired to `HandleTestEmv` (contact). The real
  contactless handler `HandleTestCLEmv` (SH:455) is dead code, and `StopCardRead` disconnects the wrong handler (SH:220),
  so Test CLEmv probably stays wired after a read ends (inference). Neither button counts as evidence: TransArmor
  certification needs a live swipe ([CERTS-141](https://myziosk.atlassian.net/browse/CERTS-141)). The canned blobs
  embed UAT test-card data; flag them in PCI reviews.
- **Retries.** No Retries affects only the EMV initiate and complete calls and QuickPay. Swipe and contactless-MSD
  retries use another web-service instance (inference). Pressing either button during a pending read may swallow
  the read's completion (inference).
- **Signature toggle.** The read panel forces the flag back to true each time it opens (layout), so press No Sig in
  Receipt after every Start Card Read when the case says "no signature" ([FE-10857](https://myziosk.atlassian.net/browse/FE-10857)).
- **Check selection.** The list shows the remaining total (SH:398), but payment uses `Total()` (PSH:219). On a partly
  paid check the two can differ (inference).
- **Auth-amount buttons.** If the device's settings do not define `pay.authpaymentamount`, `CSettingsManager::Set`
  writes to a placeholder and logs "Requested setting was not found", so the buttons do nothing and reads stay at $10.
  Code: frontend: `Core/Platform/Source/Settings/SettingsManager.cpp:250-273, 370-379` (`operator[]`, `Set`).
  An amount set by a button outlives its check until reboot, which the Amex pre-tap workaround relies on
  ([CERTS-152](https://myziosk.atlassian.net/browse/CERTS-152)).

## 5. Configs and settings that matter

| File or setting | Purpose | Selected by | Notes |
|---|---|---|---|
| `content/Common/PaymentConfigs/emv_rkiconfig.json` | EMV encryption profiles. `key_mode` is `Rsa` (TransArmor RSA key written to the reader) or `DukptMsr` (reuse the MSR DUKPT key). Format flags: `enable_track_sentinels`, `enable_lrc`, `enable_track_separator` / `track_separator` | `emv.rkisetting`, an exact name match | Empty or misspelled means no EMV profile, no EMV RKI and EMV left unencrypted at boot. ZPS: `ZPayUtilities/Source/EmvRKIConfig/EmvRKIConfig.cpp:206-235` (`EmvRkiConfigLoader::LoadConfiguration`) |
| `content/Common/PaymentConfigs/msr_rkiconfig.json` | MSR RKI profiles: `desired_key`, `gateway` (a label), `encryption_scheme` (`Legacy` or `TransArmor`), `rki_server` | `global.msr.configuration` | If the file or setting is missing, it falls back to the legacy `global.msr.desiredkey` and `global.msr.rkiserver`. RKI runs only when `global.msr.allowupgrade` is true. ZPS: `Core/MsrInterface/Source/Msr/Configuration/MsrHeadConfiguration.cpp:158-192` (`MsrHeadConfiguration::LoadConfiguration`) |
| `content/zPay/zminiconfig.json` | Xcheng kernel configuration: terminal tags, per-brand kernel settings, AIDs with limits, CAPKs | Fixed path, no selector | `Version` empty or starting `1.0.0` is parsed as the original Ziosk format; anything else as the Xcheng format, which needs `Version`, `ReleaseVersion`, `ReleaseTarget`, `Terminal` and `DRL` or nothing loads. Contains merchant identifiers; never copy them. ZPS: `ZMiniPayService/Source/Interface/ZMiniInterfaceJni.cpp:123`; `ZMiniUtil/src/main/java/com/ttm/zminiutil/ZMiniConfigure.java:356-383` (`Load`); `ZMiniConfigureXC.java:792` (`read`) |
| `zPay.PaymentModes` | Which plugins run and which capability zapp advertises: 0 swipe only, 1 contactless MSD, 2 contact EMV, 3 all (contactless EMV) | zApp settings resource | Shown on the test home form. frontend: `Services/Source/Payment/PaymentStructures/Detail/PaymentCapability.cpp:23-55` (`DeterminePaymentCapability`) |
| `pay.authpaymentamount` | Auth (provisional) amount, EMV tag 9F02, sent with each read. Default 10.0 | Auth Amnt buttons (in memory); settings files | Must exist in settings for the buttons to work (section 4). frontend: `ServiceHandlers/Source/Payment/ZPay/ZPayPaymentPlugin.cpp:80` (`GetAuthPaymentAmount`) |
| `dev.pay.transactiontype` | EMV transaction type: 0 goods (default), 1 inquiry, 2 return | Settings files only; no button sets it | Read by the payment service, not zapp; no known procedure uses it (inference). ZPS: `ZMiniInterfaceJni.cpp:132`, `ZMiniInterfaceJni.hpp:25-30` ([XCHENG-387](https://myziosk.atlassian.net/browse/XCHENG-387)) |
| `zpay.allowfallback` | Allows a swipe after the chip fails | `Settings_Global.xml` | Must be true for fallback cases. frontend: `ServiceHandlers/Source/Payment/PaymentServiceHandler.cpp:86`; `ServiceHandlers/Source/Payment/EMV/EmvPaymentPlugin.cpp:57` |
| `Dev.Core.EnableDeveloperLogs` | Runtime gate for `DEVLOG` lines, which are compiled into every build | `Settings_Developer.xml` | PCI risk: when on, logs can print cardholder name, expiry and track data. The repo template turns it on, so check lab copies. frontend: `Core/Platform/Source/Logs/DeveloperLogs.hpp:47`; `Core/UI/Settings/Settings_Developer.xml:6` |
| `global.demomode` | When true, no HTTP goes out and canned agent responses are served | `Settings_Global.xml` | Must be false for live runs (inference). frontend: `Core/WebServices/Source/WebService.cpp:77` |

Credential-bearing settings (`global.msr.desiredkey`, `global.msr.magensa.*`, `dev.posaddressoverride` and the identifiers in
`zminiconfig.json`): record that they are present, never their values.

## 6. Running one test case

Before a session, confirm three things: the agent has the phase's credential set and request type, the tablet is on
the baseline, and the tablet's table matches the check's table.

**EMV contact or contactless (ICC tool)**
1. In the ICC tool, select the case, choose "ICCSim Chip Cards" with the OMNIKEY reader, and run it. For physical-card
   cases, take the card from the set.
2. On the FOH, open a check for the case amount on the tablet's table.
3. On the tablet, press Certification Tests, Update Check Data, and Pick Check, then choose the check.
4. Set the auth amount. Leave $10 for contact cases and for contactless cases below the brand's CVM limit. Above the
   limit, press Auth Amnt from Check and wait for the displayed amount to change
   ([POS-2408](https://myziosk.atlassian.net/browse/POS-2408); limits are in emv-and-receipts.md).
5. Press Start Card Read, then insert or tap. Wait for the read result.
6. Set the signature toggle to the project's declared CVM (usually No Sig in Receipt for EMV).
7. Press Make Payment. Keep a contact card inserted until the result appears.
8. Press Back To Start, then collect the evidence (section 7) and record it against the case ID.
9. After each brand, use Tools > Send Results for Validation in the ICC tool (see processors.md).

**MSR case from a processor script.** Take the script row (amount, test-card reference, transaction type, merchant
mode). Make sure the agent matches the row, then follow steps 2-8 with a live swipe. Chip cards get a "please dip"
result unless fallback is active. Record the check number, auth code, STAN and time in the row
([POS-2362](https://myziosk.atlassian.net/browse/POS-2362)).

**Fallback.** `zpay.allowfallback` must be true. Insert the fallback card until "Use Mag Stripe" appears: three technical
failures (`TECHNICAL_FALLBACK_MAXFAIL`, frontend: `ServiceHandlers/Source/Payment/EMV/EmvPaymentPlugin.cpp:40`), or one
"NotAccepted" result. Swipe, then press Make Payment. The receipt should show the fallback entry method. Reboot before the
next chip read: after a fallback sale the reader does not read chips until a reboot
([CERTS-133](https://myziosk.atlassian.net/browse/CERTS-133)).

**Timeout reversal (TOR).** Arrange the timeout with the processor (for example, the host deliberately not answering) or
through an agent test switch. Optionally press No Retries. Run a normal sale at the designated amount. The agent sends the
TOR after its timeout, and the tablet shows a failure. The agent log is the evidence.

**Pay by amount.** After a successful read, press Pay By Amount, enter cents (500 = $5.00, $0 allowed) and confirm. A check
must still be selected ([FE-10647](https://myziosk.atlassian.net/browse/FE-10647)).

**Balance inquiry.** After a chip or swipe read, press Balance Inquiry. Avoid it after a contactless read, because the
contactless cert plugin probably makes the handler throw (inference). EMV balance inquiry sends no EMV tags
([FE-10670](https://myziosk.atlassian.net/browse/FE-10670)).

**Voids, refunds, completions.** These run from the BOH, not the tablet. Use the Payment Utility (`AgentRefundUtility`)
for voids and refunds, end of day (EOD) for authorization completions, and AgentTester for some MSR refunds and gift
activation ([POS-2317](https://myziosk.atlassian.net/browse/POS-2317);
[POS-2513](https://myziosk.atlassian.net/browse/POS-2513)). Note the original's check number and auth code first.

## 7. Where evidence lands

| Evidence | Where | Notes |
|---|---|---|
| Receipt image | `/data/ziosk/receipt_check_<checkNumber>.png` | Written only after a successful payment (PSH:336-343). A rerun on the same check overwrites it (inference). frontend: `Applications/zApp/src/standard/java/com/ttm/zapp/ZActivity.java:614, 677` (`ZActivity.SaveReceiptToImage`). Testers pull it by hand ([CERTS-132](https://myziosk.atlassian.net/browse/CERTS-132), [CERTS-151](https://myziosk.atlassian.net/browse/CERTS-151)) |
| zapp logcat | Tag `com.ttm.zapp`; lines prefixed `PayCertify` (for example `Action: <x>`, SH:95) and `Layout Log: CERTTEST:` (`Task Successful`, `Task Failed`) | Also `JniPaymentManager` (payment-service binding) and `ZActivity` (`Image save success`) |
| Payment-service logcat | `zPayService`, `zPayMini`, `zPayMiniEmv`, `zPayMiniMsr`, `zPayMiniEnc`, RKI tags | Versions, application scene, interface used, kernel outcome (DECLINED is normal under Quick Chip). RKI lines print key identifiers: treat as sensitive |
| POS logcat | `POS_CONTROLLER` | Check and POS traffic |
| Device log files | `/data/ziosk/logs/` (`network/<date>/...`) | App-private mode, probably unreadable by the adb shell user (inference) |
| Custom-form XML | `logs/<UUID>_CustomForm.xml` under zapp's base directory | One per acquire or payment step: entry mode, auth code, status, check, table |
| POS Agent logs | BOH PC | The main host-side evidence (packets, TOR). Not masked by the log collector |
| Processor portal | For example Fiserv t3Cert, or Rapid Connect "View Sandbox" | Processor-side validation |

How results go back to each processor is described in processors.md; artifacts and naming are in artifacts-and-tools.md.

## 8. Inspecting the device safely

- These read-only commands work: `adb -s <serial> shell getprop ro.build.display.id`,
  `adb -s <serial> shell dumpsys package com.ttm.zapp`, `adb -s <serial> shell ls -la /data/ziosk/`,
  `adb -s <serial> logcat -d`, and `adb -s <serial> exec-out screencap -p`.
- `adb -s <serial> exec-out uiautomator dump /dev/tty` returns no text for DUI screens, because DUI renders into a
  single view. Read the layout instead: `adb -s <serial> shell cat /data/ziosk/content/dynamicui/gui3D/Layout.xml`.
- When you `cat` settings or `zminiconfig.json`, report key names only. Screenshots of the home form show the device IP
  and CMS group ID; do not transcribe them.
- Any push, setting change, restart, install or tap needs a written plan the user has approved, run through the
  ziosk-device-content plugin. Never drive a physical tablet with UI automation.

## 9. How the Z600 Pro on Fulcrum and the Z700 differ

| Aspect | Z600 Pro on Fulcrum | Z700 (Ziosk Edge) |
|---|---|---|
| Test UI | No PayCertify. The normal rnzapp guest flow (Cloud Agent 2.0) plus the Ziosk Payment Terminal utility for receipts, void, refund and traces ([CERTS-64](https://myziosk.atlassian.net/browse/CERTS-64); [RNFE-1340](https://myziosk.atlassian.net/browse/RNFE-1340)) | The RN Certification Test App recreates the PayCertify layout in rnzapp. It is enabled by `App.Certification.Enabled=true` or the `certification` experience type ([PLAT-7787](https://myziosk.atlassian.net/browse/PLAT-7787); [RN Certification Test App](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5883559948)). The refund and verify buttons show "Not implemented" |
| POS path | Toast sandbox through the Cloud Agent; checks must be refetched by hand | Classic POS Agent, like the Z600 |
| Payment stack | Z600 kernel in the BSP; `zminiconfig.json` must match the BSP ([RNFE-1472](https://myziosk.atlassian.net/browse/RNFE-1472)) | Different vendor payment SDK packaged inside the payment service, a system app (sideloads need the platform key) |
| Dated example | FreedomPay certification ran this way in 2026 ([CER 5255004202](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202)) | In October 2026, a key that was already present left the MSR head at security level 1, so payments failed with "MSR head upgrade failed" until a different test key was injected ([CERTS-141](https://myziosk.atlassian.net/browse/CERTS-141)) |

Sources: [CER 5999034392](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5999034392);
[CER 5926977548](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5926977548).
