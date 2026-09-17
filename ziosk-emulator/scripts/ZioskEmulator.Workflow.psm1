$script:WorkflowPlanSchema = "ziosk.workflow.plan.v1"
$script:WorkflowResultSchema = "ziosk.workflow.result.v1"

$script:PreferredProfiles = @(
    "Setup",
    "Boot",
    "LoadContent",
    "Build",
    "Install",
    "StartZapp",
    "VerifyEnvironment",
    "BeginRnLaunchProof",
    "CompleteRnLaunchProof"
)

$script:DeprecatedProfiles = @{
    Dining      = "Dining is no longer a profile. Use -Profile Setup -DepotEntry <entry>."
    Demo        = "Demo is no longer a profile. DemoMode is a settings override, not a profile. Use -Profile Setup -DepotEntry <entry>. Setup loads depot settings unchanged; apply a DemoMode override separately if needed."
    Bootstrap   = "Bootstrap is now -Profile Boot."
    RestartZapp = "RestartZapp is now -Profile StartZapp. StartZapp launches zapp if stopped, or asks before one force-stop restart if already running."
}

$script:LegacyMutationNames = @(
    "DepotEntry",
    "PushDevSettings",
    "DemoMode",
    "BuildX86Apks",
    "InstallX86Apks",
    "RestartZapp",
    "BeginRnLaunchProof",
    "CompleteRnLaunchProof",
    "ManualRnLaunchWait"
)

# Profile-shaping request fields. Profile/PlanOnly and script-level repo/JDK/serial
# paths are never in this set and are always allowed.
$script:WorkflowShapingInputNames = @(
    "DepotEntry",
    "MetroWorktree",
    "PushDevSettings",
    "DemoMode",
    "BuildX86Apks",
    "InstallX86Apks",
    "RestartZapp",
    "BeginRnLaunchProof",
    "CompleteRnLaunchProof",
    "RnLaunchProofToken",
    "RnLaunchZtesterReceipt",
    "ManualRnLaunchWait",
    "RequireRnLaunch",
    "PosAddress",
    "AppiumCmd"
)

$script:ProfileAllowedShapingInputs = @{
    Setup                 = @("DepotEntry", "MetroWorktree", "PosAddress", "AppiumCmd")
    Boot                  = @()
    LoadContent           = @("DepotEntry")
    Build                 = @()
    Install               = @()
    StartZapp             = @()
    VerifyEnvironment     = @()
    BeginRnLaunchProof    = @()
    CompleteRnLaunchProof = @("RnLaunchProofToken", "RnLaunchZtesterReceipt")
}

$script:ProfileImpliedShapingInputs = @{
    Setup                 = @("PushDevSettings", "DemoMode", "BuildX86Apks", "InstallX86Apks", "RestartZapp")
    Boot                  = @()
    LoadContent           = @()
    Build                 = @("BuildX86Apks")
    Install               = @("InstallX86Apks")
    StartZapp             = @("RestartZapp")
    VerifyEnvironment     = @()
    BeginRnLaunchProof    = @("BeginRnLaunchProof")
    CompleteRnLaunchProof = @("CompleteRnLaunchProof")
}

function Get-ZioskWorkflowPreferredProfiles {
    return @($script:PreferredProfiles)
}

function Get-ZioskWorkflowPlanSchema {
    return $script:WorkflowPlanSchema
}

function Get-ZioskWorkflowResultSchema {
    return $script:WorkflowResultSchema
}

function Get-ZioskWorkflowMigrationGuidance {
    return @"
Preferred Interface: pass exactly one -Profile from: $($script:PreferredProfiles -join ', ').

  -Profile Setup -DepotEntry <entry>
  -Profile Boot
  -Profile LoadContent -DepotEntry <entry>
  -Profile Build
  -Profile Install
  -Profile StartZapp
  -Profile VerifyEnvironment
  -Profile BeginRnLaunchProof
  -Profile CompleteRnLaunchProof -RnLaunchProofToken <token> -RnLaunchZtesterReceipt <json>

Setup is the content-agnostic path from no AVD / no x86 APKs to a running zapp. It owns Boot, ensure APKs (build or reuse), Install, LoadContent, StartZapp, and Verify. It requires -DepotEntry <entry>. It does not start Appium, write dining/RN settings, or run RN proof. Terminal states are ready (ZActivity foreground with the selected content) or restart_required (content/APKs on the device; zapp needs an approved StartZapp restart).
StartZapp is the approval gate: launch zapp if stopped (monkey, no force-stop), or ask before one force-stop restart if already running. Never stops rnzapp. Setup calls StartZapp automatically; invoke -Profile StartZapp separately when Setup ends restart_required.
DemoMode is no longer a profile; it is a settings override. Dining and Demo are gone. Legacy -DepotEntry + -PushDevSettings + -BuildX86Apks + -InstallX86Apks maps to Setup. The same set plus -DemoMode also maps to Setup and notes that DemoMode is a settings override, not a profile.
-RequireRnLaunch is rejected. Use BeginRnLaunchProof, a ztester semantic click, then CompleteRnLaunchProof.
Named profiles reject unused workflow switches, including redundant -PushDevSettings/-DemoMode/-BuildX86Apks/-InstallX86Apks/-RestartZapp/-BeginRnLaunchProof/-CompleteRnLaunchProof when the profile already defines them. Optional extras: Setup DepotEntry plus MetroWorktree/PosAddress/AppiumCmd for advanced testing (not applied by Setup); LoadContent DepotEntry; CompleteRnLaunchProof token+receipt only.
Do not mix switches that imply different profiles. Preview with -PlanOnly (no device required).
"@
}

