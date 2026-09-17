$script:StartScript = Get-PluginFile "scripts\Start-ZioskTestEnv.ps1"
$script:WorkflowModule = Get-PluginFile "scripts\ZioskEmulator.Workflow.psm1"
$script:SkillPath = Get-PluginFile "skills\run-ziosk-emulator\SKILL.md"
$script:LoadSkillPath = Get-PluginFile "skills\load-emulator-content\SKILL.md"
$script:PluginReadme = Get-PluginFile "README.md"
$script:MarketplaceReadme = Join-Path (Split-Path -Parent $script:PluginRoot) "README.md"
$script:PluginManifest = Get-PluginFile ".cursor-plugin\plugin.json"
$script:MarketplaceManifest = Join-Path (Split-Path -Parent $script:PluginRoot) ".cursor-plugin\marketplace.json"

Import-Module -Name $script:WorkflowModule -Force
. $script:StartScript

$script:DiningReadySrc = ${function:Assert-DiningReady}.ToString()
$script:MainSrc = ${function:Invoke-StartZioskTestEnvMain}.ToString()
$script:EnvVerifySrc = ${function:Assert-ZioskEnvironmentReadOnly}.ToString()
$script:DiningSettingsSrc = ${function:Assert-DiningSettingsReadOnly}.ToString()
$script:DiningPackagesSrc = ${function:Assert-DiningPackagesPresentReadOnly}.ToString()
$script:BootstrapVerifySrc = ${function:Assert-BootstrapReadOnly}.ToString()
$script:BootstrapInvariantSrc = ${function:Assert-BootstrapInvariantsReadOnly}.ToString()
$script:LegacyStorageSrc = ${function:Assert-RnzappLegacyStorageAllowed}.ToString()
$script:SpyCalls = New-Object System.Collections.Generic.List[string]

function Reset-WorkflowParams {
    $script:Profile = ""
    $script:PlanOnly = $false
    $script:DepotEntry = ""
    $script:MetroWorktree = ""
    $script:PushDevSettings = $false
    $script:DemoMode = $false
    $script:BuildX86Apks = $false
    $script:InstallX86Apks = $false
    $script:RestartZapp = $false
    $script:BeginRnLaunchProof = $false
    $script:CompleteRnLaunchProof = $false
    $script:RnLaunchProofToken = ""
    $script:RnLaunchZtesterReceipt = ""
    $script:ManualRnLaunchWait = $false
    $script:RequireRnLaunch = $false
    $script:PosAddress = ""
    $script:AppiumCmd = ""
    $script:PinnedSerial = $null
    $script:ActiveWorkflowPlan = $null
    $script:LastWorkflowPlan = $null
    $script:LastWorkflowResult = $null
    $script:WorkflowApplyLog = $null
    $script:WorkflowVerifyLog = $null
    $script:LastBootstrapVerifyFacts = $null
    $script:AdbRunner = $null
    $script:HttpGet = $null
    $script:UiAutomator2Probe = $null
    $script:SpyCalls = New-Object System.Collections.Generic.List[string]
    $Profile = ""
    $PlanOnly = $false
    $DepotEntry = ""
    $PushDevSettings = $false
    $DemoMode = $false
    $BuildX86Apks = $false
    $InstallX86Apks = $false
    $RestartZapp = $false
    $BeginRnLaunchProof = $false
    $CompleteRnLaunchProof = $false
    $ManualRnLaunchWait = $false
    $RequireRnLaunch = $false
}

function Record-WorkflowSpy {
    param([Parameter(Mandatory = $true)][string]$Name)
    $script:SpyCalls.Add($Name) | Out-Null
}

function Install-WorkflowSpies {
    function script:Start-AvdIfNeeded { Record-WorkflowSpy "Start-AvdIfNeeded" }
    function script:Wait-BootCompleted { Record-WorkflowSpy "Wait-BootCompleted" }
    function script:Assert-AvdName { Record-WorkflowSpy "Assert-AvdName" }
    function script:Ensure-NohupAndSelinux { Record-WorkflowSpy "Ensure-NohupAndSelinux" }
    function script:Push-DepotEntryIfRequested { Record-WorkflowSpy "Push-DepotEntryIfRequested" }
    function script:Ensure-ContentBindMount { Record-WorkflowSpy "Ensure-ContentBindMount" }
    function script:Invoke-X86ApkScript { Record-WorkflowSpy "Invoke-X86ApkScript" }
    function script:Ensure-A11yProp { Record-WorkflowSpy "Ensure-A11yProp" }
    function script:Ensure-Appium { Record-WorkflowSpy "Ensure-Appium" }
    function script:Ensure-Metro { Record-WorkflowSpy "Ensure-Metro" }
    function script:Push-DevSettingsIfRequested { Record-WorkflowSpy "Push-DevSettingsIfRequested" }
    function script:Grant-RnzappStoragePermissions { Record-WorkflowSpy "Grant-RnzappStoragePermissions" }
    function script:Restart-ZappIfRequested { Record-WorkflowSpy "Restart-ZappIfRequested" }
    function script:Assert-ToolsPresent {
        param(
            [bool]$RequireAdb = $false,
            [bool]$RequireEmulator = $false
        )
        Record-WorkflowSpy "Assert-ToolsPresent"
        if ($RequireAdb) { Record-WorkflowSpy "Assert-ToolsPresent:adb" }
        if ($RequireEmulator) { Record-WorkflowSpy "Assert-ToolsPresent:emulator" }
    }
    function script:Acquire-AvdExecutionLock { param($Name) Record-WorkflowSpy "Acquire-AvdExecutionLock" }
    function script:Release-AvdExecutionLock { Record-WorkflowSpy "Release-AvdExecutionLock" }
    function script:Assert-RunningAvdForProof { Record-WorkflowSpy "Assert-RunningAvdForProof" }
    function script:Assert-RunningAvdForVerify { Record-WorkflowSpy "Assert-RunningAvdForVerify" }
    function script:Assert-RunningAvdForRestart { Record-WorkflowSpy "Assert-RunningAvdForRestart" }
    function script:Assert-RnzappLegacyStorageAllowed { Record-WorkflowSpy "Assert-RnzappLegacyStorageAllowed" }
    function script:Assert-ZActivityForegroundReadOnly { Record-WorkflowSpy "Assert-ZActivityForegroundReadOnly" }
    function script:Start-RnLaunchProof { Record-WorkflowSpy "Start-RnLaunchProof"; return "token" }
    function script:Complete-RnLaunchProof { Record-WorkflowSpy "Complete-RnLaunchProof" }
    function script:Invoke-ManualRnLaunchWait { Record-WorkflowSpy "Invoke-ManualRnLaunchWait" }
    function script:Assert-DiningReady { Record-WorkflowSpy "Assert-DiningReady" }
    function script:Assert-DiningPackagesPresentReadOnly { Record-WorkflowSpy "Assert-DiningPackagesPresentReadOnly" }
    function script:Assert-RnzappStorageGranted { Record-WorkflowSpy "Assert-RnzappStorageGranted" }
    function script:Assert-TripleContentRoot { Record-WorkflowSpy "Assert-TripleContentRoot" }
    function script:Assert-DiningSettingsReadOnly { Record-WorkflowSpy "Assert-DiningSettingsReadOnly" }
    function script:Assert-BootstrapReadOnly { Record-WorkflowSpy "Assert-BootstrapReadOnly" }
    function script:Assert-BuildHostOnly { Record-WorkflowSpy "Assert-BuildHostOnly" }
    function script:Assert-InstallPackagesReadOnly { Record-WorkflowSpy "Assert-InstallPackagesReadOnly" }
    function script:Assert-ZioskEnvironmentReadOnly { Record-WorkflowSpy "Assert-ZioskEnvironmentReadOnly" }
    function script:Show-VerificationSummary { Record-WorkflowSpy "Show-VerificationSummary" }
}

