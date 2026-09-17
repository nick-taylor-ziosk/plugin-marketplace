---
name: load-emulator-content
description: Load restaurant content onto a Ziosk x86 emulator with dual-root bind (/data/ziosk onto /sdcard/ziosk). Full emulator path is -Profile Setup -DepotEntry <entry>. Use when the user says "load emulator content", "push content to the emulator", "bind ziosk content", or needs content on an AVD without filling userdata.
---

# Load Emulator Content

Emulator-only. Push a slim `C:\system_depot\<entry>` tree to `/data/ziosk` and bind it onto `/data/media/0/ziosk` so x86 zApp (`Initialize("/sdcard/ziosk/")`) and tablet-style layout URLs (`file:///data/ziosk/...`) share one inode.

Do **not** use generic `push-device-content` for this path — it does not bind-mount.

The primary emulator workflow is `-Profile Setup -DepotEntry <entry>` (Boot, ensure APKs, install, content, StartZapp). This skill is the content-only slice: `-Profile LoadContent -DepotEntry <entry>`.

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

5. Invoke the env script only as `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1"`.

If step 2, 3, or 4 fails, **stop**. This is a skill-only or broken install. Do not run `scripts\*.ps1` from the current directory. Do not copy scripts from another checkout unless the user asked.

Tell the user:

> ziosk-emulator is not installed as a complete Marketplace plugin (standalone skill copies contain only `SKILL.md` and have no scripts). Reinstall **ziosk-emulator** from **Customize → Plugins → frontend-plugin-marketplace**. After install, `.cursor-plugin/plugin.json` (`name`: `ziosk-emulator`) and `scripts\Start-ZioskTestEnv.ps1` must sit in the same plugin root. Then reload this skill and retry.

Prefer the scripted path when possible. DepotEntry is any `C:\system_depot` child.

```powershell
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile Setup -DepotEntry <entry> -PlanOnly
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile Setup -DepotEntry <entry>
```

