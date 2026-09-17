$script:WorkflowPlanSchema = "ziosk.workflow.plan.v1"
$script:WorkflowResultSchema = "ziosk.workflow.result.v1"

$script:PreferredProfiles = @(
    "Bootstrap",
    "LoadContent",
    "Dining",
    "Demo",
    "Build",
    "Install",
    "RestartZapp",
    "VerifyEnvironment",
    "BeginRnLaunchProof",
    "CompleteRnLaunchProof"
)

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
    Bootstrap             = @("MetroWorktree", "AppiumCmd")
    LoadContent           = @("DepotEntry")
    Dining                = @("DepotEntry", "MetroWorktree", "PosAddress", "AppiumCmd")
    Demo                  = @("DepotEntry", "MetroWorktree", "PosAddress", "AppiumCmd")
    Build                 = @()
    Install               = @()
    RestartZapp           = @()
    VerifyEnvironment     = @()
    BeginRnLaunchProof    = @()
    CompleteRnLaunchProof = @("RnLaunchProofToken", "RnLaunchZtesterReceipt")
}

$script:ProfileImpliedShapingInputs = @{
    Bootstrap             = @()
    LoadContent           = @()
    Dining                = @("PushDevSettings", "BuildX86Apks", "InstallX86Apks")
    Demo                  = @("PushDevSettings", "DemoMode", "BuildX86Apks", "InstallX86Apks")
    Build                 = @("BuildX86Apks")
    Install               = @("InstallX86Apks")
    RestartZapp           = @("RestartZapp")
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

  -Profile Bootstrap
  -Profile LoadContent -DepotEntry <entry>
  -Profile Dining -DepotEntry <entry>
  -Profile Demo -DepotEntry <entry>
  -Profile Build
  -Profile Install
  -Profile RestartZapp
  -Profile VerifyEnvironment
  -Profile BeginRnLaunchProof
  -Profile CompleteRnLaunchProof -RnLaunchProofToken <token> -RnLaunchZtesterReceipt <json>

-RequireRnLaunch is rejected. Use BeginRnLaunchProof, a ztester semantic click, then CompleteRnLaunchProof.
-RestartZapp is never implied. After LoadContent, Dining, Demo, or Install, ask the user, then invoke -Profile RestartZapp separately. Do not pass -RestartZapp on Dining, Demo, or Install (that reruns their work). Legacy -RestartZapp alone maps to -Profile RestartZapp.
Named profiles reject unused workflow switches, including redundant -PushDevSettings/-DemoMode/-BuildX86Apks/-InstallX86Apks/-RestartZapp/-BeginRnLaunchProof/-CompleteRnLaunchProof when the profile already defines them. Optional extras: Bootstrap MetroWorktree/AppiumCmd; LoadContent DepotEntry; Dining/Demo DepotEntry plus MetroWorktree/PosAddress/AppiumCmd; CompleteRnLaunchProof token+receipt only.
Do not mix switches that imply different profiles. Preview with -PlanOnly (no device required).
"@
}

function Test-ZioskWorkflowTextPresent([string]$Value) {
    return -not [string]::IsNullOrWhiteSpace($Value)
}

