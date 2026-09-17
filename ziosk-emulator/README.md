# Ziosk Emulator

Marketplace plugin that prepares a stock AOSP emulator for Ziosk zapp work through **named Plan/Apply/Verify profiles**. Approval and ztester phases remain. This is not one-command dining-ready.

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
| `Bootstrap` | AVD, identity/root/nohup/bind/a11y/Appium; Metro only if supplied. Effects are ensured; an already-correct invariant may be unchanged. | Named AVD | `bootstrapped` |
| `LoadContent` | Boot/reuse AVD (may launch `emulator.exe`), root/nohup, transactional content, bind, then stop | `-DepotEntry <entry>` | `content_loaded_restart_required` |
| `Dining` | Transactional content, APK build+install, nested rnzapp storage grants, dining settings. Does not restart zapp. | `-DepotEntry <entry>` | `dining_configured_restart_required` |
| `Demo` | Dining with DemoMode | `-DepotEntry <entry>` | `dining_configured_restart_required` |
| `Build` | Host APK build completed | Worktrees + JDKs | `artifacts_built` |
| `Install` | Provenance-validated APKs plus nested rnzapp storage grants on the selected AVD. Does not restart zapp. May launch `emulator.exe`. | Bootable AVD | `artifacts_installed_restart_required` |
| `RestartZapp` | Approved zapp restart + ZActivity check on an already-running AVD | AVD already running; user approval | `zapp_restarted` |
| `VerifyEnvironment` | Read-only baseline (lock without mutation) | AVD already running | `environment_verified` |
| `BeginRnLaunchProof` | Observation-only token | AVD already running; ZActivity foreground | `rn_proof_begun` |
| `CompleteRnLaunchProof` | Token + ztester receipt | Token and receipt | `rn_launch_verified` |

Every successful profile prints a structured result: profile, terminal state, effects applied, verification summary, and a profile-specific `READY` meaning. `EFFECTS_APPLIED` names completed/ensured outcomes and does not mean every listed effect mutated on this run. Dining/Install/LoadContent never restart zapp; ask first, then invoke `-Profile RestartZapp`. No profile emits `dining_ready` or `artifacts_installed`.

`MutatesHostProcesses` means persistent host-process effects (`emulator.exe`, Appium, Metro). Gradle is `MutatesBuild` only. `LoadContent` and `Install` set it true because `Start-AvdIfNeeded` may launch `emulator.exe`. `Build` is false.

`-RequireRnLaunch` is rejected. Use BeginRnLaunchProof → ztester semantic click → CompleteRnLaunchProof.

**Cold boot:** re-run `Bootstrap`, `LoadContent -DepotEntry <entry>`, or `Dining -DepotEntry <entry>`. Do not rebuild APKs just to restore nohup/bind.

**Recovery:** `VerifyEnvironment` is read-only and takes the AVD lock without mutating. `Build` does not start an emulator and does not require adb or `emulator.exe`. `RestartZapp`, `VerifyEnvironment`, and RN proof require adb only. Ambiguous legacy switch mixes fail with migration guidance. Registration-based tests are invoked only through `tests\Run-ZioskEmulatorTests.ps1`.

## Tests

No Pester. From this plugin root, one command discovers every `tests\*.Tests.ps1` (sorted by name), runs registration suites in-process, runs standalone suites in child PowerShell processes (they call `exit`), prints each suite result, and fails if any suite fails. It does not re-invoke itself.

```powershell
powershell -NoProfile -File .\tests\Run-ZioskEmulatorTests.ps1
```

These suites are **static/fake-tested**. They do not call real adb, emulator, Appium, ztester, Gradle, npm, or device operations. Real-emulator verification is a separate gated step and is not claimed here.
