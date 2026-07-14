# Checkpoint

Home for the Frontend team's experimental and personal Cursor skills.

A Cursor plugin that preserves durable project context before chat compaction or handoff.

## Included skill

- `/checkpoint` writes durable, effort-scoped context to `.agent-notes/`.
- `/checkpoint <focus>` limits the sweep to a specific bucket.
- `/checkpoint promote <item>` promotes one accepted fact, gotcha, or decision into tracked project documentation.

## Local installation

Copy this repository into:

```text
~/.cursor/plugins/local/checkpoint
```

On Windows, link the working copy for live development:

```powershell
New-Item -ItemType Junction `
  -Path "$HOME\.cursor\plugins\local\checkpoint" `
  -Target $PWD.Path
```

The manifest must remain at:

```text
~/.cursor/plugins/local/checkpoint/.cursor-plugin/plugin.json
```

Reload Cursor with **Developer: Reload Window**, then confirm the skill appears under **Customize → Skills → Agent Decides**.

## Usage

Invoke the skill from Agent chat:

```text
/checkpoint
```

The references to `/resume`, `/summarize`, `/handoff`, and `/loop` are companion workflows and are not bundled with this plugin.