function Get-DocText([string]$Path) {
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function New-PlanRequest {
    param([hashtable]$Values)
    return New-ZioskWorkflowRequestFromHashtable -Values $Values
}

Add-EmulatorTest "preferred profiles are named from stable actions" {
    $names = Get-ZioskWorkflowPreferredProfiles
    foreach ($expected in @("Bootstrap", "LoadContent", "Dining", "Demo", "Build", "Install", "RestartZapp", "VerifyEnvironment", "BeginRnLaunchProof", "CompleteRnLaunchProof")) {
        Assert-True ($names -contains $expected) "missing profile $expected"
    }
    Assert-False ($names -contains "Cheddars") "profiles must not be restaurant names"
    Assert-False ($names -contains "Fogo") "profiles must not be restaurant names"
}

Add-EmulatorTest "Dining and Demo require DepotEntry" {
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Dining" })
    } -Pattern "Dining requires -DepotEntry" -Message "Dining without DepotEntry"
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Demo" })
    } -Pattern "Demo requires -DepotEntry" -Message "Demo without DepotEntry"
}

Add-EmulatorTest "Dining plan is content-agnostic and restart-required by default" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile    = "Dining"
            DepotEntry = "SampleConcept"
        })
    Assert-Equal "Dining" $plan.Profile "profile"
    Assert-Equal "dining_configured_restart_required" $plan.TerminalState "terminal"
    Assert-True $plan.RestartRequired "restart required"
    Assert-True $plan.RequiresDepotEntry "requires depot"
    Assert-True ($plan.ApplySteps -contains "Push-DepotEntryIfRequested") "content apply"
    Assert-True ($plan.ApplySteps -contains "Invoke-X86ApkScript") "apk apply"
    Assert-True ($plan.ApplySteps -contains "Push-DevSettingsIfRequested") "settings apply"
    Assert-False ($plan.ApplySteps -contains "Grant-RnzappStoragePermissions") "dining does not grant"
    Assert-False ($plan.ApplySteps -contains "Restart-ZappIfRequested") "restart not implied"
    Assert-True ($plan.Effects -contains "apk_build_and_install") "dining always builds and installs"
    Assert-True ($plan.Effects -contains "rnzapp_storage_permissions") "dining nested install grants"
    Assert-False ($plan.Effects -contains "apk_build_or_reuse") "dining does not claim reuse"
    Assert-False ($plan.Effects -contains "apk_build") "dining uses apk_build_and_install"
    Assert-True $plan.MutatesHostProcesses "dining may launch emulator.exe"
    Assert-True $plan.RequiresHostAdbTools "dining needs adb"
    Assert-True $plan.RequiresHostEmulatorTools "dining may boot AVD"
    Assert-True $plan.Effective.PushDevSettings "dining implies settings"
    Assert-False $plan.Effective.DemoMode "dining is not demo"
    Assert-False $plan.Effective.RestartZapp "dining does not restart"
    Assert-True ($plan.VerifySteps -contains "Assert-DiningSettingsReadOnly") "exact settings verify"
    Assert-True ($plan.VerifySteps -contains "Assert-RnzappStorageGranted") "storage verify"
    Assert-True ($plan.VerifySteps -contains "Assert-RnzappLegacyStorageAllowed") "LEGACY_STORAGE verify"
    Assert-False ([string]$plan.ReadyMeaning -match "Test env ready") "no generic ready"
}

Add-EmulatorTest "Dining and Install reject embedded RestartZapp" {
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                Profile     = "Dining"
                DepotEntry  = "SampleConcept"
                RestartZapp = $true
            })
    } -Pattern "Invoke -Profile RestartZapp separately" -Message "Dining+RestartZapp"
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                Profile     = "Demo"
                DepotEntry  = "SampleConcept"
                RestartZapp = $true
            })
    } -Pattern "Invoke -Profile RestartZapp separately" -Message "Demo+RestartZapp"
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                Profile     = "Install"
                RestartZapp = $true
            })
    } -Pattern "Invoke -Profile RestartZapp separately" -Message "Install+RestartZapp"
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                Profile     = "LoadContent"
                DepotEntry  = "SampleConcept"
                RestartZapp = $true
            })
    } -Pattern "Invoke -Profile RestartZapp separately" -Message "LoadContent+RestartZapp"
}

Add-EmulatorTest "Demo is an explicit DemoMode variant" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile    = "Demo"
            DepotEntry = "SampleConcept"
        })
    Assert-Equal "Demo" $plan.Profile "profile"
    Assert-True $plan.Effective.DemoMode "demo flag"
    Assert-True ($plan.Effects -contains "rnzapp_storage_permissions") "demo nested install grants"
    Assert-Equal "dining_configured_restart_required" $plan.TerminalState "demo still needs restart"
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                Profile    = "Dining"
                DepotEntry = "SampleConcept"
                DemoMode   = $true
            })
    } -Pattern "Use -Profile Demo" -Message "Dining+DemoMode is a conflict"
}

Add-EmulatorTest "Build plan never includes AVD Appium content or settings" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Build" })
    Assert-Equal "artifacts_built" $plan.TerminalState "terminal"
    Assert-False $plan.RequiresDevice "no device"
    Assert-False $plan.RequiresAvdLock "no avd lock"
    Assert-False $plan.RequiresHostAdbTools "no adb"
    Assert-False $plan.RequiresHostEmulatorTools "no emulator.exe"
    Assert-False $plan.MutatesHostProcesses "Gradle is MutatesBuild, not persistent host processes"
    Assert-True $plan.MutatesBuild "build mutation"
    Assert-Equal "apk_build" ($plan.Effects -join ",") "build effect is apk_build"
    Assert-False ($plan.Effects -contains "apk_build_or_reuse") "build does not claim reuse"
    Assert-Match $plan.ReadyMeaning "build completed" "build meaning is completed, not reused"
    foreach ($forbidden in @(
            "Start-AvdIfNeeded", "Ensure-Appium", "Push-DepotEntryIfRequested",
            "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions",
            "Ensure-A11yProp", "Ensure-ContentBindMount", "Assert-DiningReady"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "Build must not include $forbidden"
    }
    Assert-Equal "Invoke-X86ApkScript" ($plan.ApplySteps -join ",") "build apply steps"
    Assert-True $plan.Effective.BuildX86Apks "build flag"
    Assert-False $plan.Effective.InstallX86Apks "build does not install"
}

