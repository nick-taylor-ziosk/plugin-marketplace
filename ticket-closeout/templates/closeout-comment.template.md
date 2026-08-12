<!--
Strip every HTML comment in this file before showing the draft or posting.
This file is the exact Jira comment body: one flowing markdown document, engineer-facing.
Do not add a second paste block, a PR description, a "how this was produced" footer,
agent names, skill names, plan-file paths, or "the user asked me to…".
Never invent device results, test results, or root cause. If evidence is missing, write
"not captured in this run" in that section — do not omit the section.
-->

## {KEY} — Root cause, fix, and verification

### Symptom

<!-- Ticket-reported failure and acceptance criteria in plain language. Lead with what is true. -->

### Root cause

<!-- Architecture: which processes, which events, why a backlog or failure forms.
     Not "the timeout was wrong." A reviewer should understand the mechanism without the diff. -->

### Fix

<!-- Numbered list of what actually shipped: call sites, live vs cached reads, defaults,
     platform gates. Enough that a reviewer need not read the whole diff.
     Do not narrate discarded intermediate designs unless they are required to explain
     the shipped design. Net diff vs the repo primary branch is the source of truth. -->

1.
2.

### Unit tests

<!-- Table: test name → what it proves about this bug. Include the host/CI target name
     if relevant (CMake/host-testability split). Do not dump test source. -->

| Test | Proves |
|------|--------|
|      |        |

Host target:

### Device verification

<!-- Scenario table: path → result. Include logcat/timeline only when it was actually
     captured in this run or supplied by the engineer. If no device and no evidence,
     say so explicitly here — do not omit this section. Call out pre-existing flashes
     or leftover issues that are not this ticket. Never invent logcat. -->

| Scenario | Result |
|----------|--------|
|          |        |

### Conclusion

<!-- Resolved vs leftover out-of-scope. No secrets, no raw customer data, device serial
     only if it helps a reviewer. -->
