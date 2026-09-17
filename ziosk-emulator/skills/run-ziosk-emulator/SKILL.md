---
name: run-ziosk-emulator
description: Named-profile Plan/Apply/Verify workflows for a Ziosk zapp Android emulator. Use -Profile Bootstrap, LoadContent, Dining, Demo, Build, Install, RestartZapp, VerifyEnvironment, or the two-phase RN proof profiles. Approval and ztester phases remain; this is not one-command dining-ready. Use when the user says "run the emulator", "start the emulator", "set up zapp on emulator", "emulator demo mode", "boot the AVD", or wants a stock AOSP emulator prepared for Ziosk zapp work.
---

# Run Ziosk Emulator

Operate a stock AOSP Android emulator with Ziosk zapp (`com.ttm.zapp`) and rnzapp (`com.ttm.rnzapp`). Verified on `emulator-5554` / `sdk_gphone_x86` (AVD `zapp-regression-api29-x86`).

Do not use generic `push-device-content` for emulator dining setup. Content-only load is `-Profile LoadContent -DepotEntry <entry>` (sibling skill `load-emulator-content`). Full restaurant setup is `-Profile Dining -DepotEntry <entry>`.

## Safety (read first)

1. **Always target the emulator serial.** `adb devices -l`, then `adb -s emulator-*`. NEVER send commands to a physical Ziosk tablet unless the user explicitly asks. Physical tablets: serial `544741…`, model `Z600`. Emulators: `emulator-5554`, model `Android_SDK_built_for_x86` / `sdk_gphone_x86`.
2. **NEVER force-stop / restart** `com.ttm.zapp` or `com.ttm.rnzapp` without explicit user permission. On emulator, zapp is NOT HOME — still ask.
3. Confirm before overwriting `/data/ziosk`. Never uninstall/reinstall Ziosk packages unless asked.

Throughout this skill, prefix every `adb` call with `-s <emulator-serial>`. Examples use `emulator-5554`.

## Plugin root (required before any script)

Cursor loads this skill from an **absolute `SKILL.md` path**. That path is the only supported start. Do not assume the shell is already at the plugin root. Do not invent environment variables. Cursor expands `${CURSOR_PLUGIN_ROOT}` in `mcp.json` only; it is not a stable skill or shell variable.

1. Take the absolute path of **this** `SKILL.md` as loaded by Cursor. Relative skill or from-path values are rejected even if they would resolve from the current directory. Collapse `.` / `..` on that absolute path before walking; do not follow reparse points.
2. Walk parent directories until `.cursor-plugin/plugin.json` exists. Use the **first** manifest found. Parse JSON; `name` must be exactly `ziosk-emulator`. If the name differs, **stop** — do not walk into a marketplace or another plugin.
3. Confirm these files exist under that directory (`<plugin-root>`):
   - `scripts\Start-ZioskTestEnv.ps1`
   - `scripts\Build-ZioskX86Apks.ps1`
   - `scripts\Test-ZioskEmulatorInstall.ps1`
   - `scripts\ZioskEmulator.Install.psm1`
   - `scripts\ZioskEmulator.Workflow.psm1`
4. Run the packaged-install health check by absolute path (do not `cd` first):

```powershell
powershell -NoProfile -File "<plugin-root>\scripts\Test-ZioskEmulatorInstall.ps1"
```

5. Invoke env/build scripts only as `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1"` and `"<plugin-root>\scripts\Build-ZioskX86Apks.ps1"`.

If step 2, 3, or 4 fails, **stop**. This is a skill-only or broken install. Do not run `scripts\*.ps1` from the current directory. Do not copy scripts from another checkout unless the user asked.

Tell the user:

> ziosk-emulator is not installed as a complete Marketplace plugin (standalone skill copies contain only `SKILL.md` and have no scripts). Reinstall **ziosk-emulator** from **Customize → Plugins → frontend-plugin-marketplace**. After install, `.cursor-plugin/plugin.json` (`name`: `ziosk-emulator`) and `scripts\Start-ZioskTestEnv.ps1` must sit in the same plugin root. Then reload this skill and retry.

## Named profiles (preferred Interface)

Do not improvise Gradle or bind-mount one-liners. Use `-Profile` on `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1"`. Preview any profile with `-PlanOnly` (no device, process, or build mutation; a connected device is not required to show the plan).

Primary examples are content-agnostic. Use `-DepotEntry <entry>` (any `C:\system_depot` child). Restaurant names appear only as labeled domain notes below.