Add-EmulatorTest "Install plan avoids content settings and Appium" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Install" })
    Assert-Equal "artifacts_installed_restart_required" $plan.TerminalState "terminal"
    Assert-True $plan.RestartRequired "install restart required"
    Assert-True $plan.MutatesHostProcesses "install may launch emulator.exe"
    Assert-True $plan.RequiresHostEmulatorTools "install may boot AVD"
    Assert-True ($plan.Effects -contains "apk_install") "install effect"
    Assert-True ($plan.Effects -contains "rnzapp_storage_permissions") "install nested grants"
    Assert-False ($plan.Effects -contains "apk_build") "install does not build"
    foreach ($forbidden in @(
            "Push-DepotEntryIfRequested", "Push-DevSettingsIfRequested",
            "Ensure-Appium", "Ensure-Metro", "Grant-RnzappStoragePermissions"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "Install must not include $forbidden"
    }
    Assert-True ($plan.ApplySteps -contains "Invoke-X86ApkScript") "install applies APKs"
    Assert-False ($plan.ApplySteps -contains "Restart-ZappIfRequested") "install does not auto-restart"
}

Add-EmulatorTest "VerifyEnvironment plan is read-only" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "VerifyEnvironment" })
    Assert-Equal "environment_verified" $plan.TerminalState "terminal"
    Assert-False $plan.MutatesDevice "no device mutation"
    Assert-False $plan.MutatesHostProcesses "no process starts"
    Assert-False $plan.MutatesBuild "no build"
    Assert-True $plan.RequiresHostAdbTools "verify needs adb"
    Assert-False $plan.RequiresHostEmulatorTools "verify does not need emulator.exe"
    Assert-True $plan.RequiresAvdLock "verify takes the AVD lock"
    Assert-Equal "Assert-RunningAvdForVerify" ($plan.ApplySteps -join ",") "verify apply"
    Assert-Equal "Assert-ZioskEnvironmentReadOnly" ($plan.VerifySteps -join ",") "verify steps"
    $json = ConvertTo-ZioskWorkflowPlanJson $plan
    Assert-Match $json '"requiresAvdLock":true' "plan JSON records lock"
    Assert-Match $json '"mutatesDevice":false' "plan JSON records no mutation"
    foreach ($forbidden in @(
            "Grant-RnzappStoragePermissions", "Ensure-Appium", "Ensure-Metro",
            "Push-DevSettingsIfRequested", "Push-DepotEntryIfRequested", "Start-AvdIfNeeded"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "VerifyEnvironment must not include $forbidden"
    }
}

Add-EmulatorTest "Bootstrap omits content build install and settings" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Bootstrap" })
    Assert-Equal "bootstrapped" $plan.TerminalState "terminal"
    foreach ($forbidden in @(
            "Push-DepotEntryIfRequested", "Invoke-X86ApkScript",
            "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "Bootstrap must not include $forbidden"
    }
    Assert-True ($plan.ApplySteps -contains "Ensure-Appium") "bootstrap Appium"
    Assert-False ($plan.ApplySteps -contains "Ensure-Metro") "metro only when supplied"
}

Add-EmulatorTest "Bootstrap includes Metro only when supplied" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile        = "Bootstrap"
            MetroWorktree  = "C:\ReposForAI\repos\SampleConcept"
        })
    Assert-True ($plan.ApplySteps -contains "Ensure-Metro") "metro when supplied"
    Assert-True ($plan.Effects -contains "metro_ready") "metro effect"
}

Add-EmulatorTest "RN proof profiles stay two-phase and observation-only" {
    $begin = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "BeginRnLaunchProof" })
    Assert-Equal "rn_proof_begun" $begin.TerminalState "begin terminal"
    Assert-True $begin.RequiresHostAdbTools "begin needs adb"
    Assert-False $begin.RequiresHostEmulatorTools "begin does not need emulator.exe"
    Assert-True ($begin.ApplySteps -contains "Start-RnLaunchProof") "begin step"
    Assert-False ($begin.ApplySteps -contains "Start-AvdIfNeeded") "begin never boots"
    $complete = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile                = "CompleteRnLaunchProof"
            RnLaunchProofToken     = "abc"
            RnLaunchZtesterReceipt = "{}"
        })
    Assert-Equal "rn_launch_verified" $complete.TerminalState "complete terminal"
    Assert-True $complete.RequiresHostAdbTools "complete needs adb"
    Assert-False $complete.RequiresHostEmulatorTools "complete does not need emulator.exe"
    Assert-True ($complete.ApplySteps -contains "Complete-RnLaunchProof") "complete step"
}

Add-EmulatorTest "conflicting legacy and profile mixes fail with migration guidance" {
    $cases = @(
        @{ Values = @{ Profile = "Build"; DepotEntry = "SampleConcept" }; Pattern = "does not accept -DepotEntry" },
        @{ Values = @{ Profile = "Build"; InstallX86Apks = $true }; Pattern = "does not accept -InstallX86Apks" },
        @{ Values = @{ Profile = "Build"; BuildX86Apks = $true }; Pattern = "already defines -BuildX86Apks" },
        @{ Values = @{ Profile = "Build"; RnLaunchProofToken = "abc" }; Pattern = "does not accept -RnLaunchProofToken" },
        @{ Values = @{ Profile = "Install"; DepotEntry = "SampleConcept" }; Pattern = "does not accept -DepotEntry" },
        @{ Values = @{ Profile = "Install"; InstallX86Apks = $true }; Pattern = "already defines -InstallX86Apks" },
        @{ Values = @{ Profile = "VerifyEnvironment"; PushDevSettings = $true }; Pattern = "does not accept -PushDevSettings" },
        @{ Values = @{ Profile = "Bootstrap"; RestartZapp = $true }; Pattern = "RestartZapp is not valid" },
        @{ Values = @{ Profile = "Bootstrap"; PosAddress = "127.0.0.1:1" }; Pattern = "does not accept -PosAddress" },
        @{ Values = @{ Profile = "LoadContent"; DepotEntry = "SampleConcept"; MetroWorktree = "C:\x" }; Pattern = "does not accept -MetroWorktree" },
        @{ Values = @{ Profile = "Dining"; BeginRnLaunchProof = $true; DepotEntry = "SampleConcept" }; Pattern = "Cannot combine -BeginRnLaunchProof" },
        @{ Values = @{ Profile = "Dining"; DepotEntry = "SampleConcept"; BuildX86Apks = $true }; Pattern = "already defines -BuildX86Apks" },
        @{ Values = @{ Profile = "Dining"; DepotEntry = "SampleConcept"; PushDevSettings = $true }; Pattern = "already defines -PushDevSettings" },
        @{ Values = @{ Profile = "Dining"; DepotEntry = "SampleConcept"; InstallX86Apks = $true }; Pattern = "already defines -InstallX86Apks" },
        @{ Values = @{ Profile = "Demo"; DepotEntry = "SampleConcept"; DemoMode = $true }; Pattern = "already defines -DemoMode" },
        @{ Values = @{ Profile = "RestartZapp"; RestartZapp = $true }; Pattern = "already defines -RestartZapp" },
        @{ Values = @{ Profile = "BeginRnLaunchProof"; AppiumCmd = "appium" }; Pattern = "does not accept -AppiumCmd" },
        @{ Values = @{ Profile = "CompleteRnLaunchProof"; RnLaunchProofToken = "abc"; RnLaunchZtesterReceipt = "{}"; PosAddress = "127.0.0.1:1" }; Pattern = "does not accept -PosAddress" },
        @{ Values = @{ Profile = "CompleteRnLaunchProof"; RnLaunchProofToken = "abc"; RnLaunchZtesterReceipt = "{}"; AppiumCmd = "appium" }; Pattern = "does not accept -AppiumCmd" },
        @{ Values = @{ RequireRnLaunch = $true }; Pattern = "RequireRnLaunch" },
        @{ Values = @{ BuildX86Apks = $true; PosAddress = "127.0.0.1:1" }; Pattern = "does not accept -PosAddress" },
        @{ Values = @{ DepotEntry = "SampleConcept"; PushDevSettings = $true }; Pattern = "Ambiguous or incomplete" },
        @{ Values = @{ BuildX86Apks = $true; InstallX86Apks = $true }; Pattern = "Ambiguous or incomplete" },
        @{ Values = @{ InstallX86Apks = $true; RestartZapp = $true }; Pattern = "Finish Install first" },
        @{ Values = @{ DepotEntry = "SampleConcept"; PushDevSettings = $true; BuildX86Apks = $true; InstallX86Apks = $true; RestartZapp = $true }; Pattern = "Finish Dining or Demo first" }
    )
    foreach ($case in $cases) {
        Assert-Throws {
            Resolve-ZioskWorkflowPlan -Request (New-PlanRequest $case.Values)
        } -Pattern $case.Pattern -Message ("conflict " + ($case.Values.Keys -join ","))
        try {
            Resolve-ZioskWorkflowPlan -Request (New-PlanRequest $case.Values)
        }
        catch {
            Assert-Match $_.Exception.Message "-Profile Dining" "migration names Dining"
        }
    }
}

