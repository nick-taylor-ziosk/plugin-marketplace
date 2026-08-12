---
name: ticket-closeout
description: >-
  Drafts a finished-ticket closeout (root cause, fix, unit tests, device verification,
  conclusion) from the branch and optional device evidence, then posts it as one
  review-gated Jira comment. Use when the user invokes /ticket-closeout, asks to close
  out a ticket, write a Jira verification comment, or summarize root cause and proof
  for a finished branch.
---

# Ticket Closeout

Single entry point. Invoke as:

```text
/ticket-closeout FE-12345
/ticket-closeout
```

If no key is given, infer it from the current git branch name or recent commit messages (for
example `feature/FE-13644-…`). Ask only if inference is ambiguous or fails.

One run, one Jira comment. Stop at the gates marked 🛑. **Do not post to Jira until the user
explicitly approves the exact comment text.**

This plugin is self-contained. Talk to Atlassian MCP directly. Do not depend on, call, or
reference zl3, Checkpoint, Ticket Tests, device-content, or any other plugin. If Atlassian MCP
is missing, fall back to pasted ticket text. Never fabricate the ticket.

Read `templates/closeout-comment.template.md` (bundled with this plugin) before drafting. That
file is the comment skeleton. Strip every HTML comment from it before showing the draft or
posting. The durable artifact is the Jira comment — do not write a run file or other tracking
file into the product repo.

## Setup (once per run)

1. Resolve the issue key (argument → branch name → recent commit messages → ask).
2. Confirm the merge-base branch if it is not obvious (default: the repo's primary branch,
   `master` or `main`).

Key inference: match `[A-Z][A-Z0-9]+-\d+` in `git branch --show-current` and then
`git log -15 --oneline`. If exactly one distinct key appears, use it. If several appear, ask.
Do not guess.

Record context mode internally (`atlassian-mcp` / `pasted` / `mixed`). Do not put that label
in the Jira comment.

## Phase 1 — Resolve ticket + load Jira

1. Resolve the issue key.
2. Discover Atlassian/Jira MCP tools (server names and tool names vary by installation —
   search for `atlassian` / `jira` tools; **do not hard-code a server id**). Typical names,
   once discovered: `getAccessibleAtlassianResources`, `getJiraIssue`,
   `getJiraIssueRemoteIssueLinks`, `addCommentToJiraIssue`.
3. If the MCP server needs authentication, attempt it once. If that does not resolve it, or
   no Atlassian MCP is available, **do not fabricate ticket content**. Ask the user to paste
   the ticket (summary, description, acceptance criteria, relevant comments). Record the
   context mode.
4. If MCP is available: resolve `cloudId` via `getAccessibleAtlassianResources`, then load
   the issue (summary, description, comments, parent if subtask, linked issues relevant to
   scope). Request `comment` in `fields` so comments are included. Treat the **parent** as
   authoritative for subtasks — do not scope the closeout to the subtask title alone.
5. Extract: ticket key, summary, reported symptom / acceptance criteria. Prefer the ticket
   over chat paraphrase when they disagree.

## Phase 2 — Inspect the finished branch (net state)

Source of truth for what shipped is the **net diff vs the repo primary branch**, not
intermediate commits and not uncommitted junk (build dirs, `.idea`, submodules unless they
are the change).

```text
git merge-base HEAD <primary>
git log <merge-base>..HEAD --oneline
git diff <merge-base>...HEAD --stat
git diff <merge-base>...HEAD
```

If the working tree is dirty with non-junk source files, ask whether those belong in this
closeout. Otherwise ignore them.

Collect:

- Ticket key, summary, reported symptom / acceptance criteria.
- Merge-base and `git log` / `git diff <base>...HEAD` for production files.
- New or changed test files and `ZIOSK_TEST_CASE` / equivalent names (`TEST_CASE`, `it(`,
  `test(`, `[Fact]`, …) plus what each asserts. Do not dump test source into the comment.
- CMake / host-testability splits if they exist (host OBJECT libraries, `add_executable`
  test targets, `#ifdef` host vs device) so the Unit tests section can name the CI/host
  target.
- Device evidence from **this conversation** and, if a device is connected, optional
  read-only `adb devices` plus filtered `logcat`. Never invent logcat. If there is no
  device and no user-provided evidence, the Device verification section must say so
  explicitly (do not omit the section).
- Pre-existing leftover issues the user called out as out of scope.

