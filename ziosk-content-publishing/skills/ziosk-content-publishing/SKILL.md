---
name: ziosk-content-publishing
description: Publishes an approved Ziosk layout fix through guarded SVN .layx and generated-artifact commits. Use when a tested Layout.xml change is ready to move into its LayoutComposer source and SVN export working copy.
---

# Ziosk Content Publishing

Load `rules/review-ai-operation-plan.mdc` before any mutation.

## Inputs

Require the tested deployed path, approved semantic change, exact deployed XML delta, source project or `.fsp` clue, and desired commit message. If any is missing, stop and request it.

Use `C:\ReposForAI\svn` and `C:\exports` only as validated defaults. Prefer available SVN tooling; use the installed `svn` CLI only when needed.

## Source `.layx` commit

1. Read-only: trace the deployed feature to its `.fsp` and then the matching checked-out LayoutComposer project. Inspect SVN status and identify the source `.layx`.
2. Present an AI-generated source-edit plan. Include the semantic translation from generated XML to `.layx`, current revision, exact path, expected diff, commit message, verification, and rollback.
3. After step approval, edit only the approved `.layx`. Show the full SVN diff, exact affected file list, and proposed message.
4. Obtain approval of that exact diff, file list, and message. Commit only those files.
5. Record the revision and rollback command. The user now runs LayoutComposer manually to generate artifacts.

## Generated artifact workflow

1. Ask the user for the generated output path. Inspect it read-only and verify the approved behavior appears in `Layout.xml` and any expected generated assets.
2. Recommend retesting the generated output on the connected device. The user can explicitly continue without retesting.
3. Identify the artifact working copy and likely destination using the existing directory structure and build configuration. This is an evidence-based best guess, not certainty.
4. Before working-copy reset, inventory tracked modifications and unversioned or ignored items. Show what would be discarded. The user must explicitly approve that discard and perform the full TortoiseSVN reset themselves: recursive revert, removal of selected unversioned or ignored items, cleanup, then update.
5. Verify the resulting working-copy status read-only. If it is not clean, stop.
6. Present a staging plan with generated sources, guessed destinations, overwrite effects, verification, and rollback. State that the user should independently review the staged diff in TortoiseSVN.
7. After approval, copy only the approved generated artifacts. Inspect SVN status and validate each resulting diff against the approved change.
8. Show the exact staged file list and reuse the approved source `.layx` commit message verbatim. Obtain final approval, commit, then report revision, clean status, and rollback command.

## Guardrails

- Do not copy a deployed `Layout.xml` over `.layx`; implement the approved semantic change in the source format.
- Do not invoke LayoutComposer, BuildTool, or customer-config publication.
- Do not discard working-copy changes or unversioned files. The user performs approved TortoiseSVN reset actions manually.
- Stop on an unexpected source diff, generated artifact, dirty post-reset status, or destination ambiguity.