Add-EmulatorTest "legacy exact maps compile through the same plan" {
    $none = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{})
    Assert-Equal "Bootstrap" $none.Profile "empty is Bootstrap"
    $build = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ BuildX86Apks = $true })
    Assert-Equal "Build" $build.Profile "legacy build"
    $install = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ InstallX86Apks = $true })
    Assert-Equal "Install" $install.Profile "legacy install"
    $restart = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ RestartZapp = $true })
    Assert-Equal "RestartZapp" $restart.Profile "legacy RestartZapp alone"
    Assert-Equal "zapp_restarted" $restart.TerminalState "legacy restart terminal"
    $dining = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            DepotEntry       = "SampleConcept"
            PushDevSettings  = $true
            BuildX86Apks     = $true
            InstallX86Apks   = $true
        })
    Assert-Equal "Dining" $dining.Profile "legacy dining set"
    $demo = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            DepotEntry       = "SampleConcept"
            PushDevSettings  = $true
            BuildX86Apks     = $true
            InstallX86Apks   = $true
            DemoMode         = $true
        })
    Assert-Equal "Demo" $demo.Profile "legacy demo set"
}

Add-EmulatorTest "plan JSON is deterministic and PlanOnly never mutates" {
    $a = ConvertTo-ZioskWorkflowPlanJson (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Build"; PlanOnly = $true }))
    $b = ConvertTo-ZioskWorkflowPlanJson (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Build"; PlanOnly = $true }))
    Assert-Equal $a $b "plan JSON is stable"
    Assert-Match $a "artifacts_built" "json has terminal state"
    Assert-Match $a '"planOnlyExecutesMutations":false' "json says plan-only is inert"
    Assert-Match $a '"requiresDevice":false' "build plan needs no device"
    Assert-Match $a '"requiresHostAdbTools":false' "build JSON needs no adb"
    Assert-Match $a '"requiresHostEmulatorTools":false' "build JSON needs no emulator.exe"
    Assert-Match $a '"apk_build"' "build JSON uses apk_build"
    Assert-False ($a -match "apk_build_or_reuse") "build JSON does not claim reuse"
}

Add-EmulatorTest "PlanOnly main emits a plan and calls no mutation functions" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "Dining"
    $script:DepotEntry = "SampleConcept"
    $script:PlanOnly = $true
    $Profile = "Dining"
    $DepotEntry = "SampleConcept"
    $PlanOnly = $true
    Invoke-StartZioskTestEnvMain
    Assert-True ($null -ne $script:LastWorkflowPlan) "plan stored"
    Assert-Equal "Dining" $script:LastWorkflowPlan.Profile "plan profile"
    Assert-Equal "PlanOnly" $script:LastWorkflowPlan.Mode "plan mode"
    foreach ($name in @(
            "Start-AvdIfNeeded", "Ensure-Appium", "Invoke-X86ApkScript",
            "Push-DepotEntryIfRequested", "Push-DevSettingsIfRequested",
            "Grant-RnzappStoragePermissions", "Restart-ZappIfRequested",
            "Assert-ToolsPresent", "Acquire-AvdExecutionLock"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "PlanOnly must not call $name"
    }
}

Add-EmulatorTest "Build apply calls only the host build step" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "Build"
    $Profile = "Build"
    $PlanOnly = $false
    Invoke-StartZioskTestEnvMain
    Assert-True ($script:SpyCalls -contains "Invoke-X86ApkScript") "build apply"
    Assert-True ($script:SpyCalls -contains "Assert-BuildHostOnly") "build verify"
    Assert-Equal "artifacts_built" $script:LastWorkflowResult.TerminalState "build result"
    $verify = @($script:LastWorkflowResult.Verification) -join "; "
    Assert-False ($verify -match "Assert-") "build verification is facts, not function names"
    Assert-Match $verify "host_only" "build verification names host_only"
    foreach ($name in @(
            "Start-AvdIfNeeded", "Ensure-Appium", "Push-DepotEntryIfRequested",
            "Push-DevSettingsIfRequested", "Acquire-AvdExecutionLock", "Assert-ToolsPresent"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "Build must not call $name"
    }
}

Add-EmulatorTest "Install apply skips content settings and Appium" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "Install"
    $Profile = "Install"
    Invoke-StartZioskTestEnvMain
    Assert-True ($script:SpyCalls -contains "Invoke-X86ApkScript") "install apply"
    Assert-True ($script:SpyCalls -contains "Start-AvdIfNeeded") "install needs AVD"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:adb") "install needs adb"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:emulator") "install may boot"
    Assert-Equal "artifacts_installed_restart_required" $script:LastWorkflowResult.TerminalState "install result"
    foreach ($name in @(
            "Push-DepotEntryIfRequested", "Push-DevSettingsIfRequested",
            "Ensure-Appium", "Grant-RnzappStoragePermissions", "Restart-ZappIfRequested"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "Install must not call $name"
    }
}

Add-EmulatorTest "VerifyEnvironment apply stays read-only" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "VerifyEnvironment"
    $Profile = "VerifyEnvironment"
    Invoke-StartZioskTestEnvMain
    Assert-True ($script:SpyCalls -contains "Assert-RunningAvdForVerify") "resolve running AVD"
    Assert-True ($script:SpyCalls -contains "Assert-ZioskEnvironmentReadOnly") "read-only verify"
    Assert-True ($script:SpyCalls -contains "Acquire-AvdExecutionLock") "verify acquires AVD lock"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:adb") "verify needs adb"
    Assert-False ($script:SpyCalls -contains "Assert-ToolsPresent:emulator") "verify does not need emulator.exe"
    Assert-Equal "environment_verified" $script:LastWorkflowResult.TerminalState "verify result"
    Assert-False $script:LastWorkflowPlan.MutatesDevice "verify result stays non-mutating"
    foreach ($name in @(
            "Grant-RnzappStoragePermissions", "Ensure-Appium", "Ensure-Metro",
            "Push-DevSettingsIfRequested", "Push-DepotEntryIfRequested",
            "Start-AvdIfNeeded", "Invoke-X86ApkScript", "Restart-ZappIfRequested"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "VerifyEnvironment must not call $name"
    }
}

Add-EmulatorTest "Dining success emits structured terminal state and does not auto-restart" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "Dining"
    $script:DepotEntry = "SampleConcept"
    $Profile = "Dining"
    $DepotEntry = "SampleConcept"
    Invoke-StartZioskTestEnvMain
    Assert-Equal "dining_configured_restart_required" $script:LastWorkflowResult.TerminalState "dining result"
    $verify = @($script:LastWorkflowResult.Verification) -join "; "
    Assert-False ($verify -match "Assert-") "dining verification is facts, not function names"
    Assert-Match $verify "permissions" "dining verification names permissions"
    Assert-Match $verify "settings" "dining verification names settings"
    Assert-Match $verify "restart_still_required" "dining still requires restart"
    Assert-True ($script:SpyCalls -contains "Push-DepotEntryIfRequested") "dining content"
    Assert-True ($script:SpyCalls -contains "Assert-RnzappLegacyStorageAllowed") "dining verify checks LEGACY_STORAGE"
    Assert-False ($script:SpyCalls -contains "Grant-RnzappStoragePermissions") "dining verify never grants"
    Assert-False ($script:SpyCalls -contains "Restart-ZappIfRequested") "no auto restart"
    Assert-False ([string]$script:LastWorkflowResult.ReadyMeaning -match "Test env ready") "no generic ready"
}