function Test-ZioskWorkflowTextPresent([string]$Value) {
    return -not [string]::IsNullOrWhiteSpace($Value)
}

function Get-ZioskWorkflowReadyMeaning {
    param([Parameter(Mandatory = $true)][string]$TerminalState)
    switch ($TerminalState) {
        "ready" {
            return "zapp is foreground (ZActivity) with the selected depot content. Packages are installed and content roots are unified. Appium, Metro, dining/RN settings merge, and RN proof were not applied."
        }
        "restart_required" {
            return "Content and x86 APKs are on the AVD. zapp is already running and needs an approved -Profile StartZapp restart to pick them up. Never force-stops without that approval. Not RN proof. Appium, Metro, and dining/RN settings were not applied."
        }
        "booted" {
            return "Named AVD exists and is usable (identity, root, nohup, SELinux permissive, unified content roots). No APKs, restaurant content, or zapp start. Appium was not started."
        }
        "content_loaded_restart_required" {
            return "Managed restaurant content is on the AVD with identity, root, nohup, and a unified triple-root bind. No APKs, dining settings, grants, Appium, or Metro were applied. Apps may still need a user-approved -Profile StartZapp to pick up the new content."
        }
        "artifacts_built" {
            return "x86 APK build completed on the host. No emulator, Appium, content, or settings were touched. Artifacts are not installed."
        }
        "artifacts_installed_restart_required" {
            return "Provenance-validated APKs are installed on the selected AVD. Content and settings were not rewritten. Appium was not started. A user-approved -Profile StartZapp is required before DUI re-enumerates packages."
        }
        "zapp_started" {
            return "zapp was launched or approved-restarted and ZActivity is foreground. Content, APKs, settings, and Appium were not touched. rnzapp was not stopped."
        }
        "environment_verified" {
            return "Read-only baseline of the already-running AVD. Identity/boot, root, nohup, SELinux permissive, unified bind (content may be empty), a11y=1, and Appium+UiAutomator2 must already be observable or this fails. Package presence is reported but not required. No grants, settings, content, or process starts."
        }
        "rn_proof_begun" {
            return "Observation-only proof token recorded. A ztester semantic click is required next. begun is not behavioral proof."
        }
        "rn_launch_verified" {
            return "Two-phase RN launch proof completed for this token (ztester receipt plus correlated log evidence). Content-agnostic process proof only."
        }
        "manual_rn_diagnostic" {
            return "Human-only 90s diagnostic. Never report this as automated RN proof."
        }
        default {
            throw "Unknown terminal state '$TerminalState'."
        }
    }
}

function New-ZioskWorkflowRequest {
    [CmdletBinding()]
    param(
        [string]$Profile = "",
        [switch]$PlanOnly,
        [string]$DepotEntry = "",
        [string]$MetroWorktree = "",
        [switch]$PushDevSettings,
        [switch]$DemoMode,
        [switch]$BuildX86Apks,
        [switch]$InstallX86Apks,
        [switch]$RestartZapp,
        [switch]$BeginRnLaunchProof,
        [switch]$CompleteRnLaunchProof,
        [string]$RnLaunchProofToken = "",
        [string]$RnLaunchZtesterReceipt = "",
        [switch]$ManualRnLaunchWait,
        [switch]$RequireRnLaunch,
        [string]$PosAddress = "",
        [string]$AppiumCmd = ""
    )

    return [pscustomobject]@{
        Profile                = [string]$Profile
        PlanOnly               = [bool]$PlanOnly
        DepotEntry             = [string]$DepotEntry
        MetroWorktree          = [string]$MetroWorktree
        PushDevSettings        = [bool]$PushDevSettings
        DemoMode               = [bool]$DemoMode
        BuildX86Apks           = [bool]$BuildX86Apks
        InstallX86Apks         = [bool]$InstallX86Apks
        RestartZapp            = [bool]$RestartZapp
        BeginRnLaunchProof     = [bool]$BeginRnLaunchProof
        CompleteRnLaunchProof  = [bool]$CompleteRnLaunchProof
        RnLaunchProofToken     = [string]$RnLaunchProofToken
        RnLaunchZtesterReceipt = [string]$RnLaunchZtesterReceipt
        ManualRnLaunchWait     = [bool]$ManualRnLaunchWait
        RequireRnLaunch        = [bool]$RequireRnLaunch
        PosAddress             = [string]$PosAddress
        AppiumCmd              = [string]$AppiumCmd
    }
}

