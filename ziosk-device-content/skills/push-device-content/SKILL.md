---
name: push-device-content
description: Push Ziosk content from a local system_depot folder to a connected device via ADB. Use when the user says "push the content", "push to device", "load the device", "transfer content to device", or wants to copy content from the PC to a Ziosk tablet. Emulator dual-root bind is not this skill — use load-emulator-content in ziosk-emulator.
---

# Push Device Content

Push selected content from `C:\system_depot\<entry>\` to `/data/ziosk/` on a **user-selected** device. This skill is device-agnostic. Do not apply emulator bind-mounts here.

## Safety (read first)

1. **Always lock a serial.** Run `adb devices -l` first. If zero devices, stop. If more than one, ask which serial. Every later `adb` call MUST use `-s <serial>`. Never use bare `adb`.
2. **Never assume Z600 vs emulator.** Physical tablets look like serial `544741…`, model `Z600`. Emulators look like `emulator-5554`, model `Android_SDK_built_for_x86` / `sdk_gphone_x86`. If the user asked for a tablet, do not target an emulator, and vice versa.
3. **NEVER force-stop / restart** `com.ttm.zapp` or `com.ttm.rnzapp` without explicit user permission.
4. **Confirm overwrite** of `/data/ziosk` (or the chosen subtrees) before pushing.

Emulator-only dual-root bind (`/data/ziosk` → `/data/media/0/ziosk`) lives in sibling plugin skill `load-emulator-content`. After a generic push to an emulator, tell the user to run that skill or `Start-ZioskTestEnv.ps1` so x86 zApp can see the files.

## Workflow

### 1. Verify device connection and lock serial

```
adb devices -l
```

Pick exactly one serial. Store it as `$serial`. All examples below use `-s $serial`.

### 2. Identify the source folder

Ask: "Which restaurant content should I push?" then list **every** depot child (not only `z_*`):

```powershell
Get-ChildItem "C:\system_depot" -Directory | Select-Object Name
```

Use `C:\system_depot\<entry>\` exactly as named (`Cheddars`, `FogoPro`, `z_OliveGarden`, etc.).

### 3. Check device state

```
adb -s $serial shell "ls -la /data/ziosk/"
```

Note whether `/data/ziosk` is a real directory or a symlink. If it's a symlink, report where it points.

### 4. Confirm before pushing

Show the user:

- Source: `C:\system_depot\<entry>\` (top-level listing)
- Destination: `/data/ziosk/` on serial `$serial`
- **Will push:** `content/`, `settings/`, root `Settings_Developer.xml` (and other small roots if present and requested)
- **Skip by default:** `jetstream/files`, `logs`, `log_storage`, `*.apk`
- Warning: this overwrites matching paths on the device

Always wait for explicit confirmation. Only include `jetstream/files` if the user explicitly asks.

### 5. Check free space

```
adb -s $serial shell df /data
```

Abort with sizes if `/data` is too small for the slim tree. Full `jetstream/files` can fill a 10G emulator image — that is why it is skipped.

### 6. Execute the slim push

`adb root` first if the destination is not writable (common on emulator; tablets often already allow `/data/ziosk`).

```powershell
adb -s $serial push "C:\system_depot\<entry>\content\." /data/ziosk/content/
adb -s $serial push "C:\system_depot\<entry>\settings\." /data/ziosk/settings/
```

If the source has a root `Settings_Developer.xml`:

```powershell
adb -s $serial push "C:\system_depot\<entry>\Settings_Developer.xml" /data/ziosk/Settings_Developer.xml
```

Do **not** `adb push` the entire depot tree. That copies `jetstream/files`.

### 7. Permissions

On tablets, world-rwx is typical and chmod is usually unnecessary. On emulator, `chmod -R 777 /data/ziosk/` is a silent no-op on FUSE (`660`/`771`, group `sdcard_rw`) — do not chase it.

If a tablet push fails with permission denied:

```
adb -s $serial root
```

then retry the push. `adb unroot` when done if you rooted a tablet. Never `am force-stop` zapp/rnzapp to "pick up" content unless the user approved.

### 8. Verify and report

```
adb -s $serial shell "ls -la /data/ziosk/"
adb -s $serial shell "ls /data/ziosk/content/"
```

Report what was pushed and what was skipped. Suggest the user restart zapp **only if they approve**. For emulator targets, also say: run `load-emulator-content` bind step or `Start-ZioskTestEnv.ps1` so `/sdcard/ziosk` and `/data/ziosk` share one inode.

## Troubleshooting

### Device not found
- `adb kill-server && adb start-server` then `adb devices -l`
- If still none, ask the user to reconnect USB

### Multiple devices
- Do not pick automatically. Ask for the serial.

### Permission denied
- `adb -s $serial root` then retry. Do not chmod-recurse unless the user asked.

### Push hangs
- Kill the push, `adb -s $serial shell echo ok`, resume per-directory.

### No space left
- `adb -s $serial shell df /data/`
- Report needed vs free. Do not delete device folders unless the user names them.

### Source folder missing
- List all `C:\system_depot` children and ask again.

### Content not showing after push
- Ask permission before any zapp/rnzapp restart. Do not force-stop on your own.
- Emulator: missing bind-mount is the usual cause — use `load-emulator-content`.