Add-EmulatorTest "read-only verify helpers do not grant or start services" {
    $envSrc = $script:EnvVerifySrc
    $diningSrc = $script:DiningReadySrc
    $settingsSrc = $script:DiningSettingsSrc
    $pkgSrc = $script:DiningPackagesSrc
    $bootSrc = $script:BootstrapVerifySrc
    $invSrc = $script:BootstrapInvariantSrc
    $legacySrc = $script:LegacyStorageSrc
    foreach ($src in @($envSrc, $diningSrc, $settingsSrc, $pkgSrc, $bootSrc, $invSrc, $legacySrc)) {
        Assert-False ($src -match '(?i)(?<!no )pm grant') "read-only helper must not grant"
        Assert-False ($src -match "appops set") "read-only helper must not set appops"
        Assert-False ($src -match "Ensure-Appium") "read-only helper must not start Appium"
        Assert-False ($src -match "Start-AvdIfNeeded") "read-only helper must not boot AVD"
        Assert-False ($src -match '(?i)setenforce\s+0') "read-only helper must not setenforce"
        Assert-False ($src -match "mount --bind") "read-only helper must not mount"
    }
    Assert-False ($diningSrc -match "Grant-RnzappStoragePermissions") "dining verify no longer grants"
    Assert-False ($diningSrc -match "BuildX86Apks") "dining verify is not triggered by Build"
    Assert-True ($diningSrc -match "not RN behavioral proof") "dining still says setup is not RN proof"
    Assert-True ($diningSrc -match "Assert-RnzappLegacyStorageAllowed") "dining ready checks LEGACY_STORAGE"
    Assert-True ($settingsSrc -match "Get-DeveloperSettingExactValueFromXml") "dining settings use exact XML"
    Assert-False ($settingsSrc -match '<Name>Global\.DemoMode</Name>\\s\*<Value>') "dining settings do not use loose DemoMode regex"
    Assert-True ($envSrc -match "Assert-BootstrapInvariantsReadOnly") "verify reuses the deep bootstrap verifier"
    Assert-True ($bootSrc -match "Assert-BootstrapInvariantsReadOnly") "bootstrap verify reuses the deep verifier"
    Assert-True ($invSrc -match "Test-UiAutomator2DriverAvailable") "bootstrap invariants include UiAutomator2"
    Assert-True ($invSrc -match "nohup") "bootstrap invariants include nohup"
    Assert-True ($invSrc -match "getenforce") "bootstrap invariants include SELinux"
}

Add-EmulatorTest "main keeps proof-only before any Start-AvdIfNeeded mention" {
    $mainSrc = $script:MainSrc
    Assert-True ($mainSrc -match "Assert-RnLaunchSwitchContract") "main still rejects RequireRnLaunch first"
    Assert-True ($mainSrc -match "Test-RnLaunchProofOnlyMode") "main still has proof-only"
    Assert-True ($mainSrc -match "Assert-RunningAvdForProof") "main still pins proof AVD"
    Assert-True ($mainSrc -match "BeginRnLaunchProof" -and $mainSrc -match "CompleteRnLaunchProof") "main still names both proof phases"
    $proofPinIdx = $mainSrc.IndexOf("Assert-RunningAvdForProof")
    $startAvdIdx = $mainSrc.IndexOf("Start-AvdIfNeeded")
    Assert-True ($proofPinIdx -ge 0 -and $startAvdIdx -gt $proofPinIdx) "proof resolve stays lexically before Start-AvdIfNeeded"
    Assert-False ($mainSrc -match "Test env ready") "main no longer prints generic ready"
}

Add-EmulatorTest "docs and manifests agree on profiles and 0.3.0" {
    $manifest = Get-Content -LiteralPath $script:PluginManifest -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal "0.3.0" $manifest.version "plugin version"
    Assert-Match $manifest.description "Named-profile" "plugin description"
    Assert-False ($manifest.description -match "(?i)(?<!not )one-command") "plugin description must not claim one-command"
    $skill = Get-DocText $script:SkillPath
    $load = Get-DocText $script:LoadSkillPath
    $readme = Get-DocText $script:PluginReadme
    $root = Get-DocText $script:MarketplaceReadme
    $market = Get-DocText $script:MarketplaceManifest
    foreach ($text in @($skill, $readme, $root, $market)) {
        Assert-False ($text -match "one-shot") "docs must not say one-shot"
        Assert-True ($text -match "-Profile") "docs mention -Profile"
    }
    foreach ($text in @($skill, $readme, $root)) {
        Assert-True ($text -match "DepotEntry <entry>") "docs use content-agnostic DepotEntry"
    }
    Assert-True ($skill -match "dining_configured_restart_required") "skill names dining terminal"
    Assert-True ($skill -match "No profile emits") "skill marks unreachable terminals"
    Assert-False ($skill -match "Host APK build or reuse") "skill does not claim build reuse"
    Assert-True ($skill -match "MutatesHostProcesses") "skill documents host-process field"
    Assert-True ($readme -match "MutatesHostProcesses") "readme documents host-process field"
    Assert-False ($skill -match "apk_build_or_reuse") "skill does not name reuse effect"
    Assert-True ($skill -match "static/fake-tested") "skill states test honesty"
    Assert-True ($readme -match "static/fake-tested") "readme states test honesty"
    Assert-True ($skill -match "Cold boot") "skill documents cold boot"
    Assert-True ($skill -match "BeginRnLaunchProof" -and $skill -match "CompleteRnLaunchProof") "skill proof sequence"
    Assert-True ($skill -match "Test-ZioskEmulatorInstall.ps1") "skill health check"
    Assert-True ($load -match "-Profile LoadContent -DepotEntry <entry>") "load skill uses LoadContent command"
    Assert-False ($load -match "-Profile Dining -DepotEntry <entry>") "load skill preferred command is not Dining"
    Assert-False ($skill -match "-DepotEntry Cheddars") "skill primary command is not restaurant-specific"
    Assert-False ($load -match "-DepotEntry Cheddars") "load skill command is not restaurant-specific"
    Assert-True ($market -notmatch "one-command environment setup") "marketplace description updated"
    Assert-True ($readme -match "Run-ZioskEmulatorTests.ps1") "readme documents the unified runner"
    Assert-False ($readme -match "WorkflowProfiles\.Tests\.ps1") "readme does not treat the registration file as a command"
    Assert-False ($skill -match "WorkflowProfiles\.Tests\.ps1") "skill does not treat the registration file as a command"
}

