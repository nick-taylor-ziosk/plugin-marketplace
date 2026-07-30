# Ziosk Platform Context

Read-only context for Ziosk tablet, BOH, JetStream, and layout-content workflows.

Install this plugin when working with Ziosk device content or layout publication. It provides terminology and pipeline boundaries; it does not transfer device data, edit layouts, or publish SVN changes.

Companion plugins:

- `ziosk-device-content` for requested ADB inspection and transfer.
- `ziosk-content-workflow` for local device `Layout.xml` changes.
- `ziosk-content-publishing` for the guarded `.layx` and generated-artifact SVN flow.
