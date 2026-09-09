---
name: run-ziosk-emulator
description: Run and configure a Ziosk zapp Android emulator — start the AVD, push content, launch zapp, enable demo mode, fix the nohup stall, and point POS at an agent. Use when the user says "run the emulator", "start the emulator", "set up zapp on emulator", "emulator demo mode", "boot the AVD", or wants a stock AOSP emulator ready for Ziosk zapp work.
---

# Run Ziosk Emulator

Operate a stock AOSP Android emulator with Ziosk zapp (`com.ttm.zapp`). Verified on `emulator-5554` / `sdk_gphone_x86` (AVD `zapp-regression-api29-x86`).

## Safety (read first)

1. **Always target the emulator serial.** Use `adb -s emulator-5554` (or the actual emulator serial from `adb devices -l`). NEVER send commands to a physical Ziosk tablet unless the user explicitly asks. Physical tablets look like serial `5447414CB8BF`, model `Z600`; emulators look like `emulator-5554`, model `Android_SDK_built_for_x86` / `sdk_gphone_x86`.
2. **NEVER force-stop / restart** `com.ttm.zapp` or `com.ttm.rnzapp` without explicit user permission. On real devices zapp is HOME; stopping it looks like a reboot. On emulator, zapp is NOT HOME — still ask before force-stop.
3. **Confirm before overwriting** `/data/ziosk`. Never uninstall/reinstall Ziosk packages.

Throughout this skill, prefix every `adb` call with `-s <emulator-serial>`. Examples below use `emulator-5554`.

## Workflow

### 1. Discover and start the AVD

Emulator is often not on PATH. Prefer the SDK binary:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -list-avds
```

AVDs on this machine (may differ elsewhere):

- `zapp-regression-api29-x86` (typical / verified today)
- `zapp-regression-api24-x86`

Start:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd zapp-regression-api29-x86
```

For a permanent `/system` nohup install (see step 5), start with `-writable-system` — remount alone is not enough on a stock AVD:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd zapp-regression-api29-x86 -writable-system
```

Day-to-day: prefer the bind-mount overlay in step 5 (no special start flags).

Confirm:

```
adb devices -l
```

Expect a line like `emulator-5554 ... model:Android_SDK_built_for_x86`. If a physical tablet is also attached, use only the emulator serial.

### 2. Load content

`adb root` FIRST — push to `/data/ziosk` fails with Permission denied otherwise:

```
adb -s emulator-5554 root
adb -s emulator-5554 push C:\system_depot\z_<name>\. /data/ziosk/
```

Ask which `z_*` folder, confirm overwrite, then push. Full push workflow: see sibling skill `push-device-content`.

Note: `chmod -R 777 /data/ziosk/` is a **silent no-op** on the emulator's FUSE-backed mount (files stay `660`/`771`, group `sdcard_rw`). That is fine — do not chase permissions.

### 3. Launch zapp

On a stock emulator, Nexus Launcher is HOME — zapp does **not** auto-start after install or force-stop. Launch explicitly:

```
adb -s emulator-5554 shell monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1
```

Verify foreground:

```
adb -s emulator-5554 shell "dumpsys activity activities | grep mResumedActivity"
```

Expect `com.ttm.zapp/.ZActivity`.

### 4. Enable demo mode

Add this setting to `/data/ziosk/Settings_Developer.xml` inside the existing `<Settings>` block (create/push the file if missing):

```xml
<Setting>
    <Name>Global.DemoMode</Name>
    <Value>true</Value>
    <DataType>bool</DataType>
    <Description>Indicates if this device should be in demo mode or not.</Description>
    <Attributes/>