function New-ZioskWorkflowRequestFromHashtable {
    param([Parameter(Mandatory = $true)][hashtable]$Values)
    $defaults = @{
        Profile                = ""
        PlanOnly               = $false
        DepotEntry             = ""
        MetroWorktree          = ""
        PushDevSettings        = $false
        DemoMode               = $false
        BuildX86Apks           = $false
        InstallX86Apks         = $false
        RestartZapp            = $false
        BeginRnLaunchProof     = $false
        CompleteRnLaunchProof  = $false
        RnLaunchProofToken     = ""
        RnLaunchZtesterReceipt = ""
        ManualRnLaunchWait     = $false
        RequireRnLaunch        = $false
        PosAddress             = ""
        AppiumCmd              = ""
    }
    foreach ($key in $Values.Keys) {
        $defaults[$key] = $Values[$key]
    }
    return New-ZioskWorkflowRequest @defaults
}

function Deny-ZioskWorkflowRequest {
    param([Parameter(Mandatory = $true)][string]$Reason)
    throw ($Reason.TrimEnd() + "`n`n" + (Get-ZioskWorkflowMigrationGuidance))
}

function Get-ZioskWorkflowMetroSteps {
    param($Request)
    if (Test-ZioskWorkflowTextPresent $Request.MetroWorktree) {
        return @("Ensure-Metro")
    }
    return @()
}

function Get-ZioskWorkflowAvdApplySteps {
    return @(
        "Start-AvdIfNeeded",
        "Wait-BootCompleted",
        "Assert-AvdName"
    )
}

function Get-ZioskWorkflowBootApplySteps {
    return @("Invoke-EmulatorBoot")
}

function Get-ZioskWorkflowLoadContentApplySteps {
    return @(
        "Invoke-EmulatorBoot",
        "Push-DepotEntryIfRequested",
        "Ensure-ContentBindMount"
    )
}

function Get-ZioskWorkflowSetupApplySteps {
    return @(
        "Invoke-EmulatorBoot",
        "Invoke-X86ApkScript",
        "Push-DepotEntryIfRequested",
        "Ensure-ContentBindMount",
        "Invoke-StartZapp"
    )
}

function Get-ZioskWorkflowSetupVerifySteps {
    return @("Assert-SetupReadOnly")
}

function New-ZioskWorkflowPlan {
    param(
        [Parameter(Mandatory = $true)][string]$Profile,
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)][string]$TerminalState,
        [string[]]$Effects = @(),
        [string[]]$Prerequisites = @(),
        [string[]]$ApplySteps = @(),
        [string[]]$VerifySteps = @(),
        [hashtable]$Effective = @{},
        [string[]]$Notes = @(),
        [string[]]$PossibleTerminalStates = @(),
        [bool]$RequiresDepotEntry = $false,
        [bool]$RequiresDevice = $false,
        [bool]$RequiresAvdLock = $false,
        [bool]$RequiresHostAdbTools = $false,
        [bool]$RequiresHostEmulatorTools = $false,
        [bool]$MutatesDevice = $false,
        [bool]$MutatesHostProcesses = $false,
        [bool]$MutatesBuild = $false,
        [bool]$RestartRequired = $false
    )

    $effective = [ordered]@{
        DepotEntry            = $(if ($Effective.ContainsKey("DepotEntry")) { [string]$Effective.DepotEntry } else { [string]$Request.DepotEntry })
        MetroWorktree         = [string]$Request.MetroWorktree
        PushDevSettings       = $(if ($Effective.ContainsKey("PushDevSettings")) { [bool]$Effective.PushDevSettings } else { $false })
        DemoMode              = $(if ($Effective.ContainsKey("DemoMode")) { [bool]$Effective.DemoMode } else { $false })
        BuildX86Apks          = $(if ($Effective.ContainsKey("BuildX86Apks")) { [bool]$Effective.BuildX86Apks } else { $false })
        InstallX86Apks        = $(if ($Effective.ContainsKey("InstallX86Apks")) { [bool]$Effective.InstallX86Apks } else { $false })
        RestartZapp           = $(if ($Effective.ContainsKey("RestartZapp")) { [bool]$Effective.RestartZapp } else { [bool]$Request.RestartZapp })
        BeginRnLaunchProof    = $(if ($Effective.ContainsKey("BeginRnLaunchProof")) { [bool]$Effective.BeginRnLaunchProof } else { $false })
        CompleteRnLaunchProof = $(if ($Effective.ContainsKey("CompleteRnLaunchProof")) { [bool]$Effective.CompleteRnLaunchProof } else { $false })
        ManualRnLaunchWait    = $(if ($Effective.ContainsKey("ManualRnLaunchWait")) { [bool]$Effective.ManualRnLaunchWait } else { $false })
        PosAddress            = [string]$Request.PosAddress
    }

    $possible = @($PossibleTerminalStates)
    if ($possible.Count -eq 0) {
        $possible = @($TerminalState)
    }

    $mode = $(if ($Request.PlanOnly) { "PlanOnly" } else { "Apply" })
    return [pscustomobject]@{
        Schema                    = $script:WorkflowPlanSchema
        Profile                   = $Profile
        Mode                      = $mode
        TerminalState             = $TerminalState
        PossibleTerminalStates    = @($possible)
        ReadyMeaning              = Get-ZioskWorkflowReadyMeaning -TerminalState $TerminalState
        Effects                   = @($Effects)
        Prerequisites             = @($Prerequisites)
        ApplySteps                = @($ApplySteps)
        VerifySteps               = @($VerifySteps)
        Notes                     = @($Notes)
        Effective                 = [pscustomobject]$effective
        RequiresDepotEntry        = [bool]$RequiresDepotEntry
        RequiresDevice            = [bool]$RequiresDevice
        RequiresAvdLock           = [bool]$RequiresAvdLock
        RequiresHostAdbTools      = [bool]$RequiresHostAdbTools
        RequiresHostEmulatorTools = [bool]$RequiresHostEmulatorTools
        MutatesDevice             = [bool]$MutatesDevice
        MutatesHostProcesses      = [bool]$MutatesHostProcesses
        MutatesBuild              = [bool]$MutatesBuild
        RestartRequired           = [bool]$RestartRequired
        PlanOnlyExecutesMutations = $false
    }
}