| Profile | Effects | Prerequisites | Terminal state |
|---|---|---|---|
| `Bootstrap` | Boot/reuse AVD, identity/root/nohup/bind/a11y/Appium; Metro only if `-MetroWorktree` is supplied. Effects are ensured; an already-correct invariant may be unchanged. | Named AVD exists or can be created by the user | `bootstrapped` |
| `LoadContent` | Boot/reuse AVD (may launch `emulator.exe`), root/nohup, transactional content, ensure/verify root bind, then stop. No APKs, dining settings, grants, Appium, or Metro. | `-DepotEntry <entry>` | `content_loaded_restart_required` |
| `Dining` | Full restaurant setup: transactional content, APK build+install, nested rnzapp storage grants, dining settings. Does not restart zapp. | `-DepotEntry <entry>` | `dining_configured_restart_required` |
| `Demo` | Same as Dining with DemoMode | `-DepotEntry <entry>` | `dining_configured_restart_required` |
| `Build` | Host APK build completed | Frontend + rnzapp worktrees | `artifacts_built` |
| `Install` | Provenance-validated APKs plus nested rnzapp storage grants on the selected AVD. Does not restart zapp. May launch `emulator.exe`. | Running/bootable AVD; encoded APKs | `artifacts_installed_restart_required` |
| `RestartZapp` | Approved zapp restart + read-only ZActivity check on an already-running AVD. No content/build/install/settings/Appium. | Named AVD already running and booted; explicit user approval | `zapp_restarted` |
| `VerifyEnvironment` | Read-only baseline (acquires AVD lock, does not mutate) | Named AVD already running and booted | `environment_verified` |
| `BeginRnLaunchProof` | Observation-only token | AVD already running; ZActivity foreground; packages/content/settings/grants already observable | `rn_proof_begun` |
| `CompleteRnLaunchProof` | Consume token + ztester receipt | Token + structured receipt; same AVD | `rn_launch_verified` |

`READY` is profile-specific. Never treat a generic "test env ready" as dining_ready or RN proof. No profile emits `dining_ready` or `artifacts_installed`. Dining/Install/LoadContent do **not** restart zapp. Ask first, then invoke `-Profile RestartZapp` separately. Do not pass `-RestartZapp` on Dining or Install.

`MutatesHostProcesses` means persistent host-process effects (`emulator.exe`, Appium, Metro). Gradle is `MutatesBuild` only. `LoadContent` and `Install` set it true because they may launch `emulator.exe`. `Build` is false. `RestartZapp`, `VerifyEnvironment`, and RN proof require adb only and do not require `emulator.exe`.

```powershell
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile Dining -DepotEntry <entry> -PlanOnly
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile Dining -DepotEntry <entry>
# After explicit user approval only:
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile RestartZapp
```

Legacy switches still compile through the same plan. Ambiguous mixes are rejected. `-RequireRnLaunch` is rejected (old 90s human-tap wait). Use the two-phase proof instead.

## Proof sequence (not part of Dining)

Environment setup is NOT RN behavioral proof. `-Profile BeginRnLaunchProof` never launches an AVD.

```powershell
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile BeginRnLaunchProof
# Parse the machine-readable block: RN_LAUNCH_PROOF_TOKEN=...  STATE=begun is not proof.

# In this agent, use ztester semantic observation/click (not adb tap, not coordinates):
#    android_observe → keep observation_id and context.canonical_screen (if null, package/activity)
#    From the live hierarchy, pick the user-intended semantic control expected to invoke rnzapp
#    android_click by="target_ref" value="<ref>" observation_id="<observe id>" expected_screen="<live canonical if any>"
#    Keep the click result: observation.observation_id, selector, transition
#    If ztester is unavailable or the hierarchy has no stable semantic target for that control: STOP.
#    Report "behavioral proof not completed". Do not coordinate-tap. Do not android_tap. Do not claim readiness.

$receipt = @{
  before_observation_id = "<android_observe.observation_id>"
  target_ref            = "<hierarchy.targets[].ref>"
  target_label          = "<optional hierarchy.targets[] contextual label for diagnostics only — not matched against content vocabulary>"
  source_screen         = "<android_observe.context.canonical_screen of the current content screen; if null, android_click.transition.source.package + '/' + transition.source.activity>"
  destination_screen    = "<live expected_screen or transition.destination.canonical_screen if present; if null, transition.destination.package + '/' + transition.destination.activity>"
  after_observation_id  = "<android_click.observation.observation_id>"
  transition            = @{
    change_detected  = $true
    package_changed  = $true
    source           = @{ package = "<transition.source.package>"; activity = "<transition.source.activity>"; canonical_screen = "<transition.source.canonical_screen>" }
    destination      = @{ package = "com.ttm.rnzapp"; activity = "<transition.destination.activity>"; canonical_screen = "<live destination canonical_screen if any — not a hardcoded content name>" }
  }
} | ConvertTo-Json -Compress -Depth 6
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile CompleteRnLaunchProof -RnLaunchProofToken <token> -RnLaunchZtesterReceipt $receipt
```

`-ManualRnLaunchWait` is an explicit human diagnostic only — never report it as automated proof.

