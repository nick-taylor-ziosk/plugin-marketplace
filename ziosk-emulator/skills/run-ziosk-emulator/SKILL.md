---
name: run-ziosk-emulator
description: Run and configure a Ziosk zapp Android emulator — start the AVD, load content via load-emulator-content, build/install x86 APKs, fix the nohup stall, and point POS at an agent. Use when the user says "run the emulator", "start the emulator", "set up zapp on emulator", "emulator demo mode", "boot the AVD", or wants a stock AOSP emulator ready for Ziosk zapp work.
---

# Run Ziosk Emulator

Operate a stock AOSP Android emulator with Ziosk zapp (`com.ttm.zapp`) and rnzapp (`com.ttm.rnzapp`). Verified on `emulator-5554` / `sdk_gphone_x86` (AVD `zapp-regression-api29-x86`).

Do not use generic `push-device-content` for emulator dining setup. Content load is `load-emulator-content` (or `-DepotEntry` on the env script).

## Safety (read first)

1. **Always target the emulator serial.** `adb devices -l`, then `adb -s emulator-*`. NEVER send commands to a physical Ziosk tablet unless the user explicitly asks. Physical tablets: serial `544741…`, model `Z600`. Emulators: `emulator-5554`, model `Android_SDK_built_for_x86` / `sdk_gphone_x86`.
2. **NEVER force-stop / restart** `com.ttm.zapp` or `com.ttm.rnzapp` without explicit user permission. On emulator, zapp is NOT HOME — still ask.
3. Confirm before overwriting `/data/ziosk`. Never uninstall/reinstall Ziosk packages unless asked.

Throughout this skill, prefix every `adb` call with `-s <emulator-serial>`. Examples use `emulator-5554`.

## Fast path (fixed order)

From the `ziosk-emulator` plugin root. Do not improvise Gradle or bind-mount one-liners.

```powershell
# 1–8: boot, nohup, SELinux, slim content, dual-root bind, x86 APKs, dining flags
.\scripts\Start-ZioskTestEnv.ps1 -DepotEntry Cheddars -PushDevSettings -BuildX86Apks -InstallX86Apks

# After the user approves a zapp restart (required so DUI re-enumerates rnzapp):
.\scripts\Start-ZioskTestEnv.ps1 -RestartZapp

# Then run this and tap a Cheddars OE / drinks tile during the 90s wait:
.\scripts\Start-ZioskTestEnv.ps1 -RequireRnLaunch
```

`monkey` alone is **not** a restart. If zapp was already running when rnzapp was installed, DUI's static `RNMapping` is stale. After explicit permission, the restart is:

```
adb -s emulator-5554 shell am force-stop com.ttm.zapp
adb -s emulator-5554 shell monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1
```

or `-RestartZapp` on the env script (does not stop rnzapp).

Pass/fail the env script already enforces:

- `ro.kernel.qemu.avd_name` (fallback `ro.boot.qemu.avd_name`) == `zapp-regression-api29-x86`
- `/data` >= 10G and free space > slim source when `-DepotEntry` is set
- same inode on `/data/ziosk`, `/data/media/0/ziosk`, `/sdcard/ziosk` plus a content file on all three; dining flags (`-DepotEntry`, `-PushDevSettings`, `-InstallX86Apks`, `-BuildX86Apks`, `-RestartZapp`, `-RequireRnLaunch`) fail if `/data/ziosk/content` is empty
- `pm path com.ttm.zapp` and `pm path com.ttm.rnzapp`
- `com.ttm.rnzapp` has `READ_EXTERNAL_STORAGE` + `WRITE_EXTERNAL_STORAGE` granted (without this, rnzapp gets EACCES on `/storage/emulated/0/ziosk` and immediately bounces OE back to legacy)
- no logcat `Attempting to play video file that does not exist: /data/ziosk/`
- after `-RestartZapp`: `com.ttm.zapp/.ZActivity`
- after `-RequireRnLaunch`: `Launching External Application` + `com.ttm.rnzapp`

POS: `-PosAddress host:port` with `-PushDevSettings`. Appium: `appium` on PATH, else `npx --yes appium`, else `-AppiumCmd`.

Dining flags written by `-PushDevSettings` (no `-DemoMode`): `Global.DemoMode=false`, `global.RN.orderentry.enabled=true`, `RN.orderentry.enabled=true`. Pass `-DemoMode` only when the user asked for demo overlay.

**Cold boot:** re-run `Start-ZioskTestEnv.ps1` (nohup + `setenforce 0` + content bind). Do not rebuild APKs.

If Appium is already up and content/APKs are already installed:

```powershell
.\scripts\Start-ZioskTestEnv.ps1 -PushDevSettings
```

## Workflow (when not using the one-shot)

### 1. Discover and start the AVD

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -list-avds
```

Verified name: `zapp-regression-api29-x86`. Also seen: `zapp-regression-api24-x86`. **Do not assume the AVD exists.** If missing, create it (this is not automatic):

```powershell
$sdk = "$env:LOCALAPPDATA\Android\Sdk"
& "$sdk\cmdline-tools\latest\bin\sdkmanager.bat" "system-images;android-29;google_apis;x86"
& "$sdk\cmdline-tools\latest\bin\avdmanager.bat" create avd -n zapp-regression-api29-x86 -k "system-images;android-29;google_apis;x86" --device "pixel_c" --force
```

Then set `disk.dataPartition.size=10G` in `%USERPROFILE%\.android\avd\zapp-regression-api29-x86.avd\config.ini`.

Start **without** `-writable-system` (day-to-day):

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd zapp-regression-api29-x86
```

`Start-ZioskTestEnv.ps1` boots this AVD if the serial is absent; if the AVD name is missing it **fails** and prints the same create commands.

