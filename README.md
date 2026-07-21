# Frontend Plugin Marketplace

Home for the Frontend team's experimental and personal Cursor plugins and skills.

A marketplace surfaces plugins that can be installed in Cursor. Installing a plugin exposes the skills, commands, and rules bundled with that plugin.

## Add the marketplace in Cursor

1. Clone this repository:

```powershell
git clone "https://dev.azure.com/ziosk/AI%20PlayPen/_git/frontend-plugin-marketplace"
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

### Legacy Coverage

Legacy Coverage turns branch-aware Cobertura coverage into ratified, non-tautological Catch2/Trompeloeil unit tests for the legacy C++ codebase, via a five-phase pipeline.

- `/cov-test` is the orchestrator — read it first, confirm the target folder, then run the phases in order.
- `/cov-1-pull` → `/cov-2-scenarios-qa` → `/cov-3-plan` → `/cov-4-implement` → `/cov-5-diff`, with human review gates (🛑) at the scenario-ratification, plan-approval, and failing-assertion-review steps.
- Bundles two governing rules (`spec-sheet-methodology.mdc`, `test-generation-standards.mdc`) and a `coverage-findings.template.md` to seed the persistent findings tracker.

After installing the Legacy Coverage plugin, seed the findings tracker once per workspace (see the plugin's own `README.md` for details), then invoke the orchestrator from Agent chat:

```text
/cov-test
```
