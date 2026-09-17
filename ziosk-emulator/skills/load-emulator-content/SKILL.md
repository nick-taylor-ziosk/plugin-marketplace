---
name: load-emulator-content
description: Load restaurant content onto a Ziosk x86 emulator with dual-root bind (/data/ziosk onto /sdcard/ziosk). Use when the user says "load emulator content", "push Cheddars to the emulator", "bind ziosk content", or needs a dining UI on AVD without filling userdata.
---

# Load Emulator Content

Emulator-only. Push a slim `C:\system_depot\<entry>` tree to `/data/ziosk` and bind it onto `/data/media/0/ziosk` so x86 zApp (`Initialize("/sdcard/ziosk/")`) and tablet-style layout URLs (`file:///data/ziosk/...`) share one inode.

Do **not** use generic `push-device-content` for this path — it does not bind-mount.

Prefer the scripted path when possible:

```powershell
# From ziosk-emulator plugin root; DepotEntry is any C:\system_depot child.
.\scripts\Start-ZioskTestEnv.ps1 -DepotEntry Cheddars
```

That applies nohup + SELinux + slim push + bind. Manual steps below are the same recipe if the script is not used.

## Safety

1. `adb devices -l`. Refuse model `Z600`. Lock serial `emulator-*` only (default `emulator-5554`).
2. Every `adb` call uses `-s <emulator-serial>`.
3. Never force-stop `com.ttm.zapp` or `com.ttm.rnzapp` without permission.
4. Confirm overwrite before replacing `/data/ziosk`.

## Recipe (fixed order)

Examples use `emulator-5554` and depot `Cheddars`. Substitute the locked serial and the chosen `C:\system_depot\*` child.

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

Require enough free space for `content/` + `settings/` only. If userdata is under 10G and `/data` is already tight, abort and tell the user to recreate the AVD with 10G (see `run-ziosk-emulator`). Never push `jetstream/files` to "fix" missing media — those files should already be dereferenced inside `content/`.

### 3. List depot entries and confirm

```powershell
Get-ChildItem "C:\system_depot" -Directory | Select-Object Name
```

Confirm source `C:\system_depot\<entry>` and that `/data/ziosk` will be replaced. When switching restaurants, wipe the old tree first so a leftover concept is not what the bind exposes:

```
adb -s emulator-5554 shell "rm -rf /data/ziosk/content /data/ziosk/settings"
```

### 4. Slim push (no jetstream/files)

```
adb -s emulator-5554 shell "mkdir -p /data/ziosk/content /data/ziosk/settings"
adb -s emulator-5554 push C:\system_depot\<entry>\content\. /data/ziosk/content/
adb -s emulator-5554 push C:\system_depot\<entry>\settings\. /data/ziosk/settings/
```

If the entry has a root `Settings_Developer.xml`:

```
adb -s emulator-5554 push C:\system_depot\<entry>\Settings_Developer.xml /data/ziosk/Settings_Developer.xml
```

**Skip:** `jetstream/files`, `logs`, `log_storage`, `*.apk`.

### 5. Unify dual root

If `readlink /data/ziosk` already points at `sdcard/ziosk` (common on this AVD), do **not** bind-mount. Verify with followed inodes:

```
adb -s emulator-5554 shell "stat -L -c %i /data/ziosk; stat -L -c %i /data/media/0/ziosk; stat -L -c %i /sdcard/ziosk"
```

If `/data/ziosk` is a real directory, then:

```
adb -s emulator-5554 shell "umount /data/media/0/ziosk; mkdir -p /data/media/0/ziosk; mount --bind /data/ziosk /data/media/0/ziosk"
```

Prefer `.\scripts\Start-ZioskTestEnv.ps1 -DepotEntry <entry>` which chooses symlink vs bind.

Spot-check a home-video file when `content/ssp` exists:

```
adb -s emulator-5554 shell "ls /data/ziosk/content/ssp /sdcard/ziosk/content/ssp | head"
```

A Cheddars home video URL is `file:///data/ziosk/${@[filepath]}`. The file must exist at `/data/ziosk/content/ssp/...` **and** `/sdcard/ziosk/content/ssp/...`.

### 6. Cold boot

Bind-mount (and nohup / `setenforce 0`) do **not** survive cold boot. Re-run `.\scripts\Start-ZioskTestEnv.ps1 -DepotEntry <entry>` (or this recipe from step 1). Do not rebuild APKs just to restore the bind.

## Failure modes

| Symptom | Cause | Action |
|---|---|---|
| `video file that does not exist: /data/ziosk/...` | Content only on `/sdcard/ziosk` or bind missing | Re-run step 5; confirm inode |
| Slideshow/home empty after push to `/data/ziosk` only | x86 zApp reads `/sdcard/ziosk/` | Bind is required |
| `No space left on device` | Full depot / jetstream push | Slim push only; `df /data` |
| Wrong restaurant after switch | Bound leftover `/data/ziosk` | Wipe then push (step 3) then bind |
| Nested `content/content` | Pushed a folder named `content` into existing `content` | Push `content\.` into `/data/ziosk/content/` |

## Not this skill

- AVD boot, nohup, APKs, DemoMode / RN flags → `run-ziosk-emulator` + `Build-ZioskX86Apks.ps1` + `Start-ZioskTestEnv.ps1`
- Tablet push without bind → `ziosk-device-content` / `push-device-content`
