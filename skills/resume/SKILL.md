---
name: resume
description: "Rehydrate after compaction or a new chat: read AGENTS.md and .agent-notes/<effort-key>.md, bind those notes as ground truth for this turn, rename the chat tab to the effort, and continue from Progress → Next (or the user's new goal). Use after /checkpoint + /summarize, on a fresh chat for an existing effort, after /handoff, or when the user says 'resume', 'rehydrate', 'use the notes', 'pick up where we left off', 'brief me', or 'where were we'."
argument-hint: "(optional) effort key or issue id e.g. PROJ-123"
---

# Resume

Rehydrate durable memory into the active turn. Indexing alone is not enough — this skill **must read** the notes and **bind** them so work continues from files, not from a lossy chat summary.

Read-only on disk (except the chat tab title): do not mutate memory files unless the user separately asks.

## Tiers (same as /checkpoint)

- **Tier 1 — chat scratchpad**: the conversation, ephemeral.
- **Tier 2 — `.agent-notes/<effort-key>.md`** (gitignored, Cursor-indexed, per-effort): working memory for this effort.
- **Tier 3 — `AGENTS.md` + `docs/adr/NNNN-*.md`**: curated project memory.

## Steps

1. **Derive the effort key** (identical to /checkpoint):
   1. Explicit first — argument effort key / issue id wins; use verbatim.
   2. Else branch issue key — `git branch --show-current` (fallback `git rev-parse --abbrev-ref HEAD`); first `[A-Z][A-Z0-9_]*-\d+` token wins.
   3. Else branch slug — replace `/`, spaces, path-unsafe chars with `-`; lowercase.
   4. Else `default`.

2. **Read `AGENTS.md`** — sections relevant to this effort (overview, stack, key locations, glossary, Accepted decisions index, Gotchas, Memory Map).

3. **Read `.agent-notes/<effort-key>.md`.** If missing, say so and stop binding; ask whether to `/checkpoint` first or continue without Tier 2. Still rename using the effort key alone when known.

4. **Rename the chat** (below).

5. **Open only relevant ADRs** from the Accepted decisions index plus Tier 2 ADR/issue references. Do not load every ADR.

6. **Evidence links** — list paths in the ack; open a linked artifact only when required for the current goal. Never ingest a whole evidence archive.

7. **Legacy fallback** — if `AGENTS.md` is absent or points to `CONTEXT.md`, read `CONTEXT.md` only as fallback. Never create or update it.

8. **Bind as ground truth** for the rest of this turn (state this explicitly):
   - Conclusions, Decisions (draft), Gotchas, Facts, Notes = authoritative unless current code/evidence clearly contradicts them.
   - Do **not** re-derive answers already recorded in Tier 2.
   - On contradiction: prefer fresh code/evidence, call out the conflict, and suggest `/checkpoint` to update notes.
   - Open questions stay open until resolved with evidence.

9. **Continue**:
   - If the user gave a goal this turn → apply the bound notes to that goal.
   - Else → continue from the latest `Progress → Next` (then In progress / Blocked).
   - If Next is empty → brief only and ask what to do.

10. **Mandatory closing line** (exactly this shape):

   `Using: .agent-notes/<effort-key>.md (<n> conclusions, <m> open questions). Next: <one-line next action>.`

## Rename chat

Invoking `/resume` authorizes a tab rename:

1. Call `cursor-app-control` → `rename_chat` with title:
   - Prefer `<effort-key> — <short goal or Next>` (em dash).
   - Goal/Next from Tier 2 Progress or the user's goal this turn; keep the whole title ≤ 80 chars (hard max 200).
   - If there is no useful goal/Next, use `<effort-key>` alone.
   - Never invent an effort key or goal that is not in the notes/argument/branch/user message.
2. If rename fails (chat unidentified), note it once and continue — do not retry in a loop.

## Briefing (keep short)

Before or while continuing, surface only what is needed: effort key + branch; Progress; conclusions; open questions; draft decisions; relevant accepted decisions (ADR paths); gotchas; facts; evidence paths. Do not dump the whole file verbatim.

## Rules

- **Read-only** on memory files (chat tab rename via `rename_chat` is allowed). Mutations → `/checkpoint` or `/checkpoint promote <item>`.
- Never claim state not in the files.
- Do not rely on semantic index hits alone — always **Read** the Tier 2 file.
- Do not load all ADRs or whole evidence archives.
- Never write secrets; never commit or push.
