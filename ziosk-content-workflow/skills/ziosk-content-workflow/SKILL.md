---
name: ziosk-content-workflow
description: Guides iterative, review-gated edits and device testing of an active Ziosk Layout.xml before handing an accepted fix to SVN publication. Use when a user wants to change, test, or fix a device layout or dynamicui Layout.xml.
---

# Ziosk Content Workflow

Load `rules/review-ai-operation-plan.mdc` before any mutation.

## Scope

This skill changes an explicitly identified deployed `Layout.xml`, usually under `/data/ziosk/content/dynamicui/<feature>` or a local `C:\system_depot\<entry>\content\dynamicui\<feature>` snapshot. It stops after the user accepts the tested behavior for publication.

`Layout.xml` is generated output. It is not the `.layx` source that will later be committed.

## Workflow

1. Establish the editing target: connected device or local snapshot, feature, exact `Layout.xml`, intended behavior, and test method.
2. Read the target and the relevant XML element. If more than one candidate matches, ask the user to choose. Do not guess binding IDs, module IDs, scene structure, or widget contracts.
3. For unfamiliar XML elements or binding-sensitive changes, pause and ask for the required runtime contract or use an available read-only layout/runtime adviser. Do not make a speculative edit.
4. Present the review-gated edit plan with the before/after snippet, exact path, affected element, expected behavior, testing method, and recovery path.
5. After approval, make only the approved XML edit. Read back the changed section and report the exact result.
6. If testing on a connected device requires a transfer, use the targeted device-content workflow or show a separately approved transfer plan. Do not overwrite unrelated device content.
7. Repeat only after the user reports test results and approves a revised plan when scope changes.
8. When the user declares the behavior ready to publish, record the approved semantic change, tested deployed path, exact XML delta, and desired commit message. Hand these to `ziosk-content-publishing`.

## Boundaries

- Do not commit SVN, run LayoutComposer, copy generated artifacts, run BuildTool, or publish a customer configuration.
- Do not change C++ or Java code.
- Do not assume a local snapshot and the connected device are synchronized.
- If the device-content or publishing companion plugin is unavailable, explain the required next action and do not substitute a broader destructive operation.