Confirm:

```
adb devices -l
```

Expect `emulator-5554 ... model:Android_SDK_built_for_x86`. If a Z600 is also attached, use only the emulator serial.

Do not assume `com.ttm.zapp` is installed. If missing, run `.\scripts\Build-ZioskX86Apks.ps1 -Install`.

### 2. Load content

Follow sibling skill `load-emulator-content`, or:

```powershell
.\scripts\Start-ZioskTestEnv.ps1 -DepotEntry <entry>
```

Depot folders are **any** `C:\system_depot\*` child (`Cheddars`, `FogoPro`, `z_OliveGarden`). Slim push only — no `jetstream/files`. Then bind `/data/ziosk` onto `/data/media/0/ziosk` and confirm matching inodes.

### 3. Companion APKs

Do not invent Gradle lines. Always:

```powershell
.\scripts\Build-ZioskX86Apks.ps1 -Install
```

Pinned recipes inside that script:

| App | JAVA_HOME | Task | Artifact |
|---|---|---|---|
| zApp | JDK 11 (`C:\Program Files\OpenLogic\jdk-11.0.30.7-hotspot`) | `:Applications:zApp:assembleX86Debug` | `Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk` |
| rnzapp | JDK 17 (`C:\Program Files\Microsoft\jdk-17.0.19.10-hotspot`) | `assembleRelease -PreactNativeArchitectures=x86` + debug keystore; Gradle from a subst drive (R:/S:/…); then strip arm/x86_64 and resign | `android\app\build\outputs\apk\release\app-release-x86.apk` — x86-only (rejects fat/arm) and must contain `lib/x86/libreactnativequickcrypto.so`, `lib/x86/libcrypto.so`, `lib/x86/libhermes.so` |

`-Install` is `adb -s emulator-* install -r` only. After any `com.ttm.*` install, **ask** to restart zapp so DUI re-enumerates preload (`IsAppRunning` / static `RNMapping` in `DUIAppInitializer.cpp`). Installing rnzapp while zapp is already running does **not** fix `GOTOAPP rnOrderEntry`.

### 4. Concept flags

| Concept | Home | Flags |
|---|---|---|
| Cheddars | Native SSP `HOMENoCheck` | `Global.DemoMode=false`, `global.RN.orderentry.enabled=true` (OE tiles still need rnzapp) |
| FogoPro | `FrmAPKLauncher` → `rnstHome` | rnzapp required; no native home fallback |
| Demo overlay | n/a | Pass `-DemoMode` only when asked. Dining path must not force DemoMode. |

`-PushDevSettings` writes dining defaults unless `-DemoMode`.

### 5. Launch or restart zapp

Nexus Launcher is HOME — zapp does not auto-start.

Cold launch (zapp not running):

```
adb -s emulator-5554 shell monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1
```

Restart after APK install or flag change — **only with user permission**:

```
adb -s emulator-5554 shell am force-stop com.ttm.zapp
adb -s emulator-5554 shell monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1
```

Expect `mResumedActivity` = `com.ttm.zapp/.ZActivity`. Do not force-stop `com.ttm.rnzapp` unless the user asked.

### 6. Fix the nohup stall

On AOSP emulators `/system/xbin/nohup` is missing. zapp retries `Stop com.ttm.rnzapp` ~20 times (~4.5 min splash). **Not a hang.**

`Start-ZioskTestEnv.ps1` applies this. Manual:

```
adb -s emulator-5554 root
adb -s emulator-5554 shell 'mkdir -p /data/local/tmp/xbin_new && cp -a /system/xbin/. /data/local/tmp/xbin_new/ && ln -sf /system/bin/toybox /data/local/tmp/xbin_new/nohup && mount --bind /data/local/tmp/xbin_new /system/xbin'
adb -s emulator-5554 shell "/system/xbin/nohup echo OK"
adb -s emulator-5554 shell setenforce 0
```

Expect `OK`. **Do not use `adb remount`.** Bind + permissive do not survive reboot — re-run the env script.

Permanent option (not default): start with `-writable-system`, `adb disable-verity`, reboot, remount, real `/system/xbin/nohup` symlink.

### 7. POS connectivity

`-PushDevSettings` preserves an existing `dev.posaddressoverride` or writes `192.168.17.21:7720`. Use the address the user provides. Confirm: `Got version from POS Agent`.

### 8. UI automation fallback

```
adb -s emulator-5554 shell uiautomator dump /sdcard/uidump.xml
adb -s emulator-5554 pull /sdcard/uidump.xml .
adb -s emulator-5554 shell input tap X Y
adb -s emulator-5554 exec-out screencap -p > shot.png
```

## Troubleshooting

### Slow first load / stuck on splash (~4+ min)
Missing `/system/xbin/nohup` — step 6 / env script.

### Permission denied on `/data/ziosk`
`adb -s emulator-5554 root` first.

### zapp not foreground
Nexus Launcher is HOME. Monkey launch (step 5).

### Content / video missing
x86 zApp reads `/sdcard/ziosk/`; layouts use `/data/ziosk/`. Re-run bind (`load-emulator-content` or env script). Confirm matching inodes.

### OE tile blank / `Launching with: command = rnOrderEntry` and no `Found the app`
rnzapp missing at DUI start, or `global.RN.orderentry.enabled` false. Install via `Build-ZioskX86Apks.ps1`, set flags, **ask** to restart zapp.

### Wrong device
`adb devices -l`. Always `-s emulator-*`.

### AVD missing
Print the create commands in step 1. Do not download images without asking (long).

### Full disk
Do not push `jetstream/files`. Recreate AVD with 10G userdata if needed.
