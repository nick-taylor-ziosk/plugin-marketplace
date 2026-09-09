---
name: pull-device-content
description: Pull Ziosk device content to a local system_depot folder via ADB. Use when the user says "pull the content", "pull device content", "mirror the device", "pull ziosk data", or wants to copy content from a connected Ziosk tablet to the PC.
---

# Pull Device Content

Pull `/data/ziosk/` from a connected Ziosk device to `C:\system_depot\z_<restaurantName>\`.

## Workflow

### 1. Verify device connection

```
adb devices -l
```

If no device or multiple devices, ask the user to clarify.

### 2. Ask for the restaurant name

Prompt: "What restaurant name should I use? The folder will be `C:\system_depot\z_<name>\`."

### 3. Check if folder exists

If `C:\system_depot\z_<name>\` already exists, ask:
> "z_<name> already exists in system_depot. Overwrite the contents or pick a different name?"

If overwriting, delete existing contents first:
```powershell
Remove-Item -Recurse -Force "C:\system_depot\z_<name>\*"
```

If new, create it:
```powershell
New-Item -ItemType Directory -Force -Path "C:\system_depot\z_<name>"
```

### 4. List device contents and confirm

```
adb shell "ls -la /data/ziosk/"
```

Show the user what will be pulled and what will be skipped. Always confirm before pulling.

**Pull these directories:**
- `content/`
- `csvFile/`
- `databases/`
- `jetstream/` (APK files removed after pull)
- `liveDownloads/`
- `localData/`
- `log_storage/`
- `logs/`
- `settings/`

**Pull these files:**
- `Settings_Developer.xml`
- Any other non-APK root-level files

**Always skip:**
- `.apk` files and APK symlinks at root (`JetStream_Agent.apk`, `adseeder.apk`, `resilio.apk`, `starlink.apk`, `ztp.apk`, etc.)

### 5. Execute the pull

List non-APK directories and files on the device, then pull only those:

```powershell
adb pull /data/ziosk/content "C:\system_depot\z_<name>\content"
adb pull /data/ziosk/csvFile "C:\system_depot\z_<name>\csvFile"
adb pull /data/ziosk/databases "C:\system_depot\z_<name>\databases"
adb pull /data/ziosk/jetstream/certs "C:\system_depot\z_<name>\jetstream\certs"
adb pull /data/ziosk/jetstream/system "C:\system_depot\z_<name>\jetstream\system"
adb pull /data/ziosk/jetstream/temp "C:\system_depot\z_<name>\jetstream\temp"
# Then pull all root-level files in jetstream (*.db, *.data, *.log, etc.)
# Skip jetstream/files/ — it contains multi-GB APK blobs
adb pull /data/ziosk/liveDownloads "C:\system_depot\z_<name>\liveDownloads"
adb pull /data/ziosk/localData "C:\system_depot\z_<name>\localData"
adb pull /data/ziosk/log_storage "C:\system_depot\z_<name>\log_storage"
adb pull /data/ziosk/logs "C:\system_depot\z_<name>\logs"
adb pull /data/ziosk/settings "C:\system_depot\z_<name>\settings"
adb pull /data/ziosk/Settings_Developer.xml "C:\system_depot\z_<name>\Settings_Developer.xml"
```

Skip APK files and symlinks (e.g. `JetStream_Agent.apk`, `adseeder.apk`, `resilio.apk`, `starlink.apk`, `ztp.apk`) — do not pull them, do not clean up after. This avoids wasting time transferring large APKs.

### 6. Verify and report

```powershell
Get-ChildItem "C:\system_depot\z_<name>" -Recurse | Measure-Object
Get-ChildItem "C:\system_depot\z_<name>"
```

Report total file count and top-level directory listing.

## Troubleshooting

Handle these common issues automatically without asking the user unless stuck:

### Device not found
- Run `adb kill-server && adb start-server` then retry `adb devices`
- If still no device, check if multiple ADB instances are running: `tasklist | findstr adb`
- Kill stale ADB processes and retry
- If still failing, ask user to reconnect the USB cable

### Permission denied on pull
- Run `adb root` then retry the pull
- After done, run `adb unroot` to restore normal mode
- If `adb root` fails, try `adb shell su -c "chmod -R 777 /data/ziosk/"` then retry
- If neither works, pull what you can and report which files were skipped

### Pull hangs or is extremely slow
- Kill the pull, check device connection with `adb shell echo ok`
- If device disconnected, wait for reconnection and resume from where it stopped
- For large folders (`content/`, `jetstream/`), pull subdirectories individually to isolate the problem

### Folder already exists but delete fails
- Check if any process has files locked: close FileZilla, Windows Explorer, or other tools accessing `system_depot`
- Retry the delete
- If still failing, rename the old folder with a timestamp suffix and create a fresh one

### ADB pull reports "0 files pulled"
- Verify the source path exists on device: `adb shell ls <path>`
- Check if the folder is empty on device — if so, create an empty folder locally and move on
- If path doesn't exist, skip it and note it in the report

### `system_depot` doesn't exist
- Create it: `New-Item -ItemType Directory -Force -Path "C:\system_depot"`
