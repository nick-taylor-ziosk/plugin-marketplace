# Frontend Plugin Marketplace

Home for the Frontend team's experimental and personal Cursor plugins and skills.

A marketplace surfaces plugins that can be installed in Cursor. Installing a plugin exposes the skills bundled with that plugin.

## Add the marketplace in Cursor

1. Clone this repository:

```powershell
git clone "https://dev.azure.com/ziosk/AI%20PlayPen/_git/checkpoint" "frontend-plugin-marketplace"
```

2. Open Cursor and select **Customize**.
3. Choose **Add Plugins from Folder** and select the cloned `frontend-plugin-marketplace` repository.
4. Cursor loads `.cursor-plugin/marketplace.json` and displays the available plugins under `frontend-plugin-marketplace`.
5. Install the plugin you want. Its bundled skills then appear in **Customize → Skills** and are available from Agent chat.

## Available plugins

### Checkpoint

Checkpoint preserves durable project context before chat compaction or handoff.

- `/checkpoint` writes durable, effort-scoped context to `.agent-notes/`.
- `/checkpoint <focus>` limits the sweep to a specific bucket.
- `/checkpoint promote <item>` promotes one accepted fact, gotcha, or decision into tracked project documentation.

After installing the Checkpoint plugin, invoke the skill from Agent chat:

```text
/checkpoint
```

The references to `/resume`, `/summarize`, `/handoff`, and `/loop` are companion workflows and are not bundled with this plugin.
