# Ziosk Device Content

ADB inspection, targeted transfer, and full-depot pull/push for Ziosk tablet content.

## Skills

- `ziosk-device-content` — inspect and transfer **explicitly requested** paths. Review-gated before any mutation.
- `push-device-content` — slim depot → `/data/ziosk` (`content/`, `settings/`, `Settings_Developer.xml`). Skips `jetstream/files`, `logs`, `log_storage`, `*.apk`.
- `pull-device-content` — slim `/data/ziosk` → `C:\system_depot\<entry>`. Same skip list by default.
- `ziosk-device-storage` — tablet tree reference. Emulator dual-root bind is **not** here; use `ziosk-emulator` skill `load-emulator-content`.

## Defaults

- Lock a serial from `adb devices -l`. Every later `adb` call uses `-s <serial>`. Never use bare `adb`.
- Depot entries are any `C:\system_depot\*` child (`Cheddars`, `FogoPro`, `z_OliveGarden`).
- Do not force-stop `com.ttm.zapp` or `com.ttm.rnzapp` without permission.
- Do not transfer `jetstream/files` or APK blobs unless the user asks and approves the file list.
