# Ziosk Emulator

Marketplace plugin that prepares a stock AOSP emulator for Ziosk zapp work through **named Plan/Apply/Verify profiles**. Version **0.4.0**. The primary path is `-Profile Setup -DepotEntry <entry>`. StartZapp is the approval gate. Approval and ztester phases remain.

Install **ziosk-emulator** from **Customize → Plugins → frontend-plugin-marketplace**. Standalone `SKILL.md` copies under `~/.cursor/skills` are not a complete install; they have no scripts.

## Plugin root

Skills start from the absolute `SKILL.md` path Cursor provides. Walk parents to the first `.cursor-plugin/plugin.json` and require `name` `ziosk-emulator`, then call scripts by absolute path. Relative `SkillPath` / `FromPath` values are rejected even if they would resolve from the current directory. Locator `..` segments are collapsed before the walk. Do not invent environment variables. Do not run `scripts\*.ps1` from an assumed current directory.

Scriptless-install health check (no emulator/ADB):

```powershell
powershell -NoProfile -File "<plugin-root>\scripts\Test-ZioskEmulatorInstall.ps1"
```

If that fails, reinstall this plugin from the marketplace and reload the skill.

## Named profiles

Preferred Interface: `-Profile` on `scripts\Start-ZioskTestEnv.ps1`. Preview with `-PlanOnly` (no device, process, or build mutation; a connected device is not required to show the plan).

Primary examples use `-DepotEntry <entry>`. Restaurant names are not behavior and are not test prerequisites.

| Profile | Effects | Prerequisites | Terminal state |
|---|---|---|---|
| `Setup` | Boot (create AVD if missing), ensure APKs (reuse matching provenance or build missing/stale), install, transactional content, StartZapp, verify. Does not start Appium or merge developer-settings flags. | `-DepotEntry <entry>` | `ready` or `restart_required` |
| `Boot` | Create/boot the named AVD and make it usable (root/nohup/SELinux/content-root are internals) | Android SDK | `booted` |
| `LoadContent` | Boot internals plus transactional content, then stop. No APKs, settings merge, grants, Appium, or Metro. | `-DepotEntry <entry>` | `content_loaded_restart_required` |
| `Build` | Host APK build completed | Worktrees + JDKs | `artifacts_built` |
| `Install` | Provenance-validated APKs on the selected AVD. Does not restart zapp. May launch `emulator.exe`. | Bootable AVD | `artifacts_installed_restart_required` |
| `StartZapp` | Launch zapp if stopped; approval gate for one force-stop restart if already running. Never stops rnzapp. | AVD already running; invoking the profile is approval | `zapp_started` |
| `VerifyEnvironment` | Read-only baseline (lock without mutation) | AVD already running | `environment_verified` |
| `BeginRnLaunchProof` | Observation-only token | AVD already running; ZActivity foreground | `rn_proof_begun` |
| `CompleteRnLaunchProof` | Token + ztester receipt | Token and receipt | `rn_launch_verified` |

Every successful profile prints a structured result: profile, terminal state, effects applied, verification summary, and a profile-specific `READY` meaning. `EFFECTS_APPLIED` names completed/ensured outcomes and does not mean every listed effect mutated on this run. Setup ends `ready` when ZActivity is foreground, or `restart_required` when zapp is already running and needs an approved `-Profile StartZapp`. LoadContent and Install never restart zapp. No profile emits `dining_ready` or `artifacts_installed`.

`MutatesHostProcesses` means persistent host-process effects (`emulator.exe`, Appium, Metro). Gradle is `MutatesBuild` only. `Setup`, `LoadContent`, and `Install` set it true because they may launch `emulator.exe`. `Build` is false.

`-RequireRnLaunch` is rejected. Use BeginRnLaunchProof → ztester semantic click → CompleteRnLaunchProof.

**Cold boot:** re-run `Boot` or `Setup -DepotEntry <entry>`. Do not rebuild APKs just to restore nohup/bind.

**Recovery:** `VerifyEnvironment` is read-only and takes the AVD lock without mutating. `Build` does not start an emulator and does not require adb or `emulator.exe`. `StartZapp`, `VerifyEnvironment`, and RN proof require adb only. Ambiguous legacy switch mixes fail with migration guidance. Registration-based tests are invoked only through `tests\Run-ZioskEmulatorTests.ps1`.

## Tests

No Pester. From this plugin root, one command discovers every `tests\*.Tests.ps1` (sorted by name), runs registration suites in-process, runs standalone suites in child PowerShell processes (they call `exit`), prints each suite result, and fails if any suite fails. It does not re-invoke itself.

```powershell
powershell -NoProfile -File .\tests\Run-ZioskEmulatorTests.ps1
```

These suites are **static/fake-tested**. They do not call real adb, emulator, Appium, ztester, Gradle, npm, or device operations. Real-emulator verification is a separate gated step and is not claimed here.