`monkey` alone is **not** a restart. If zapp was already running when rnzapp was installed, DUI's static `RNMapping` is stale. After explicit permission, the restart is:

```
adb -s emulator-5554 shell am force-stop com.ttm.zapp
adb -s emulator-5554 shell monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1
```

or `-Profile RestartZapp` (legacy `-RestartZapp` alone). Does not stop rnzapp. Do not embed `-RestartZapp` on Dining or Install.

Dining/Demo enforce:

- `ro.kernel.qemu.avd_name` (fallback `ro.boot.qemu.avd_name`) matches `-AvdName`
- `/data` >= 10G and free space > slim source when `-DepotEntry` is set
- same inode on `/data/ziosk`, `/data/media/0/ziosk`, `/sdcard/ziosk` plus a content file on all three; Dining/Demo fail if `/data/ziosk/content` is empty
- `pm path com.ttm.zapp` and `pm path com.ttm.rnzapp`
- `com.ttm.rnzapp` has `READ_EXTERNAL_STORAGE` + `WRITE_EXTERNAL_STORAGE` granted (without this, rnzapp gets EACCES on `/storage/emulated/0/ziosk` and immediately bounces OE back to legacy)
- proof-ready also requires a read-only `appops get com.ttm.rnzapp LEGACY_STORAGE` of `allow` (never `appops set` during proof)
- dining proof settings: exact `global.RN.orderentry.enabled` value `true` and `Global.DemoMode` value `false` (Demo profile expects `true`)
- no logcat `Attempting to play video file that does not exist: /data/ziosk/`
- after approved `-Profile RestartZapp`: `com.ttm.zapp/.ZActivity`
- after `-Profile CompleteRnLaunchProof` (same token as begin; `-RnLaunchZtesterReceipt` required): structured ztester android_observe + android_click receipt (before observation_id, semantic selector target_ref/id/accessibility_id/text, optional diagnostic target label, destination package/activity `com.ttm.rnzapp`, after observation_id + a real transition change). Canonical screen names are live content, not a hardcoded contract. Then every timestamped post-marker `Launching External Application` is evaluated and one candidate must be followed by correlated `com.ttm.rnzapp` package/component evidence within the bounded window (year inferred from the proof record UTC so Dec 31 → Jan 1 stays monotonic), then process/resume evidence after that same candidate within the window unless foreground is already rnzapp, and no zapp/rnzapp/Ziosk-storage crash/EACCES after the marker. Unrelated app crashes do not fail RN proof. Setup or begin alone is never RN proof. Proof-only invocations never boot an AVD.

POS: `-PosAddress host:port` on Dining/Demo. Appium: `appium` on PATH, else `npx --yes appium`, else `-AppiumCmd` (Bootstrap/Dining/Demo only).

**Cold boot:** bind-mount, nohup, and `setenforce 0` do not survive reboot. Re-run `-Profile Bootstrap` or `-Profile LoadContent -DepotEntry <entry>` (content-only) or `-Profile Dining -DepotEntry <entry>` (full restaurant). Do not rebuild APKs just to restore the bind.

**Recovery:** `VerifyEnvironment` is read-only and takes the AVD lock without mutating. `Build` never needs an emulator, adb, or `emulator.exe`. `Install` does not rewrite content or settings and does not start Appium, but it may launch `emulator.exe`. `LoadContent` does not build, install, write dining settings, grant permissions, or start Appium; it may launch `emulator.exe`.

**Test honesty:** plugin tests are static/fake-tested (no real adb/emulator/Appium/ztester/Gradle). Real-emulator verification is a separate gated step and is not claimed by this suite.

## Workflow (manual recovery)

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

`Start-ZioskTestEnv.ps1` boots this AVD if the serial is absent **during setup**. `-BeginRnLaunchProof` / `-CompleteRnLaunchProof` / `-ManualRnLaunchWait` never launch an AVD: they resolve the already-running exact AVD by name, pin numeric `transport_id`, require `sys.boot_completed=1`, and fail if the AVD is absent, offline, or not booted.

Confirm:

```
adb devices -l
```

Expect `emulator-5554 ... model:Android_SDK_built_for_x86`. If a Z600 is also attached, use only the emulator serial.

Do not assume `com.ttm.zapp` is installed. If missing, run `"<plugin-root>\scripts\Build-ZioskX86Apks.ps1" -Install`.

### 2. Load content

Follow sibling skill `load-emulator-content`, or:

```powershell
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile LoadContent -DepotEntry <entry>
```

Depot folders are **any** `C:\system_depot\*` child. Slim push only — no `jetstream/files`. Then bind `/data/ziosk` onto `/data/media/0/ziosk` and confirm matching inodes.

### 3. Companion APKs

Do not invent Gradle lines. Always:

```powershell
& "<plugin-root>\scripts\Build-ZioskX86Apks.ps1" -Install
```

