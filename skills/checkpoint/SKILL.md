---
name: checkpoint
description: "Extract durable facts from the current conversation and write them to per-effort Tier 2 memory (.agent-notes/<effort-key>.md, gitignored but Cursor-indexed) BEFORE compaction. A no-argument run is a Tier 2 sweep only — it never auto-edits curated Tier 3 files (AGENTS.md, docs/adr/). Use /checkpoint promote <item> to explicitly lift a chosen Tier 2 entry to AGENTS.md or docs/adr/. Use when the chat is getting long, before /summarize or /handoff, at task or subtask boundaries, when context feels bloated, or when the user says 'checkpoint', 'save context', 'pin what matters', 'externalize memory', or 'write down what we decided'."
argument-hint: "(optional) promote <item> | focus bucket | effort key e.g. PROJ-123"
---

# Checkpoint

Externalize durable memory to files BEFORE compacting the chat. `/summarize` and `/handoff` compress the chat but don't save the precious bits first — run this, then compact safely.

## Tiers

- **Tier 1 — chat scratchpad**: the conversation, ephemeral.
- **Tier 2 — `.agent-notes/<effort-key>.md`** (gitignored, Cursor-indexed, per-effort/issue-scoped): auto-written during work and by this skill. Branch switches and parallel issues don't collide.
- **Tier 3 — `AGENTS.md` + `docs/adr/NNNN-*.md`** (curated, repo-tracked): modified ONLY by `/checkpoint promote <item>` or explicit user instruction. Never auto-edited.

No `CONTEXT.md` in this workflow — `AGENTS.md` is the stable project memory. Existing projects may still have one; treat it as a legacy fallback only, never create or update it.

Skill-owned evidence archives remain separate from Tier 2. For example,
`C:/devInvestigate/<IssueKey>/` holds complete investigation evidence for human
tracking; `.agent-notes/<IssueKey>.md` stores only concise state, conclusions, open
questions, and links to specific archive files. Never copy raw evidence or complete
reports into agent memory.

## Derive the effort key (identical to /resume)

1. Explicit first — an effort key / issue id given as argument (e.g. `PROJ-123`, `issue-1142`) wins; use it verbatim.
2. Else infer from branch — `git branch --show-current` (fallback `git rev-parse --abbrev-ref HEAD`); if the branch contains an issue key token matching `[A-Z][A-Z0-9_]*-\d+` (e.g. `PROJ-123-fix-login` -> `PROJ-123`), use the first match.
3. Else branch slug — slugify the branch: replace `/`, spaces, and path-unsafe chars with `-`; lowercase (e.g. `feature/login` -> `feature-login`).
4. Else `default` — not a git repo and no argument.

## `/checkpoint` (no argument, or a focus bucket) — Tier 2 sweep

1. Derive the effort key (above). Ensure `.agent-notes/` is gitignored and Cursor-indexed (below).
2. Scan the chat for durable facts and write each to the right Tier 2 bucket (below). **Do not touch Tier 3** — no edits to `AGENTS.md` or `docs/adr/`.
3. Create `.agent-notes/<effort-key>.md` from the template if missing; append if it exists (drafts and Progress are append-only).
4. Report exactly what was externalized (file + bucket + fact).
5. Recommend `/summarize` (same chat) or `/handoff <goal>` (fresh agent) — now safe.

If the argument is a focus phrase (e.g. "decisions only", "progress"), narrow the sweep to that bucket and derive the effort key normally.

## `/checkpoint promote <item>` — lift one Tier 2 entry to Tier 3

Explicit and specific — never bulk promote. Steps:

1. Identify the selected entry in `.agent-notes/<effort-key>.md`. If the item reference is ambiguous in a way that materially changes destination, ask the user before writing.
2. Route by kind:
   - **Accepted + architecturally significant decision** (final, and its consequences outlive this issue) → write `docs/adr/NNNN-short-title.md` from the ADR template and add a one-line index entry to `AGENTS.md` `## Accepted decisions`.
   - **Tactical issue-local decision** (only matters inside this issue) → stays in Tier 2; do not create an ADR.
   - **Confirmed reusable gotcha** → `AGENTS.md` `## Gotchas`.
   - **Confirmed reusable fact** (architecture / key location / stack / glossary) → the matching `AGENTS.md` section.
3. **Preserve history**: do not move or remove the Tier 2 entry. Append a promotion marker to it, e.g. `*(promoted 2026-07-10 -> docs/adr/0007-foo.md)*`.
4. Report proposed and actual file edits (path + what changed). Make no commits.