When describing the fix, ignore `build-*`, `.idea`, and unrelated submodule noise. Harvest
test names from changed test files even if those files live under `unit-tests/` (or
equivalent); do not treat the test tree as the product fix unless the ticket was about the
harness itself.

Do not describe discarded intermediate designs unless they are required to explain the
shipped design.

### Optional device evidence (read-only)

Only if a device is already connected or the user asks. Never pull or push device content.

Prefer the workspace shell (PowerShell on Windows). Git Bash rewrites arguments that look
like Unix paths — a known Windows footgun. If you must use Git Bash, set
`MSYS_NO_PATHCONV=1` or double the leading slash (`//`).

```text
adb devices -l
adb -s <serial> logcat -d -t 200
```

Filter by relevant tags / process. Do not paste megabytes of logcat or raw customer data.
Device serial is allowed if it helps a reviewer; nothing else that looks like PII.

If `adb` is missing, no device is listed, or logcat fails, say "not captured in this run."
Do not retry as a pull/push, and do not invent lines.

## Phase 3 — Draft ONE comment 🛑

Seed from `templates/closeout-comment.template.md`. Strip HTML comments. Fill every
section. Show the user the **full comment** in chat as the exact post body — one markdown
document, not two paste blocks, not a PR description plus a separate verification note.

Ask, verbatim:

> Post this as a comment on {KEY}? Yes / edit first.

**Stop.** Do not post. If the user edits, revise, show the full comment again, and ask the
same question. Treat only an explicit yes on the currently shown body as approval
("yes", "post it", "post this"). Do not treat a vague "ok" / "lgtm" that also requests
edits as approval.

### Style (non-negotiable)

- Engineer-facing. Complete sentences.
- No agent names, plan-file paths, skill names, or "the user asked me to…".
- Lead with what is true. Symptom, then cause, then fix, then proof.
- **Root cause** must explain architecture (which processes, which events, why a backlog
  forms), not just "timeout was wrong."
- **Fix** must describe what actually shipped (call sites, live vs cached reads, defaults,
  platform gates), numbered, enough that a reviewer need not read the whole diff.
- **Unit tests:** a table of test name to what it proves about the bug, plus the host
  target name if relevant. Do not dump test source.
- **Device verification:** scenario table (path to result) plus logcat/timeline evidence
  when it exists. Call out pre-existing flashes that are not this ticket. If none was
  captured, say so in this section.
- **Conclusion:** resolved vs leftover out-of-scope.
- Do not include secrets, device PII beyond serial if useful, or raw customer data.

Keep this section order (headings may be retitled slightly, but keep this shape):

```markdown
## {KEY} — Root cause, fix, and verification
### Symptom
### Root cause
### Fix
### Unit tests
### Device verification
### Conclusion
```

### Quality bar

Bad root cause: "The timeout was too short, so we increased it."

Good root cause: which processes talk, which events they wait on, where a queue/backlog
forms, why the observed symptom follows from that — then the shipped change as a numbered
list of call sites and defaults a reviewer can check without reading the whole diff.

## Phase 4 — Post 🛑

Only after explicit yes on the exact comment body:

1. Discover the `addCommentToJiraIssue` MCP tool schema first (do not assume parameter
   names).
2. Resolve `cloudId` via `getAccessibleAtlassianResources`.
3. Call `addCommentToJiraIssue` with `issueIdOrKey`, `commentBody` equal to the approved
   markdown, and `contentFormat` equal to `markdown`. Do not pass `commentId` (that updates
   an existing comment).
4. Return the issue URL / confirmation (typically `{site}/browse/{KEY}`).

Do not edit the issue description, transition status, add worklog, or create subtasks
unless the user separately asked.

If the post fails, or `addCommentToJiraIssue` cannot be discovered, show the error and
**keep the approved text in chat** so the user can paste it.

## Guardrails

- Never post without explicit approval of the exact comment body.
- Never fabricate device results, test results, or root cause. If evidence is missing, say
  "not captured in this run."
- Net diff vs base branch equals shipped behavior. Ignore `unit-tests/` as the product
  story, `build-*`, `.idea` unless they are the change; still read changed tests for the
  Unit tests table.
- Git Bash adb path conversion: `MSYS_NO_PATHCONV=1` or a doubled leading slash. Device
  logcat is read-only; do not pull/push device content.
- Never fabricate the ticket when Atlassian MCP is unavailable; ask for pasted context.
- Do not invoke other plugins for Jira, git, or device I/O.
