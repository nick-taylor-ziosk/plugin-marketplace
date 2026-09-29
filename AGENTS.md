# AGENTS.md

## Gotchas

- Lab Mode on the sync tablet is a WebView. Plain `uiautomator dump` collapses its tree between dumps; drive it through one persistent Appium session.
- While a Lab Mode suggestions or group popover is open, the rest of the form is aria-hidden. After it closes, the lower inputs and "Update Settings" stay out of the Appium tree; use the element handle found when the page opened.
- zapp takes the foreground back about 60 s after another app opens. Finish the Lab Mode form within ~50 s of opening it.
- Lab Mode submits do not update `lab_mode.data` or the `site` field of `settings_global.data`. Read the site from `jetstream/configuration.data`, which also holds the Agent `ApiKey`: never log or copy it.
- `ziosk.db` `shared_memory` keys live in the `name` column: `SELECT value FROM shared_memory WHERE name='sync_status';`.
- On the user-build tablet, `ManifestModel.db` is readable only through `/system/xbin/su 0`.
- `/data/ziosk/content` files are symlinks into `jetstream/files`; pulls must dereference them.
- Lab Mode site search matches site-code prefixes only and returns at most 10 results.
- Two manifest packages can ship the same path; the later `_id` row is what lands on the tablet.
- `settings/Settings_Global.xml` is rewritten on the tablet with table, center, and POS address, so it never matches its manifest hash.
- Appium 3 `GET /appium/sessions` fails unless `session_discovery` is enabled; check the device for a running `io.appium.uiautomator2.server` process instead.
- On Windows, `os.kill(pid, 0)` terminates the process. Check liveness with `OpenProcess` / `GetExitCodeProcess`.
- ziosk-emulator: `Get-AdbDeviceRows` returns its rows wrapped (`, @($rows)`). Piping it directly (`Get-AdbDeviceRows | Where-Object`) filters the whole array as one object, which only works while a single device is attached. Assign `$rows = Get-AdbDeviceRows` first, then pipe `$rows`.