Add-EmulatorTest "LoadContent plan excludes APKs settings grants Appium and dining_ready" {
    Assert-Throws {
        Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "LoadContent" })
    } -Pattern "LoadContent requires -DepotEntry" -Message "LoadContent without DepotEntry"
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile    = "LoadContent"
            DepotEntry = "SampleConcept"
        })
    Assert-Equal "LoadContent" $plan.Profile "profile"
    Assert-Equal "content_loaded_restart_required" $plan.TerminalState "terminal"
    Assert-True $plan.RestartRequired "content load still needs app restart"
    Assert-True $plan.RequiresDepotEntry "requires depot"
    Assert-True $plan.MutatesDevice "content mutates device"
    Assert-True $plan.MutatesHostProcesses "Start-AvdIfNeeded may launch emulator.exe"
    Assert-False $plan.MutatesBuild "no build"
    Assert-True $plan.RequiresHostAdbTools "load needs adb"
    Assert-True $plan.RequiresHostEmulatorTools "load may boot AVD"
    Assert-True ($plan.ApplySteps -contains "Start-AvdIfNeeded") "boot or reuse AVD"
    Assert-True ($plan.ApplySteps -contains "Ensure-NohupAndSelinux") "root/nohup"
    Assert-True ($plan.ApplySteps -contains "Push-DepotEntryIfRequested") "transactional content"
    Assert-True ($plan.ApplySteps -contains "Ensure-ContentBindMount") "root bind"
    Assert-Equal "Assert-TripleContentRoot" ($plan.VerifySteps -join ",") "content verify"
    foreach ($forbidden in @(
            "Invoke-X86ApkScript", "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions",
            "Ensure-Appium", "Ensure-Metro", "Ensure-A11yProp", "Restart-ZappIfRequested",
            "Assert-DiningReady"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "LoadContent must not include $forbidden"
    }
    Assert-False $plan.Effective.BuildX86Apks "no build flag"
    Assert-False $plan.Effective.InstallX86Apks "no install flag"
    Assert-False $plan.Effective.PushDevSettings "no dining settings"
    Assert-False ($plan.TerminalState -eq "dining_ready") "terminal is not dining_ready"
    Assert-Match $plan.ReadyMeaning "Not dining_ready" "explicitly not dining ready"
}

Add-EmulatorTest "RestartZapp plan is isolated to gated restart and ZActivity verify" {
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "RestartZapp" })
    Assert-Equal "RestartZapp" $plan.Profile "profile"
    Assert-Equal "zapp_restarted" $plan.TerminalState "terminal"
    Assert-True $plan.Effective.RestartZapp "effective restart"
    Assert-True $plan.MutatesDevice "restart mutates"
    Assert-False $plan.MutatesBuild "no build"
    Assert-False $plan.MutatesHostProcesses "restart does not launch emulator.exe/Appium/Metro"
    Assert-True $plan.RequiresHostAdbTools "restart needs adb"
    Assert-False $plan.RequiresHostEmulatorTools "restart does not need emulator.exe"
    Assert-False $plan.RequiresDepotEntry "no content"
    Assert-Equal "Assert-RunningAvdForRestart,Restart-ZappIfRequested" ($plan.ApplySteps -join ",") "restart apply"
    Assert-Equal "Assert-ZActivityForegroundReadOnly" ($plan.VerifySteps -join ",") "restart verify"
    foreach ($forbidden in @(
            "Start-AvdIfNeeded", "Push-DepotEntryIfRequested", "Invoke-X86ApkScript",
            "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions",
            "Ensure-Appium", "Ensure-Metro", "Ensure-ContentBindMount"
        )) {
        Assert-False (Test-ZioskWorkflowPlanHasStep -Plan $plan -StepName $forbidden) "RestartZapp must not include $forbidden"
    }
    Assert-False ($plan.TerminalState -eq "dining_ready") "restart terminal is not dining_ready"
    Assert-Match $plan.ReadyMeaning "Not dining_ready" "restart meaning is not dining ready"
}

Add-EmulatorTest "LoadContent apply skips APKs settings grants and Appium" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "LoadContent"
    $script:DepotEntry = "SampleConcept"
    $Profile = "LoadContent"
    $DepotEntry = "SampleConcept"
    Invoke-StartZioskTestEnvMain
    Assert-Equal "content_loaded_restart_required" $script:LastWorkflowResult.TerminalState "load result"
    Assert-True ($script:SpyCalls -contains "Start-AvdIfNeeded") "load boots or reuses"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:adb") "load needs adb"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:emulator") "load may boot AVD"
    Assert-True ($script:SpyCalls -contains "Ensure-NohupAndSelinux") "load nohup"
    Assert-True ($script:SpyCalls -contains "Push-DepotEntryIfRequested") "load content"
    Assert-True ($script:SpyCalls -contains "Ensure-ContentBindMount") "load bind"
    Assert-True ($script:SpyCalls -contains "Assert-TripleContentRoot") "load verify bind"
    foreach ($name in @(
            "Invoke-X86ApkScript", "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions",
            "Ensure-Appium", "Ensure-Metro", "Restart-ZappIfRequested"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "LoadContent must not call $name"
    }
}

Add-EmulatorTest "RestartZapp apply is isolated and maps effective restart" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "RestartZapp"
    $Profile = "RestartZapp"
    Invoke-StartZioskTestEnvMain
    Assert-Equal "zapp_restarted" $script:LastWorkflowResult.TerminalState "restart result"
    Assert-True $script:RestartZapp "effective restart applied to script state"
    Assert-True ($script:SpyCalls -contains "Assert-RunningAvdForRestart") "already-running AVD"
    Assert-True ($script:SpyCalls -contains "Restart-ZappIfRequested") "gated restart"
    Assert-True ($script:SpyCalls -contains "Assert-ZActivityForegroundReadOnly") "ZActivity verify"
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:adb") "restart needs adb"
    Assert-False ($script:SpyCalls -contains "Assert-ToolsPresent:emulator") "restart does not need emulator.exe"
    foreach ($name in @(
            "Start-AvdIfNeeded", "Push-DepotEntryIfRequested", "Invoke-X86ApkScript",
            "Push-DevSettingsIfRequested", "Grant-RnzappStoragePermissions",
            "Ensure-Appium", "Ensure-ContentBindMount"
        )) {
        Assert-False ($script:SpyCalls -contains $name) "RestartZapp must not call $name"
    }
}