Content-only (this skill's focused operation):

```powershell
& "<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile LoadContent -DepotEntry <entry>
```

`LoadContent` boots/reuses the exact AVD (may launch `emulator.exe`), applies root/nohup, transacts managed content, ensures/verifies the root bind, then stops. It does not build or install APKs, merge developer settings, grant permissions, start Appium/Metro, or start zapp. Terminal state is `content_loaded_restart_required` (content is loaded; a user-approved `-Profile StartZapp` may still be needed for apps to pick it up). Preview first with `-PlanOnly`. Manual steps below must not wipe or push into the live restaurant.

Focused advanced operations live on `run-ziosk-emulator`: Boot, Build, Install, StartZapp, VerifyEnvironment, and two-phase RN proof.

## Safety

1. `adb devices -l`. Refuse model `Z600`. Lock serial `emulator-*` only (default `emulator-5554`).
2. Every `adb` call uses `-s <emulator-serial>`.
3. Never force-stop `com.ttm.zapp` or `com.ttm.rnzapp` without permission. StartZapp is the approval gate.
4. Confirm overwrite before replacing managed `content/`, `settings/`, and optional root `Settings_Developer.xml`. The live `/data/ziosk` root stays. The scripted path stages, validates, then per-path switches; it does not wipe the live root or unmanaged state.

## Transaction / recovery

`Start-ZioskTestEnv.ps1 -DepotEntry` never moves or deletes the live `/data/ziosk` root and never pushes into live managed trees.

1. Validate source structure and `/data` capacity first. Source traversal or read errors are fatal (do not undercount).
2. Transact only the managed restaurant payload on the same filesystem as the resolved live root: required `content/`; `settings/` when the source has it or is intentionally empty; root `Settings_Developer.xml` only when the depot provides one. If the depot omits that file, leave the current device file untouched.
3. Push those managed paths into a unique run-scoped staging tree beside the live root (`/data/ziosk.stage.<runid>` or `/data/media/0/ziosk.stage.<runid>` on the symlink topology). Fail before staging if any managed path cannot be renamed on the same filesystem.
4. Validate required content plus source/destination file counts and bytes as far as adb/toybox permits. Snapshot unmanaged top-level sentinels (`databases/`, `logs/`, `localData/`, JetStream/APK-like entries, unknown roots) before any live managed rename.
5. Activate with per-path same-filesystem rename and run-scoped backups under a safe sibling (`/data/ziosk.bak.<runid>/...`). Treat the three managed changes as one transaction. The live root stays. Do not tear down or recreate a healthy root bind merely to switch content subtrees; verify existing supported topology and root bind first, and establish a single bind only when missing.
6. On any swap, verification, or bind/root verification failure: restore every previously active managed path/file, report the original failure and the rollback result, and never report ready with a mixed restaurant. Unmanaged root entries stay byte-for-byte.
7. Delete this run's backup only after all managed paths, optional developer settings, triple-root identity, content presence, and unmanaged-state sentinel checks succeed. Clean this run's staging on failure. Do not delete other runs' staging or backup trees.
8. Supported topologies: `/data/ziosk` as a real directory with `/data/media/0/ziosk` bind; `/data/ziosk` as a symlink into emulated storage (transact inside `/data/media/0/ziosk`, keep the symlink); and first-create of a missing root (create only managed paths under a stable root). If a safe atomic switch is impossible, fail before mutation. Repeated successful runs do not stack bind mounts.

`-PushDevSettings` remains a separate F6 merge transaction. It fails closed: pull or XML parse failure preserves the device file; file-not-found may create defaults; transport/permission failure does not. XML is generated with `XmlWriter`/`XmlDocument`. Upload goes to a unique device staging path, is read back and checked, then replaces live `Settings_Developer.xml` with a backup. Missing previous file is a first-create. A depot-provided `Settings_Developer.xml` must survive the restaurant transaction so this later merge can read it. Setup does not run this merge.

## Recipe (fixed order)

Examples use `emulator-5554` and depot `<entry>`. Substitute the locked serial and the chosen `C:\system_depot\*` child.

### 1. Lock serial and root

```
adb devices -l
adb -s emulator-5554 shell getprop ro.product.model
```

Stop if model is `Z600`. Then:

```
adb -s emulator-5554 root
```

### 2. Disk check

```
adb -s emulator-5554 shell df /data
```

Require enough free space for a full staging copy of managed `content/` + `settings/` + optional root `Settings_Developer.xml` (source + 10%). Check capacity **before** any managed live rename. If userdata is under 10G and `/data` is already tight, abort and tell the user to recreate the AVD with 10G (see `run-ziosk-emulator`). Never push `jetstream/files` to "fix" missing media — those files should already be dereferenced inside `content/`. Never move or delete the live `/data/ziosk` root.

### 3. List depot entries and confirm

```powershell
Get-ChildItem "C:\system_depot" -Directory | Select-Object Name
```

Confirm source `C:\system_depot\<entry>`. Do **not** `rm -rf` the live `/data/ziosk` tree. The script stages managed payload beside the live root, validates, then renames each managed path.

### 4. Slim stage (no jetstream/files)

Prefer `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile LoadContent -DepotEntry <entry>` (or Setup for the full path). Manual equivalent: mkdir a unique `/data/ziosk.stage.<runid>` (or `/data/media/0/ziosk.stage.<runid>` on the symlink topology), push `content\.`, `settings\.`, and root `Settings_Developer.xml` there only when the depot has that file, then compare file counts and bytes. Activate only after that check, using per-path `mv` of live `content/`, `settings/`, and optional `Settings_Developer.xml` into `/data/ziosk.bak.<runid>/` and of each staged path onto the live name. Never `mv` the live root.

**Skip / preserve:** `jetstream/files`, `logs`, `log_storage`, `databases/`, `localData/`, `*.apk`, and any other unmanaged root entry.

### 5. Unify dual root

Verify first. Compare followed inode **and** device for `/data/ziosk`, `/data/media/0/ziosk`, and `/sdcard/ziosk` with separate simple ADB calls. Do not classify mount types (sdcardfs/fuse/bind/symlink) and do not `umount`. No remote argument may contain spaces or shell expressions:

```
adb -s emulator-5554 shell stat -L -c %i /data/ziosk
adb -s emulator-5554 shell stat -L -c %d /data/ziosk
adb -s emulator-5554 shell stat -L -c %i /data/media/0/ziosk
adb -s emulator-5554 shell stat -L -c %d /data/media/0/ziosk
adb -s emulator-5554 shell stat -L -c %i /sdcard/ziosk
adb -s emulator-5554 shell stat -L -c %d /sdcard/ziosk
```

If all three roots already share one inode and device, they are unified — leave them alone, however Android achieved that.

If `/data/ziosk` is a supported emulated-storage symlink:
- matching roots => leave the symlink; no `mount`, no `umount`
- mismatched or unreadable roots => fail closed; never mount over or unmount a symlink topology

If `/data/ziosk` is a real directory (or missing and created):
- matching roots => leave unchanged
- mismatched roots => exactly one `mount --bind /data/ziosk /data/media/0/ziosk`, then require the same inode+device equality
- bind or verification failure => stop; do not unmount or repair

Repeated runs skip after a successful bind because equality is already true. The restaurant transaction keeps the live root stable and swaps only managed children; it does not touch the bind during activation or rollback.

Prefer `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile LoadContent -DepotEntry <entry>` which applies this verify-first contract, transacts managed paths only, and rolls back a failed switch.

Spot-check a home-video file when `content/ssp` exists:

```
adb -s emulator-5554 shell "ls /data/ziosk/content/ssp /sdcard/ziosk/content/ssp | head"
```

A typical home video URL is `file:///data/ziosk/${@[filepath]}`. The file must exist at `/data/ziosk/content/ssp/...` **and** `/sdcard/ziosk/content/ssp/...`.

### 6. Cold boot

Bind-mount (and nohup / `setenforce 0`) do **not** survive cold boot. Re-run `"<plugin-root>\scripts\Start-ZioskTestEnv.ps1" -Profile Setup -DepotEntry <entry>` or `-Profile LoadContent -DepotEntry <entry>` (or this recipe from step 1). Do not rebuild APKs just to restore the bind.

## Failure modes

| Symptom | Cause | Action |
|---|---|---|
| `video file that does not exist: /data/ziosk/...` | Content only on `/sdcard/ziosk` or bind missing | Re-run step 5; confirm inode and device |
| Slideshow/home empty after push to `/data/ziosk` only | x86 zApp reads `/sdcard/ziosk/` | Bind is required |
| `No space left on device` | Full depot / jetstream push | Slim push only; `df /data` |
| Wrong restaurant after switch | Previous managed paths not switched atomically | Re-run the script; it stages then per-path renames and rolls back a failed switch |
| Nested `content/content` | Pushed a folder named `content` into existing `content` | Push `content\.` into `/data/ziosk/content/` |

## Not this skill

- AVD boot, ensure APKs, StartZapp, VerifyEnvironment, RN proof → `run-ziosk-emulator` (`-Profile Setup -DepotEntry <entry>` or the focused Boot/Build/Install/StartZapp profiles)
- Tablet push without bind → `ziosk-device-content` / `push-device-content`
