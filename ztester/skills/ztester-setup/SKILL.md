---
name: ztester-setup
description: Set up the ztester Appium UiAutomator2 MCP for Ziosk tablets and emulators — Python package install, Appium, device serial selection, and the physical-tablet safety rule. Use when installing ztester, starting Appium for ztester, configuring ZTESTER_DEVICE_SERIAL, or before first android_observe / android_click session.
---

# ztester Setup

Prerequisites and environment wiring for the `ztester` MCP server (`python -m ztester_mcp.server`).

## Prerequisites

1. **Python** — a working `python` on PATH (the MCP entry uses `command: "python"`).
2. **zTester package** — from Azure DevOps `AI PlayPen/_git/zTester`. The repo has a `pyproject.toml`, so install from a local clone:

```powershell
pip install C:\Users\Ryan.Vyas\source\repos\zTester
```

A known local clone lives at `C:\Users\Ryan.Vyas\source\repos\zTester` (adjust the path if yours differs). After install, `python -m ztester_mcp.server` should resolve.

3. **Appium** listening on `http://127.0.0.1:4723` (matches `ZTESTER_APPIUM_URL` in the plugin `mcp.json`).

## Starting Appium

Machine-specific npx-cache path example (this machine):

```powershell
& "$env:LOCALAPPDATA\npm-cache\_npx\87826a530ba940cc\node_modules\.bin\appium.cmd" --address 127.0.0.1 --port 4723
```

That `_npx\<hash>\` folder is **machine-specific**. Find your own Appium binary via:

```powershell
npx appium
```

Or locate the cached `appium.cmd` under `%LOCALAPPDATA%\npm-cache\_npx\` after an `npx appium` run. Prefer binding to `127.0.0.1:4723` so it matches the plugin env default.

## Device serial (`ZTESTER_DEVICE_SERIAL`)

Do **not** hardcode a serial in the plugin. When more than one device/emulator is attached, set the env var for the MCP process (or your shell before Cursor starts the server):

```powershell
$env:ZTESTER_DEVICE_SERIAL = "emulator-5554"
```

Use the serial from `adb devices -l`. Prefer emulator serials (`emulator-5554`, etc.).

## SAFETY RULE — never target physical Ziosk tablets

Physical Ziosk tablets (serial like `544741xxxx`, model `Z600`) must **never** be targeted by ztester automation.

Always verify before driving UI:

```
adb devices -l
```

- Emulator: serial like `emulator-5554`, model `Android_SDK_built_for_x86` / `sdk_gphone_x86`
- Physical tablet: serial like `5447414CB8BF`, model `Z600` — **do not use**

Prefer emulator serials. If a physical tablet is attached alongside an emulator, set `ZTESTER_DEVICE_SERIAL` to the emulator explicitly.