function Set-WorkflowVerifyDoubles {
    param(
        [string]$A11y = "1",
        [string]$Uid = "0",
        [string]$Nohup = "OK",
        [string]$Enforce = "Permissive",
        [string]$Boot = "1",
        [string]$Stat = "111`n111`n111`n",
        [string]$Probe = "FILE:`nSPOT:EMPTY`n",
        [string]$PmZapp = "",
        [string]$PmRnzapp = "",
        [string]$AppiumBody = '{"value":{"ready":true,"message":"ready to accept new connections","build":{"version":"2.5.0"}}}',
        [bool]$UiAutomator2 = $true,
        [bool]$AppiumThrow = $false,
        [string]$DevSettings = "",
        [string]$RnzappDump = "",
        [string]$Appops = "Uid u0:`n  LEGACY_STORAGE: allow`n",
        [string]$Foreground = "mResumedActivity: ActivityRecord{u0 com.ttm.zapp/.ZActivity t1}"
    )
    $script:PinnedSerial = "emulator-5554"
    $script:PinnedTransportId = "3"
    $script:PinnedAvdName = "zapp-regression-api29-x86"
    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
"@
    $script:FakeA11y = $A11y
    $script:FakeUid = $Uid
    $script:FakeNohup = $Nohup
    $script:FakeEnforce = $Enforce
    $script:FakeBoot = $Boot
    $script:FakeStat = $Stat
    $script:FakeProbe = $Probe
    $script:FakePmZapp = $PmZapp
    $script:FakePmRnzapp = $PmRnzapp
    $script:FakeAppiumBody = $AppiumBody
    $script:FakeAppiumThrow = $AppiumThrow
    $script:FakeDevSettings = $DevSettings
    $script:FakeRnzappDump = $RnzappDump
    $script:FakeAppops = $Appops
    $script:FakeForeground = $Foreground
    $script:UiAutomator2Probe = { param($body) [bool]$script:FakeUiAutomator2Ok }
    $script:FakeUiAutomator2Ok = $UiAutomator2
    $script:HttpGet = {
        param($Uri, $TimeoutSec)
        if ($script:FakeAppiumThrow) {
            throw "connection refused"
        }
        return [pscustomobject]@{
            StatusCode = 200
            Content    = [string]$script:FakeAppiumBody
        }
    }
    $script:AdbRunner = {
        param($AllArgs)
        $joined = $AllArgs -join " "
        if ($joined -eq "devices -l") {
            return [pscustomobject]@{ ExitCode = 0; Output = $script:FakeDevicesText }
        }
        if ($joined -match "getprop debug.ziosk.a11y") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeA11y)`n" }
        }
        if ($joined -match "id -u") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeUid)`n" }
        }
        if ($joined -match "nohup echo OK") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeNohup)`n" }
        }
        if ($joined -match "getenforce") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeEnforce)`n" }
        }
        if ($joined -match "getprop sys.boot_completed") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeBoot)`n" }
        }
        if ($joined -match "getprop ro.kernel.qemu.avd_name" -or $joined -match "getprop ro.boot.qemu.avd_name") {
            return [pscustomobject]@{ ExitCode = 0; Output = "zapp-regression-api29-x86`n" }
        }
        if ($joined -match "getprop ro.product.model") {
            return [pscustomobject]@{ ExitCode = 0; Output = "sdk_gphone_x86`n" }
        }
        if ($joined -match "stat -L -c %i /data/ziosk") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeStat }
        }
        if ($joined -match "find -L /data/ziosk/content" -or $joined -match "SPOT:") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeProbe }
        }
        if ($joined -match "pm path com.ttm.zapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakePmZapp }
        }
        if ($joined -match "pm path com.ttm.rnzapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakePmRnzapp }
        }
        if ($joined -match "cat /data/ziosk/Settings_Developer.xml") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeDevSettings }
        }
        if ($joined -match "dumpsys package com.ttm.rnzapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeRnzappDump }
        }
        if ($joined -match "appops get com.ttm.rnzapp LEGACY_STORAGE") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeAppops }
        }
        if ($joined -match "dumpsys activity activities") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeForeground }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "ok`n" }
    }
}

Add-EmulatorTest "VerifyEnvironment baseline succeeds with empty packages and fails missing invariants" {
    . $script:StartScript
    Reset-WorkflowParams
    Set-WorkflowVerifyDoubles
    Assert-ZioskEnvironmentReadOnly
    Assert-Equal "absent" $script:LastBootstrapVerifyFacts["package_zapp"] "packages are observations"
    Assert-Equal "ok" $script:LastBootstrapVerifyFacts["nohup"] "nohup fact"
    Assert-Equal "ok" $script:LastBootstrapVerifyFacts["appium"] "appium fact"
    Assert-Equal "ok" $script:LastBootstrapVerifyFacts["uiautomator2"] "uia2 fact"

    Set-WorkflowVerifyDoubles -A11y "0"
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "debug.ziosk.a11y=1" -Message "missing a11y fails"

    Set-WorkflowVerifyDoubles -Nohup "not found"
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "nohup is not working" -Message "missing nohup fails"

    Set-WorkflowVerifyDoubles -Enforce "Enforcing"
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "SELinux must be Permissive" -Message "enforcing SELinux fails"

    Set-WorkflowVerifyDoubles -Uid "2000"
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "Expected root uid=0" -Message "missing root fails"

    Set-WorkflowVerifyDoubles -Stat "111`n222`n333`n"
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "share one inode" -Message "split bind fails"

    Set-WorkflowVerifyDoubles -AppiumThrow $true
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "connection refused" -Message "missing Appium fails"

    Set-WorkflowVerifyDoubles -UiAutomator2 $false
    Assert-Throws { Assert-ZioskEnvironmentReadOnly } -Pattern "UiAutomator2" -Message "missing UiAutomator2 fails"
}

Add-EmulatorTest "Bootstrap full verification reuses the same invariants" {
    . $script:StartScript
    Reset-WorkflowParams
    Set-WorkflowVerifyDoubles
    Assert-BootstrapReadOnly
    foreach ($key in @("identity", "boot_completed", "root", "nohup", "selinux", "bind_unified", "a11y", "appium", "uiautomator2")) {
        Assert-True ($script:LastBootstrapVerifyFacts.Keys -contains $key) "bootstrap fact $key"
    }
    Assert-Equal "1" $script:LastBootstrapVerifyFacts["a11y"] "a11y"
    Assert-Equal "Permissive" $script:LastBootstrapVerifyFacts["selinux"] "selinux"
    Set-WorkflowVerifyDoubles -Boot "0"
    Assert-Throws { Assert-BootstrapReadOnly } -Pattern "sys.boot_completed=1" -Message "bootstrap fails unbooted AVD"
}

