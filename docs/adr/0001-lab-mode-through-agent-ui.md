# 0001: Drive Lab Mode through the Agent UI with Appium

Status: accepted, 2026-09-29.

## Context

A repro environment needs the dedicated sync tablet to sync a specific JetStream site and group. Lab Mode is the only supported selector on the tablet. It is a React page in a WebView inside the JetStream Agent, and it submits through a native `JetStream.submit` bridge.

## Options

1. Edit the JetStream state files (`settings_global.data`, `lab_mode.data`, `configuration.data`) directly.
2. Fill the Lab Mode form with plain adb (`uiautomator dump` plus taps).
3. Fill the Lab Mode form with one Appium UiAutomator2 session, using Ziosk-signed helper APKs.

## Decision

Option 3. The form step sets Site and Group only, matches options by exact text, confirms the result from `configuration.data` and `settings_global.data`, and never reads the sync outcome from the screen.

## Why

- Submitting runs native code and a server-side manifest fetch that file edits would skip, leaving the tablet half-switched. The files hold UUIDs and numeric IDs that only the Agent's lookup API returns, and `lab_mode.data` is already stale in practice.
- Plain `uiautomator dump` reconnects accessibility on every call; the WebView tree collapses between dumps and the form cannot be read reliably.
- A persistent Appium session keeps the tree live. The Ziosk-signed helpers install on the production build.

## Consequences

- An Agent update can change the page. The tool checks that the installed Agent still ships `main.37088d4b.js` and stops with `agent_ui_changed` if not.
- The whole form step must finish before zapp takes the foreground back (about 60 s).