function Test-ZioskWorkflowRequestValueSet {
    param(
        [Parameter(Mandatory = $true)]$Request,
        [Parameter(Mandatory = $true)][string]$Name
    )
    $value = $Request.$Name
    if ($value -is [bool]) {
        return [bool]$value
    }
    return (Test-ZioskWorkflowTextPresent ([string]$value))
}

function Copy-ZioskWorkflowRequestForNamedProfile {
    param(
        [Parameter(Mandatory = $true)][string]$Profile,
        [Parameter(Mandatory = $true)]$Request
    )
    $implied = @($script:ProfileImpliedShapingInputs[$Profile])
    $values = @{
        Profile  = $Profile
        PlanOnly = [bool]$Request.PlanOnly
    }
    foreach ($name in $script:WorkflowShapingInputNames) {
        if ($implied -contains $name) {
            continue
        }
        $values[$name] = $Request.$name
    }
    return New-ZioskWorkflowRequestFromHashtable $values
}

function Assert-ZioskWorkflowNamedProfileInputs {
    param(
        [Parameter(Mandatory = $true)][string]$Profile,
        [Parameter(Mandatory = $true)]$Request
    )

    $allowed = @($script:ProfileAllowedShapingInputs[$Profile])
    $implied = @($script:ProfileImpliedShapingInputs[$Profile])
    foreach ($name in $script:WorkflowShapingInputNames) {
        if (-not (Test-ZioskWorkflowRequestValueSet -Request $Request -Name $name)) {
            continue
        }
        if ($allowed -contains $name) {
            continue
        }
        if ($implied -contains $name) {
            Deny-ZioskWorkflowRequest "-Profile $Profile already defines -$name. Do not pass it."
        }
        Deny-ZioskWorkflowRequest "-Profile $Profile does not accept -$name."
    }
}

