# People and roles in Ziosk certification work

Who does what in payment certification at Ziosk and at the processors, gateways and vendors, so an agent knows whom a question or decision belongs to.

Last verified: 2026-10-29 (research)

Verify before relying: teams and contractors change often, and most roles below are inferred from activity in Jira and the Certification POD notes. Confirm a person's current role and involvement (Jira assignee history, the newest stand-up page, or the stakeholder table in the certification's test plan on its CER page) before routing work or naming an owner. "Stated" means a test plan's stakeholder or contacts table gives the role; "(inference)" means it was deduced from activity. Names, organization and role only; no contact details.

## Ziosk, certification core team

| Name | Organization | Role | Areas |
|---|---|---|---|
| David Frager | Ziosk | VP of Solutions Engineering (stated); certification program owner and Certification POD lead (inference) | Creates PRI items, CERTS epics and template tasks; sets Project Health; maps certification packages in CMS and installs builds; escalates to processors; Fiserv primary contact; tooling epics |
| Marco Mabante | Ziosk | Certifications Project Manager (stated; role since 2025) | Processor and card-brand liaison; intake forms; device letters and LOA pages; waivers; processor deadlines and contracts |
| Pam Edwards | Ziosk (contractor) | QA Analyst and "QA Contractor in Engineering" in test plans; "Certification Manager" in one contacts table (all stated) | Writes the test plans and CER project pages; runs and records certification test cases; files POS, FE, FUL, RNFE and CERTS defects and tooling requests; submits results; uploads letters |
| Sifat Hakim | Ziosk | Embedded QA Engineer (stated); POD scribe and coordinator (inference) | Stand-up pages and action items; lab pre-validation; device log triage; Xcheng BSP verification |
| Mark Chinn | Ziosk | Senior Embedded Software Engineer (stated) | Payments firmware, kernel and `zminiconfig.json`; keys and remote key injection; Xcheng tickets; encryption formats for gateways; kernel renewal |

## Ziosk, engineering and product contributors

| Name | Organization | Role | Areas |
|---|---|---|---|
| Nick Taylor | Ziosk | Frontend and payments developer (inference) | POS Agent TLS 1.3 and .NET 4.8 work; gateway receipt fields and EMV tag handling in the POS Agent; payment-service track handling; timeout-reversal log analysis |
| Andres de la Cerda | Ziosk | POS Agent developer (inference) | NCR Connected Payments gateway and plugin in the POS Agent; NCR lab installs |
| Otto Hernandez | Ziosk | POS Agent developer (inference) | FreedomPay gateway fixes; swipe-parser fixes |
| Sachin Patel | Ziosk | POS Agent developer (inference) | EMV tag filters; NCR registration; gift timeout-reversal analysis |
| Kirby Cravens | Ziosk | React Native developer (inference) | React Native certification test app on the Z700; Mastercard application selection; voids and refunds in certification tooling |
| Nathan Dill | Ziosk | Payment-service and Z700 platform developer (inference) | Payment-service releases; Z700 payment behavior |
| Alfred White | Ziosk | Fulcrum developer (inference) | Windows Ziosk Payment Terminal (Payment Utility); Fulcrum TOR timing |
| Jonathan Chapa | Ziosk | Fulcrum front-end developer (inference) | rnzapp certification builds; Fulcrum front-end packages |
| Neha Patel | Ziosk | Fulcrum developer (inference) | Fulcrum lab parameters |
| Jesús Montaño | Ziosk | Developer (inference) | Cloud Agent receipt data; Fulcrum device certificates; earlier payment-service work |
| Ryan Vyas | Ziosk | Payment-service developer (inference) | MSR configuration fallback |
| Juanluis Estrada | Ziosk (contractor) | Developer (inference) | Agent Tester maintenance |
| Tiegang Li | Ziosk | Hardware team (inference) | Egnyte exchange with Xcheng and Ztech; app bundles for BSPs |
| Jason Morgan | Ziosk | Engineering manager over FE and RN developers (inference) | Escalation point for developer time on certification defects |
| Brian Eschbach | Ziosk | Role not stated | Appears on FE QA approvals and Toast program status (inference) |
| Syed Quadri | Ziosk | Lab support (inference) | Certification lab bring-up and lab problems |
| Dana Clement | Ziosk | Project manager (inference) | Texas Roadhouse Z700 planning; named in the NCR test plan as on-site certification lead and intake approver |
| Jon Marshall | Not stated | Not stated | Named in the NCR test plan for lab setup at NCR's site |
| Trina Ivey | Ziosk | Role not stated | Fulcrum route and scope decisions with FreedomPay |
| Rebecca Craven | Ziosk | Product (inference) | Canada payments investigation; multilingual requirements; NCR requirements |
| Jon Murray | Ziosk | Product (inference) | Pinless-debit and WorldPay-to-TSYS roadmap items; NCR onboarding documents |
| Tim Leslie | Ziosk | Customer success (inference) | Customer go-live after LOAs; gift-card customer requirements |
| Hunter Lowentritt | Ziosk | Role not stated | Cloud Agent and Shift4 discovery |
| David Yalovsky | Ziosk | Sales (inference) | Canadian target customers |

