---
name: pull-device-content
description: Pull Ziosk device content to a local system_depot folder via ADB. Use when the user says "pull the content", "pull device content", "mirror the device", "pull ziosk data", or wants to copy content from a connected Ziosk tablet to the PC.
---

# Pull Device Content

Pull selected trees from `/data/ziosk/` on a **user-selected** device to `C:\system_depot\<entry>\`.

## Safety (read first)

1. **Always lock a serial.** Run `adb devices -l` first. If zero devices, stop. If more than one, ask which serial. Every later `adb` call MUST use `-s <serial>`. Never use bare `adb`.
2. Physical tablets look like serial `544741…`, model `Z600`. Emulators look like `emulator-5554`, model `Android_SDK_built_for_x86`. Confirm the user wants that device.
3. **NEVER force-stop / restart** `com.ttm.zapp` or `com.ttm.rnzapp`.
4. Confirm overwrite of the local depot entry before deleting or pulling.

## Workflow

### 1. Verify device connection and lock serial

```
adb devices -l
```

Store the chosen serial as `$serial`.

### 2. Ask for the local entry name

Prompt: "What folder name under `C:\system_depot\`?" Use the name as given (`Cheddars`, `z_OliveGarden`, etc.). Do not force a `z_` prefix.

### 3. Check if folder exists

If `C:\system_depot\<entry>\` already exists, ask overwrite vs a different name.

If overwriting:

```powershell
Remove-Item -Recurse -Force "C:\system_depot\<entry>\*"
```

If new:

```powershell
New-Item -ItemType Directory -Force -Path "C:\system_depot\<entry>"
```

### 4. List device contents and confirm

```
adb -s $serial shell "ls -la /data/ziosk/"
```

**Pull by default:**
- `content/`
- `settings/`
- `Settings_Developer.xml`
- `databases/`
- `csvFile/`
- `liveDownloads/`
- `localData/`
- `jetstream/` **except** `jetstream/files/` (certs, system, temp, root db/log files only)

**Skip by default:**
- `jetstream/files/` (multi-GB blobs)
- `logs/`
- `log_storage/`
- `*.apk` and APK symlinks at root

Always confirm the list. Only pull skipped trees if the user explicitly asks.

### 5. Execute the pull

```powershell
adb -s $serial pull /data/ziosk/content "C:\system_depot\<entry>\content"
adb -s $serial pull /data/ziosk/settings "C:\system_depot\<entry>\settings"
adb -s $serial pull /data/ziosk/Settings_Developer.xml "C:\system_depot\<entry>\Settings_Developer.xml"
adb -s $serial pull /data/ziosk/databases "C:\system_depot\<entry>\databases"
adb -s $serial pull /data/ziosk/csvFile "C:\system_depot\<entry>\csvFile"
adb -s $serial pull /data/ziosk/liveDownloads "C:\system_depot\<entry>\liveDownloads"
adb -s $serial pull /data/ziosk/localData "C:\system_depot\<entry>\localData"
adb -s $serial pull /data/ziosk/jetstream/certs "C:\system_depot\<entry>\jetstream\certs"
adb -s $serial pull /data/ziosk/jetstream/system "C:\system_depot\<entry>\jetstream\system"
adb -s $serial pull /data/ziosk/jetstream/temp "C:\system_depot\<entry>\jetstream\temp"
```

Then pull non-APK root-level files under `jetstream/` (`*.db`, `*.data`, `*.log`). Do not pull `jetstream/files/`.

`adb pull` dereferences symlinks — local files are real copies.

### 6. Verify and report

```powershell
Get-ChildItem "C:\system_depot\<entry>"
Get-ChildItem "C:\system_depot\<entry>" -Recurse | Measure-Object
```

Report top-level listing, file count, and skipped paths.

## Troubleshooting

### Device not found
- Restart adb server, then `adb devices -l`. Ask the user to reconnect USB if still empty.

### Multiple devices
- Ask for the serial. Never use bare `adb`.

### Permission denied
- `adb -s $serial root` then retry. `adb unroot` when done if you rooted a tablet.

### Pull hangs
- Kill, `adb -s $serial shell echo ok`, resume per-directory.

### Folder already exists but delete fails
- Close Explorer / tools locking `system_depot`. Retry, or rename the old folder with a timestamp.

### 0 files pulled
- `adb -s $serial shell ls <path>`. Skip missing paths and note them.

### `system_depot` missing
```powershell
New-Item -ItemType Directory -Force -Path "C:\system_depot"
```
