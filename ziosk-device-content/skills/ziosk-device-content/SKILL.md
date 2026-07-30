---
name: ziosk-device-content
description: Inspects Ziosk tablet storage and performs a user-requested, targeted ADB pull or push. Use when a user asks to inspect, pull, copy, or push specific Ziosk device content, settings, layouts, logs, or JetStream files.
---

# Ziosk Device Content

Load `rules/review-ai-operation-plan.mdc` before any mutation.

## Content map

`/data/ziosk/content` is active runtime content. `settings` contains active settings. `jetstream` is the CMS cache; `jetstream/files` stores blobs and can be large. Named files under `content` and `settings` may be symlinks into that blob store.

`databases`, `logs`, `log_storage`, `localData`, and `csvFile` can contain sensitive or large data. Root APK names are symlinks to blobs and are out of scope unless explicitly requested.

Local snapshots default to `C:\system_depot\<entry>`. Validate the depot path and use an approved override when needed.

## Requested transfer workflow

1. Determine the exact requested paths and direction. Do not infer a full snapshot or full device mirror.
2. Discover devices with `adb devices -l`. If zero or multiple eligible devices exist, ask the user to select one. Use its serial for later commands.
3. Inspect only the relevant device path with non-mutating ADB commands. Resolve symlinks when that affects what will be transferred.
4. Validate the local source or destination path, free space if relevant, and whether a destination file would be replaced.
5. Present the review-gated plan. Include the exact ADB command, selected serial, all source and destination paths, whether symlinks are dereferenced, overwrite effects, verification, and rollback limitations.
6. After explicit approval, run only the approved pull or push command.
7. Verify the specified destination exists and matches the requested file names, sizes, or hashes when practical. Report skipped files and any mismatch.

## Guardrails

- Never transfer `jetstream/files`, APK blobs, a whole snapshot, or a whole `/data/ziosk` tree unless the user explicitly requests that scope and approves the resolved file list.
- Never replace `/data/ziosk`, change its symlink target, delete device content, reboot, force-stop apps, root ADB, or recursively change permissions unless separately requested and approved.
- Do not expose device data in chat beyond the requested paths and necessary verification.
- `adb pull` normally dereferences symlinks. State that explicitly when pulling a named content or settings file.
