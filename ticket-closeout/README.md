# Ticket Closeout

Drafts a finished-ticket write-up — root cause, fix, unit tests, device verification, and
conclusion — from the current branch and optional device evidence, then posts it as **one**
review-gated Jira comment.

This plugin is complementary to, and fully independent of, [Ticket Tests](../ticket-tests):
Ticket Tests generates tests that prove intended behavior; Ticket Closeout writes the engineer
closeout comment after the work is done. Neither plugin depends on the other, and this plugin
does not depend on zl3, Checkpoint, or any other plugin, skill, or credential store — it talks
to Atlassian MCP directly.

## What's bundled

- **Skill** (`skills/ticket-closeout/SKILL.md`) — the single entry point: resolve the ticket →
  load Jira → inspect the finished branch → draft one comment → stop for review → post only
  after an explicit yes.
- **Template** (`templates/closeout-comment.template.md`) — the comment skeleton (section order
  plus short guidance comments the agent strips before showing or posting).

## Prerequisites

- An Atlassian (Jira) MCP server configured and authenticated in Cursor. If none is available,
  the workflow falls back to pasted ticket text — it never fabricates the ticket.
- Git, with the current branch containing the finished work and a resolvable merge-base against
  the repository's primary branch (`master` / `main`).
- Optional: a connected tablet and `adb` on `PATH` if you want live logcat in the Device
  verification section. Device access is read-only (no pull/push). Closeout still runs without
  a device; that section then states that verification was not captured in this run.

No manual setup step is required. This plugin does not write tracking files into the product
repo.

## Usage

Invoke the skill from Agent chat:

```text
/ticket-closeout FE-12345
```

Or, from a branch already named or committed with the ticket key (for example
`feature/FE-13644-…`):

```text
/ticket-closeout
```

If no key is given, the skill infers it from the current git branch name or recent commit
messages and asks only when inference is ambiguous.

The workflow stops for your review at two points (🛑):

1. **Draft approval** — the full comment is shown in chat. You are asked: *Post this as a
   comment on {KEY}? Yes / edit first.*
2. **Post** — Jira is written only after an explicit yes on that exact comment body. Edits
   produce a new draft and another yes/edit prompt. A failed post leaves the approved text in
   chat so you can paste it.

## Artifacts

- **Durable:** the Jira comment on the ticket. That is the record.
- **Not created:** no run file, findings tracker, or other tracking file in the product repo.

## Non-negotiable guardrails

1. **No post without an explicit yes** on the exact comment body.
2. **Never fabricate** device results, test results, root cause, or ticket text. Missing
   evidence is written as "not captured in this run."
3. **Net diff vs the primary branch** is shipped behavior. Intermediate commits and
   uncommitted junk (`build-*`, `.idea`, unrelated submodules) are not the story.
4. **One comment, one document** — not a PR description plus a separate verification note.
5. **Self-contained** — Atlassian context is loaded directly via MCP, with a pasted-context
   fallback. No other plugin is invoked.
6. **Jira writes are comment-only** — the skill does not edit the description, transition
   status, add worklog, or create subtasks unless you separately ask.
