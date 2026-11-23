# EMV tags and receipts for Ziosk certification

How EMV tag data flows from the Ziosk reader to the processor, which tags and receipt fields brands and processors check, and how to prove where a "tag missing" finding comes from.

Last verified: 2026-10-29 (research); code references re-checked 2026-11-23

Related files: `processors.md` (gateway paths), `troubleshooting.md` (symptom index), `device-test-execution.md` (running a case), `glossary.md` (terms).

## TLV primer

EMV data is BER-TLV: a tag, a length, then a value. Tags are written in hex.

| Part | Rule |
|---|---|
| Tag, one or more bytes | If the first byte's low five bits are all set (`byte & 0x1F == 0x1F`), the tag continues into the next byte. `9F02`, `5F2A` and `DF47` are two-byte tags; `95` and `5A` are one byte. |
| Tag class | The top two bits of the first byte: `01` application (`4F`, `5A`, `5F..`), `10` context-specific (`8x`, `9x`, `9F..`), `11` private (`DFxx`). Private-class tags are vendor-defined, which is why every `DF` tag below is Xcheng's or Ziosk's. |
| Primitive or constructed | Bit 6 of the first byte (`0x20`). Constructed tags (templates such as `70`, `77`) hold nested TLVs; primitive tags hold one value. All tags in this page are primitive. |
| Length | One byte below `0x80`; otherwise `0x81` plus one length byte, or `0x82` plus two. |
| Value formats | `n` is BCD numeric, `b` binary, `an`/`ans` text, `cn` compressed numeric (padded with `F`). |

Amounts are `n12`: six BCD bytes, in minor units of the currency in `5F2A`. A synthetic example, $10.00 (1000 cents) in Amount, Authorised:

```
Tag     Length    Value
9F02    06        00 00 00 00 10 00     (BCD, minor units: 10.00)
```

How the same TLV stream looks at each Ziosk stage:

