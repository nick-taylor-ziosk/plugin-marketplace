---
name: push-device-content
description: Push Ziosk content from a local system_depot folder to a connected device via ADB. Use when the user says "push the content", "push to device", "load the device", "transfer content to device", or wants to copy content from the PC to a Ziosk tablet.
---

# Push Device Content

Push content from `C:\system_depot\z_<restaurantName>\` to `/data/ziosk/` on a connected Ziosk device.

## Workflow

### 1. Verify device connection

```
adb devices -l
```

If no device or multiple devices, ask the user to clarify.

### 2. Identify the source folder

Ask: "Which restaurant content should I push?" then list available folders:

```powershell
Get-ChildItem "C:\system_depot" -Directory -Filter "z_*" | Select-Object Name
```

If user specifies a name, use `C:\system_depot\z_<name>\`.

### 3. Check device state

```
adb shell "ls -la /data/ziosk/"
```

Note whether `/data/ziosk` is a real directory or a symlink. If it's a symlink, report where it points.

### 4. Confirm before pushing

Show the user:
- Source: `C:\system_depot\z_<name>\` (with directory listing)
- Destination: `/data/ziosk/` on the connected device
- What will be pushed (all non-APK content)
- Warning: this will overwrite existing content on the device

Always wait for explicit confirmation.

### 5. Create target symlink if needed

If the user wants to keep content separate from the current `/data/ziosk` target, offer to create a new folder and symlink:

```
adb shell "mkdir -p /data/z_<name>"
adb shell "rm -rf /data/ziosk"
adb shell "ln -s /data/z_<name> /data/ziosk"
```

### 6. Execute the push

Push the entire folder at once:

```powershell
adb push "C:\system_depot\z_<name>\." /data/ziosk/
```

This pushes all contents including `Settings_Developer.xml`, `content/`, `settings/`, etc. in one transfer.

### 7. Fix permissions

Use `adb root` to get full permissions, then chmod:

```
adb root
adb shell "chmod -R 777 /data/ziosk/"
adb unroot
```

If `adb root` fails, the device may not support it — try `adb shell su -c "chmod -R 777 /data/ziosk/"` as a fallback.

### 8. Verify and report

```
adb shell "ls -la /data/ziosk/"
adb shell "ls /data/ziosk/content/"
```

Report what was pushed. Suggest rebooting the device or force-stopping apps to pick up new content.

## Troubleshooting

Handle these common issues automatically without asking the user unless stuck:

### Device not found
- Run `adb kill-server && adb start-server` then retry `adb devices`
- If still no device, check for stale ADB processes: `tasklist | findstr adb`
- Kill stale processes and retry
- If still failing, ask user to reconnect the USB cable

### Permission denied on push or chmod
- Run `adb root` first, then retry the push or chmod
- After done, run `adb unroot` to restore normal mode
- If `adb root` fails, try `adb shell su -c "chmod -R 777 /data/ziosk/"` as fallback
- If neither works, ask the user — the device may be a locked production build

### Push hangs or is extremely slow
- Kill the push, verify connection with `adb shell echo ok`
- If disconnected, wait for reconnection and resume from where it stopped
- Push subdirectories individually to isolate the bottleneck

### "No space left on device"
- Check available space: `adb shell df /data/`
- Report how much space is needed vs available
- Suggest removing old content folders (`z_*`) the user no longer needs: `adb shell ls -la /data/z_*`

### Symlink issues
- If `/data/ziosk` is a symlink but the target doesn't exist, create the target directory first
- If the user wants to switch which config is active, remove the old symlink and create a new one — always confirm before removing

### Source folder missing or empty
- If `C:\system_depot\z_<name>` doesn't exist, list available `z_*` folders and ask user to pick
- If a subdirectory is missing from the source (e.g., no `Common/`), warn the user — this may cause rendering issues on device

### Content not showing after push
- Force-stop all Ziosk apps: `adb shell am force-stop com.ttm.zapp && adb shell am force-stop com.ttm.rnzapp && adb shell am force-stop com.ttm.rnst`
- If still not working, suggest a full device reboot: `adb reboot`
- Check if the symlink is pointing to the right folder