function Get-ZioskWorkflowReadyMeaning {
    param([Parameter(Mandatory = $true)][string]$TerminalState)
    switch ($TerminalState) {
        "bootstrapped" {
            return "AVD is booted with identity, root, nohup, dual-root bind, a11y, and Appium. No restaurant content, APKs, or dining settings were applied. Not dining_ready. Not RN proof."
        }
        "content_loaded_restart_required" {
            return "Managed restaurant content is on the AVD with identity, root, nohup, and a unified triple-root bind. No APKs, dining settings, grants, Appium, or Metro were applied. Not dining_ready. Not RN proof. Apps may still need a user-approved -Profile RestartZapp to pick up the new content."
        }
        "dining_configured_restart_required" {
            return "Restaurant content, x86 APK build+install, rnzapp storage permissions, and dining flags are on the AVD. A user-approved zapp restart is still required. Not dining_ready. Not RN proof. Ask, then invoke -Profile RestartZapp separately."
        }
        "artifacts_built" {
            return "x86 APK build completed on the host. No emulator, Appium, content, or settings were touched. Artifacts are not installed. Not dining_ready."
        }
        "artifacts_installed_restart_required" {
            return "Provenance-validated APKs are installed on the selected AVD and rnzapp storage permissions were granted. Content and settings were not rewritten. Appium was not started. A user-approved zapp restart is required before DUI re-enumerates rnzapp. Ask, then invoke -Profile RestartZapp separately."
        }
        "zapp_restarted" {
            return "Approved zapp restart completed on the already-running AVD and ZActivity is foreground. Content, APKs, settings, and Appium were not touched. Not dining_ready. Not RN proof."
        }
        "environment_verified" {
            return "Read-only baseline of the already-running AVD. Identity/boot, root, nohup, SELinux permissive, unified bind (content may be empty), a11y=1, and Appium+UiAutomator2 must already be observable or this fails. Package presence is reported but not required. No grants, settings, content, or process starts. Not dining_ready."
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
        Profile                 = [string]$Profile
        PlanOnly                = [bool]$PlanOnly
        DepotEntry              = [string]$DepotEntry
        MetroWorktree           = [string]$MetroWorktree
        PushDevSettings         = [bool]$PushDevSettings
        DemoMode                = [bool]$DemoMode
        BuildX86Apks            = [bool]$BuildX86Apks
        InstallX86Apks          = [bool]$InstallX86Apks
        RestartZapp             = [bool]$RestartZapp
        BeginRnLaunchProof      = [bool]$BeginRnLaunchProof
        CompleteRnLaunchProof   = [bool]$CompleteRnLaunchProof
        RnLaunchProofToken      = [string]$RnLaunchProofToken
        RnLaunchZtesterReceipt  = [string]$RnLaunchZtesterReceipt
        ManualRnLaunchWait      = [bool]$ManualRnLaunchWait
        RequireRnLaunch         = [bool]$RequireRnLaunch
        PosAddress              = [string]$PosAddress
        AppiumCmd               = [string]$AppiumCmd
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

function Get-ZioskWorkflowBootstrapApplySteps {
    param($Request)
    $steps = New-Object System.Collections.Generic.List[string]
    foreach ($step in Get-ZioskWorkflowAvdApplySteps) { $steps.Add($step) | Out-Null }
    $steps.Add("Ensure-NohupAndSelinux") | Out-Null
    $steps.Add("Ensure-ContentBindMount") | Out-Null
    $steps.Add("Ensure-A11yProp") | Out-Null
    $steps.Add("Ensure-Appium") | Out-Null
    foreach ($step in Get-ZioskWorkflowMetroSteps $Request) { $steps.Add($step) | Out-Null }
    return @($steps)
}

function Get-ZioskWorkflowLoadContentApplySteps {
    $steps = New-Object System.Collections.Generic.List[string]
    foreach ($step in Get-ZioskWorkflowAvdApplySteps) { $steps.Add($step) | Out-Null }
    $steps.Add("Ensure-NohupAndSelinux") | Out-Null
    $steps.Add("Push-DepotEntryIfRequested") | Out-Null
    $steps.Add("Ensure-ContentBindMount") | Out-Null
    return @($steps)
}

function Get-ZioskWorkflowDiningApplySteps {
    param($Request)
    $steps = New-Object System.Collections.Generic.List[string]
    foreach ($step in Get-ZioskWorkflowAvdApplySteps) { $steps.Add($step) | Out-Null }
    $steps.Add("Ensure-NohupAndSelinux") | Out-Null
    $steps.Add("Push-DepotEntryIfRequested") | Out-Null
    $steps.Add("Ensure-ContentBindMount") | Out-Null
    $steps.Add("Invoke-X86ApkScript") | Out-Null
    $steps.Add("Ensure-A11yProp") | Out-Null
    $steps.Add("Ensure-Appium") | Out-Null
    foreach ($step in Get-ZioskWorkflowMetroSteps $Request) { $steps.Add($step) | Out-Null }
    $steps.Add("Push-DevSettingsIfRequested") | Out-Null
    return @($steps)
}

function Get-ZioskWorkflowDiningVerifySteps {
    return @(
        "Assert-DiningPackagesPresentReadOnly",
        "Assert-RnzappStorageGranted",
        "Assert-RnzappLegacyStorageAllowed",
        "Assert-TripleContentRoot",
        "Assert-DiningSettingsReadOnly",
        "Assert-DiningReady"
    )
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
        DepotEntry             = $(if ($Effective.ContainsKey("DepotEntry")) { [string]$Effective.DepotEntry } else { [string]$Request.DepotEntry })
        MetroWorktree          = [string]$Request.MetroWorktree
        PushDevSettings        = $(if ($Effective.ContainsKey("PushDevSettings")) { [bool]$Effective.PushDevSettings } else { $false })
        DemoMode               = $(if ($Effective.ContainsKey("DemoMode")) { [bool]$Effective.DemoMode } else { $false })
        BuildX86Apks           = $(if ($Effective.ContainsKey("BuildX86Apks")) { [bool]$Effective.BuildX86Apks } else { $false })
        InstallX86Apks         = $(if ($Effective.ContainsKey("InstallX86Apks")) { [bool]$Effective.InstallX86Apks } else { $false })
        RestartZapp            = $(if ($Effective.ContainsKey("RestartZapp")) { [bool]$Effective.RestartZapp } else { [bool]$Request.RestartZapp })
        BeginRnLaunchProof     = $(if ($Effective.ContainsKey("BeginRnLaunchProof")) { [bool]$Effective.BeginRnLaunchProof } else { $false })
        CompleteRnLaunchProof  = $(if ($Effective.ContainsKey("CompleteRnLaunchProof")) { [bool]$Effective.CompleteRnLaunchProof } else { $false })
        ManualRnLaunchWait     = $(if ($Effective.ContainsKey("ManualRnLaunchWait")) { [bool]$Effective.ManualRnLaunchWait } else { $false })
        PosAddress             = [string]$Request.PosAddress
    }

    $mode = $(if ($Request.PlanOnly) { "PlanOnly" } else { "Apply" })
    return [pscustomobject]@{
        Schema                    = $script:WorkflowPlanSchema
        Profile                   = $Profile
        Mode                      = $mode
        TerminalState             = $TerminalState
        ReadyMeaning              = Get-ZioskWorkflowReadyMeaning -TerminalState $TerminalState
        Effects                   = @($Effects)
        Prerequisites             = @($Prerequisites)
        ApplySteps                = @($ApplySteps)
        VerifySteps               = @($VerifySteps)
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
    if ($Request.RestartZapp -and $Profile -ne "RestartZapp") {
        Deny-ZioskWorkflowRequest "-RestartZapp is not valid with -Profile $Profile. Invoke -Profile RestartZapp separately after this profile succeeds. Embedding restart on Dining, Demo, or Install reruns that work."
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
        "Bootstrap" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            $effects = @(
                "avd_boot_or_reuse",
                "identity_root_nohup_bind",
                "a11y_prop",
                "appium_ready"
            )
            if (Test-ZioskWorkflowTextPresent $Request.MetroWorktree) {
                $effects += @("metro_ready")
            }
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "bootstrapped" `
                -Effects $effects `
                -Prerequisites @("named AVD exists or can be booted", "Android SDK emulator and adb") `
                -ApplySteps (Get-ZioskWorkflowBootstrapApplySteps $Request) `
                -VerifySteps @("Assert-BootstrapReadOnly") `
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
                    "avd_boot_or_reuse",
                    "identity_root_nohup_bind",
                    "transactional_content"
                ) `
                -Prerequisites @(
                    "DepotEntry is a C:\\system_depot child",
                    "named AVD exists or can be booted"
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
        "Dining" {
            if (-not (Test-ZioskWorkflowTextPresent $Request.DepotEntry)) {
                Deny-ZioskWorkflowRequest "-Profile Dining requires -DepotEntry <entry>."
            }
            if ($Request.DemoMode) {
                Deny-ZioskWorkflowRequest "-Profile Dining does not accept -DemoMode. Use -Profile Demo -DepotEntry <entry>."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            $effects = @(
                "avd_boot_or_reuse",
                "identity_root_nohup_bind",
                "transactional_content",
                "apk_build_and_install",
                "rnzapp_storage_permissions",
                "dining_settings",
                "a11y_prop",
                "appium_ready"
            )
            if (Test-ZioskWorkflowTextPresent $Request.MetroWorktree) {
                $effects += @("metro_ready")
            }
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "dining_configured_restart_required" `
                -Effects $effects `
                -Prerequisites @(
                    "DepotEntry is a C:\\system_depot child",
                    "named AVD exists or can be booted",
                    "invoke -Profile RestartZapp separately after explicit user approval"
                ) `
                -ApplySteps (Get-ZioskWorkflowDiningApplySteps $Request) `
                -VerifySteps (Get-ZioskWorkflowDiningVerifySteps) `
                -Effective @{
                    DepotEntry      = $Request.DepotEntry
                    PushDevSettings = $true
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
        "Demo" {
            if (-not (Test-ZioskWorkflowTextPresent $Request.DepotEntry)) {
                Deny-ZioskWorkflowRequest "-Profile Demo requires -DepotEntry <entry>."
            }
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            $effects = @(
                "avd_boot_or_reuse",
                "identity_root_nohup_bind",
                "transactional_content",
                "apk_build_and_install",
                "rnzapp_storage_permissions",
                "demo_settings",
                "a11y_prop",
                "appium_ready"
            )
            if (Test-ZioskWorkflowTextPresent $Request.MetroWorktree) {
                $effects += @("metro_ready")
            }
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "dining_configured_restart_required" `
                -Effects $effects `
                -Prerequisites @(
                    "DepotEntry is a C:\\system_depot child",
                    "named AVD exists or can be booted",
                    "invoke -Profile RestartZapp separately after explicit user approval"
                ) `
                -ApplySteps (Get-ZioskWorkflowDiningApplySteps $Request) `
                -VerifySteps (Get-ZioskWorkflowDiningVerifySteps) `
                -Effective @{
                    DepotEntry      = $Request.DepotEntry
                    PushDevSettings = $true
                    DemoMode        = $true
                    BuildX86Apks    = $true
                    InstallX86Apks  = $true
                    RestartZapp     = $false
                } `
                -RequiresDepotEntry $true -RequiresDevice $true -RequiresAvdLock $true `
                -RequiresHostAdbTools $true -RequiresHostEmulatorTools $true `
                -MutatesDevice $true -MutatesHostProcesses $true -MutatesBuild $true `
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
                -Effects @("avd_boot_or_reuse", "apk_install", "rnzapp_storage_permissions") `
                -Prerequisites @(
                    "named AVD can be selected and booted",
                    "provenance-validated encoded APKs exist or Build ran first",
                    "invoke -Profile RestartZapp separately after explicit user approval"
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
        "RestartZapp" {
            Assert-ZioskWorkflowNamedProfileInputs -Profile $Profile -Request $Request
            return New-ZioskWorkflowPlan -Profile $Profile -Request $Request `
                -TerminalState "zapp_restarted" `
                -Effects @("approved_zapp_restart") `
                -Prerequisites @(
                    "named AVD is already running and booted",
                    "explicit user approval to force-stop com.ttm.zapp"
                ) `
                -ApplySteps @("Assert-RunningAvdForRestart", "Restart-ZappIfRequested") `
                -VerifySteps @("Assert-ZActivityForegroundReadOnly") `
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

    $legacyDining = $set.Contains("DepotEntry") -and $set.Contains("PushDevSettings") -and $set.Contains("BuildX86Apks") -and $set.Contains("InstallX86Apks")
    if ($legacyDining) {
        if ($set.Contains("RestartZapp")) {
            Deny-ZioskWorkflowRequest "Do not combine -RestartZapp with dining switches. Finish Dining or Demo first, then invoke -Profile RestartZapp separately."
        }
        $extra = @($flags | Where-Object { $_ -notin @("DepotEntry", "PushDevSettings", "BuildX86Apks", "InstallX86Apks", "DemoMode") })
        if ($extra.Count -gt 0) {
            Deny-ZioskWorkflowRequest ("Ambiguous legacy dining mix includes: {0}." -f ($extra -join ", "))
        }
        $profile = $(if ($Request.DemoMode) { "Demo" } else { "Dining" })
        $clone = Copy-ZioskWorkflowRequestForNamedProfile -Profile $profile -Request $Request
        return Resolve-ZioskWorkflowNamedProfile -Profile $profile -Request $clone
    }

    if ($flags.Count -eq 0) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Bootstrap" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Bootstrap" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("BuildX86Apks")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Build" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Build" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("InstallX86Apks")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "Install" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "Install" -Request $Request)
    }
    if ($flags.Count -eq 1 -and $set.Contains("RestartZapp")) {
        return Resolve-ZioskWorkflowNamedProfile -Profile "RestartZapp" -Request (Copy-ZioskWorkflowRequestForNamedProfile -Profile "RestartZapp" -Request $Request)
    }
    if ($flags.Count -eq 2 -and $set.Contains("InstallX86Apks") -and $set.Contains("RestartZapp")) {
        Deny-ZioskWorkflowRequest "Do not combine -InstallX86Apks with -RestartZapp. Finish Install first, then invoke -Profile RestartZapp separately."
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
        SCHEMA                      = $Plan.Schema
        PROFILE                     = $Plan.Profile
        MODE                        = $Plan.Mode
        TERMINAL_STATE              = $Plan.TerminalState
        EFFECTS                     = ($Plan.Effects -join ",")
        PREREQUISITES               = ($Plan.Prerequisites -join "; ")
        APPLY_STEPS                 = ($Plan.ApplySteps -join ",")
        VERIFY_STEPS                = ($Plan.VerifySteps -join ",")
        RESTART_REQUIRED            = ($(if ($Plan.RestartRequired) { "true" } else { "false" }))
        REQUIRES_DEVICE             = ($(if ($Plan.RequiresDevice) { "true" } else { "false" }))
        REQUIRES_DEPOT_ENTRY        = ($(if ($Plan.RequiresDepotEntry) { "true" } else { "false" }))
        REQUIRES_AVD_LOCK           = ($(if ($Plan.RequiresAvdLock) { "true" } else { "false" }))
        REQUIRES_HOST_ADB_TOOLS     = ($(if ($Plan.RequiresHostAdbTools) { "true" } else { "false" }))
        REQUIRES_HOST_EMULATOR_TOOLS = ($(if ($Plan.RequiresHostEmulatorTools) { "true" } else { "false" }))
        MUTATES_DEVICE              = ($(if ($Plan.MutatesDevice) { "true" } else { "false" }))
        MUTATES_HOST_PROCESSES      = ($(if ($Plan.MutatesHostProcesses) { "true" } else { "false" }))
        MUTATES_BUILD               = ($(if ($Plan.MutatesBuild) { "true" } else { "false" }))
        PLAN_ONLY_EXECUTES_MUTATIONS = "false"
        READY_MEANING               = $Plan.ReadyMeaning
    }
}

function ConvertTo-ZioskWorkflowPlanJson {
    param([Parameter(Mandatory = $true)]$Plan)
    $payload = [ordered]@{
        schema                    = $Plan.Schema
        profile                   = $Plan.Profile
        mode                      = $Plan.Mode
        terminalState             = $Plan.TerminalState
        effects                   = @($Plan.Effects)
        prerequisites             = @($Plan.Prerequisites)
        applySteps                = @($Plan.ApplySteps)
        verifySteps               = @($Plan.VerifySteps)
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
        SCHEMA              = $script:WorkflowResultSchema
        PROFILE             = $Plan.Profile
        TERMINAL_STATE      = $TerminalState
        EFFECTS_APPLIED     = ($EffectsApplied -join ",")
        VERIFICATION        = ($Verification -join "; ")
        READY_MEANING       = $meaning
        RESTART_REQUIRED    = ($(if ($Plan.RestartRequired -and $TerminalState -match "restart_required") { "true" } else { "false" }))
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