- Device to zapp to POS Agent: a hex string of the raw TLV stream.
- FreedomPay Freeway requests: base64 of the TLV in `chipData`, so a plain-text log search for `9F53` finds nothing ([POS-2461](https://myziosk.atlassian.net/browse/POS-2461)).
- NCR WebEPS requests: hex key and value pairs in `DataElements` ([POS-2554](https://myziosk.atlassian.net/browse/POS-2554)).
- Fiserv Rapid Connect: the format in Agent logs has not been documented.

## Tags that matter

CHD marks tags that carry cardholder data or track data. Never print their values (see Masking rules).

| Tag | Name | Set by | Why it matters at Ziosk | Example tickets |
|---|---|---|---|---|
| 4F / 9F06 | AID (card) / AID (terminal) | Card / terminal | Receipt AID. The Agent prints `84` when present, otherwise `9F06`; the NCR plan maps `9F06` to AID. | [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 50 | Application label | Card | Receipt label, printed as label plus last four of the PAN. Not on the FreedomPay allowlist (receipt only). | [POS-2311](https://myziosk.atlassian.net/browse/POS-2311), [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 57 | Track 2 equivalent data, CHD | Card | The Agent derives PAN and expiry from it, then always strips it from the outbound tag stream. | — |
| 5A | PAN, CHD | Card | Not on the FreedomPay allowlist. Agent logs mask it to first six and last four. | — |
| 5F20 | Cardholder name, CHD | Card | Agent audit logs print it as text; treat those logs as sensitive. | — |
| 5F24 | Expiry date, CHD | Card | Payment service uses it as the expiry when tracks lack one. Encrypted into `DF37` in DukptMsr mode. | [XCHENG-482](https://myziosk.atlassian.net/browse/XCHENG-482) |
| 5F2A | Transaction currency code | Terminal | Declared on intake forms; on the FreedomPay allowlist. | — |
| 5F34 | PAN sequence number | Card | On the FreedomPay allowlist. | — |
| 82 | Application interchange profile | Card | On the FreedomPay allowlist; needed for cryptogram validation. | — |
| 84 | Dedicated file name | Card | Preferred over `9F06` for the receipt AID because of one Discover case (Agent code comment). | [POS-639](https://myziosk.atlassian.net/browse/POS-639) |
| 8A | Authorisation response code | Issuer (terminal when offline) | Under Quick Chip the device ends with an offline decline (`Z3`), so the receipt ARC must come from the host response (inference); NCR maps it from `ResponseCode`. | [XCHENG-383](https://myziosk.atlassian.net/browse/XCHENG-383), [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 95 | Terminal verification results | Terminal/kernel | Receipt TVR; compared with TACs. Several L3 failures were TVR bits. | [POS-2471](https://myziosk.atlassian.net/browse/POS-2471), [POS-2472](https://myziosk.atlassian.net/browse/POS-2472), [XCHENG-515](https://myziosk.atlassian.net/browse/XCHENG-515) |
| 9A / 9C | Transaction date / type | Terminal | On the FreedomPay allowlist. | — |
| 9B | Transaction status information | Terminal/kernel | Receipt TSI. Not on the FreedomPay allowlist. | [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 9F02 | Amount, authorised | Terminal | Carries the Quick Chip provisional amount ($10 default), not the check total. | [CERTS-152](https://myziosk.atlassian.net/browse/CERTS-152) |
| 9F03 | Amount, other | Terminal | On the FreedomPay allowlist. | — |
| 9F09 | Application version number (terminal) | Terminal/kernel | Per-brand, per-interface values are set in the BSP. | [POS-2425](https://myziosk.atlassian.net/browse/POS-2425), [POS-2456](https://myziosk.atlassian.net/browse/POS-2456), [XCHENG-640](https://myziosk.atlassian.net/browse/XCHENG-640) |
| 9F10 | Issuer application data | Card | Asked for on NCR receipts; FreedomPay EMV receipts exclude it. | [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 9F15 | Merchant category code | Terminal | Mastercard mandate (5812 restaurant, 5399 retail). Was missing from contactless until a BSP rebuild. Not on the FreedomPay allowlist. | [CERTS-53](https://myziosk.atlassian.net/browse/CERTS-53), [XCHENG-637](https://myziosk.atlassian.net/browse/XCHENG-637) |
| 9F1A | Terminal country code | Terminal | Declared on intake forms. | — |
| 9F26 | Application cryptogram | Card | The ARQC from the first GENERATE AC goes online under Quick Chip. | [CERTS-52](https://myziosk.atlassian.net/browse/CERTS-52) |
| 9F27 | Cryptogram information data | Card | Says which cryptogram type `9F26` holds. | — |
| 9F33 | Terminal capabilities | Terminal | Intake-declared; a wrong value above the CVM limit failed a Mastercard case. | [POS-2479](https://myziosk.atlassian.net/browse/POS-2479) |
| 9F34 | CVM results | Terminal/kernel | Drives the payment service's CVM flag (`GetCVM`) and the signature-line decision. | — |
| 9F35 | Terminal type | Terminal | Intake-declared; an Amex `9F35` patch caused a regression. | [XCHENG-516](https://myziosk.atlassian.net/browse/XCHENG-516) |
| 9F36 / 9F37 | ATC / unpredictable number | Card / terminal | Cryptogram inputs; on the FreedomPay allowlist. | — |
| 9F39 | POS entry mode | Terminal | The payment service reads entry mode from it (05 contact, 07 contactless, 91 MSD), which sets receipt entry mode. | [POS-2478](https://myziosk.atlassian.net/browse/POS-2478) |
| 9F41 | Transaction sequence counter | Terminal | Receipt TRN SEQ. | [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| 9F53 | Transaction category code (Mastercard); terminal setting in JCB's kernel | Terminal/kernel | The Agent adds or rewrites it as ASCII `F` for Mastercard ([POS-267](https://myziosk.atlassian.net/browse/POS-267)). JCB could not set it before BSP 8.0.9.1; the FreedomPay allowlist stripped it; t3 reported it missing when present. | [POS-2461](https://myziosk.atlassian.net/browse/POS-2461), [POS-2469](https://myziosk.atlassian.net/browse/POS-2469), [XCHENG-623](https://myziosk.atlassian.net/browse/XCHENG-623) |
| 9F66 | Terminal transaction qualifiers (TTQ) | Terminal/kernel, per transaction | Dynamic, not a static config value. The Agent's Visa filter strips it, and it is not on the FreedomPay allowlist. | [POS-2470](https://myziosk.atlassian.net/browse/POS-2470), [POS-2553](https://myziosk.atlassian.net/browse/POS-2553), [XCHENG-641](https://myziosk.atlassian.net/browse/XCHENG-641) |
| 9F6E | Brand-specific: Visa form factor indicator; Amex enhanced contactless reader capabilities; Mastercard third-party data | Card (Visa, Mastercard) / terminal (Amex) | The Agent names it `FormFactorIndicator` for every brand. The POS-1037 Amex filter strips it. Fiserv required byte 4 bits for Amex Expresspay 4.0.x. Discover case CL092 expected it from the device. | [POS-2554](https://myziosk.atlassian.net/browse/POS-2554), [XCHENG-440](https://myziosk.atlassian.net/browse/XCHENG-440), [XCHENG-634](https://myziosk.atlassian.net/browse/XCHENG-634) |
| 9F7C | Customer exclusive data (Visa; Ziosk tickets say "Merchant Custom Data") | Card | Visa VISA.TC.2117 checks that it reaches the host. Dropped first by the Agent allowlist, then by Freeway. | [POS-2510](https://myziosk.atlassian.net/browse/POS-2510), [CERTS-66](https://myziosk.atlassian.net/browse/CERTS-66) |

Other CHD-bearing tags to recognise: `56` (track 1 data; left in clear by two BSP regressions, [XCHENG-550](https://myziosk.atlassian.net/browse/XCHENG-550), [XCHENG-617](https://myziosk.atlassian.net/browse/XCHENG-617)), `9F6B` (track 2 data), `9F1F` and `9F20` (track 1 and 2 discretionary data; on the Z600 an MSR swipe can carry track 2 in `9F20`), and `5F30` (service code).

## Ziosk and Xcheng proprietary DF tags

Source: ziosk-payment-service: `ZPayUtilities/Source/ZPay/EmvTagParser.cpp` (`EmvTagParser::Parse`, `ResolveEncryptionType`), checked on the FE-14054 feature branch, 2026-11-23. Agent names come from Agent: `Common/ZioskCardManager/ZioskCardManager/EMV/EMVTags.cs` (`EmvTag`).

| Tag | Carries | Notes |
|---|---|---|
| DF0B | Track 3, clear (Xcheng-defined) | Parsed as ASCII. |
| DF30 / DF31 / DF40 | Encrypted track 1 / 2 / 3 | Base64-decoded to hex, unless raw DUKPT EMV is detected. |
| DF32 | Encrypted PAN | Agent name only; the Agent always strips it. |
| DF33 | Masked PAN | Used as the PAN when no track supplies one. |
| DF34 | KSN | ASCII hex, extracted only when the parser is configured to. |
| DF35 | Encrypted MSD track 2 | Agent name only; always stripped. |
| DF37 | Encrypted EMV tags (DukptMsr mode: `5A`, `5F24`, `57`, `5F30` encrypted together with the MSR DUKPT key) | Only logged by the parser. Its presence switches parsing to raw DUKPT ([XCHENG-482](https://myziosk.atlassian.net/browse/XCHENG-482)). |
| DF38 | Ziosk token | Read as hex. |
| DF41 / DF42 / DF43 | Masked track 1 / 2 / 3 | DF42 is repaired (`D` becomes `=`, trailing `F` dropped) and its discretionary data masked. The Agent calls DF41 `UnknownTagThatTripsFreedomPay1`. |
| DF44 / DF45 / DF46 | SHA-1 hash of track 1 / 2 / 3 | The Agent calls DF44 and DF45 "unknown tags that trip" FreedomPay, Amex and Mastercard. |
| DF47 | All tracks encrypted in one block | TransArmor "Original" output format ([XCHENG-384](https://myziosk.atlassian.net/browse/XCHENG-384)). For NCR, 0x1C sits between tracks before encryption ([XCHENG-648](https://myziosk.atlassian.net/browse/XCHENG-648), [FE-13974](https://myziosk.atlassian.net/browse/FE-13974)). |
| DF48 / DF49 | Encrypted-data length of track 2 / track 1 | Present when the LRC option is on, for FreedomPay TDES DUKPT ([XCHENG-557](https://myziosk.atlassian.net/browse/XCHENG-557)). |

The parser also reads `9F19` as a wallet ID ([XCHENG-581](https://myziosk.atlassian.net/browse/XCHENG-581)) and `9F34` for its CVM flag.

Encryption type: if any encrypted-track tag is present, the result is TDES for MSR or raw DUKPT EMV, otherwise RSA (TransArmor). On `master` and `release/7.2.37` (checked 2026-11-23) raw DUKPT EMV is detected only by `DF37`. The FE-14054 feature branch also detects it from a 20-hex-digit KSN in `DF34`, and it rejects tag data that lacks `9F39`.

## POS Agent per-gateway tag filtering

Source: Agent: `Common/ZioskCardManager/ZioskCardManager/ZioskMagneticCard.cs` (`GetDataFromTagStream`, `IsDfTagToFilter`). Checked on `origin/release/5.18.5` (tip 2026-11-18) and on the local POS-2482_5.18 feature branch, which matches it, on 2026-11-23. The gateway is the `PaymentGatewayType` setting.

Swipe and fallback-swipe entry modes return before an outbound tag stream is built. For chip and tap, the steps run in this order:

| Step | Applies to | Effect | Origin |
|---|---|---|---|
| Mastercard 9F53 | Mastercard, every gateway | Adds `9F53` = ASCII `F` ("restaurant") or rewrites it | [POS-267](https://myziosk.atlassian.net/browse/POS-267) (code comment) |
| FreedomPay allowlist | `FREEDOMPAY` | Keeps only `82, 84, 95, 9A, 9C, 5F2A, 9F02, 9F03, 9F09, 9F10, 9F1A, 9F1E, 9F26, 9F27, 9F33, 9F34, 9F35, 9F36, 9F37, 9F41, 5F34, 9F53, 9F6E` | [POS-2265](https://myziosk.atlassian.net/browse/POS-2265) (2025, FreedomPay to Chase); [POS-2461](https://myziosk.atlassian.net/browse/POS-2461) added `9F53` |
| Always removed | Every gateway | `57, DF30, DF31, DF32, DF33, DF34, DF35, DF37, DF41, DF42, DF44, DF48, DF49`. Encrypted tracks and the KSN travel in their own card fields instead. | Code comment cites Vantiv |
| DF range | `RAPIDCONNECT` | Removes every tag `DF00` to `DFFF` | — |
| Amex filter | Amex, every gateway | Removes `5F30, 9F6D, 9F6E, 9F70, D2, DF42, DF45` (Fiserv called them "unknown" in the Z600 EMV cert) | [POS-1037](https://myziosk.atlassian.net/browse/POS-1037) |
| Mastercard filter | Mastercard, every gateway | Removes `D2, DF45, 9F24` (payment account reference) | No ticket in comment |
| Visa filter | Visa, every gateway | Removes `9F5D, 9F66, 9F70` | No ticket in comment |

Branch variants that were not in `release/5.18.5` on 2026-11-23:

- [POS-2510](https://myziosk.atlassian.net/browse/POS-2510) adds `9F7C` to the FreedomPay allowlist (branch `POS-2510-...` and `CERTS-196`). It shipped to the lab as feature release .327.
- [POS-2554](https://myziosk.atlassian.net/browse/POS-2554) keeps Amex `9F6E` when the gateway is `NcrVoyix`; Fiserv keeps the filter (merged into the NCR feature branch `POS-2377`).
- In every branch checked, `9F66` is not on the FreedomPay allowlist and the Visa filter removes it. How feature release .126 resolved [POS-2470](https://myziosk.atlassian.net/browse/POS-2470) and [POS-2474](https://myziosk.atlassian.net/browse/POS-2474) is not visible in commit messages (unverified).

Why this matters for "tag missing" findings:

- The brand filters run on every gateway, including NCR: `DataElements` is built from the filtered stream ([POS-2554](https://myziosk.atlassian.net/browse/POS-2554)).
- The filter in effect depends on which branch the installed Agent feature release was built from, not on the release line. Always check the build number on the lab BOH.
- No Agent filter removes `9F66` for Discover, UnionPay or JCB on `NcrVoyix`, so [POS-2553](https://myziosk.atlassian.net/browse/POS-2553) is probably lost before Agent intake or in the NCR request builder (inference).
- The Agent logs the incoming stream at Audit level ("Incoming Tag Data") and the filtered stream at Debug level ("Outgoing Tag Data") through `LogEMVTagCollection`. Comparing the two shows whether the Agent removed a tag.

## Receipt fields that brands and processors check

The POS plugin prints the receipt. The Agent fills receipt keys from the tag stream (`GetDataFromTagStream`, `SetReceiptEntryCapMode`): `AID`, `APPLABEL`, `APPPREFNAME`, `TVR`, `TSI`, `TRANSEQ`, `ENTRYMODE` and `ENTRYCAPABILITY`. The header (merchant name and address) and footer (disclaimer, MERCHANT COPY and CUSTOMER COPY) come from `ZioskPlugin.config` on the BOH, not from code, and some labs do not apply footer lines ([CERTS-154](https://myziosk.atlassian.net/browse/CERTS-154), [POS-2388](https://myziosk.atlassian.net/browse/POS-2388)). Request type 2 (Authorization) instead of 1 (Sale) prints "Purchase" ([POS-2516](https://myziosk.atlassian.net/browse/POS-2516)).

| Field | Source | Who checks it | Notes and sources |
|---|---|---|---|
| AID | `84`, else `9F06` | NCR; FreedomPay EMV; brands | NCR test plan v1.4 on [CER 5904072737](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5904072737) |
| Application label | `50` (or `9F12` preferred name), plus last four | NCR; Chase | Chase receipt fixes in [POS-2311](https://myziosk.atlassian.net/browse/POS-2311). FreedomPay EMV receipts do not require it (Fulcrum test plan on [CER 5255004202](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202)). |
| TVR, TSI | `95`, `9B` | NCR; FreedomPay EMV | Listed as missing on NCR receipts ([POD weekly 10-19](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5994479627)) |
| ARC | `8A`, or the host response code | NCR; FreedomPay EMV | NCR maps it from `ResponseCode` |
| IAD | `9F10` | NCR | FreedomPay EMV receipts exclude IAD and the cryptogram |
| Transaction sequence | `9F41` | NCR (TRN SEQ); FreedomPay | — |
| RRN or reference | Processor reference | NCR; FreedomPay | NCR: print NCR's retrieval reference number, not Ziosk's request reference ([POS-2516](https://myziosk.atlassian.net/browse/POS-2516)). FreedomPay: RRN from `processorTransactionID`, TRN ID from `requestID`. |
| Auth code, TRN ID | Host response | NCR; FreedomPay | NCR maps `AuthorizationCode` and `AuditId` |
| TID, NET, MODE | Configuration and host response | NCR | NCR returns no TID, so the Agent prints the masked configured device ID; open with NCR in [POS-2516](https://myziosk.atlassian.net/browse/POS-2516) |
| Entry mode | `ENTRYMODE`: Chip Read, EMV Tap, Tap, Swipe, FSwipe | All | Fallback must print FSwipe; it printed Swipe when the device sent Swipe ([POS-2478](https://myziosk.atlassian.net/browse/POS-2478), [FUL-125](https://myziosk.atlassian.net/browse/FUL-125)) |
| CVM and signature line | Declared configuration | Brands; FreedomPay | The "2C" configuration supports signature but does not collect it, so EMV receipts print no signature line (TFP113 plan on [CER 5591662594](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594)). FreedomPay MSR receipts require a signature line. |
| Masked PAN | Last four digits | FreedomPay; NCR | FreedomPay asked for last-four masking ([CERTS-54](https://myziosk.atlassian.net/browse/CERTS-54)); NCR to confirm for its BTT case ([POS-2516](https://myziosk.atlassian.net/browse/POS-2516)) |

Gateway reviewers and card brands require different fields. On the Fulcrum path the gateway receipt items closed in [FUL-116](https://myziosk.atlassian.net/browse/FUL-116) and [FUL-119](https://myziosk.atlassian.net/browse/FUL-119), and the card-brand items moved to [FUL-127](https://myziosk.atlassian.net/browse/FUL-127) and [FUL-126](https://myziosk.atlassian.net/browse/FUL-126). Confirm the reviewer's list before changing receipt code.

## Masking rules

- Never print, paste or log the values of `5A`, `57`, `56`, `9F6B`, `5F20`, `5F24`, `9F1F` or `9F20`, of encrypted DF blocks (`DF30`, `DF31`, `DF37`, `DF40`, `DF47`), or of KSNs (`DF34`). Show presence and length only, for example `5A: present, 8 bytes`.
- Non-sensitive values such as `95`, `9B`, `9F33`, `9F34`, `9F35`, `9F66` and `9F6E` may be shown when they are the subject of the finding.
- Agent audit logs print `5F20` and the masked PAN as text and `5F24` as hex. Payment-service developer logs print encrypted tracks and the KSN. Treat every log as sensitive.
- Decode locally. Never paste chip data into a public web decoder, even with test cards, although the test plans link one.
- Do not copy values from tickets or pages that already contain them; cite the location instead (see `artifacts-and-tools.md`).

## Verifying a tag-missing claim

1. Pin down the claim: case ID, brand, interface, amount relative to the CVM limit, the tag, the tool that reported it (t3, NCR, FreedomPay feedback), and its exact words.
2. Get the device-side tag set: payment-service logcat lines (`zPayMini*` tags), MTK or `messages` logs ([POS-2553](https://myziosk.atlassian.net/browse/POS-2553)), or the Agent's "Incoming Tag Data" audit lines.
3. Get the Agent's outbound tags: the "Outgoing Tag Data" debug lines, then the gateway request itself (FreedomPay `chipData`; NCR `[NcrVoyixRestClient] === Outgoing Request ===` lines with `DataElements`).
4. Decode each stage locally and mask as above. Base64 `chipData` must be decoded before searching.
5. Find the first stage where the tag disappears or changes, and route it:

| Where it disappears | Likely owner | Check | Examples |
|---|---|---|---|
| Absent on the device | Kernel or its configuration | `zminiconfig.json` AID and terminal parameters; BSP version against the baseline | [XCHENG-623](https://myziosk.atlassian.net/browse/XCHENG-623), [XCHENG-634](https://myziosk.atlassian.net/browse/XCHENG-634), [XCHENG-637](https://myziosk.atlassian.net/browse/XCHENG-637) |
| In Agent intake, not in Agent outbound | Agent filter | The filter table above, and the branch of the installed feature release | [POS-2461](https://myziosk.atlassian.net/browse/POS-2461), [POS-2554](https://myziosk.atlassian.net/browse/POS-2554) |
| In the outbound request, missing at the processor | Gateway forwarding or the processor's tool | Ask the gateway for its trace; reply to the processor with masked evidence | [POS-2510](https://myziosk.atlassian.net/browse/POS-2510) (Freeway), [POS-2469](https://myziosk.atlassian.net/browse/POS-2469) (t3) |
| Present but with the wrong value | Kernel behaviour, terminal config or intake | Dynamic tags (`9F66`); `9F33` above the CVM limit; what the intake declared | [POS-2479](https://myziosk.atlassian.net/browse/POS-2479), [XCHENG-640](https://myziosk.atlassian.net/browse/XCHENG-640) |

6. Check the intake answers. Declared capabilities decide which cases and tags the processor expects: TFP113 declared Amex Expresspay, so Fiserv issued Expresspay cases instead of pre-tap ([POD weekly 10-26](https://myziosk.atlassian.net/wiki/spaces/CER/pages/6019776514)). The processor may also rule a tag not applicable: Fiserv said `9F53` does not apply to the JCB legacy card.
7. Kernel and SDK changes go to Xcheng as XCHENG Jira tickets. Xcheng's fix arrives as a temp build, Ziosk verifies it, and it then ships in an official BSP staged on `\\fs1\Releases\BSP\...`. Re-verify every BSP, because fixes have been left out of release packages ([XCHENG-634](https://myziosk.atlassian.net/browse/XCHENG-634), [XCHENG-637](https://myziosk.atlassian.net/browse/XCHENG-637)).