Add-EmulatorTest "Dining settings use exact XML values and LEGACY_STORAGE is required" {
    . $script:StartScript
    Reset-WorkflowParams
    $diningXml = @"
<SettingPackage><Settings>
<Setting><Name>global.RN.orderentry.enabled</Name><Value>true</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>false</Value></Setting>
</Settings></SettingPackage>
"@
    $demoXml = $diningXml.Replace("<Value>false</Value>", "<Value>true</Value>")
    $looseNameOnly = "global.RN.orderentry.enabled Global.DemoMode true"
    Set-WorkflowVerifyDoubles -DevSettings $diningXml -RnzappDump @"
Packages:
  Package [com.ttm.rnzapp]
    android.permission.READ_EXTERNAL_STORAGE: granted=true
    android.permission.WRITE_EXTERNAL_STORAGE: granted=true
"@
    $script:ActiveWorkflowPlan = [pscustomobject]@{
        Profile   = "Dining"
        Effective = [pscustomobject]@{ DemoMode = $false }
    }
    Assert-DiningSettingsReadOnly
    Assert-RnzappStorageGranted
    Assert-RnzappLegacyStorageAllowed

    $script:ActiveWorkflowPlan = [pscustomobject]@{
        Profile   = "Demo"
        Effective = [pscustomobject]@{ DemoMode = $true }
    }
    Set-WorkflowVerifyDoubles -DevSettings $demoXml
    Assert-DiningSettingsReadOnly

    $script:ActiveWorkflowPlan = [pscustomobject]@{
        Profile   = "Dining"
        Effective = [pscustomobject]@{ DemoMode = $false }
    }
    Set-WorkflowVerifyDoubles -DevSettings $demoXml
    Assert-Throws { Assert-DiningSettingsReadOnly } -Pattern "Global.DemoMode must be false" -Message "Dining rejects DemoMode true"

    Set-WorkflowVerifyDoubles -DevSettings $looseNameOnly
    Assert-Throws { Assert-DiningSettingsReadOnly } -Pattern "malformed" -Message "loose name text is not exact XML"

    Set-WorkflowVerifyDoubles -DevSettings $diningXml -Appops "LEGACY_STORAGE: deny"
    Assert-Throws { Assert-RnzappLegacyStorageAllowed } -Pattern "LEGACY_STORAGE" -Message "LEGACY_STORAGE deny fails"
}

Add-EmulatorTest "preferred profiles never emit unreachable dining_ready or artifacts_installed" {
    foreach ($dead in @("dining_ready", "artifacts_installed")) {
        Assert-Throws {
            Get-ZioskWorkflowReadyMeaning -TerminalState $dead
        } -Pattern "Unknown terminal state" -Message "dead terminal $dead"
    }
    $plans = @(
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Bootstrap" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "LoadContent"; DepotEntry = "SampleConcept" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Dining"; DepotEntry = "SampleConcept" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Demo"; DepotEntry = "SampleConcept" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Build" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Install" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "RestartZapp" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "VerifyEnvironment" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "BeginRnLaunchProof" })),
        (Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
                    Profile                = "CompleteRnLaunchProof"
                    RnLaunchProofToken     = "abc"
                    RnLaunchZtesterReceipt = "{}"
                }))
    )
    foreach ($plan in $plans) {
        Assert-False ($plan.TerminalState -eq "dining_ready") "$($plan.Profile) must not emit dining_ready"
        Assert-False ($plan.TerminalState -eq "artifacts_installed") "$($plan.Profile) must not emit artifacts_installed"
    }
}

Add-EmulatorTest "host tool requirements match boot versus adb-only profiles" {
    $boot = @(
        @{ Profile = "Bootstrap" },
        @{ Profile = "LoadContent"; DepotEntry = "SampleConcept" },
        @{ Profile = "Dining"; DepotEntry = "SampleConcept" },
        @{ Profile = "Demo"; DepotEntry = "SampleConcept" },
        @{ Profile = "Install" }
    )
    foreach ($values in $boot) {
        $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest $values)
        Assert-True $plan.RequiresHostAdbTools "$($plan.Profile) needs adb"
        Assert-True $plan.RequiresHostEmulatorTools "$($plan.Profile) may launch emulator.exe"
    }
    $adbOnly = @(
        @{ Profile = "RestartZapp" },
        @{ Profile = "VerifyEnvironment" },
        @{ Profile = "BeginRnLaunchProof" },
        @{ Profile = "CompleteRnLaunchProof"; RnLaunchProofToken = "abc"; RnLaunchZtesterReceipt = "{}" }
    )
    foreach ($values in $adbOnly) {
        $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest $values)
        Assert-True $plan.RequiresHostAdbTools "$($plan.Profile) needs adb"
        Assert-False $plan.RequiresHostEmulatorTools "$($plan.Profile) must not require emulator.exe"
    }
    $build = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "Build" })
    Assert-False $build.RequiresHostAdbTools "Build needs neither adb"
    Assert-False $build.RequiresHostEmulatorTools "Build needs neither emulator.exe"
    Assert-False $build.MutatesHostProcesses "Build Gradle is MutatesBuild"
}

Add-EmulatorTest "Dining and Demo keep optional Metro PosAddress AppiumCmd" {
    $dining = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile       = "Dining"
            DepotEntry    = "SampleConcept"
            MetroWorktree = "C:\ReposForAI\repos\SampleConcept"
            PosAddress    = "127.0.0.1:7720"
            AppiumCmd     = "appium.cmd"
        })
    Assert-Equal "Dining" $dining.Profile "dining extras"
    Assert-True ($dining.Effects -contains "metro_ready") "dining metro extra"
    $demo = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{
            Profile    = "Demo"
            DepotEntry = "SampleConcept"
            PosAddress = "10.0.0.1:1"
        })
    Assert-Equal "Demo" $demo.Profile "demo extras"
}

Add-EmulatorTest "verification summary uses facts not function names" {
    . $script:StartScript
    Reset-WorkflowParams
    Set-WorkflowVerifyDoubles
    Assert-ZioskEnvironmentReadOnly
    $plan = Resolve-ZioskWorkflowPlan -Request (New-PlanRequest @{ Profile = "VerifyEnvironment" })
    $summary = @(Get-ZioskWorkflowVerificationSummary -Plan $plan) -join "; "
    Assert-False ($summary -match "Assert-") "summary must not name verify functions"
    Assert-Match $summary "identity=ok" "summary uses identity fact"
    Assert-Match $summary "bind_unified=ok" "summary uses bind fact"
    Assert-Match $summary "package_zapp=absent" "summary uses package fact"
    Assert-Match $summary "not_generic_test_env_ready" "summary keeps ready disclaimer"
}

Add-EmulatorTest "adb-only apply does not require emulator.exe" {
    Reset-WorkflowParams
    Install-WorkflowSpies
    $script:Profile = "BeginRnLaunchProof"
    $Profile = "BeginRnLaunchProof"
    Invoke-StartZioskTestEnvMain
    Assert-True ($script:SpyCalls -contains "Assert-ToolsPresent:adb") "begin needs adb"
    Assert-False ($script:SpyCalls -contains "Assert-ToolsPresent:emulator") "begin does not need emulator.exe"
    Assert-False ($script:SpyCalls -contains "Start-AvdIfNeeded") "begin never boots"
}
