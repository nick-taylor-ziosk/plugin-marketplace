# Ziosk Certifications

A read-only reference skill for Ziosk payment-certification work. Agents load `/ziosk-certifications` automatically when a task involves certifications, for example:

- the Jira CERTS project or the Confluence CER space;
- processor test plans and findings;
- EMV tags or receipts;
- the Z600 Certification Tests menu.

The skill does not run commands, change devices, or write to Jira or Confluence. It never stores current certification status. Instead, `live-status.md` gives the Jira and Confluence lookups to run.

## Contents

| File | Covers |
|---|---|
| `SKILL.md` | Mental model, facts agents get wrong, safety and PCI rules, routing, known unknowns |
| `lifecycle.md` | Certification layers, device generations, phases mapped to the CERTS task template, tracking, starting a new certification |
| `processors.md` | Each processor and gateway path, its phases, tools, requirements and expected evidence |
| `device-test-execution.md` | How a test case runs on the Z600, the Certification Tests menu, configs and settings, where evidence lands, Z600 Pro and Z700 differences |
| `emv-and-receipts.md` | TLV primer, tags that matter, Ziosk's proprietary DF tags, POS Agent tag filters, receipt fields, masking |
| `artifacts-and-tools.md` | Where test material, results, letters, builds and tools live, and how to get access |
| `troubleshooting.md` | Playbooks for recurring certification failures |
| `glossary.md` | Certification terms with their Ziosk meanings |
| `people-and-roles.md` | Who owns which area (verify before relying on it) |
| `live-status.md` | Jira and Confluence lookups for current status |

Companion plugins:

- `ziosk-platform-context`: Ziosk platform terminology.
- `ziosk-device-content`: review-gated device inspection and transfers.
- `ticket-closeout`: review-gated Jira closeout comments.

## Maintenance

- **Freshness:** every reference file starts with a `Last verified:` line. Update it whenever you re-check that file.
- **When to re-check:** after each certification closes, after BSP, kernel or POS Agent changes that affect payments, and otherwise every quarter.
- **Content rules:** cite every fact to a Jira key, a Confluence page or a code path, and label inferences. Never add current status, credentials, merchant or lab identifiers, or card data.
- **Review:** before the team relies on it widely, have the certification team review the content: test execution, firmware and encryption, the certification process, and the POS Agent's tag filters.
- **Tests:** run the packaging and hygiene tests from this folder with `py -m unittest discover -s tests`.