## Tier 2 buckets (`.agent-notes/<effort-key>.md`)

- `## Decisions (draft)` — context / options / current lean + why. Promote to ADR only when final + architecturally significant.
- `## Gotchas (draft)` — branch-local gotchas not yet confirmed reusable. Promote to `AGENTS.md` once confirmed.
- `## Facts (draft)` — stable facts not yet promoted (architecture, key locations, stack, glossary).
- `## Progress` — append-only: done / in-progress / blocked / next, dated.
- `## Conclusions` — concise evidence-backed conclusions needed to continue.
- `## Open questions` — unresolved questions and the evidence needed to answer them.
- `## Evidence links` — specific paths to complete evidence stored by the active skill.
- `## Notes` — active bug specifics (exact error strings, repro steps) and misc branch-local notes.

## What is NOT durable (skip)

The exploration process, dead ends, verbose tool output you already digested (keep
the location/signature, not the dump), clarification back-and-forth once a decision
is reached, and anything already in an artifact. For skill-owned evidence archives,
store a concise conclusion and a specific path—not the artifact contents.

Per-fact filter: "If the chat vanished now, would files-only block or slow me?" No → skip. "Is this the answer, or the process of finding the answer?" Process → skip.

## Ensure `.agent-notes/` is gitignored and Cursor-indexed

Before Tier 2 writes:

1. If this is a git repo, make sure the workspace-root `.gitignore` contains a `.agent-notes/` line; create/append if missing.
2. Make sure the workspace-root `.cursorignore` exists and its last matching rule for this directory is `!.agent-notes/`. Preserve existing rules and append this rule if needed.

Cursor honors `.gitignore` during indexing; the `.cursorignore` negation keeps Tier 2 notes semantically indexable while they remain untracked.

## Rules

- No-argument `/checkpoint` writes **Tier 2 only**. Never auto-edit Tier 3 or create/update `CONTEXT.md`.
- **Never write secrets** (API keys, credentials, tokens, PII, security-sensitive internals) into any file. Redact or skip.
- **Append-only** for Progress, draft decisions, and the ADR log; never rewrite history.
- Create missing files from the templates below.

## Templates (create if missing)

`.agent-notes/<effort-key>.md` (gitignored and Cursor-indexed; drafts and Progress append-only):

```
# Effort: <effort-key> (branch: <branch>)
## Decisions (draft)
- <draft decision>: context / options / current lean + why
## Gotchas (draft)
- <branch-local gotcha not yet confirmed>
## Facts (draft)
- <stable fact not yet promoted>
## Progress
### <date> — <goal>
- Done:
- In progress:
- Blocked:
- Next:
## Conclusions
- <concise evidence-backed conclusion needed to resume>
## Open questions
- <question and what evidence would resolve it>
## Evidence links
- <specific path> — <why it matters>
## Notes
- <active bug: exact error string, repro steps; misc branch-local notes>
```

`AGENTS.md` (workspace root, Tier 3):

```
# AGENTS.md — <project>
## Project overview
## Stack
## Key locations
## Domain glossary
## Accepted decisions (newest first — one-line index; full ADRs in docs/adr/)
- [date] <one-liner> -> docs/adr/NNNN-short-title.md
## Gotchas
## Memory Map
- Tier 1 — this chat (scratchpad, ephemeral).
- Tier 2 — .agent-notes/<effort-key>.md: per-effort issue memory, gitignored but Cursor-indexed; auto-written during work and by /checkpoint.
- Tier 3 — this file + docs/adr/NNNN-*.md: curated, repo-tracked; modified only via /checkpoint promote <item> or explicit instruction.
- Skill-owned evidence archives contain complete evidence for human tracking; Tier 2 contains concise state and specific links only.
- Cold start: derive effort key (explicit issue > branch issue key > branch slug > default), read .agent-notes/<key>.md, then use the Accepted decisions index to open only the ADRs this effort touches. Run /resume for a ready-made briefing.
- Legacy: read CONTEXT.md only as a fallback if this file is absent or points to it; never create or update it.
```

`docs/adr/NNNN-short-title.md`:

```
# ADR NNNN: <title>
Date: <date>
Status: Accepted
## Context
## Options considered
## Decision (and why)
## Consequences / why not the others
```

## After checkpointing

- Stay in this chat → `/summarize`.
- Fresh agent → `/handoff <next goal>` (references the artifacts by path).
- On a schedule → `/loop checkpoint <interval>`.