## Ziosk, former or historical

| Name | Organization | Role | Areas |
|---|---|---|---|
| Patrick Dollah | Ziosk (former) | Certification Specialist, 2017–2019 | Most CER reference pages; Vantiv, First Data and Chase L3 for zPay and Z500 |
| Charles Onyango | Ziosk (former, inference) | Certification tester, 2021–2024 | WorldPay 2023 submission; FreedomPay to First Data 2024 |
| Héctor Ramón | Ziosk (former, inference) | Certification tester, 2022 | Fiserv keyed-entry runs |
| Mike Ware | Ziosk (former, inference) | POS Agent engineer, 2017–2023 | Agent Tester; Express encrypted EMV |
| Adrian Perez | Ziosk (former, inference) | Front-end developer | Wrote PayCertify (2021); Mastercard application-selection developer setting |
| SuiLun Lam | Ziosk (former, inference) | BSP QA engineer | Xcheng BSP verification; Zephyr and Appium automation |
| Viet Dinh | Ziosk (former, inference) | Embedded engineer | 2021 Fiserv L3 tests |
| Zead El-Mousa | Ziosk (former, inference) | Role not stated | 2022 Fiserv Rapid Connect work |
| Viren Balar | Ziosk (2017–2019) | CTO | Certification scope decisions |
| Patrick Strittmatter | Ziosk (2017–2019) | EMV product owner | Certification scope decisions |
| Simpson Dabandonh | Ziosk (2020–2021) | Role not stated | Xcheng L1 completion; UnionPay L1 and L2 requests |
| Brian Doan | Ziosk (2018–2019) | Role not stated (TQM and manufacturing records, inference) | Contract-manufacturer TQM records |
| Jeff Taylor | Ziosk (2020) | Role not stated | Payment SDK requirements for Xcheng; first Fiserv epic |

## External contacts

