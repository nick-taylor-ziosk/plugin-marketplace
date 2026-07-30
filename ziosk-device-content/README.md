# Ziosk Device Content

Provides targeted ADB inspection, pull, and push workflows for Ziosk tablet content.

The plugin understands `/data/ziosk`, JetStream symlinks, and `C:\system_depot` snapshots. It transfers only paths the user requests and requires a reviewable, explicit plan before changing device or local content.

It does not mirror a device, transfer APK blobs by default, switch device symlinks, or change permissions unless those actions are separately requested and approved.
