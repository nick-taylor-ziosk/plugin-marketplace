---
name: ziosk-device-storage
description: Reference for how a Ziosk Android tablet organizes on-device storage under /data/ziosk/ — content, JetStream file cache, settings, logs, databases, and APK symlinks — plus common ADB recipes for C:\system_depot. Use when the user asks to inspect or understand device content, JetStream files, settings, or logs. Emulator dual-root paths are in ziosk-emulator load-emulator-content.
---

# Ziosk Device Storage

Reference for tablet on-device layout and how it maps to `C:\system_depot\`.

## Root Layout: `/data/ziosk/`

On **physical Ziosk tablets**, runtime content lives under `/data/ziosk/`.

On **x86 emulators**, zApp initializes `/sdcard/ziosk/` (`PLATFORM_UNKNOWN` / `PLATFORM_X86_KIOSK`) while layouts often hardcode `file:///data/ziosk/...`. Do not assume `/sdcard/` is empty on an emulator. The bind-mount recipe that unifies both paths is in sibling plugin skill `load-emulator-content` (and `Start-ZioskTestEnv.ps1`). This reference describes the tablet tree that both targets share after that bind.

| Path | Purpose |
|---|---|
| `content/` | Active content tree consumed by the frontend at runtime. Mirror of a `system_depot` entry. |
| `jetstream/` | JetStream agent cache — the "source of truth" blob store that `content/` and APK symlinks point into. |
| `jetstream/files/` | Flat directory of content blobs keyed by UUID. Every symlink elsewhere in `/data/ziosk/` resolves here. Multi-GB — skip unless asked. |
| `settings/` | Active global and per-package settings XML. `Settings_Global.xml` is the only real file; siblings are often symlinks into `jetstream/files/`. |
| `databases/` | SQLite DBs (`ziosk.db`, WAL/SHM). Core app state. |
| `logs/` | Runtime logs + custom-form XML dumps + `network/` subfolder. |
| `log_storage/` | Rotated `messages_YYYYMMDD.zip` archives. Large. |
| `localData/` | Per-user and per-package local data (e.g. `*_userprefs.zsk`). |
| `csvFile/` | Analytics CSV exports. |
| `liveDownloads/` | Runtime-pulled data (e.g. `restaurantFloorLayout.json`). |
| `{JetStream_Agent,adseeder,resilio,starlink,ztp}.apk` | **Symlinks** into `jetstream/files/<uuid>.apk`. |
| `Settings_Developer.xml` | Dev-only settings override. |

### How content, JetStream, and settings fit together

- **JetStream** is a third-party CMS. It delivers content blobs to the device.
- Blobs land in `/data/ziosk/jetstream/files/` keyed by UUID.
- Human-readable names elsewhere (under `content/`, `settings/`, and the APK names at the `/data/ziosk/` root) are **symlinks** into `jetstream/files/<uuid>.<ext>`.
- When copying content off-device, `adb pull` **dereferences** these symlinks (default) or the destination gets broken links.

### `content/` sub-layout

| Subfolder | Purpose |
|---|---|
| `Common/` | Shared configs: `Configs/`, `CreditCards/`, `Dictionary/`, `Keyboard/`, `OAuth/`, `PaymentConfigs/`, `Printer/`, `Scrubber/`, `DemoMode/`. |
| `orderentrydata/` | Menus per customer plus `skin/` and check-level txt symlinks. |
| `dynamicui/` | Dynamic UI flows: `CheckFinder/`, `Eclub/`, `cart/`, `gui3D/`, `popups/`. |
| `appSettings/` | Per-app settings (symlinks into JetStream). |
| `devicemanager/` | Device-manager payloads. |
| `gamedata/`, `htmlgames/` | Game content. |
| `loyalty/` | Loyalty program content. |
| `messaging/` | Messaging assets. |
| `patt/` | PATT (Pay At The Table) content. |
| `settingsmanager/` | Settings-manager data. |
| `ssp/` | SSP assets. |
| `survey/`, `surveydata/` | Survey forms and response data. |
| `zPay/` | Payment content. |
| `DemoData/` | Demo payloads. |

## PC-Side: `C:\system_depot\`

- Defined at `C:\Users\Ryan.Vyas\source\repos\frontend\Tools\ToolCommon\Utils\SystemDirectoryManager.cs:142` as `DefaultDepotDirectory`.
- Contains named subfolder entries — one per customer/deployment. Names are **not** required to start with `z_` (`Cheddars`, `FogoPro`, `z_OliveGarden` all appear).
- Each entry is a snapshot of a device `content/` tree (and typically `settings/`). Local pulls often dereference JetStream into real files, so `jetstream/files` is optional for runtime.

## Common Recipes

Always lock a serial from `adb devices -l` and pass `-s <serial>`. Never use bare `adb` when more than one device is attached.

### Pull a device into a new `system_depot` entry (slim)

Prefer sibling skill `pull-device-content`. Default excludes `jetstream/files`, `logs`, `log_storage`, and `*.apk`.

### Inspect a symlink

```bash
adb -s $serial shell "readlink /data/ziosk/content/orderentrydata/clsummary.txt"
adb -s $serial shell "ls -la /data/ziosk/jetstream/files/<uuid>.<ext>"
```

### List on-device APK blobs

```bash
adb -s $serial shell "ls /data/ziosk/jetstream/files/*.apk"
```

### Grab logs (only when asked)

```bash
adb -s $serial pull /data/ziosk/logs "<dest>\logs"
adb -s $serial pull /data/ziosk/log_storage "<dest>\log_storage"
```

### Databases

```bash
adb -s $serial pull /data/ziosk/databases "<dest>\databases"
adb -s $serial pull /data/ziosk/jetstream/ManifestModel.db "<dest>"
adb -s $serial pull /data/ziosk/jetstream/NetworkModel.db "<dest>"
```

## Gotchas

- **Symlink everywhere on tablets.** Named files under `content/` or `settings/` often point into `jetstream/files/<uuid>.<ext>`.
- **`adb pull` dereferences symlinks** — destination gets real copies.
- **`jetstream/files/` is huge.** Runtime needs the dereferenced `content/` + `settings/` files, not the UUID blob store, unless you are debugging JetStream itself.
- **`log_storage/`** is weeks of rotated zips — skip unless investigating history.
- **Permissions on tablets:** `/data/ziosk/` is typically world-rwx; no root required for pull.
- **Emulator dual root:** x86 zApp reads `/sdcard/ziosk/`; Cheddars layouts still use `/data/ziosk/...`. See `load-emulator-content`.