Pinned recipes inside that script:

| App | JAVA_HOME | Task | Artifact |
|---|---|---|---|
| zApp | JDK 11 (`C:\Program Files\OpenLogic\jdk-11.0.30.7-hotspot`) | `:Applications:zApp:assembleX86Debug` | `Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk` |
| rnzapp | JDK 17 (`C:\Program Files\Microsoft\jdk-17.0.19.10-hotspot`) | `assembleRelease -PreactNativeArchitectures=x86` + debug keystore; Gradle from a subst drive (R:/S:/…); then strip arm/x86_64 and resign | `android\app\build\outputs\apk\release\app-release-x86.apk` — x86-only (rejects fat/arm) and must contain `lib/x86/libreactnativequickcrypto.so`, `lib/x86/libcrypto.so`, `lib/x86/libhermes.so` |

`-Install` is `adb -s emulator-* install -r` only. After any `com.ttm.*` install, **ask** to restart zapp so DUI re-enumerates preload (`IsAppRunning` / static `RNMapping` in `DUIAppInitializer.cpp`). Installing rnzapp while zapp is already running does **not** fix `GOTOAPP rnOrderEntry`.

### 4. Concept flags (domain notes, not behavior)

These restaurant names are examples of content that may already be in `C:\system_depot`. They are not script defaults or test prerequisites.

| Example content | Home | Flags |
|---|---|---|
| Example: Cheddars | Native SSP `HOMENoCheck` | `Global.DemoMode=false`, `global.RN.orderentry.enabled=true` (OE tiles still need rnzapp) |
| Example: FogoPro | `FrmAPKLauncher` → `rnstHome` | rnzapp required; no native home fallback |
| Demo overlay | n/a | Use `-Profile Demo`. Dining must not force DemoMode. |

`-Profile Dining` writes dining defaults. `-Profile Demo` writes DemoMode.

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

### 8. RN behavioral proof (ztester)

Environment setup and `-BeginRnLaunchProof` are not proof. Proof is begin → ztester semantic click → complete with a receipt. Proof-only calls never boot an AVD.

1. Call `-BeginRnLaunchProof`. It fails closed unless `com.ttm.zapp/.ZActivity` is already foreground and packages/content/settings/storage grants are already observable (read-only; no `pm grant`, no `appops set`, no settings writes, no restart). Settings must parse `global.RN.orderentry.enabled=true` and `Global.DemoMode=false`. Storage includes a read-only `appops get` of `LEGACY_STORAGE: allow`. Keep `RN_LAUNCH_PROOF_TOKEN`. `STATE=begun` / `VERIFIED=false` / `AUTOMATED=false`.
2. Use the installed **ztester** MCP. `android_observe`, then `android_click` with `by=target_ref` on the user-intended semantic control that is expected to invoke rnzapp, chosen from the live hierarchy and current content. Do not assume a named tile or screen. Keep:
   - before: `android_observe.observation_id`
   - target: `hierarchy.targets[].ref` (or a unique `id` / `accessibility_id` / `text` selector — never x/y)
   - target label: optional `hierarchy.targets[]` contextual label for diagnostics only (not validated against restaurant or layout wording)
   - source screen: whatever `context.canonical_screen` the current content reports, else `transition.source.package` + `/` + `transition.source.activity`
   - destination: concrete `transition.destination.package` / activity must be `com.ttm.rnzapp`. Record the live destination canonical screen if present; do not hardcode a content screen name. An arbitrary click to another app is not proof.
   - after: `android_click.observation.observation_id`
   - transition: the `android_click.transition` object (`change_detected` / `package_changed` / source / destination). Identical source+destination without a true change flag is not a change.
3. If ztester is missing, Appium/UiAutomator2 is down, or `hierarchy.targets` has no stable semantic target for the intended rnzapp control: **stop** with `behavioral proof not completed`. Do not `android_tap` coordinates. Do not `input tap`. Do not claim the env is RN-ready. Do not call complete without a receipt.
4. Call `-CompleteRnLaunchProof -RnLaunchProofToken <token> -RnLaunchZtesterReceipt <json>`. Missing/malformed/coordinate receipts fail before log evaluation and never set `AUTOMATED=true`. Tokens are random, AVD/serial/transport-bound, single-use, and expire. On failure the script prints a bounded diagnostics path plus a reason — do not dump unlimited logcat into chat.

### 9. UI automation fallback (not RN proof)

```
adb -s emulator-5554 shell uiautomator dump /sdcard/uidump.xml
adb -s emulator-5554 pull /sdcard/uidump.xml .
adb -s emulator-5554 shell input tap X Y
adb -s emulator-5554 exec-out screencap -p > shot.png
```

Coordinate tap / uiautomator dump is **not** behavioral RN proof and must not be used to satisfy step 8.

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