</Setting>
```

Then restart zapp **only with user permission** (force-stop + monkey relaunch). Verify in logcat:

- `Demo mode on, disabling battery manager`
- `Goto Module: DemoModeModule`

### 5. Fix the nohup stall (biggest gotcha)

On AOSP emulators `/system/xbin/nohup` is missing. zapp startup retries `Stop com.ttm.rnzapp` ~20 times at ~14s each (~4.5 min stuck on the Ziosk splash) before continuing. **This is not a hang.**

**Do not use `adb remount`.** On this AOSP emulator remount fails (dm-verity / dm-2 read-only); `mount -o rw,remount /system` also fails. Remount attempts can drop the adb connection / soft-restart the emulator and kill zapp.

**What works — bind-mount overlay** (verified on `emulator-5554`):

```
adb -s emulator-5554 root
adb -s emulator-5554 shell 'mkdir -p /data/local/tmp/xbin_new && cp -a /system/xbin/. /data/local/tmp/xbin_new/ && ln -sf /system/bin/toybox /data/local/tmp/xbin_new/nohup && mount --bind /data/local/tmp/xbin_new /system/xbin'
```

Verify (toybox provides the nohup applet; args pass through):

```
adb -s emulator-5554 shell "/system/xbin/nohup echo OK"
```

Expect `OK`.

**SELinux caveat (required):** the bind source lives under `/data/local/tmp` (`shell_data_file` label), so zapp (`untrusted_app`) is denied execution — `avc: denied { read } ... lnk_file`, `error=13 Permission denied`, and the retry loop still runs. After bind-mounting, set permissive so zapp can execute the shim:

```
adb -s emulator-5554 shell setenforce 0
```

Neither the bind mount nor permissive mode survives reboot. After every cold boot: re-run the bind-mount one-liner AND `setenforce 0`.

**Permanent option** (survives reboot): start the AVD with `-writable-system`, then `adb disable-verity`, reboot, `adb remount`, and write a real symlink into `/system/xbin` (`ln -sf /system/bin/toybox /system/xbin/nohup`). Prefer the bind-mount for day-to-day sessions.
### 6. POS connectivity

Point POS Service at a POS Agent via `Settings_Developer.xml`:

```xml
<Setting>
    <Name>dev.posaddressoverride</Name>
    <Value>192.170.1.235:7720</Value>
    <DataType>string</DataType>
    <Description>POS Agent host:port override</Description>
    <Attributes/>
</Setting>
```

Use the agent address the user provides. Confirm in logcat: `Got version from POS Agent`.

### 7. UI automation fallback

Appium on `:4723` is often not running. Prefer raw adb:

```
adb -s emulator-5554 shell uiautomator dump /sdcard/uidump.xml
adb -s emulator-5554 pull /sdcard/uidump.xml .
adb -s emulator-5554 shell input tap X Y
adb -s emulator-5554 shell input text "hello"
adb -s emulator-5554 exec-out screencap -p > shot.png
```

## Troubleshooting

### Slow first load / stuck on splash (~4+ min)
Missing `/system/xbin/nohup` — see step 5. Not a hang; either wait ~4.5 min or apply the bind-mount overlay.

### Permission denied on push to /data/ziosk
Run `adb -s emulator-5554 root` first, then retry the push.

### zapp not foreground after install / relaunch
Nexus Launcher is HOME. Use monkey launch (step 3), then check `mResumedActivity`.

### Content / demo settings not picked up
Restart zapp **only with user permission** (force-stop + monkey). Confirm Settings XML is under `/data/ziosk/`.

### Wrong device targeted
Re-run `adb devices -l`. Physical Ziosk = serial like `5447414CB8BF`, model `Z600`. Always `-s emulator-5554` (or current emulator serial).

### nohup fix lost after reboot
Bind mount does not survive cold boot. Re-apply the step 5 one-liner. For a permanent fix: `-writable-system` + `adb disable-verity` + reboot + `adb remount` + real `/system/xbin/nohup` symlink. Do not attempt bare `adb remount` on a stock AVD — it fails and can soft-restart the emulator.

## Fast path

For Appium / zTester sessions, prefer the idempotent bootstrap in zTester instead of running steps 1/5 piecemeal:

```powershell
# Plugin-bundled script (from the ziosk-emulator plugin root):
.\scripts\Start-ZioskTestEnv.ps1 -PushDevSettings
```