| Name | Organization | Role | Areas |
|---|---|---|---|
| Shibananda ("Shiba") Nayak | Fiserv | Certification Analyst, Client Certification North Nashville | Lead analyst for Rapid Connect direct open and implementation testing; "Host Log Missing!" follow-ups; pinless debit |
| Saumodeep Bera | Fiserv | t3 certification analyst; QA approvals | FreedomPay-to-Fiserv kernel certification waivers and approvals |
| Aliva Maity | Fiserv | SQI test analyst | Visa SQI mandate |
| Duc Truong | Fiserv (Datawire Secure Transport) | Secure Transport analyst | Datawire compliance review; TLS cipher confirmation |
| Pinaki | Fiserv | Role not stated | Rerun notifications |
| Aritra Das | Fiserv | Role not stated | PINless flag rules (2025) |
| Susan; Amber | Fiserv | Waiver handling (roles not stated) | Mastercard waiver requests |
| Rhonda; Colby; John Nicola | Fiserv | Escalation contacts (inference: relationship or management) | Waiver escalation |
| Mitchell Labenski | FreedomPay | Freeway integration and certification analyst (inference) | Freeway certification scripts and letter; TOR, tag and configuration problems |
| Bryan Wells | NCR | Integration and certification engineer (inference) | Initial testing and its letter; signing-error diagnosis |
| Jackie | NCR | Certification contact | BTT test plans and pre-certification scripts |
| Ray; Steve | NCR | Escalation contacts | Commitment escalations |
| Kevin Liu | Xcheng | Kernel engineer (inference) | Kernel patches, 2021–2023 |
| James Han | Xcheng | Vendor contact, 2020–2022 (inference) | Payment SDK delivery; refund mode |
| Xcheng BSP and SDK developers | Xcheng (SXCT) | Vendor engineers | BSP drops and temporary builds; named in XCHENG tickets |
| Ztech engineers | Ztech (Z700 vendor) | Vendor engineers (inference) | Z700 BSP, SDK and secure-processor firmware; named in ZTSW tickets |
| Amir Truth | IDTech | Remote key injection and device-whitelisting contact | Test-key injection for gateways |
| Jeff Gross | WorldPay | Encryption-format contact (2022) | 3DES DUKPT encrypted-EMV alignment |
| Mastercard Chip Waiver Committee | Mastercard | Waiver body | Decides Mastercard chip waivers (declined a cardholder-selection waiver on 2026-10-16) |

## Sources

- Stakeholder and contacts tables in the test plans on [CER 5054824449](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5054824449), [CER 5591662594](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5591662594), [CER 5904072737](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5904072737) and [CER 5255004202](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5255004202), and on [CERTS-72](https://myziosk.atlassian.net/browse/CERTS-72).
- Certification POD stand-up pages under [CER 5897977857](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5897977857), notably [CER 5897748502](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5897748502), [CER 5902336001](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5902336001), [CER 5955223621](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5955223621), [CER 5972099073](https://myziosk.atlassian.net/wiki/spaces/CER/pages/5972099073) and [CER 6019776514](https://myziosk.atlassian.net/wiki/spaces/CER/pages/6019776514).
- Jira: [CERTS-28](https://myziosk.atlassian.net/browse/CERTS-28), [CERTS-68](https://myziosk.atlassian.net/browse/CERTS-68), [CERTS-141](https://myziosk.atlassian.net/browse/CERTS-141), [CERTS-147](https://myziosk.atlassian.net/browse/CERTS-147), [CERTS-148](https://myziosk.atlassian.net/browse/CERTS-148), [PRI-154](https://myziosk.atlassian.net/browse/PRI-154), [PRI-245](https://myziosk.atlassian.net/browse/PRI-245), [PRI-320](https://myziosk.atlassian.net/browse/PRI-320), [PRI-489](https://myziosk.atlassian.net/browse/PRI-489), [POS-2336](https://myziosk.atlassian.net/browse/POS-2336), [POS-2377](https://myziosk.atlassian.net/browse/POS-2377), [POS-2507](https://myziosk.atlassian.net/browse/POS-2507), [FE-10647](https://myziosk.atlassian.net/browse/FE-10647), [FE-13327](https://myziosk.atlassian.net/browse/FE-13327), [CERTS-12](https://myziosk.atlassian.net/browse/CERTS-12), [CERTS-13](https://myziosk.atlassian.net/browse/CERTS-13), [CERTS-19](https://myziosk.atlassian.net/browse/CERTS-19), [XCHENG-36](https://myziosk.atlassian.net/browse/XCHENG-36), [XCHENG-519](https://myziosk.atlassian.net/browse/XCHENG-519), [XCHENG-648](https://myziosk.atlassian.net/browse/XCHENG-648), [ZTSW-31](https://myziosk.atlassian.net/browse/ZTSW-31).
- Historical pages: [CER 43177581](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177581) (2017 action log), [CER 43177583](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177583) (2017 knowledge-transfer deck), [CER 43177611](https://myziosk.atlassian.net/wiki/spaces/CER/pages/43177611).
- Dana Clement's planning pages: [page 5999263861](https://myziosk.atlassian.net/wiki/pages/viewpage.action?pageId=5999263861).