function Resolve-ZioskWorkflowNamedProfile {
    param(
        [Parameter(Mandatory = $true)][string]$Profile,
        [Parameter(Mandatory = $true)]$Request
    )

    if ($Request.RequireRnLaunch) {
        Deny-ZioskWorkflowRequest "-RequireRnLaunch is not a valid RN proof."
    }
    if ($Request.RestartZapp -and $Profile -ne "StartZapp") {
        $implied = @($script:ProfileImpliedShapingInputs[$Profile])
        if ($implied -notcontains "RestartZapp") {
            Deny-ZioskWorkflowRequest "-RestartZapp is not valid with -Profile $Profile. Invoke -Profile StartZapp separately after this profile succeeds. Embedding restart on Setup, LoadContent, or Install reruns that work."
        }
    }
    if ($Request.BeginRnLaunchProof -and $Profile -ne "BeginRnLaunchProof") {
        Deny-ZioskWorkflowRequest "Cannot combine -BeginRnLaunchProof with -Profile $Profile."
    }
    if ($Request.CompleteRnLaunchProof -and $Profile -ne "CompleteRnLaunchProof") {
        Deny-ZioskWorkflowRequest "Cannot combine -CompleteRnLaunchProof with -Profile $Profile."
    }
    if ($Request.ManualRnLaunchWait) {
        Deny-ZioskWorkflowRequest "-ManualRnLaunchWait cannot be combined with -Profile. It is a separate human diagnostic command."
    }

    switch ($Profile) {
        "Setup" {
            if (-not (Test-ZioskWorkflowTextPresent $Request.DepotEntry)) {
                Deny-ZioskWorkflowRequest "-Profile Setup requires -DepotEntry <entry>."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "ready" `
                -PossibleTerminalStates @("ready", "restart_required") `
                -Effects @(
                    "avd_create_or_boot",
                    "identity_root_nohup_bind",
                    "apk_build_or_reuse",
                    "apk_install",
                    "transactional_content",
                    "conditional_zapp_start"
                ) `
                -Prerequisites @(
                    "DepotEntry is a C:\\system_depot child",
                    "Android SDK emulator, adb, and (if the AVD is missing) sdkmanager/avdmanager",
                    "if zapp is already running, Setup ends restart_required until -Profile StartZapp is approved"
                ) `
                -ApplySteps (Get-ZioskWorkflowSetupApplySteps) `
                -VerifySteps (Get-ZioskWorkflowSetupVerifySteps) `
                -Notes @(
                    "Setup does not start Appium, write dining/RN settings, or run RN proof.",
                    "Depot content/, settings/, and optional Settings_Developer.xml are loaded unchanged."
                ) `
                -Effective @{
                    DepotEntry      = $Request.DepotEntry
                    PushDevSettings = $false
                    DemoMode        = $false
                    BuildX86Apks    = $true
                    InstallX86Apks  = $true
                    RestartZapp     = $false
                } `
                -RequiresDepotEntry $true -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true -RequiresHostEmulatorTools $true `
                -MutatesDevice $true -MutatesHostProcesses $true -MutatesBuild $true `
                -RestartRequired $true
        }
        "Boot" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "booted" `
                -Effects @(
                    "avd_create_or_boot",
                    "identity_root_nohup_bind"
                ) `
                -Prerequisites @(
                    "Android SDK emulator and adb",
                    "if the named AVD is missing: sdkmanager, avdmanager, and API 29 Google APIs x86"
                ) `
                -ApplySteps (Get-ZioskWorkflowBootApplySteps) `
                -VerifySteps @("Assert-BootReadOnly") `
                -Notes @("Root, nohup, SELinux, and content-root bind are Boot implementation details, not separate profiles.") `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true -RequiresHostEmulatorTools $true `
                -MutatesDevice $true -MutatesHostProcesses $true
        }
        "LoadContent" {
            if (-not (Test-ZioskWorkflowTextPresent $Request.DepotEntry)) {
                Deny-ZioskWorkflowRequest "-Profile LoadContent requires -DepotEntry <entry>."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "content_loaded_restart_required" `
                -Effects @(
                    "avd_create_or_boot",
                    "identity_root_nohup_bind",
                    "transactional_content"
                ) `
                -Prerequisites @(
                    "DepotEntry is a C:\\system_depot child",
                    "named AVD exists or can be created and booted"
                ) `
                -ApplySteps (Get-ZioskWorkflowLoadContentApplySteps) `
                -VerifySteps @("Assert-TripleContentRoot") `
                -Effective @{
                    DepotEntry      = $Request.DepotEntry
                    PushDevSettings = $false
                    DemoMode        = $false
                    BuildX86Apks    = $false
                    InstallX86Apks  = $false
                    RestartZapp     = $false
                } `
                -RequiresDepotEntry $true -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true -RequiresHostEmulatorTools $true `
                -MutatesDevice $true -MutatesHostProcesses $true `
                -RestartRequired $true
        }
        "Build" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "artifacts_built" `
                -Effects @("apk_build") `
                -Prerequisites @("frontend and rnzapp worktrees", "pinned JDKs") `
                -ApplySteps @("Invoke-X86ApkScript") `
                -VerifySteps @("Assert-BuildHostOnly") `
                -Effective @{
                    BuildX86Apks   = $true
                    InstallX86Apks = $false
                } `
                -MutatesBuild $true
        }
        "Install" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            $apply = New-Object System.Collections.Generic.List[string]
            foreach ($step in Get-ZioskWorkflowAvdApplySteps) { $apply.Add($step) | Out-Null }
            $apply.Add("Invoke-X86ApkScript") | Out-Null
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "artifacts_installed_restart_required" `
                -Effects @("avd_create_or_boot", "apk_install") `
                -Prerequisites @(
                    "named AVD can be selected, created, and booted",
                    "provenance-validated encoded APKs exist or Build ran first",
                    "invoke -Profile StartZapp separately after explicit user approval if zapp is already running"
                ) `
                -ApplySteps @($apply) `
                -VerifySteps @("Assert-InstallPackagesReadOnly") `
                -Effective @{
                    BuildX86Apks   = $false
                    InstallX86Apks = $true
                    RestartZapp    = $false
                } `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true -RequiresHostEmulatorTools $true `
                -MutatesDevice $true -MutatesHostProcesses $true `
                -RestartRequired $true
        }
        "StartZapp" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "zapp_started" `
                -Effects @("approved_zapp_start") `
                -Prerequisites @(
                    "named AVD is already running and booted",
                    "invoking this profile is approval to force-stop com.ttm.zapp if it is already running"
                ) `
                -ApplySteps @("Assert-RunningAvdForStartZapp", "Invoke-StartZapp") `
                -VerifySteps @("Assert-ZActivityForegroundReadOnly") `
                -Notes @("Never stops com.ttm.rnzapp. Force-stop is used only for com.ttm.zapp after this profile is invoked.") `
                -Effective @{ RestartZapp = $true } `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true `
                -MutatesDevice $true
        }
        "VerifyEnvironment" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "environment_verified" `
                -Effects @("read_only_environment_snapshot") `
                -Prerequisites @("named AVD is already running and booted") `
                -ApplySteps @("Assert-RunningAvdForVerify") `
                -VerifySteps @("Assert-ZioskEnvironmentReadOnly") `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true
        }
        "BeginRnLaunchProof" {
            if ($Request.CompleteRnLaunchProof) {
                Deny-ZioskWorkflowRequest "Cannot combine BeginRnLaunchProof and CompleteRnLaunchProof."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "rn_proof_begun" `
                -Effects @("rn_proof_token_persisted") `
                -Prerequisites @(
                    "named AVD already running and booted",
                    "ZActivity already foreground",
                    "packages, content, dining settings, and storage grants already observable"
                ) `
                -ApplySteps @("Assert-RunningAvdForProof", "Start-RnLaunchProof") `
                -VerifySteps @() `
                -Effective @{ BeginRnLaunchProof = $true } `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true `
                -MutatesDevice $true
        }
        "CompleteRnLaunchProof" {
            if (-not (Test-ZioskWorkflowTextPresent $Request.RnLaunchProofToken)) {
                Deny-ZioskWorkflowRequest "-Profile CompleteRnLaunchProof requires -RnLaunchProofToken."
            }
            if (-not (Test-ZioskWorkflowTextPresent $Request.RnLaunchZtesterReceipt)) {
                Deny-ZioskWorkflowRequest "-Profile CompleteRnLaunchProof requires -RnLaunchZtesterReceipt."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "rn_launch_verified" `
                -Effects @("rn_proof_token_consumed") `
                -Prerequisites @(
                    "token from a prior BeginRnLaunchProof",
                    "structured ztester android_observe + android_click receipt",
                    "named AVD already running and matching the token"
                ) `
                -ApplySteps @("Assert-RunningAvdForProof", "Complete-RnLaunchProof") `
                -VerifySteps @() `
                -Effective @{ CompleteRnLaunchProof = $true } `
                -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true
        }
        default {
            Deny-ZioskWorkflowRequest "Unknown -Profile '$Profile'."
        }
    }
}

function Get-ZioskWorkflowLegacyFingerprint {
    param($Request)
    $flags = New-Object System.Collections.Generic.List[string]
    if (Test-ZioskWorkflowTextPresent $Request.DepotEntry) { $flags.Add("DepotEntry") | Out-Null }
    if ($Request.PushDevSettings) { $flags.Add("PushDevSettings") | Out-Null }
    if ($Request.DemoMode) { $flags.Add("DemoMode") | Out-Null }
    if ($Request.BuildX86Apks) { $flags.Add("BuildX86Apks") | Out-Null }
    if ($Request.InstallX86Apks) { $flags.Add("InstallX86Apks") | Out-Null }
    if ($Request.RestartZapp) { $flags.Add("RestartZapp") | Out-Null }
    if ($Request.BeginRnLaunchProof) { $flags.Add("BeginRnLaunchProof") | Out-Null }
    if ($Request.CompleteRnLaunchProof) { $flags.Add("CompleteRnLaunchProof") | Out-Null }
    if ($Request.ManualRnLaunchWait) { $flags.Add("ManualRnLaunchWait") | Out-Null }
    return @($flags)
}

function Resolve-ZioskWorkflowLegacyProfile {
    param([Parameter(Mandatory = $true)]$Request)

    if ($Request.RequireRnLaunch) {
        Deny-ZioskWorkflowRequest "-RequireRnLaunch is not a valid RN proof."
    }

    $flags = Get-ZioskWorkflowLegacyFingerprint $Request
    $set = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::OrdinalIgnoreCase)
    foreach ($flag in $flags) { [void]$set.Add($flag) }

    if ($set.Contains("BeginRnLaunchProof") -and $set.Contains("CompleteRnLaunchProof")) {
        Deny-ZioskWorkflowRequest "Cannot combine -BeginRnLaunchProof and -CompleteRnLaunchProof."
    }
    if ($set.Contains("ManualRnLaunchWait") -and ($set.Contains("BeginRnLaunchProof") -or $set.Contains("CompleteRnLaunchProof"))) {
        Deny-ZioskWorkflowRequest "Cannot combine -ManualRnLaunchWait with the two-phase proof switches."
    }
    if ($set.Contains("RestartZapp") -and ($set.Contains("BeginRnLaunchProof") -or $set.Contains("CompleteRnLaunchProof") -or $set.Contains("ManualRnLaunchWait"))) {
        Deny-ZioskWorkflowRequest "Do not combine -RestartZapp with RN proof switches. Restart in its own invocation, then begin proof."
    }

    if ($set.Contains("BeginRnLaunchProof")) {
        if (@($flags | Where-Object { $_ -ne "BeginRnLaunchProof" }).Count -gt 0) {
            Deny-ZioskWorkflowRequest "Legacy -BeginRnLaunchProof cannot be mixed with other workflow switches. Use -Profile BeginRnLaunchProof."
        }
        return Resolve-ZioskWorkflowNamedProfile -Profile "BeginRnLaunchProof" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "BeginRnLaunchProof" -Request $Request)
    }
    if ($set.Contains("CompleteRnLaunchProof")) {
        if (@($flags | Where-Object { $_ -ne "CompleteRnLaunchProof" }).Count -gt 0) {
            Deny-ZioskWorkflowRequest "Legacy -CompleteRnLaunchProof cannot be mixed with other workflow switches. Use -Profile CompleteRnLaunchProof."
        }
        return Resolve-ZioskWorkflowNamedProfile -Profile "CompleteRnLaunchProof" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "CompleteRnLaunchProof" -Request $Request)
    }
    if ($set.Contains("ManualRnLaunchWait")) {
        if (@($flags | Where-Object { $_ -ne "ManualRnLaunchWait" }).Count -gt 0) {
            Deny-ZioskWorkflowRequest "Legacy -ManualRnLaunchWait cannot be mixed with other workflow switches."
        }
        return New-ZioskWorkflowPlan -Profile "ManualRnLaunchWait" -Request $Request `
            -TerminalState "manual_rn_diagnostic" `
            -Effects @("manual_rn_wait") `
            -Prerequisites @("named AVD already running and booted", "human will tap") `
            -ApplySteps @("Assert-RunningAvdForProof", "Invoke-ManualRnLaunchWait") `
            -Effective @{ ManualRnLaunchWait = $true } `
            -RequiresDevice $true -RequiresAvdLock $true -RequiresHostAdbTools $true
    }

    $legacySetup = $set.Contains("DepotEntry") -and $set.Contains("PushDevSettings") -and $set.Contains("BuildX86Apks") -and $set.Contains("InstallX86Apks")
    if ($legacySetup) {
        if ($set.Contains("RestartZapp")) {
            Deny-ZioskWorkflowRequest "Do not combine -RestartZapp with the old Dining/Demo switch set. Finish Setup first, then invoke -Profile StartZapp separately if zapp is already running."
        }
        $extra = @($flags | Where-Object { $_ -notin @("DepotEntry", "PushDevSettings", "BuildX86Apks", "InstallX86Apks", "DemoMode") })
        if ($extra.Count -gt 0) {
            Deny-ZioskWorkflowRequest ("Ambiguous legacy setup mix includes: {0}." -f ($extra -join ", "))
        }
        $clone = Copy-ZioskWorkflowRequestForNamedProfile -Profile "Setup" -Request $Request
        $plan = Resolve-ZioskWorkflowNamedProfile -Profile "Setup" -Request $clone
        if ($Request.DemoMode) {
            $plan.Notes = @($plan.Notes) + @(
                "Legacy Demo switch set mapped to Setup. DemoMode is no longer a profile; it is a settings override. Setup does not merge DemoMode or dining/RN flags."
            )
        }
        return $plan
    }

    if ($flags.Count -eq 0) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Boot" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Boot" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("BuildX86Apks")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Build" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Build" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("InstallX86Apks")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Install" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Install" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("RestartZapp")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "StartZapp" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "StartZapp" -Request $Request)
    }
    if ($flags.Count -eq 2 -and $set.Contains("InstallX86Apks") -and $set.Contains("RestartZapp")) {
        Deny-ZioskWorkflowRequest "Do not combine -InstallX86Apks with -RestartZapp. Finish Install first, then invoke -Profile StartZapp separately."
    }

    Deny-ZioskWorkflowRequest ("Ambiguous or incomplete legacy switch mix ({0}). Do not infer a profile from this combination." -f ($flags -join ", "))
}

function Resolve-ZioskWorkflowPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Request
    )

    $named = [string]$Request.Profile
    if (Test-ZioskWorkflowTextPresent $named) {
        if ($script:DeprecatedProfiles.ContainsKey($named)) {
            Deny-ZioskWorkflowRequest $script:DeprecatedProfiles[$named]
        }
        if ($script:PreferredProfiles -notcontains $named) {
            Deny-ZioskWorkflowRequest "Unknown -Profile '$named'."
        }
        return Resolve-ZioskWorkflowNamedProfile -Profile $named -Request $Request
    }
    return Resolve-ZioskWorkflowLegacyProfile -Request $Request
}

function Test-ZioskWorkflowPlanHasStep {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string]$StepName
    )
    return ($Plan.ApplySteps -contains $StepName) -or ($Plan.VerifySteps -contains $StepName)
}

function ConvertTo-ZioskWorkflowPlanMap {
    param([Parameter(Mandatory = $true)]$Plan)
    return [ordered]@{
        SCHEMA                       = $Plan.Schema
        PROFILE                      = $Plan.Profile
        MODE                         = $Plan.Mode
        TERMINAL_STATE               = $Plan.TerminalState
        POSSIBLE_TERMINAL_STATES     = ($Plan.PossibleTerminalStates -join ",")
        EFFECTS                      = ($Plan.Effects -join ",")
        PREREQUISITES                = ($Plan.Prerequisites -join "; ")
        APPLY_STEPS                  = ($Plan.ApplySteps -join ",")
        VERIFY_STEPS                 = ($Plan.VerifySteps -join ",")
        NOTES                        = ($Plan.Notes -join "; ")
        RESTART_REQUIRED             = ($(if ($Plan.RestartRequired) { "true" } else { "false" }))
        REQUIRES_DEVICE              = ($(if ($Plan.RequiresDevice) { "true" } else { "false" }))
        REQUIRES_DEPOT_ENTRY         = ($(if ($Plan.RequiresDepotEntry) { "true" } else { "false" }))
        REQUIRES_AVD_LOCK            = ($(if ($Plan.RequiresAvdLock) { "true" } else { "false" }))
        REQUIRES_HOST_ADB_TOOLS      = ($(if ($Plan.RequiresHostAdbTools) { "true" } else { "false" }))
        REQUIRES_HOST_EMULATOR_TOOLS = ($(if ($Plan.RequiresHostEmulatorTools) { "true" } else { "false" }))
        MUTATES_DEVICE               = ($(if ($Plan.MutatesDevice) { "true" } else { "false" }))
        MUTATES_HOST_PROCESSES       = ($(if ($Plan.MutatesHostProcesses) { "true" } else { "false" }))
        MUTATES_BUILD                = ($(if ($Plan.MutatesBuild) { "true" } else { "false" }))
        PLAN_ONLY_EXECUTES_MUTATIONS = "false"
        READY_MEANING                = $Plan.ReadyMeaning
    }
}

function ConvertTo-ZioskWorkflowPlanJson {
    param([Parameter(Mandatory = $true)]$Plan)
    $payload = [ordered]@{
        schema                    = $Plan.Schema
        profile                   = $Plan.Profile
        mode                      = $Plan.Mode
        terminalState             = $Plan.TerminalState
        possibleTerminalStates    = @($Plan.PossibleTerminalStates)
        effects                   = @($Plan.Effects)
        prerequisites             = @($Plan.Prerequisites)
        applySteps                = @($Plan.ApplySteps)
        verifySteps               = @($Plan.VerifySteps)
        notes                     = @($Plan.Notes)
        restartRequired           = [bool]$Plan.RestartRequired
        requiresDevice            = [bool]$Plan.RequiresDevice
        requiresDepotEntry        = [bool]$Plan.RequiresDepotEntry
        requiresAvdLock           = [bool]$Plan.RequiresAvdLock
        requiresHostAdbTools      = [bool]$Plan.RequiresHostAdbTools
        requiresHostEmulatorTools = [bool]$Plan.RequiresHostEmulatorTools
        mutatesDevice             = [bool]$Plan.MutatesDevice
        mutatesHostProcesses      = [bool]$Plan.MutatesHostProcesses
        mutatesBuild              = [bool]$Plan.MutatesBuild
        planOnlyExecutesMutations = $false
        readyMeaning              = $Plan.ReadyMeaning
        effective                 = [ordered]@{
            depotEntry            = [string]$Plan.Effective.DepotEntry
            pushDevSettings       = [bool]$Plan.Effective.PushDevSettings
            demoMode              = [bool]$Plan.Effective.DemoMode
            buildX86Apks          = [bool]$Plan.Effective.BuildX86Apks
            installX86Apks        = [bool]$Plan.Effective.InstallX86Apks
            restartZapp           = [bool]$Plan.Effective.RestartZapp
            beginRnLaunchProof    = [bool]$Plan.Effective.BeginRnLaunchProof
            completeRnLaunchProof = [bool]$Plan.Effective.CompleteRnLaunchProof
        }
    }
    return ($payload | ConvertTo-Json -Depth 6 -Compress)
}

function ConvertTo-ZioskWorkflowResultMap {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string]$TerminalState,
        [string[]]$EffectsApplied = @(),
        [string[]]$Verification = @()
    )
    $meaning = Get-ZioskWorkflowReadyMeaning -TerminalState $TerminalState
    return [ordered]@{
        SCHEMA           = $script:WorkflowResultSchema
        PROFILE          = $Plan.Profile
        TERMINAL_STATE   = $TerminalState
        EFFECTS_APPLIED  = ($EffectsApplied -join ",")
        VERIFICATION     = ($Verification -join "; ")
        READY_MEANING    = $meaning
        RESTART_REQUIRED = ($(if ($TerminalState -match "restart_required") { "true" } else { "false" }))
    }
}

function Write-ZioskWorkflowMachineBlock {
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Map,
        [string]$Json = ""
    )
    Write-Host "======== $Title ========"
    foreach ($key in $Map.Keys) {
        Write-Host ("{0}={1}" -f $key, $Map[$key])
    }
    if ($Json) {
        Write-Host ("WORKFLOW_JSON={0}" -f $Json)
    }
    Write-Host "================================"
}

Export-ModuleMember -Function @(
    "Get-ZioskWorkflowPreferredProfiles",
    "Get-ZioskWorkflowPlanSchema",
    "Get-ZioskWorkflowResultSchema",
    "Get-ZioskWorkflowMigrationGuidance",
    "Get-ZioskWorkflowReadyMeaning",
    "New-ZioskWorkflowRequest",
    "New-ZioskWorkflowRequestFromHashtable",
    "Resolve-ZioskWorkflowPlan",
    "Test-ZioskWorkflowPlanHasStep",
    "ConvertTo-ZioskWorkflowPlanMap",
    "ConvertTo-ZioskWorkflowPlanJson",
    "ConvertTo-ZioskWorkflowResultMap",
    "Write-ZioskWorkflowMachineBlock"
)
