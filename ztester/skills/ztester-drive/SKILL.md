---
name: ztester-drive
description: Drive Ziosk UI through the ztester Appium MCP — observe hierarchies, semantic target_ref clicks, coordinate fallbacks, legacy DUI a11y compat, inactivity attract loop, rnzapp Metro on 10.0.2.2:8081, and Windows screencap pitfalls. Use when automating zapp/rnzapp on emulator, debugging empty Appium hierarchies, or tapping DUI/attract screens.
---

# ztester Drive

Hard-won facts for driving Ziosk tablets/emulators through the ztester Appium UiAutomator2 MCP.

## Workflow

1. **`android_observe`** — returns a compact hierarchy plus `hierarchy.targets`.
2. Each target has a **role**, human-facing **labels**, and a session **ref** (`n1`, `n2`, …).
3. Act with **`android_click`** / **`android_set_text`** using `by="target_ref"` and the target's ref.
4. **Refs die with each new observation** — after any transition, re-observe; do not reuse stale refs.

**Coordinate fallback:** `android_tap` / `android_swipe` use **normalized 0–1000** coordinates against the live window size.

## System dialogs

Permission prompts and similar system UI belong to **other packages** (e.g. `com.google.android.permissioncontroller`). Semantic clicks **fail closed** on them — use **`android_tap` coordinates** instead.

## Legacy DUI (`com.ttm.zapp`) accessibility

Legacy DUI is a custom-rendered C++ surface. Without the compat path it is **invisible to Appium** (typically a 2-node hierarchy).

It becomes automatable only when **both** are true:

1. The **compatibility-patched zapp** build is installed, **and**
2. `adb shell setprop debug.ziosk.a11y 1` is set **before zapp starts** (read once at startup; **does not survive reboot**).

When active, DUI widgets appear as clickable nodes whose `resource_id` is the widget path (e.g. `com.ttm.zapp:id/DUI_0/.../BTN_Orderable#3`) and labels like `ORDER DESSERTS`.

**Known-good patched binary:** `C:\apks\zapp-x86-compat-emu1.apk` (x86, versionName `99.100.0.0`, MD5 `f15296ef04e33b4e3276baaf1b8b31ba`). The patch's source location is currently unknown (TODO for the frontend compat owner).

## DUI attract loop (inactivity playlist)

After the inactivity timeout, home is replaced by an idle ad playlist:

- Widget path contains `InactivityPL_SSP`
- Exit button: `BTN_IA_Exit`

**Semantic-clicking the parent button only rotates ads** — tap the **ClickPanel child by coordinates** instead. Avoid tapping ad surfaces (they deep-link into other apps).

**Prevent device-side:** set `Global.InactivityTimeout` = `99999` (int minutes; `0` is clamped to `1`, so use a huge value) in `/sdcard/ziosk/Settings_Developer.xml`, then restart zapp (only with user permission).

## rnzapp / Metro on emulator

rnzapp **dev builds** fetch their JS bundle from `http://10.0.2.2:8081` (hardcoded emulator host alias). **`adb reverse` is IGNORED.**

The Metro serving your worktree must listen on **host port 8081**.

**Symptom when nothing is on 8081:** white screen + logcat  
`unknown:ReconnectingWebSocket: Couldn't connect to ws://10.0.2.2:8081/message`.

Never trust the installed APK's `versionName` as proof of what JS is running — confirm via the Metro that logged the bundle request, or the `Layout_Version_RNOE` analytics property.

## Screenshots on Windows

`adb exec-out screencap -p > file.png` **corrupts the PNG** through PowerShell text redirection.

Use instead:

```
adb shell screencap -p /sdcard/x.png
adb pull /sdcard/x.png
```
