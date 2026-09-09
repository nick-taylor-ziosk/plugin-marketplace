---
name: ziosk-device-storage
description: Reference for how a Ziosk Android tablet organizes its on-device storage under /data/ziosk/ — content, JetStream file cache, settings, logs, databases, and APK symlinks — plus common ADB recipes for pulling content into C:\system_depot\ on the PC. Use when the user asks to pull, push, copy, inspect, or understand device content, JetStream files, settings, logs, or when mirroring a device into a system_depot content folder.
---

# Ziosk Device Storage

Reference for the on-device layout of a Ziosk tablet and how it maps to the PC-side `C:\system_depot\` used by tools like WinZiosk.

## Root Layout: `/data/ziosk/`

Everything Ziosk-relevant lives under `/data/ziosk/`. `/sdcard/` holds no Ziosk data.

| Path | Purpose |
|---|---|
| `content/` | Active content tree consumed by the frontend at runtime. Mirror of a `system_depot` entry. |
| `jetstream/` | JetStream agent cache — the "source of truth" blob store that `content/` and APK symlinks point into. |
| `jetstream/files/` | Flat directory of content blobs keyed by UUID (`<uuid>.xml`, `<uuid>.bff`, `<uuid>.apk`, `<uuid>.mtf`, `<uuid>.ssp`, `<uuid>.btf`, `<uuid>.JSON`, `<uuid>.txt`). Every symlink elsewhere in `/data/ziosk/` resolves here. |
| `settings/` | Active global and per-package settings XML. `Settings_Global.xml` is the only real file; siblings are symlinks into `jetstream/files/`. |
| `databases/` | SQLite DBs (`ziosk.db`, WAL/SHM). Core app state. |
| `logs/` | Runtime logs + custom-form XML dumps + `network/` subfolder. Written by the frontend. |
| `log_storage/` | Rotated `messages_YYYYMMDD.zip` archives from the log collector. Large. |
| `localData/` | Per-user and per-package local data (e.g. `*_userprefs.zsk`). |
| `csvFile/` | Analytics CSV exports. |
| `liveDownloads/` | Runtime-pulled data (e.g. `restaurantFloorLayout.json`). |
| `{JetStream_Agent,adseeder,resilio,starlink,ztp}.apk` | **Symlinks** into `jetstream/files/<uuid>.apk`. Not real APKs at this location. |
| `Settings_Developer.xml` | Dev-only settings override. |

### How content, JetStream, and settings fit together

- **JetStream** is a third-party CMS. It delivers content blobs to the device.
- Blobs land in `/data/ziosk/jetstream/files/` keyed by UUID.
- Human-readable names elsewhere (under `content/`, `settings/`, and the APK names at the `/data/ziosk/` root) are **symlinks** into `jetstream/files/<uuid>.<ext>`.
- When copying content off-device, you must **dereference** these symlinks (`adb pull` does this by default) or the destination gets broken links.

### `content/` sub-layout (what the customer's deployment looks like)

| Subfolder | Purpose |
|---|---|
| `Common/` | Shared configs: `Configs/`, `CreditCards/`, `Dictionary/`, `Keyboard/`, `OAuth/`, `PaymentConfigs/`, `Printer/`, `Scrubber/`, `DemoMode/`. |
| `orderentrydata/` | Menus per customer (e.g. `SSP-BenihanaExtract-*`, `ZconnectMenu_OliveG`), plus `skin/` and check-level txt symlinks. |
| `dynamicui/` | Dynamic UI flows: `CheckFinder/`, `Eclub/`, `cart/`, `gui3D/`, `popups/`. |
| `appSettings/` | Per-app settings (symlinks into JetStream). |
| `devicemanager/` | Device-manager payloads. |
| `gamedata/`, `htmlgames/` | Game content. |
| `loyalty/` | Loyalty program content. |
| `messaging/` | Messaging assets. |
| `patt/` | PATT (Pay At The Table) content. |
| `settingsmanager/` | Settings-manager data. |
| `ssp/` | SSP (Self-Service Platform) assets. |
| `survey/`, `surveydata/` | Survey forms and response data. |
| `zPay/` | Payment content. |
| `DemoData/` | Demo payloads. |

## PC-Side: `C:\system_depot\`

- Defined at `C:\Users\Ryan.Vyas\source\repos\frontend\Tools\ToolCommon\Utils\SystemDirectoryManager.cs:142` as `DefaultDepotDirectory`.
- Contains named subfolder "entries" — one per customer/deployment (e.g. `benihana`, `chilis`).
- Each entry is a standalone snapshot of a device `content/` tree (and typically `settings/`, `jetstream/`-style data as needed by the tooling).
- WinZiosk and related tools switch between entries via `SystemDirectoryManager`.

## Common Recipes

### Pull a device into a new `system_depot` entry, excluding APKs

```bash
mkdir "C:\system_depot\<customer>"
adb pull /data/ziosk/content "C:\system_depot\<customer>\content"
adb pull /data/ziosk/settings "C:\system_depot\<customer>\settings"
adb pull /data/ziosk/jetstream "C:\system_depot\<customer>\jetstream"
```

Then strip APKs (symlinks resolve to real APKs under `jetstream/files/`, which is where they live):

```powershell
Get-ChildItem "C:\system_depot\<customer>" -Recurse -Filter *.apk | Remove-Item -Force
```

Note: `adb pull` has no `--exclude`. Pull then prune is the standard pattern.

### Inspect what's really on-device (resolve a symlink)

```bash
adb shell "readlink /data/ziosk/content/orderentrydata/clsummary.txt"
adb shell "ls -la /data/ziosk/jetstream/files/<uuid>.<ext>"
```

### List all on-device APKs (real files)

```bash
adb shell "ls /data/ziosk/jetstream/files/*.apk"
```

The symlinks `JetStream_Agent.apk`, `adseeder.apk`, `resilio.apk`, `starlink.apk`, `ztp.apk` at `/data/ziosk/` point into this directory.

### Grab logs

```bash
adb pull /data/ziosk/logs "<dest>\logs"
adb pull /data/ziosk/log_storage "<dest>\log_storage"   # large — rotated zips
```

### Databases

```bash
adb pull /data/ziosk/databases "<dest>\databases"
adb pull /data/ziosk/jetstream/ManifestModel.db "<dest>"
adb pull /data/ziosk/jetstream/NetworkModel.db "<dest>"
```

## Gotchas

- **Symlink everywhere.** Never assume a named file under `content/` or `settings/` is a real file. It's almost always a symlink into `jetstream/files/<uuid>.<ext>`.
- **`adb pull` dereferences symlinks** — the destination gets real copies, not links. Expect size to roughly match `jetstream/files/` plus duplicates.
- **APK symlinks at `/data/ziosk/`** are NOT where the APKs live. The real APKs are `jetstream/files/*.apk`. Pruning `*.apk` post-pull removes both the resolved files and the symlink-copies.
- **`/data/ziosk/jetstream/files/` is huge** (thousands of files, multi-GB). Only pull it when you need the raw blob store; otherwise `content/` + `settings/` is what the frontend actually reads.
- **`log_storage/`** contains rotated logs going back weeks — skip unless investigating historical issues.
- **Permissions:** everything under `/data/ziosk/` is readable via standard `adb shell` / `adb pull` on Ziosk devices (world-rwx). No root shell needed.
