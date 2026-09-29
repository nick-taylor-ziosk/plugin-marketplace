<#
.SYNOPSIS
    Named-profile Plan/Apply/Verify orchestrator for the Ziosk emulator test environment.

.DESCRIPTION
    Preferred Interface is -Profile. Each profile compiles into an explicit
    ordered plan (Plan), executes only declared steps (Apply), then runs the
    declared checks (Verify). -PlanOnly prints that plan and performs no
    device, process, or build mutation. A connected device is not required
    merely to show the plan.

    Profiles (content-agnostic; pass -DepotEntry <entry>, never a hardcoded
    restaurant):
      Setup               — Boot, ensure APKs (build or reuse), Install, LoadContent,
                            StartZapp, Verify. Requires -DepotEntry. No Appium,
                            dining/RN settings merge, or RN proof.
      Boot                — create/boot the named AVD and make it usable
                            (root/nohup/SELinux/content-root are internals)
      LoadContent         — Boot internals plus transactional depot content
      Build               — host APK build only; no emulator/Appium/content/settings
      Install             — provenance-validated APKs onto the selected AVD
      StartZapp           — launch zapp if stopped; approval gate for one force-stop
                            restart if already running. Never stops rnzapp.
      VerifyEnvironment   — read-only baseline; acquires AVD lock but does not mutate
      BeginRnLaunchProof  — observation-only proof begin
      CompleteRnLaunchProof — consume token + ztester receipt

    Legacy switches still compile through the same plan. Ambiguous mixes are
    rejected with migration guidance. The old Dining switch set maps to Setup.
    Old Demo maps to Setup with a DemoMode-is-settings-override note. Legacy
    -RestartZapp alone maps to -Profile StartZapp.

    Does NOT force-stop com.ttm.zapp unless StartZapp is the invoked profile
    (approval) and zapp is already running. Never stops, restarts, installs,
    or uninstalls com.ttm.rnzapp.

.PARAMETER MetroWorktree
    Optional path to a React Native worktree. If set, starts Metro from that
    directory when needed. An open port 8081 is not enough: the listener must
    be Metro, and must belong to this worktree.

.PARAMETER PushDevSettings
    Writes/merges Settings_Developer.xml onto /data/ziosk (unified tree).
    Sets global.RN.orderentry.enabled=true and legacy rn.orderentry.enabled=true.
    Global.DemoMode is false unless -DemoMode. Global.InactivityTimeout=99999.

.PARAMETER Profile
    Preferred Interface. ValidateSet: Setup, Boot, LoadContent, Build, Install,
    StartZapp, VerifyEnvironment, BeginRnLaunchProof, CompleteRnLaunchProof.
    Deprecated names Dining, Demo, Bootstrap, and RestartZapp are rejected with
    migration guidance.

.PARAMETER PlanOnly
    Emit a deterministic machine-readable plan and exit. No AVD, ADB, Appium,
    Gradle, content, settings, or process mutation. No connected device required.

.PARAMETER DemoMode
    Settings override, not a profile. Rejected on -Profile Setup (Setup loads
    depot Settings_Developer.xml unchanged). The old Demo switch set maps to
    Setup and notes that DemoMode is no longer a profile.

.PARAMETER DepotEntry
    Optional C:\system_depot\<entry> name (Cheddars, FogoPro, z_OliveGarden).
    Validates source + /data capacity, stages content/ + settings/ + optional
    Settings_Developer.xml beside the live root, then activates each managed
    path by same-filesystem rename with run-scoped backup + rollback. The live
    /data/ziosk root stays in place. Never wipes unmanaged root state or pushes
    into live managed trees. Skips jetstream/files, logs, log_storage, apk.

.PARAMETER DepotRoot
    Default C:\system_depot

.PARAMETER BuildX86Apks
    Calls sibling Build-ZioskX86Apks.ps1 -Target Both.

.PARAMETER InstallX86Apks
    Calls Build-ZioskX86Apks.ps1 -Install. Setup (and any install path) passes
    -EnsureApks so matching provenance is reused and missing or stale artifacts
    are built. Existence alone is never enough to skip a build.

.PARAMETER FrontendRepo
    Passed to Build-ZioskX86Apks.ps1

.PARAMETER RnzappRepo
    Passed to Build-ZioskX86Apks.ps1

.PARAMETER Jdk11
    Passed to Build-ZioskX86Apks.ps1

.PARAMETER Jdk17
    Passed to Build-ZioskX86Apks.ps1

.PARAMETER SkipNpmCi
    Passed to Build-ZioskX86Apks.ps1

.PARAMETER PosAddress
    Written to dev.posaddressoverride when -PushDevSettings is set. If omitted,
    an existing device value is kept; otherwise 192.168.17.21:7720.

.PARAMETER AppiumCmd
    Appium executable. If omitted, uses `appium` on PATH, then `npx --yes appium`.

.PARAMETER RestartZapp
    Legacy switch. Alone, maps to -Profile StartZapp (the approval gate).
    Rejected on Setup, LoadContent, and Install. StartZapp launches zapp if
    stopped; if already running, this profile is approval for one force-stop
    of com.ttm.zapp then launcher start. Does not touch rnzapp.

.PARAMETER BeginRnLaunchProof
    Proof begin only. Observation-only: requires the named AVD already running
    and booted. Fails before writing marker/token unless zapp ZActivity is
    foreground and packages/content/settings/storage grants are already
    observable. Writes a unique logcat marker, atomically persists a
    run-scoped token bound to the pinned AVD/serial/transport, and prints a
    machine-readable block. Does not wait for a tap, launch an AVD, grant
    permissions, or mutate settings. Not behavioral proof.

.PARAMETER CompleteRnLaunchProof
    Proof complete only. Consumes -RnLaunchProofToken, requires a structured
    ztester semantic-action receipt, checks age and exact device identity,
    gathers logcat since the recorded marker/time (no fixed tail count), and
    verifies a time-correlated OE transition. Single-use. Never launches an AVD.

.PARAMETER RnLaunchProofToken
    Token from a prior -BeginRnLaunchProof. Required with -CompleteRnLaunchProof.

.PARAMETER RnLaunchZtesterReceipt
    JSON receipt from ztester android_observe + android_click. Required with
    -CompleteRnLaunchProof. Must include before observation_id, a semantic
    selector (target_ref, id, accessibility_id, or text), destination
    package/activity identity for com.ttm.rnzapp, after
    observation.observation_id, and transition evidence of a real change.
    A human-facing target label may be recorded for diagnostics and is not
    matched against content vocabulary. Coordinate input is rejected.
    AUTOMATED=true is never claimed without this.

.PARAMETER ManualRnLaunchWait
    Human-only diagnostic: write a marker and poll 90s. Never reported as
    automated proof. Not the deterministic fast path.

.PARAMETER RequireRnLaunch
    Rejected. The old 90s tap wait is not deterministic proof. Use
    -BeginRnLaunchProof, a ztester semantic click, then -CompleteRnLaunchProof.

.PARAMETER AvdName
    AVD name to target and, if absent, boot. Default: zapp-regression-api29-x86.
    Serial is discovered from adb emulator-* rows plus qemu AVD-name properties.

.PARAMETER EmulatorSerial
    Optional emulator-* serial. When set, it must be the requested AVD. When
    omitted, whichever emulator-* serial the AVD receives is used. Physical
    tablets are never targeted.
#>
[CmdletBinding()]
param(
    [ValidateSet("", "Setup", "Boot", "LoadContent", "Build", "Install", "StartZapp", "VerifyEnvironment", "BeginRnLaunchProof", "CompleteRnLaunchProof", "Bootstrap", "Dining", "Demo", "RestartZapp")]
    [string]$Profile = "",
    [switch]$PlanOnly,
    [string]$MetroWorktree,
    [switch]$PushDevSettings,
    [switch]$DemoMode,
    [string]$DepotEntry,
    [string]$DepotRoot = "C:\system_depot",
    [switch]$BuildX86Apks,
    [switch]$InstallX86Apks,
    [string]$FrontendRepo = "C:\Users\Ryan.Vyas\source\repos\frontend",
    [string]$RnzappRepo = "C:\ReposForAI\repos\ZioskNext.Frontend\react-native-zapp",
    [string]$Jdk11 = "C:\Program Files\OpenLogic\jdk-11.0.30.7-hotspot",
    [string]$Jdk17 = "C:\Program Files\Microsoft\jdk-17.0.19.10-hotspot",
    [switch]$SkipNpmCi,
    [string]$PosAddress,
    [string]$AppiumCmd,
    [switch]$RestartZapp,
    [switch]$BeginRnLaunchProof,
    [switch]$CompleteRnLaunchProof,
    [string]$RnLaunchProofToken = "",
    [string]$RnLaunchZtesterReceipt = "",
    [switch]$ManualRnLaunchWait,
    [switch]$RequireRnLaunch,
    [string]$AvdName = "zapp-regression-api29-x86",
    [string]$EmulatorSerial = ""
)

$SdkRoot = Join-Path $env:LOCALAPPDATA "Android\Sdk"
$EmulatorExe = Join-Path $SdkRoot "emulator\emulator.exe"
$AdbExe = Join-Path $SdkRoot "platform-tools\adb.exe"
$SdkManager = Join-Path $SdkRoot "cmdline-tools\latest\bin\sdkmanager.bat"
$AvdManager = Join-Path $SdkRoot "cmdline-tools\latest\bin\avdmanager.bat"
$ResolvedAppiumCmd = $AppiumCmd
$AppiumHost = "127.0.0.1"
$AppiumPort = 4723
$MetroPort = 8081
$BootTimeoutSec = 180
$DevSettingsDevicePath = "/data/ziosk/Settings_Developer.xml"
$ScriptDir = Split-Path -Parent $(if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path })
$BuildScript = Join-Path $ScriptDir "Build-ZioskX86Apks.ps1"
$WorkflowModule = Join-Path $ScriptDir "ZioskEmulator.Workflow.psm1"
Import-Module -Name $WorkflowModule -Force
$AvdSystemImagePackage = "system-images;android-29;google_apis;x86"
$AvdHardwareProfile = "pixel_c"
$AvdDataPartitionSize = "10G"
$AvdCreateHint = @"
AVD '$AvdName' is missing. Boot creates it when the named AVD is absent:

  `"$SdkManager`" --install "$AvdSystemImagePackage"
  `"$AvdManager`" create avd -n $AvdName -k "$AvdSystemImagePackage" --device "$AvdHardwareProfile" --force
  Then set disk.dataPartition.size=$AvdDataPartitionSize in %USERPROFILE%\.android\avd\$AvdName.avd\config.ini
"@

$script:PinnedSerial = $null
$script:PinnedTransportId = $null
$script:PinnedAvdName = $null
$script:AvdLockMutex = $null
$script:AvdLockHeld = $false
$script:OwnedProcesses = @()
$script:AdbRunner = $null
$script:HttpGet = $null
$script:ListenProcessLookup = $null
$script:UiAutomator2Probe = $null
$script:LaunchAvd = $null
$script:ListAvds = $null
$script:PortProbe = $null
$script:PortProbeTimeoutMs = 1000
$script:ServiceStartLockTimeoutMs = 90000
$script:ScopedLogcat = $false
$script:ZioskRunIdOverride = $null
$script:RnLaunchProofDir = $null
$script:RnLaunchTokenOverride = $null
$script:RnLaunchMarkerOverride = $null
$script:RnLaunchClockUtc = $null
$script:RnLaunchClockMonoTicks = $null
$script:RnLaunchLastMachineOutput = $null
$script:RnLaunchProofTtlMs = 600000
$script:RnLaunchProofSchema = "ziosk.rnlaunch.proof.v1"
$script:RnLaunchProofClockSkewMs = 5000
$script:RnLaunchProofCorrelateWindowSec = 10
$script:RnLaunchProofCorrelateWindowMaxSec = 30
$script:RnLaunchAtomicWriteOverride = $null
$script:RnLaunchLastZtesterReceipt = $null
$script:ActiveWorkflowPlan = $null
$script:LastWorkflowPlan = $null
$script:LastWorkflowResult = $null
$script:WorkflowApplyLog = $null
$script:WorkflowVerifyLog = $null
$script:LastBootstrapVerifyFacts = $null
$script:ZappRestartStillRequired = $false
$script:BuildToolProcessRunner = $null

function Write-Step([string]$Message) {
    Write-Host "[Start-ZioskTestEnv] $Message" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "[Start-ZioskTestEnv] OK: $Message" -ForegroundColor Green
}

function Write-Fail([string]$Message) {
    Write-Host "[Start-ZioskTestEnv] FAIL: $Message" -ForegroundColor Red
    throw $Message
}

function Test-PortListening([string]$TargetHost, [int]$Port) {
    if ($script:PortProbe) {
        return [bool](& $script:PortProbe $TargetHost $Port)
    }
    $timeoutMs = 1000
    if ($script:PortProbeTimeoutMs -gt 0) {
        $timeoutMs = [int]$script:PortProbeTimeoutMs
    }
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($TargetHost, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($timeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($async)
        return [bool]$client.Connected
    }
    catch {
        return $false
    }
    finally {
        try { $client.Close() } catch { }
    }
}

function Invoke-HttpGet {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [int]$TimeoutSec = 5
    )
    if ($script:HttpGet) {
        return & $script:HttpGet $Uri $TimeoutSec
    }
    return Invoke-WebRequest -Uri $Uri -UseBasicParsing -TimeoutSec $TimeoutSec
}

function Get-AvdLockName([string]$Name) {
    $safe = $Name -replace "[^A-Za-z0-9_.-]", "_"
    return "Global\ZioskTestEnv-$safe"
}

function Acquire-AvdExecutionLock {
    param([Parameter(Mandatory = $true)][string]$Name)
    if ($script:AvdLockHeld) {
        return
    }
    $mutexName = Get-AvdLockName $Name
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($false, $mutexName, [ref]$createdNew)
    $acquired = $false
    try {
        $acquired = $mutex.WaitOne(0)
    }
    catch [System.Threading.AbandonedMutexException] {
        $acquired = $true
    }
    if (-not $acquired) {
        $mutex.Dispose()
        Write-Fail "Another Start-ZioskTestEnv run holds the '$Name' execution lock. Refusing ADB, content, mount, settings, package, or process mutations."
    }
    $script:AvdLockMutex = $mutex
    $script:AvdLockHeld = $true
    Write-Ok "Acquired AVD execution lock $mutexName"
}

function Release-AvdExecutionLock {
    if (-not $script:AvdLockHeld) {
        return
    }
    try {
        if ($script:AvdLockMutex) {
            $script:AvdLockMutex.ReleaseMutex()
            $script:AvdLockMutex.Dispose()
        }
    }
    catch { }
    finally {
        $script:AvdLockMutex = $null
        $script:AvdLockHeld = $false
    }
}

function Get-ServiceStartLockName([string]$ServiceName) {
    $safe = $ServiceName -replace "[^A-Za-z0-9_.-]", "_"
    return "Global\ZioskTestEnv-Service-$safe"
}

function Acquire-ServiceStartLock {
    param(
        [Parameter(Mandatory = $true)][string]$ServiceName,
        [int]$TimeoutMs = -1
    )
    if ($TimeoutMs -lt 0) {
        $TimeoutMs = [int]$script:ServiceStartLockTimeoutMs
        if ($TimeoutMs -le 0) {
            $TimeoutMs = 90000
        }
    }
    $mutexName = Get-ServiceStartLockName $ServiceName
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($false, $mutexName, [ref]$createdNew)
    $acquired = $false
    try {
        $acquired = $mutex.WaitOne($TimeoutMs)
    }
    catch [System.Threading.AbandonedMutexException] {
        $acquired = $true
    }
    if (-not $acquired) {
        $mutex.Dispose()
        Write-Fail "Timed out waiting for '$ServiceName' start lock. Another Start-ZioskTestEnv run is checking or starting this host service."
    }
    return $mutex
}

function Release-ServiceStartLock {
    param($Mutex)
    if (-not $Mutex) {
        return
    }
    try {
        $Mutex.ReleaseMutex()
        $Mutex.Dispose()
    }
    catch { }
}

function ConvertFrom-AdbDevicesListing {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    $rows = @()
    foreach ($line in ($Text -split "`r?`n")) {
        $m = [regex]::Match($line, "^(?<serial>\S+)\s+(?<state>device|offline|unauthorized|no permissions)\b(?<rest>.*)$")
        if (-not $m.Success) { continue }
        $serial = $m.Groups["serial"].Value
        $tidMatch = [regex]::Match($m.Groups["rest"].Value, "transport_id:(\d+)")
        $rows += [pscustomobject]@{
            Serial      = $serial
            State       = $m.Groups["state"].Value
            TransportId = $(if ($tidMatch.Success) { $tidMatch.Groups[1].Value } else { $null })
            Line        = $line.Trim()
            IsEmulator  = [bool]($serial -match "^emulator-\d+$")
        }
    }
    return , @($rows)
}

function Select-AvdMatches {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$DeviceRows,
        [Parameter(Mandatory = $true)][string]$TargetAvdName,
        [Parameter(Mandatory = $true)][hashtable]$AvdNameBySerial
    )
    $hits = @()
    foreach ($row in @($DeviceRows)) {
        if (-not $row.IsEmulator -or $row.State -ne "device") { continue }
        $claimed = $AvdNameBySerial[$row.Serial]
        if ($claimed -ne $TargetAvdName) { continue }
        $hits += [pscustomobject]@{
            Serial      = $row.Serial
            State       = $row.State
            TransportId = $row.TransportId
            Line        = $row.Line
            IsEmulator  = $true
            AvdName     = $claimed
        }
    }
    return , @($hits)
}

function Resolve-AvdTargetFromMatches {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Matches,
        [Parameter(Mandatory = $true)][string]$TargetAvdName,
        [string]$RequestedSerial
    )
    $hits = @($Matches)
    if ($hits.Count -gt 1) {
        $list = ($hits | ForEach-Object { "$($_.Serial) transport_id=$($_.TransportId)" }) -join "; "
        Write-Fail "Multiple running emulators claim AVD '$TargetAvdName': $list. Refusing to pick one."
    }
    if ($RequestedSerial) {
        if ($RequestedSerial -notmatch "^emulator-\d+$") {
            Write-Fail "EmulatorSerial '$RequestedSerial' is not emulator-*. Physical tablets are never targeted."
        }
        if ($hits.Count -eq 0) {
            return $null
        }
        if ($hits[0].Serial -ne $RequestedSerial) {
            Write-Fail "Requested serial $RequestedSerial is not AVD '$TargetAvdName' (running as $($hits[0].Serial))."
        }
        return $hits[0]
    }
    if ($hits.Count -eq 1) {
        return $hits[0]
    }
    return $null
}

function Format-AvdCandidateList {
    param([object[]]$Matches)
    if (-not $Matches -or $Matches.Count -eq 0) { return "(none)" }
    return (($Matches | ForEach-Object { "$($_.Serial) transport_id=$($_.TransportId)" }) -join "; ")
}

function Assert-AdbArgsAreEmulatorScoped {
    param([string[]]$AdbArgs)
    for ($i = 0; $i -lt $AdbArgs.Count; $i++) {
        if ($AdbArgs[$i] -eq "-s" -and ($i + 1) -lt $AdbArgs.Count) {
            $serial = $AdbArgs[$i + 1]
            if ($serial -notmatch "^emulator-\d+$") {
                Write-Fail "Refusing adb -s ${serial}: physical tablets are never targeted."
            }
        }
    }
}

function Invoke-AdbExecutable {
    param([Parameter(Mandatory = $true)][string[]]$AllArgs)
    if ($script:AdbRunner) {
        return & $script:AdbRunner $AllArgs
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $AdbExe @AllArgs 2>&1
    $exit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    return [pscustomobject]@{
        ExitCode = [int]$exit
        Output   = ($output | Out-String)
    }
}

function New-AdbCallResult {
    param(
        [int]$ExitCode,
        [string]$Output,
        [TimeSpan]$Duration,
        [string]$Context,
        [string]$Serial,
        [int[]]$AllowedExitCodes,
        [string[]]$AdbArgs
    )
    return [pscustomobject]@{
        ExitCode          = $ExitCode
        Output            = $Output
        Duration          = $Duration
        Context           = $Context
        Serial            = $Serial
        AllowedExitCodes  = @($AllowedExitCodes)
        AdbArgs           = @($AdbArgs)
    }
}

function Invoke-AdbDiscovery {
    param(
        [Parameter(Mandatory = $true)][string[]]$AdbArgs,
        [int[]]$AllowedExitCodes = @(0),
        [string]$Context = "adb discovery"
    )
    if (-not $AllowedExitCodes -or $AllowedExitCodes.Count -eq 0) {
        $AllowedExitCodes = @(0)
    }
    Assert-AdbArgsAreEmulatorScoped -AdbArgs $AdbArgs
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $raw = Invoke-AdbExecutable -AllArgs $AdbArgs
    $sw.Stop()
    $result = New-AdbCallResult -ExitCode ([int]$raw.ExitCode) -Output ([string]$raw.Output) -Duration $sw.Elapsed -Context $Context -Serial "" -AllowedExitCodes $AllowedExitCodes -AdbArgs $AdbArgs
    if ($AllowedExitCodes -notcontains $result.ExitCode) {
        Write-Fail ("adb {0} failed with exit {1} (allowed: {2}; {3}). Output: {4}" -f ($AdbArgs -join " "), $result.ExitCode, ($AllowedExitCodes -join ","), $Context, $result.Output)
    }
    return $result
}

function Get-AdbDeviceRows {
    $listed = Invoke-AdbDiscovery -AdbArgs @("devices", "-l") -Context "adb devices -l"
    return ConvertFrom-AdbDevicesListing -Text $listed.Output
}

function Get-QemuAvdNameForSerial {
    param([Parameter(Mandatory = $true)][string]$Serial)
    if ($Serial -notmatch "^emulator-\d+$") {
        Write-Fail "Refusing AVD-name query on ${Serial}: physical tablets are never targeted."
    }
    $kernel = Invoke-AdbDiscovery -AdbArgs @("-s", $Serial, "shell", "getprop", "ro.kernel.qemu.avd_name") -Context "getprop ro.kernel.qemu.avd_name $Serial" -AllowedExitCodes @(0, 1)
    $name = $kernel.Output.Trim()
    if (-not $name) {
        $boot = Invoke-AdbDiscovery -AdbArgs @("-s", $Serial, "shell", "getprop", "ro.boot.qemu.avd_name") -Context "getprop ro.boot.qemu.avd_name $Serial" -AllowedExitCodes @(0, 1)
        $name = $boot.Output.Trim()
    }
    return $name
}

function Find-AvdSerialMatches {
    param([Parameter(Mandatory = $true)][string]$TargetAvdName)
    $rows = Get-AdbDeviceRows
    $map = @{}
    foreach ($row in @($rows)) {
        if (-not $row.IsEmulator -or $row.State -ne "device") { continue }
        $map[$row.Serial] = Get-QemuAvdNameForSerial -Serial $row.Serial
    }
    return Select-AvdMatches -DeviceRows $rows -TargetAvdName $TargetAvdName -AvdNameBySerial $map
}

function Assert-NumericTransportId {
    param(
        [string]$TransportId,
        [string]$Serial
    )
    if ([string]$TransportId -notmatch '^\d+$') {
        Write-Fail "AVD target $Serial has no numeric transport_id. Upgrade Android platform-tools or reconnect adb so 'adb devices -l' shows transport_id:<n>. Without it, device replacement cannot be detected."
    }
}

function Set-PinnedAvdTarget {
    param([Parameter(Mandatory = $true)]$Target)
    Assert-NumericTransportId -TransportId ([string]$Target.TransportId) -Serial ([string]$Target.Serial)
    $script:PinnedSerial = $Target.Serial
    $script:PinnedTransportId = [string]$Target.TransportId
    $script:PinnedAvdName = $Target.AvdName
    $script:EmulatorSerial = $Target.Serial
    $script:EmulatorReady = $true
}

function Assert-PinnedTargetStillValid {
    if (-not $script:PinnedSerial) {
        Write-Fail "No emulator target is pinned. Discover the AVD before adb mutations."
    }
    $rows = Get-AdbDeviceRows
    $row = @($rows | Where-Object { $_.Serial -eq $script:PinnedSerial }) | Select-Object -First 1
    if (-not $row) {
        Write-Fail "Pinned serial $($script:PinnedSerial) disappeared from adb devices. Device disconnect; refusing to continue."
    }
    if (-not $row.IsEmulator) {
        Write-Fail "Pinned serial $($script:PinnedSerial) is not emulator-*. Physical tablets are never targeted."
    }
    if ($row.State -ne "device") {
        Write-Fail "Pinned serial $($script:PinnedSerial) is '$($row.State)', not device. Refusing to continue."
    }
    if ($script:PinnedTransportId) {
        if (-not $row.TransportId) {
            Write-Fail "Pinned serial $($script:PinnedSerial) lost transport_id $($script:PinnedTransportId). Treating as device replacement."
        }
        elseif ($row.TransportId -ne $script:PinnedTransportId) {
            Write-Fail "Pinned serial $($script:PinnedSerial) transport_id changed $($script:PinnedTransportId) -> $($row.TransportId). Treating as device replacement."
        }
    }
}

function Invoke-AdbAdapter {
    param(
        [Parameter(Mandatory = $true)][string[]]$AdbArgs,
        [int[]]$AllowedExitCodes = @(0),
        [string]$Context = ""
    )
    if (-not $AllowedExitCodes -or $AllowedExitCodes.Count -eq 0) {
        $AllowedExitCodes = @(0)
    }
    if (-not $script:PinnedSerial) {
        Write-Fail "ADB adapter requires a pinned emulator serial."
    }
    Assert-PinnedTargetStillValid
    $fullArgs = @("-s", $script:PinnedSerial) + @($AdbArgs)
    Assert-AdbArgsAreEmulatorScoped -AdbArgs $fullArgs
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $raw = Invoke-AdbExecutable -AllArgs $fullArgs
    $sw.Stop()
    $result = New-AdbCallResult -ExitCode ([int]$raw.ExitCode) -Output ([string]$raw.Output) -Duration $sw.Elapsed -Context $Context -Serial $script:PinnedSerial -AllowedExitCodes $AllowedExitCodes -AdbArgs $AdbArgs
    if ($AllowedExitCodes -notcontains $result.ExitCode) {
        Write-Fail ("adb -s {0} {1} failed with exit {2} (allowed: {3}; {4}). Output: {5}" -f $script:PinnedSerial, ($AdbArgs -join " "), $result.ExitCode, ($AllowedExitCodes -join ","), $Context, $result.Output)
    }
    return $result
}

function Invoke-AdbOutput {
    param(
        [Parameter(Mandatory = $true)][string[]]$AdbArgs,
        [int[]]$AllowedExitCodes = @(0),
        [string]$Context = ""
    )
    return (Invoke-AdbAdapter -AdbArgs $AdbArgs -AllowedExitCodes $AllowedExitCodes -Context $Context).Output
}

function Test-AppiumStatusBody {
    param([AllowEmptyString()][string]$Body)
    if (-not $Body) { return $false }
    try {
        $json = $Body | ConvertFrom-Json
    }
    catch {
        return $false
    }
    $val = $json.value
    if (-not $val) { return $false }
    $hasBuild = $null -ne $val.build
    $msg = [string]$val.message
    $appium1 = ($null -ne $json.status) -and $hasBuild
    $appium2 = $hasBuild -and (
        $msg -match "ready to accept new connections" -or
        $msg -match "Appium" -or
        ([bool]$val.ready -and $msg -notmatch "Selenium")
    )
    return [bool]($appium1 -or $appium2)
}

function Test-Appium1StatusBody {
    param([AllowEmptyString()][string]$Body)
    try {
        $json = $Body | ConvertFrom-Json
        return ($null -ne $json.status) -and ($null -ne $json.value) -and ($null -ne $json.value.build) -and ([string]$json.value.build.version -match "^1\.")
    }
    catch {
        return $false
    }
}

function Test-UiAutomator2FromDriverListJson {
    param([AllowEmptyString()][string]$Json)
    if (-not $Json) { return $false }
    try {
        $parsed = $Json | ConvertFrom-Json
    }
    catch {
        return $false
    }
    $node = $parsed.uiautomator2
    if (-not $node) { return $false }
    $installed = [string]$node.installed
    if ($installed -and $installed -match "^(False|0)$") { return $false }
    return $true
}

function Test-MetroStatusBody {
    param([AllowEmptyString()][string]$Body)
    return [bool]($Body -match "packager-status:\s*running")
}

function Test-MetroWorktreeCommandLine {
    param(
        [string]$CommandLine,
        [string]$Worktree
    )
    if (-not $Worktree) { return $true }
    if (-not $CommandLine) { return $false }
    $normalizedTree = $null
    try {
        $normalizedTree = [System.IO.Path]::GetFullPath($Worktree).TrimEnd("\", "/").ToLowerInvariant()
    }
    catch {
        return $false
    }
    if (-not $normalizedTree) { return $false }
    $normalizedCmd = $CommandLine.Replace("/", "\").ToLowerInvariant()
    $escaped = [regex]::Escape($normalizedTree)
    return [regex]::IsMatch($normalizedCmd, "(^|[^A-Za-z0-9])$escaped([\\/""'\s]|$)")
}

function Get-ListenProcessOnPort {
    param([Parameter(Mandatory = $true)][int]$Port)
    if ($script:ListenProcessLookup) {
        return & $script:ListenProcessLookup $Port
    }
    $owningId = $null
    try {
        $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
        if ($conn) { $owningId = $conn.OwningProcess }
    }
    catch {
        $netstat = netstat -ano | Select-String -Pattern "[:.]$Port\s+.*LISTENING\s+(\d+)" | Select-Object -First 1
        if ($netstat) { $owningId = [int]$netstat.Matches[0].Groups[1].Value }
    }
    if (-not $owningId) { return $null }
    return Get-CimInstance Win32_Process -Filter "ProcessId=$owningId" -ErrorAction SilentlyContinue
}

function New-OwnedProcessEntry {
    param(
        [string]$Name,
        [System.Diagnostics.Process]$Process,
        [string]$FilePath,
        [string]$StdOutLog,
        [string]$StdErrLog
    )
    $entry = [pscustomobject]@{
        Name      = $Name
        Id        = $(if ($Process) { $Process.Id } else { $null })
        Process   = $Process
        FilePath  = $FilePath
        StdOutLog = $StdOutLog
        StdErrLog = $StdErrLog
        Ready     = $false
    }
    $script:OwnedProcesses += $entry
    return $entry
}

function Start-OwnedProcess {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory,
        [switch]$CaptureLog,
        [switch]$VisibleWindow
    )
    $logDir = Join-Path $env:TEMP "ziosk-testenv"
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $stdout = Join-Path $logDir "$Name-$stamp.out.log"
    $stderr = Join-Path $logDir "$Name-$stamp.err.log"
    $start = @{
        FilePath     = $FilePath
        ArgumentList = $ArgumentList
        PassThru     = $true
    }
    if ($WorkingDirectory) {
        $start.WorkingDirectory = $WorkingDirectory
    }
    if ($CaptureLog -and -not $VisibleWindow) {
        $start.RedirectStandardOutput = $stdout
        $start.RedirectStandardError = $stderr
        $start.NoNewWindow = $true
    }
    else {
        $start.WindowStyle = $(if ($VisibleWindow) { "Normal" } else { "Minimized" })
        $stdout = $null
        $stderr = $null
    }
    $proc = Start-Process @start
    Write-Step "$Name started pid=$($proc.Id)$(if ($stdout) { " logs=$stdout" })"
    return (New-OwnedProcessEntry -Name $Name -Process $proc -FilePath $FilePath -StdOutLog $stdout -StdErrLog $stderr)
}

function Get-OwnedProcessDiagnostics {
    $parts = @()
    foreach ($entry in @($script:OwnedProcesses)) {
        $alive = $false
        try { $alive = $entry.Process -and -not $entry.Process.HasExited } catch { $alive = $false }
        $tail = ""
        foreach ($log in @($entry.StdOutLog, $entry.StdErrLog)) {
            if ($log -and (Test-Path $log)) {
                $tail += "`n---- $log ----`n" + ((Get-Content $log -Tail 40) -join "`n")
            }
        }
        $parts += ("{0} pid={1} ready={2} alive={3} file={4}{5}" -f $entry.Name, $entry.Id, $entry.Ready, $alive, $entry.FilePath, $tail)
    }
    return ($parts -join "`n")
}

function Stop-UnreadyOwnedProcesses {
    foreach ($entry in @($script:OwnedProcesses)) {
        if ($entry.Ready) { continue }
        if (-not $entry.Process) { continue }
        try {
            if (-not $entry.Process.HasExited) {
                Write-Step "Stopping unready $($entry.Name) pid=$($entry.Id)"
                $entry.Process.Kill()
                $null = $entry.Process.WaitForExit(5000)
            }
        }
        catch { }
    }
}

function Assert-ToolsPresent {
    param(
        [bool]$RequireAdb = $false,
        [bool]$RequireEmulator = $false,
        [bool]$RequireSdkTools = $false
    )
    if ($RequireAdb -and -not (Test-Path $AdbExe)) {
        Write-Fail "adb not found at $AdbExe. Install Android platform-tools."
    }
    if ($RequireEmulator -and -not (Test-Path $EmulatorExe)) {
        Write-Fail "emulator.exe not found at $EmulatorExe. Install Android emulator package."
    }
    if ($RequireSdkTools -and -not (Test-Path $SdkManager)) {
        Write-Fail "sdkmanager not found at $SdkManager. Install Android cmdline-tools."
    }
    if ($RequireSdkTools -and -not (Test-Path $AvdManager)) {
        Write-Fail "avdmanager not found at $AvdManager. Install Android cmdline-tools."
    }
    if ($EmulatorSerial -and $EmulatorSerial -notmatch "^emulator-\d+$") {
        Write-Fail "EmulatorSerial '$EmulatorSerial' is not emulator-*. Physical tablets are never targeted."
    }
}

function Invoke-BuildToolProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList
    )
    if ($script:BuildToolProcessRunner) {
        return [int](& $script:BuildToolProcessRunner $FilePath $ArgumentList)
    }
    $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Wait -PassThru -NoNewWindow
    return [int]$p.ExitCode
}

function Get-AdbDevicesOutput {
    return (Invoke-AdbDiscovery -AdbArgs @("devices", "-l") -Context "adb devices -l").Output
}

function Test-EmulatorPresent {
    if (-not $script:PinnedSerial) { return $false }
    $rows = Get-AdbDeviceRows
    $row = @($rows | Where-Object { $_.Serial -eq $script:PinnedSerial -and $_.State -eq "device" -and $_.IsEmulator }) | Select-Object -First 1
    return [bool]$row
}

function Assert-NotZ600 {
    if (-not $script:PinnedSerial) { return }
    $model = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "ro.product.model") -Context "getprop ro.product.model").Trim()
    if ($model -eq "Z600") {
        Write-Fail "Refusing serial $($script:PinnedSerial): model is Z600."
    }
}

function Assert-AvdName {
    if (-not $script:PinnedSerial) { return }
    $name = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "ro.kernel.qemu.avd_name") -Context "getprop ro.kernel.qemu.avd_name" -AllowedExitCodes @(0, 1)).Trim()
    if (-not $name) {
        $name = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "ro.boot.qemu.avd_name") -Context "getprop ro.boot.qemu.avd_name" -AllowedExitCodes @(0, 1)).Trim()
    }
    if (-not $name) {
        Write-Fail "Could not read ro.kernel.qemu.avd_name or ro.boot.qemu.avd_name on $($script:PinnedSerial)."
    }
    if ($name -ne $AvdName) {
        Write-Fail "Serial $($script:PinnedSerial) is AVD '$name', expected '$AvdName'."
    }
    $script:PinnedAvdName = $name
    Write-Ok "AVD name $name matches -AvdName on $($script:PinnedSerial)"
}

function Wait-PinnedSerialReappear {
    param([int]$TimeoutSec = 30)
    if (-not $script:PinnedSerial) {
        Write-Fail "No emulator target is pinned. Discover the AVD before adb reconnect."
    }
    if (-not $script:PinnedAvdName) {
        Write-Fail "No pinned AVD name; cannot confirm identity after adb reconnect."
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $rows = Get-AdbDeviceRows
        $row = @($rows | Where-Object { $_.Serial -eq $script:PinnedSerial -and $_.State -eq "device" -and $_.IsEmulator }) | Select-Object -First 1
        if ($row) {
            $name = Get-QemuAvdNameForSerial -Serial $script:PinnedSerial
            if ($name) {
                if ($name -ne $script:PinnedAvdName) {
                    Write-Fail "After adb reconnect, $($script:PinnedSerial) is AVD '$name', expected '$($script:PinnedAvdName)'."
                }
                Set-PinnedAvdTarget -Target ([pscustomobject]@{
                    Serial      = $row.Serial
                    TransportId = $row.TransportId
                    AvdName     = $name
                })
                return
            }
        }
        Start-Sleep -Seconds 1
    }
    Write-Fail "After adb reconnect, $($script:PinnedSerial) did not return with AVD '$($script:PinnedAvdName)'."
}

function Wait-BootCompleted {
    Write-Step "Waiting for sys.boot_completed=1 (timeout ${BootTimeoutSec}s)..."
    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-EmulatorPresent) {
            $boot = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "sys.boot_completed") -Context "getprop sys.boot_completed" -AllowedExitCodes @(0, 1)).Trim()
            if ($boot -eq "1") {
                Write-Ok "Emulator boot completed on $($script:PinnedSerial)"
                Assert-NotZ600
                $emu = $script:OwnedProcesses | Where-Object { $_.Name -eq "emulator" } | Select-Object -Last 1
                if ($null -ne $emu) { $emu.Ready = $true }
                return
            }
        }
        Start-Sleep -Seconds 3
    }
    Write-Fail "Timed out waiting for $($script:PinnedSerial) boot_completed. Check AVD window / qemu logs."
}

function Invoke-ListAvds {
    if ($script:ListAvds) {
        return & $script:ListAvds
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $EmulatorExe -list-avds 2>&1 | Out-String
    $exit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    return [pscustomobject]@{
        ExitCode = [int]$exit
        Output   = [string]$output
    }
}

function Test-AvdNameInListResult {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$ListResult
    )
    if ([int]$ListResult.ExitCode -ne 0) {
        return $false
    }
    return [bool]($ListResult.Output -match "(?m)^\s*$([regex]::Escape($Name))\s*$")
}

function Assert-AvdPresentInList {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$ListResult
    )
    if ([int]$ListResult.ExitCode -ne 0) {
        Write-Fail "emulator.exe -list-avds failed with exit $($ListResult.ExitCode). Cannot decide whether AVD '$Name' exists. Output:`n$($ListResult.Output)"
    }
    if ($ListResult.Output -notmatch "(?m)^\s*$([regex]::Escape($Name))\s*$") {
        Write-Fail ($AvdCreateHint + "`nAvailable:`n$($ListResult.Output)")
    }
}

function Get-AvdConfigIniPath {
    param([Parameter(Mandatory = $true)][string]$Name)
    return (Join-Path $env:USERPROFILE ".android\avd\$Name.avd\config.ini")
}

function Get-AvdSystemImagePath {
    return (Join-Path $SdkRoot "system-images\android-29\google_apis\x86")
}

function Set-AvdDataPartitionSize {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Size = $AvdDataPartitionSize
    )
    $ini = Get-AvdConfigIniPath -Name $Name
    if (-not (Test-Path -LiteralPath $ini)) {
        Write-Fail "AVD config missing after create: $ini"
    }
    $text = [System.IO.File]::ReadAllText($ini)
    if ($text -match '(?m)^disk\.dataPartition\.size=') {
        $text = [regex]::Replace($text, '(?m)^disk\.dataPartition\.size=.*$', "disk.dataPartition.size=$Size")
    }
    else {
        if (-not $text.EndsWith("`n")) {
            $text += "`n"
        }
        $text += "disk.dataPartition.size=$Size`n"
    }
    [System.IO.File]::WriteAllText($ini, $text)
    Write-Ok "Set disk.dataPartition.size=$Size on $ini"
}

function Ensure-NamedAvdExists {
    param([Parameter(Mandatory = $true)][string]$Name)
    Assert-ToolsPresent -RequireSdkTools $true
    $imageDir = Get-AvdSystemImagePath
    if (-not (Test-Path -LiteralPath $imageDir)) {
        Write-Step "Installing $AvdSystemImagePackage (AVD '$Name' is missing)"
        $imageExit = Invoke-BuildToolProcess -FilePath $SdkManager -ArgumentList @("--sdk_root=$SdkRoot", "--install", $AvdSystemImagePackage)
        if ($imageExit -ne 0) {
            Write-Fail "sdkmanager failed installing $AvdSystemImagePackage with exit $imageExit. Accept Android SDK licenses, then retry."
        }
        if (-not (Test-Path -LiteralPath $imageDir)) {
            Write-Fail "sdkmanager reported success but system image is missing at $imageDir"
        }
        Write-Ok "Installed $AvdSystemImagePackage"
    }
    else {
        Write-Ok "System image already present at $imageDir - skip sdkmanager"
    }

    Write-Step "Creating AVD '$Name' ($AvdHardwareProfile, $AvdSystemImagePackage)"
    $createArgs = @(
        "create", "avd",
        "-n", $Name,
        "-k", $AvdSystemImagePackage,
        "--device", $AvdHardwareProfile,
        "--force"
    )
    $createExit = Invoke-BuildToolProcess -FilePath $AvdManager -ArgumentList $createArgs
    if ($createExit -ne 0) {
        Write-Fail "avdmanager create avd '$Name' failed with exit $createExit."
    }
    Set-AvdDataPartitionSize -Name $Name -Size $AvdDataPartitionSize
    Write-Ok "Created AVD '$Name'"
}

function Test-RnLaunchProofOnlyMode {
    return [bool]($BeginRnLaunchProof -or $CompleteRnLaunchProof -or $ManualRnLaunchWait)
}

function Assert-RunningAvdForProof {
    Write-Step "Proof-only: resolving already-running AVD '$AvdName' (never launches)"
    $rows = Get-AdbDeviceRows
    $offline = @($rows | Where-Object { $_.IsEmulator -and $_.State -eq "offline" })
    $matches = Find-AvdSerialMatches -TargetAvdName $AvdName
    $target = Resolve-AvdTargetFromMatches -Matches $matches -TargetAvdName $AvdName -RequestedSerial $EmulatorSerial
    if (-not $target) {
        $offlineText = ""
        if ($offline.Count -gt 0) {
            $offlineText = " Offline emulator serial(s): " + (($offline | ForEach-Object { "$($_.Serial) state=$($_.State)" }) -join "; ") + "."
        }
        Write-Fail ("Proof-only mode: AVD '{0}' is not running as an online emulator-*. Observation-only; this path never launches an AVD. Run setup first.{1} Candidates: {2}" -f $AvdName, $offlineText, (Format-AvdCandidateList $matches))
    }
    Set-PinnedAvdTarget -Target $target
    Write-Ok "Proof-only pinned $($script:PinnedSerial) transport_id=$($script:PinnedTransportId) as AVD '$AvdName'"
    Assert-NotZ600
    Assert-AvdName
    $boot = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "sys.boot_completed") -Context "getprop sys.boot_completed" -AllowedExitCodes @(0, 1)).Trim()
    if ($boot -ne "1") {
        Write-Fail ("Proof-only mode: AVD '{0}' on {1} is not booted (sys.boot_completed='{2}'). Observation-only; this path never waits for boot or launches an AVD." -f $AvdName, $script:PinnedSerial, $boot)
    }
    Write-Ok "Proof-only sys.boot_completed=1 on $($script:PinnedSerial)"
    Assert-PinnedTargetStillValid
}

function Start-AvdIfNeeded {
    $matches = Find-AvdSerialMatches -TargetAvdName $AvdName
    $target = Resolve-AvdTargetFromMatches -Matches $matches -TargetAvdName $AvdName -RequestedSerial $EmulatorSerial
    if ($target) {
        Set-PinnedAvdTarget -Target $target
        Write-Ok "AVD '$AvdName' already present as $($script:PinnedSerial) transport_id=$($script:PinnedTransportId) - skip boot"
        Assert-NotZ600
        Assert-AvdName
        return
    }

    Write-Step "Booting AVD '$AvdName'..."
    $listed = Invoke-ListAvds
    if ([int]$listed.ExitCode -ne 0) {
        Assert-AvdPresentInList -Name $AvdName -ListResult $listed
    }
    if (-not (Test-AvdNameInListResult -Name $AvdName -ListResult $listed)) {
        Ensure-NamedAvdExists -Name $AvdName
        $listed = Invoke-ListAvds
    }
    Assert-AvdPresentInList -Name $AvdName -ListResult $listed

    if ($script:LaunchAvd) {
        & $script:LaunchAvd $AvdName
    }
    else {
        $null = Start-OwnedProcess -Name "emulator" -FilePath $EmulatorExe -ArgumentList @("-avd", $AvdName) -VisibleWindow
    }
    Write-Step "Emulator process started; discovering serial by AVD name..."

    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    $found = $null
    while ((Get-Date) -lt $deadline) {
        $matches = Find-AvdSerialMatches -TargetAvdName $AvdName
        $found = Resolve-AvdTargetFromMatches -Matches $matches -TargetAvdName $AvdName -RequestedSerial $EmulatorSerial
        if ($found) { break }
        Start-Sleep -Seconds 3
    }
    if (-not $found) {
        Write-Fail "AVD '$AvdName' started but no emulator-* serial claimed that name. Candidates: $(Format-AvdCandidateList $matches)"
    }
    Set-PinnedAvdTarget -Target $found
    Write-Ok "Pinned $($script:PinnedSerial) transport_id=$($script:PinnedTransportId) as AVD '$AvdName'"
}

function Ensure-NohupAndSelinux {
    Write-Step "adb root + nohup bind-mount + setenforce 0..."
    $rootDeadline = (Get-Date).AddSeconds(30)
    $rooted = $false
    while ((Get-Date) -lt $rootDeadline) {
        $rootResult = Invoke-AdbAdapter -AdbArgs @("root") -Context "adb root" -AllowedExitCodes @(0, 1)
        if ($rootResult.ExitCode -eq 0) {
            $rooted = $true
            break
        }
        Write-Step "adb root not ready yet (exit $($rootResult.ExitCode)); retrying in 2s..."
        Start-Sleep -Seconds 2
    }
    if (-not $rooted) {
        Write-Fail "adb root failed after retries. adbd may not be ready. Output: $($rootResult.Output)"
    }
    Start-Sleep -Seconds 1
    Wait-PinnedSerialReappear

    $nohupCheck = Invoke-AdbOutput -AdbArgs @("shell", "/system/xbin/nohup echo OK") -Context "nohup probe" -AllowedExitCodes @(0, 1, 127)
    if ($nohupCheck -notmatch "OK") {
        Write-Step "Applying nohup bind-mount overlay..."
        $nohupShim = 'mkdir -p /data/local/tmp/xbin_new; cp -a /system/xbin/. /data/local/tmp/xbin_new/; ln -sf /system/bin/toybox /data/local/tmp/xbin_new/nohup; mount --bind /data/local/tmp/xbin_new /system/xbin'
        Invoke-AdbAdapter -AdbArgs @("shell", $nohupShim) -Context "nohup bind-mount" | Out-Null
        $nohupCheck = Invoke-AdbOutput -AdbArgs @("shell", "/system/xbin/nohup echo OK") -Context "nohup probe after bind" -AllowedExitCodes @(0, 1, 127)
        if ($nohupCheck -notmatch "OK") {
            Write-Fail "nohup shim still broken after bind-mount. Output: $nohupCheck"
        }
        Write-Ok "nohup bind-mount applied"
    }
    else {
        Write-Ok "nohup already works - skip bind-mount"
    }

    Invoke-AdbAdapter -AdbArgs @("shell", "setenforce", "0") -Context "setenforce 0" | Out-Null
    Write-Ok "setenforce 0"
}

function Invoke-EmulatorBoot {
    Start-AvdIfNeeded
    Wait-BootCompleted
    Assert-AvdName
    Ensure-NohupAndSelinux
    Ensure-ContentBindMount
}

function New-ZioskRunId {
    if ($script:ZioskRunIdOverride) {
        return [string]$script:ZioskRunIdOverride
    }
    return [guid]::NewGuid().ToString("N").Substring(0, 12)
}

function Test-ZioskRunScopedTreePath {
    param(
        [string]$Path,
        [string]$RunId
    )
    if (-not $Path -or -not $RunId) {
        return $false
    }
    $escaped = [regex]::Escape($RunId)
    return [bool]($Path -match ("^/data(/media/0)?/ziosk\.(stage|bak)\." + $escaped + "$"))
}

function Test-ZioskRunScopedSettingsPath {
    param(
        [string]$Path,
        [string]$RunId
    )
    if (-not $Path -or -not $RunId) {
        return $false
    }
    $escaped = [regex]::Escape($RunId)
    return [bool]($Path -match ("^/data/ziosk/Settings_Developer\.xml\.(stage|bak)\." + $escaped + "$"))
}

function Get-HostTreeInventory {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Fail "Source path missing: $Path"
    }
    $items = $null
    try {
        $items = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction Stop)
    }
    catch {
        Write-Fail "Source traversal failed under $Path. $($_.Exception.Message)"
    }
    $bytes = 0L
    foreach ($item in $items) {
        try {
            $bytes += [int64]$item.Length
        }
        catch {
            Write-Fail "Failed to read source file '$($item.FullName)'. $($_.Exception.Message)"
        }
    }
    return [pscustomobject]@{
        Path      = $Path
        FileCount = [int]$items.Count
        Bytes     = [int64]$bytes
    }
}

function Get-SlimDepotInventory {
    param(
        [Parameter(Mandatory = $true)][string]$DepotRoot,
        [Parameter(Mandatory = $true)][string]$EntryName
    )
    $src = Join-Path $DepotRoot $EntryName
    if (-not (Test-Path -LiteralPath $src)) {
        if (-not (Test-Path -LiteralPath $DepotRoot)) {
            Write-Fail "Depot entry missing: $src (depot root missing)"
        }
        $kids = @(Get-ChildItem -LiteralPath $DepotRoot -Directory -ErrorAction Stop | ForEach-Object { $_.Name })
        Write-Fail "Depot entry missing: $src`nAvailable:`n$($kids -join "`n")"
    }
    $contentSrc = Join-Path $src "content"
    $settingsSrc = Join-Path $src "settings"
    $devSrc = Join-Path $src "Settings_Developer.xml"
    if (-not (Test-Path -LiteralPath $contentSrc -PathType Container)) {
        Write-Fail "Depot entry has no content\: $contentSrc"
    }
    $content = Get-HostTreeInventory -Path $contentSrc
    if ($content.FileCount -lt 1) {
        Write-Fail "Depot content tree is empty: $contentSrc"
    }
    $settings = $null
    if (Test-Path -LiteralPath $settingsSrc) {
        if (-not (Test-Path -LiteralPath $settingsSrc -PathType Container)) {
            Write-Fail "Depot settings path is not a directory: $settingsSrc"
        }
        $settings = Get-HostTreeInventory -Path $settingsSrc
    }
    $devBytes = 0L
    $devCount = 0
    $devPath = $null
    if (Test-Path -LiteralPath $devSrc) {
        if (-not (Test-Path -LiteralPath $devSrc -PathType Leaf)) {
            Write-Fail "Depot Settings_Developer.xml is not a file: $devSrc"
        }
        try {
            $devBytes = [int64](Get-Item -LiteralPath $devSrc -ErrorAction Stop).Length
        }
        catch {
            Write-Fail "Failed to read $devSrc. $($_.Exception.Message)"
        }
        $devCount = 1
        $devPath = $devSrc
    }
    $fileCount = $content.FileCount + $(if ($settings) { $settings.FileCount } else { 0 }) + $devCount
    $bytes = $content.Bytes + $(if ($settings) { $settings.Bytes } else { 0L }) + $devBytes
    return [pscustomobject]@{
        Source          = $src
        ContentPath     = $contentSrc
        SettingsPath    = $(if ($settings) { $settingsSrc } else { $null })
        DevSettingsPath = $devPath
        Content         = $content
        Settings        = $settings
        FileCount       = $fileCount
        Bytes           = $bytes
    }
}

function Assert-DataSpaceForPush {
    param([Parameter(Mandatory = $true)][int64]$RequiredBytes)
    $need = [int64]($RequiredBytes * 1.1)
    $df = Invoke-AdbOutput -AdbArgs @("shell", "df") -Context "df"
    Write-Step "df:`n$df"
    $dataLine = ($df -split "`r?`n" | Where-Object { $_ -match "(?m)\s/data\s*$" } | Select-Object -First 1)
    if (-not $dataLine) {
        Write-Fail "Could not parse df line mounted on /data. Output:`n$df"
    }
    $cols = @($dataLine -split "\s+" | Where-Object { $_ })
    $totalKb = 0L
    $availKb = 0L
    if ($cols.Count -ge 6 -and $cols[-1] -eq "/data") {
        $totalKb = [int64]$cols[1]
        $availKb = [int64]$cols[3]
    }
    else {
        Write-Fail "Unexpected df columns: $dataLine"
    }
    $minTotalKb = 9L * 1000L * 1000L
    if ($totalKb -lt $minTotalKb) {
        Write-Fail "/data is ${totalKb}K (under ~10G advertised). Recreate the AVD with disk.dataPartition.size=10G."
    }
    $availBytes = $availKb * 1024L
    if ($availBytes -lt $need) {
        Write-Fail ("Not enough free /data for staged slim push. Need {0:N0} bytes (source+10%), have {1:N0}." -f $need, $availBytes)
    }
    Write-Ok ("Disk ok: /data {0:N0}K total, {1:N0}K free, slim source needs {2:N0} bytes" -f $totalKb, $availKb, $need)
}

function Get-DeviceStatFormat {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Format,
        [switch]$Follow
    )
    if ($Format -match '\s|;|&|\||\$|`' -or $Path -match '\s|;|&|\||\$|`') {
        Write-Fail "stat arguments must not contain spaces or shell expressions (format='$Format' path='$Path')."
    }
    $args = @("shell", "stat")
    if ($Follow) {
        $args += "-L"
    }
    $args += @("-c", $Format, $Path)
    return (Invoke-AdbOutput -AdbArgs $args -Context "stat $Format $Path" -AllowedExitCodes @(0, 1)).Trim()
}

function Test-DevicePath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [ValidateSet("-e", "-d", "-f", "-r")]
        [string]$Test = "-e"
    )
    $result = Invoke-AdbAdapter -AdbArgs @("shell", "test", $Test, $Path) -Context "test $Test $Path" -AllowedExitCodes @(0, 1)
    return ($result.ExitCode -eq 0)
}

function Get-ZioskFollowedRootsIdentity {
    $paths = @("/data/ziosk", "/data/media/0/ziosk", "/sdcard/ziosk")
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($p in $paths) {
        $inode = Get-DeviceStatFormat -Path $p -Format "%i" -Follow
        $device = Get-DeviceStatFormat -Path $p -Format "%d" -Follow
        if ($inode -notmatch '^\d+$' -or $device -notmatch '^\d+$') {
            return [pscustomobject]@{
                Ok      = $false
                Unified = $false
                Items   = $items
                Inode   = ""
                Device  = ""
                Detail  = "Cannot read followed inode/device for $p. inode='$inode' device='$device'"
            }
        }
        $items.Add([pscustomobject]@{
                Path   = $p
                Inode  = $inode
                Device = $device
            }) | Out-Null
    }
    $first = $items[0]
    $second = $items[1]
    $bindUnified = [string]::Equals([string]$first.Inode, [string]$second.Inode, [System.StringComparison]::Ordinal) -and
        [string]::Equals([string]$first.Device, [string]$second.Device, [System.StringComparison]::Ordinal)
    $sdcardExists = (Test-DevicePath -Path "/sdcard/ziosk" -Test "-e")
    $unified = $bindUnified -and $sdcardExists
    $detail = (($items | ForEach-Object { "$($_.Path) inode=$($_.Inode) dev=$($_.Device)" }) -join "; ")
    if (-not $bindUnified) {
        $detail = "bind target mismatch: /data/ziosk and /data/media/0/ziosk must share inode+device. $detail"
    }
    elseif (-not $sdcardExists) {
        $detail = "/sdcard/ziosk is not accessible. $detail"
    }
    else {
        $detail = "bind unified ($detail); /sdcard/ziosk accessible (sdcardfs may present different inodes)"
    }
    return [pscustomobject]@{
        Ok      = $true
        Items   = $items
        Unified = [bool]$unified
        Inode   = $first.Inode
        Device  = $first.Device
        Detail  = $detail
    }
}

function Get-ZioskRestaurantTopology {
    $linkRaw = (Invoke-AdbOutput -AdbArgs @("shell", "readlink", "/data/ziosk") -Context "readlink /data/ziosk" -AllowedExitCodes @(0, 1)).Trim()
    $kind = Get-DeviceStatFormat -Path "/data/ziosk" -Format "%F"
    $dataDev = Get-DeviceStatFormat -Path "/data" -Format "%d"
    if ($dataDev -notmatch '^\d+$') {
        Write-Fail "Cannot read device id for /data. Refusing restaurant mutation."
    }
    if (-not $kind -or $kind -match "No such file|cannot stat|No such") {
        return [pscustomobject]@{
            Kind            = "Missing"
            LivePath        = "/data/ziosk"
            StageParent     = "/data"
            BindTarget      = "/data/media/0/ziosk"
            UsesBind        = $true
            CanAtomicSwitch = $true
            Reason          = ""
            DataDeviceId    = $dataDev
            SymlinkTarget   = ""
        }
    }
    $isLink = ($kind -match "symbolic link")
    if ($isLink) {
        if (-not $linkRaw) {
            return [pscustomobject]@{
                Kind            = "Unsupported"
                LivePath        = "/data/ziosk"
                StageParent     = ""
                BindTarget      = $null
                UsesBind        = $false
                CanAtomicSwitch = $false
                Reason          = "Unsafe restaurant topology: /data/ziosk is a symlink but readlink is empty. Refusing mutation."
                DataDeviceId    = $dataDev
                SymlinkTarget   = ""
            }
        }
        $rawNorm = $linkRaw.Trim().TrimEnd("/").TrimStart("./")
        $isEmulated = [bool]($rawNorm -match "(^|/)(sdcard|media/0|storage/emulated)(/|$)")
        if (-not $isEmulated) {
            return [pscustomobject]@{
                Kind            = "Unsupported"
                LivePath        = "/data/ziosk"
                StageParent     = ""
                BindTarget      = $null
                UsesBind        = $false
                CanAtomicSwitch = $false
                Reason          = "Unsafe restaurant topology: /data/ziosk symlink target '$linkRaw' is not emulated storage. Refusing mutation."
                DataDeviceId    = $dataDev
                SymlinkTarget   = $linkRaw
            }
        }
        $identity = Get-ZioskFollowedRootsIdentity
        if (-not $identity.Ok) {
            return [pscustomobject]@{
                Kind            = "Unsupported"
                LivePath        = "/data/media/0/ziosk"
                StageParent     = ""
                BindTarget      = $null
                UsesBind        = $false
                CanAtomicSwitch = $false
                Reason          = "Unsafe restaurant topology: /data/ziosk is an emulated-storage symlink but followed inode/device is unreadable ($($identity.Detail)). Refusing mutation rather than mounting over or unmounting the live tree."
                DataDeviceId    = $dataDev
                SymlinkTarget   = $linkRaw
            }
        }
        if (-not $identity.Unified) {
            return [pscustomobject]@{
                Kind            = "Unsupported"
                LivePath        = "/data/media/0/ziosk"
                StageParent     = ""
                BindTarget      = $null
                UsesBind        = $false
                CanAtomicSwitch = $false
                Reason          = "Unsafe restaurant topology: /data/ziosk is an emulated-storage symlink but followed inode/device mismatch ($($identity.Detail)). Refusing mutation rather than mounting over or unmounting the live tree."
                DataDeviceId    = $dataDev
                SymlinkTarget   = $linkRaw
            }
        }
        return [pscustomobject]@{
            Kind            = "EmulatedSymlink"
            LivePath        = "/data/media/0/ziosk"
            StageParent     = "/data/media/0"
            BindTarget      = $null
            UsesBind        = $false
            CanAtomicSwitch = $true
            Reason          = ""
            DataDeviceId    = $dataDev
            SymlinkTarget   = $linkRaw
        }
    }
    if ($kind -notmatch "directory") {
        return [pscustomobject]@{
            Kind            = "Unsupported"
            LivePath        = "/data/ziosk"
            StageParent     = ""
            BindTarget      = $null
            UsesBind        = $false
            CanAtomicSwitch = $false
            Reason          = "Unsafe restaurant topology: /data/ziosk is '$kind', not a directory or emulated symlink. Refusing mutation."
            DataDeviceId    = $dataDev
            SymlinkTarget   = ""
        }
    }
    $liveDev = Get-DeviceStatFormat -Path "/data/ziosk" -Format "%d"
    if ($liveDev -ne $dataDev) {
        return [pscustomobject]@{
            Kind            = "Unsupported"
            LivePath        = "/data/ziosk"
            StageParent     = ""
            BindTarget      = "/data/media/0/ziosk"
            UsesBind        = $true
            CanAtomicSwitch = $false
            Reason          = "Unsafe restaurant topology: /data/ziosk is not on the /data filesystem (dev $liveDev vs $dataDev). Cannot atomically rename. Refusing mutation."
            DataDeviceId    = $dataDev
            SymlinkTarget   = ""
        }
    }
    return [pscustomobject]@{
        Kind            = "RealDirectory"
        LivePath        = "/data/ziosk"
        StageParent     = "/data"
        BindTarget      = "/data/media/0/ziosk"
        UsesBind        = $true
        CanAtomicSwitch = $true
        Reason          = ""
        DataDeviceId    = $dataDev
        SymlinkTarget   = ""
    }
}

function Mount-ZioskMediaBind {
    param([string]$Source = "/data/ziosk")
    $target = "/data/media/0/ziosk"
    Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", $target) -Context "mkdir bind target" | Out-Null
    Invoke-AdbAdapter -AdbArgs @("shell", "mount", "--bind", $Source, $target) -Context "bind $Source -> $target" | Out-Null
}

function Ensure-ZioskFollowedRootsUnified {
    param([Parameter(Mandatory = $true)]$Topology)
    $id = Get-ZioskFollowedRootsIdentity
    if ($id.Ok -and $id.Unified) {
        Write-Ok "Content roots already unified ($($id.Detail))"
        return
    }
    if ($Topology.Kind -eq "EmulatedSymlink") {
        Write-Fail "Emulated-symlink topology is not unified ($($id.Detail)). Refusing to mount over or unmount the live tree."
    }
    if ($Topology.Kind -eq "Unsupported") {
        Write-Fail $Topology.Reason
    }
    Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", "/data/ziosk", "/data/media/0/ziosk") -Context "mkdir ziosk roots" | Out-Null
    $id = Get-ZioskFollowedRootsIdentity
    if ($id.Ok -and $id.Unified) {
        Write-Ok "Content roots already unified ($($id.Detail))"
        return
    }
    Mount-ZioskMediaBind -Source "/data/ziosk"
    $id = Get-ZioskFollowedRootsIdentity
    if (-not $id.Ok -or -not $id.Unified) {
        Write-Fail "bind-mount verification failed: followed roots must share one inode and device. $($id.Detail)"
    }
    Write-Ok "Established a single content bind ($($id.Detail))"
}

function Get-DeviceTreeInventory {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-DevicePath -Path $Path -Test "-d")) {
        Write-Fail "Device tree is not a directory: $Path"
    }
    $list = Invoke-AdbAdapter -AdbArgs @("shell", "find", $Path, "-type", "f") -Context "find $Path"
    if ($list.ExitCode -ne 0) {
        Write-Fail "find failed under $Path (not undercounting). Output: $($list.Output)"
    }
    $files = @($list.Output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($files.Count -eq 0) {
        return [pscustomobject]@{ FileCount = 0; Bytes = 0L }
    }
    $bytesOut = Invoke-AdbAdapter -AdbArgs @("shell", "find", $Path, "-type", "f", "-exec", "stat", "-c", "%s", "{}", "+") -Context "stat bytes $Path"
    if ($bytesOut.ExitCode -ne 0) {
        Write-Fail "stat of files failed under $Path (not undercounting). Output: $($bytesOut.Output)"
    }
    $nums = @($bytesOut.Output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' })
    if ($nums.Count -ne $files.Count) {
        Write-Fail "Device inventory incomplete under $Path (files=$($files.Count) sizes=$($nums.Count)). Refusing to undercount."
    }
    $sum = 0L
    foreach ($n in $nums) {
        $sum += [int64]$n
    }
    return [pscustomobject]@{
        FileCount = $files.Count
        Bytes     = $sum
    }
}

function Remove-ZioskRunScopedDevicePath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$RunId
    )
    if (-not (Test-ZioskRunScopedTreePath -Path $Path -RunId $RunId) -and -not (Test-ZioskRunScopedSettingsPath -Path $Path -RunId $RunId)) {
        Write-Fail "Refusing to delete non-run-scoped path: $Path"
    }
    Invoke-AdbAdapter -AdbArgs @("shell", "rm", "-rf", $Path) -Context "remove run-scoped $Path" | Out-Null
}

function Move-ZioskDevicePath {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    Invoke-AdbAdapter -AdbArgs @("shell", "mv", $Source, $Destination) -Context "mv $Source $Destination" | Out-Null
}

function Assert-ZioskStagedTree {
    param(
        [Parameter(Mandatory = $true)]$Inventory,
        [Parameter(Mandatory = $true)][string]$StagePath
    )
    $contentDir = "$StagePath/content"
    if (-not (Test-DevicePath -Path $contentDir -Test "-d")) {
        Write-Fail "Staged restaurant missing required content directory: $contentDir"
    }
    $staged = Get-DeviceTreeInventory -Path $StagePath
    if ($staged.FileCount -ne $Inventory.FileCount) {
        Write-Fail "Staged file count $($staged.FileCount) != source $($Inventory.FileCount). Live tree untouched."
    }
    if ($staged.Bytes -ne $Inventory.Bytes) {
        Write-Fail "Staged byte count $($staged.Bytes) != source $($Inventory.Bytes). Live tree untouched."
    }
    $contentInv = Get-DeviceTreeInventory -Path $contentDir
    if ($contentInv.FileCount -lt 1) {
        Write-Fail "Staged content tree is empty: $contentDir"
    }
    if ($contentInv.FileCount -ne $Inventory.Content.FileCount) {
        Write-Fail "Staged content file count $($contentInv.FileCount) != source $($Inventory.Content.FileCount). Live tree untouched."
    }
    if ($contentInv.Bytes -ne $Inventory.Content.Bytes) {
        Write-Fail "Staged content byte count $($contentInv.Bytes) != source $($Inventory.Content.Bytes). Live tree untouched."
    }
    $settingsDir = "$StagePath/settings"
    if ($Inventory.Settings) {
        if (-not (Test-DevicePath -Path $settingsDir -Test "-d")) {
            Write-Fail "Staged restaurant missing settings directory: $settingsDir"
        }
        $settingsInv = Get-DeviceTreeInventory -Path $settingsDir
        if ($settingsInv.FileCount -ne $Inventory.Settings.FileCount) {
            Write-Fail "Staged settings file count $($settingsInv.FileCount) != source $($Inventory.Settings.FileCount). Live tree untouched."
        }
        if ($settingsInv.Bytes -ne $Inventory.Settings.Bytes) {
            Write-Fail "Staged settings byte count $($settingsInv.Bytes) != source $($Inventory.Settings.Bytes). Live tree untouched."
        }
    }
    elseif (Test-DevicePath -Path $settingsDir -Test "-d") {
        $settingsInv = Get-DeviceTreeInventory -Path $settingsDir
        if ($settingsInv.FileCount -ne 0) {
            Write-Fail "Staged settings is not empty but source omitted settings/. Live tree untouched."
        }
    }
    if ($Inventory.DevSettingsPath -and -not (Test-DevicePath -Path "$StagePath/Settings_Developer.xml" -Test "-f")) {
        Write-Fail "Staged restaurant missing Settings_Developer.xml. Live tree untouched."
    }
}

function Get-ZioskLiveChildPath {
    param(
        [Parameter(Mandatory = $true)][string]$LivePath,
        [Parameter(Mandatory = $true)][string]$Name
    )
    return "$LivePath/$Name"
}

function Ensure-ZioskLiveRoot {
    param([Parameter(Mandatory = $true)]$Topology)
    $live = [string]$Topology.LivePath
    if (-not (Test-DevicePath -Path $live -Test "-e")) {
        Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", $live) -Context "mkdir live ziosk root" | Out-Null
        return
    }
    if ($Topology.Kind -eq "EmulatedSymlink") {
        return
    }
    if (-not (Test-DevicePath -Path $live -Test "-d")) {
        Write-Fail "Live path $live exists but is not a directory. Refusing restaurant mutation."
    }
}

function Assert-ZioskManagedPathsRenamable {
    param(
        [Parameter(Mandatory = $true)]$Topology,
        [Parameter(Mandatory = $true)]$Inventory
    )
    $dataDev = [string]$Topology.DataDeviceId
    if ($dataDev -notmatch '^\d+$') {
        Write-Fail "Cannot read device id for /data. Refusing restaurant mutation."
    }
    $stageParent = [string]$Topology.StageParent
    if (-not $stageParent -or -not (Test-DevicePath -Path $stageParent -Test "-d")) {
        Write-Fail "Stage parent $stageParent is missing or not a directory. Cannot place run-scoped staging on the live filesystem."
    }
    $stageDev = Get-DeviceStatFormat -Path $stageParent -Format "%d"
    if ($stageDev -ne $dataDev) {
        Write-Fail "Stage parent $stageParent is not on the same filesystem as /data (dev $stageDev vs $dataDev). Refusing mutation."
    }
    $live = [string]$Topology.LivePath
    if (Test-DevicePath -Path $live -Test "-e") {
        $liveDev = Get-DeviceStatFormat -Path $live -Format "%d"
        if ($liveDev -ne $dataDev) {
            Write-Fail "Live root $live is not on the same filesystem as /data (dev $liveDev vs $dataDev). Cannot rename managed paths. Refusing mutation."
        }
    }
    $toCheck = @("content", "settings")
    if ($Inventory.DevSettingsPath) {
        $toCheck += "Settings_Developer.xml"
    }
    foreach ($name in $toCheck) {
        $path = Get-ZioskLiveChildPath -LivePath $live -Name $name
        if (Test-DevicePath -Path $path -Test "-e") {
            $childDev = Get-DeviceStatFormat -Path $path -Format "%d"
            if ($childDev -ne $dataDev) {
                Write-Fail "Managed path $path is not on the same filesystem as the live root (dev $childDev vs $dataDev). Cannot rename. Refusing mutation."
            }
        }
    }
}

function Assert-ZioskRootBindReady {
    param([Parameter(Mandatory = $true)]$Topology)
    Ensure-ZioskFollowedRootsUnified -Topology $Topology
}

function Get-ZioskUnmanagedSentinels {
    param([Parameter(Mandatory = $true)][string]$LivePath)
    if (-not (Test-DevicePath -Path $LivePath -Test "-d")) {
        return @()
    }
    $list = Invoke-AdbAdapter -AdbArgs @("shell", "find", $LivePath, "-mindepth", "1", "-maxdepth", "1") -Context "list live root children"
    if ($list.ExitCode -ne 0) {
        Write-Fail "Could not list unmanaged root entries under $LivePath. Output: $($list.Output)"
    }
    $managed = @{
        "content"                = $true
        "settings"               = $true
        "Settings_Developer.xml" = $true
    }
    $sentinels = New-Object System.Collections.Generic.List[object]
    foreach ($raw in @($list.Output -split "`r?`n")) {
        $path = $raw.Trim()
        if (-not $path) { continue }
        $name = $path.TrimEnd("/").Split("/")[-1]
        if ($managed.ContainsKey($name)) { continue }
        $kind = Get-DeviceStatFormat -Path $path -Format "%F"
        $inode = Get-DeviceStatFormat -Path $path -Format "%i"
        if (-not $kind -or $kind -match "No such file|cannot stat|No such") {
            Write-Fail "Could not stat unmanaged root entry $path."
        }
        if ($inode -notmatch '^\d+$') {
            Write-Fail "Could not read inode for unmanaged root entry $path."
        }
        $sentinels.Add([pscustomobject]@{
                Path  = $path
                Name  = $name
                Kind  = $kind
                Inode = $inode
            }) | Out-Null
    }
    return @($sentinels.ToArray())
}

function Assert-ZioskUnmanagedSentinels {
    param($Sentinels)
    foreach ($s in @($Sentinels)) {
        if ($null -eq $s) { continue }
        $path = [string]$s.Path
        if (-not $path) { continue }
        if (-not (Test-DevicePath -Path $path -Test "-e")) {
            Write-Fail "Unmanaged root entry vanished: $path"
        }
        $kind = Get-DeviceStatFormat -Path $path -Format "%F"
        $inode = Get-DeviceStatFormat -Path $path -Format "%i"
        if ($kind -ne [string]$s.Kind -or $inode -ne [string]$s.Inode) {
            Write-Fail "Unmanaged root entry changed: $path (kind $kind/$($s.Kind) inode $inode/$($s.Inode))"
        }
    }
}

function Assert-ZioskLiveManagedPayload {
    param(
        [Parameter(Mandatory = $true)]$Inventory,
        [Parameter(Mandatory = $true)][string]$LivePath
    )
    $contentDir = "$LivePath/content"
    if (-not (Test-DevicePath -Path $contentDir -Test "-d")) {
        Write-Fail "Live restaurant missing required content directory: $contentDir"
    }
    $contentInv = Get-DeviceTreeInventory -Path $contentDir
    if ($contentInv.FileCount -lt 1) {
        Write-Fail "Live content tree is empty: $contentDir"
    }
    if ($contentInv.FileCount -ne $Inventory.Content.FileCount) {
        Write-Fail "Live content file count $($contentInv.FileCount) != source $($Inventory.Content.FileCount)."
    }
    if ($contentInv.Bytes -ne $Inventory.Content.Bytes) {
        Write-Fail "Live content byte count $($contentInv.Bytes) != source $($Inventory.Content.Bytes)."
    }
    $settingsDir = "$LivePath/settings"
    if (-not (Test-DevicePath -Path $settingsDir -Test "-d")) {
        Write-Fail "Live restaurant missing settings directory: $settingsDir"
    }
    if ($Inventory.Settings) {
        $settingsInv = Get-DeviceTreeInventory -Path $settingsDir
        if ($settingsInv.FileCount -ne $Inventory.Settings.FileCount) {
            Write-Fail "Live settings file count $($settingsInv.FileCount) != source $($Inventory.Settings.FileCount)."
        }
        if ($settingsInv.Bytes -ne $Inventory.Settings.Bytes) {
            Write-Fail "Live settings byte count $($settingsInv.Bytes) != source $($Inventory.Settings.Bytes)."
        }
    }
    if ($Inventory.DevSettingsPath -and -not (Test-DevicePath -Path "$LivePath/Settings_Developer.xml" -Test "-f")) {
        Write-Fail "Depot Settings_Developer.xml did not survive restaurant activation."
    }
}

function Invoke-ZioskManagedSwap {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$LivePath,
        [Parameter(Mandatory = $true)][string]$StagePath,
        [Parameter(Mandatory = $true)][string]$BackupPath
    )
    if (-not (Test-DevicePath -Path $StagePath -Test "-e")) {
        Write-Fail "Staged managed path missing: $StagePath"
    }
    $hadPrevious = Test-DevicePath -Path $LivePath -Test "-e"
    $movedBackup = $false
    $movedLive = $false
    try {
        if ($hadPrevious) {
            if (Test-DevicePath -Path $BackupPath -Test "-e") {
                Write-Fail "Backup path already exists: $BackupPath"
            }
            Move-ZioskDevicePath -Source $LivePath -Destination $BackupPath
            $movedBackup = $true
        }
        Move-ZioskDevicePath -Source $StagePath -Destination $LivePath
        $movedLive = $true
        return [pscustomobject]@{
            Name        = $Name
            LivePath    = $LivePath
            StagePath   = $StagePath
            BackupPath  = $BackupPath
            HadPrevious = $hadPrevious
        }
    }
    catch {
        if ($movedLive -and (Test-DevicePath -Path $LivePath -Test "-e") -and -not (Test-DevicePath -Path $StagePath -Test "-e")) {
            Move-ZioskDevicePath -Source $LivePath -Destination $StagePath
        }
        if ($movedBackup -and (Test-DevicePath -Path $BackupPath -Test "-e") -and -not (Test-DevicePath -Path $LivePath -Test "-e")) {
            Move-ZioskDevicePath -Source $BackupPath -Destination $LivePath
        }
        throw
    }
}

function Undo-ZioskRestaurantActivate {
    param(
        $Swaps,
        [Parameter(Mandatory = $true)][string]$StagePath,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][string]$RunId
    )
    $restoreError = $null
    try {
        $ordered = @($Swaps)
        for ($i = $ordered.Count - 1; $i -ge 0; $i--) {
            $swap = $ordered[$i]
            $liveExists = Test-DevicePath -Path $swap.LivePath -Test "-e"
            $backupExists = Test-DevicePath -Path $swap.BackupPath -Test "-e"
            $stageExists = Test-DevicePath -Path $swap.StagePath -Test "-e"
            if ($liveExists) {
                if ($stageExists) {
                    Write-Fail "Rollback cannot move live $($swap.LivePath) aside; staging $($swap.StagePath) still exists."
                }
                Move-ZioskDevicePath -Source $swap.LivePath -Destination $swap.StagePath
            }
            if ($swap.HadPrevious -and $backupExists) {
                Move-ZioskDevicePath -Source $swap.BackupPath -Destination $swap.LivePath
            }
        }
    }
    catch {
        $restoreError = $_.Exception.Message
    }
    try {
        if (Test-DevicePath -Path $StagePath -Test "-e") {
            Remove-ZioskRunScopedDevicePath -Path $StagePath -RunId $RunId
        }
        if (Test-DevicePath -Path $BackupPath -Test "-e") {
            Remove-ZioskRunScopedDevicePath -Path $BackupPath -RunId $RunId
        }
    }
    catch {
        if (-not $restoreError) {
            $restoreError = $_.Exception.Message
        }
    }
    if ($restoreError) {
        return "FAILED ($restoreError)"
    }
    return "restored previous managed paths"
}

function Invoke-ZioskRestaurantActivate {
    param(
        [Parameter(Mandatory = $true)]$Topology,
        [Parameter(Mandatory = $true)]$Inventory,
        [Parameter(Mandatory = $true)][string]$StagePath,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][string]$RunId,
        $Sentinels = @()
    )
    $live = $Topology.LivePath
    $swaps = New-Object System.Collections.Generic.List[object]
    try {
        Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", $BackupPath) -Context "mkdir managed backup" | Out-Null
        $swaps.Add((Invoke-ZioskManagedSwap -Name "content" -LivePath "$live/content" -StagePath "$StagePath/content" -BackupPath "$BackupPath/content")) | Out-Null
        $swapSettings = $null -ne $Inventory.Settings
        if (-not $swapSettings -and -not (Test-DevicePath -Path "$live/settings" -Test "-e")) {
            $swapSettings = $true
        }
        if ($swapSettings) {
            $swaps.Add((Invoke-ZioskManagedSwap -Name "settings" -LivePath "$live/settings" -StagePath "$StagePath/settings" -BackupPath "$BackupPath/settings")) | Out-Null
        }
        if ($Inventory.DevSettingsPath) {
            $swaps.Add((Invoke-ZioskManagedSwap -Name "Settings_Developer.xml" -LivePath "$live/Settings_Developer.xml" -StagePath "$StagePath/Settings_Developer.xml" -BackupPath "$BackupPath/Settings_Developer.xml")) | Out-Null
        }
        Assert-ZioskLiveManagedPayload -Inventory $Inventory -LivePath $live
        Assert-TripleContentRoot -RequireContent
        Assert-ZioskUnmanagedSentinels -Sentinels @($Sentinels)
        Remove-ZioskRunScopedDevicePath -Path $BackupPath -RunId $RunId
        if (Test-DevicePath -Path $StagePath -Test "-e") {
            Remove-ZioskRunScopedDevicePath -Path $StagePath -RunId $RunId
        }
    }
    catch {
        $orig = $_.Exception.Message
        $rb = Undo-ZioskRestaurantActivate -Swaps @($swaps.ToArray()) -StagePath $StagePath -BackupPath $BackupPath -RunId $RunId
        Write-Fail "Restaurant activation failed: $orig Rollback: $rb. Restaurant is not ready."
    }
}

function Push-DepotEntryIfRequested {
    if (-not $DepotEntry) {
        Write-Step "Depot: -DepotEntry not set - skip slim push"
        return
    }
    $inventory = Get-SlimDepotInventory -DepotRoot $DepotRoot -EntryName $DepotEntry
    Assert-DataSpaceForPush -RequiredBytes $inventory.Bytes
    $topo = Get-ZioskRestaurantTopology
    if (-not $topo.CanAtomicSwitch) {
        Write-Fail $topo.Reason
    }
    Ensure-ZioskLiveRoot -Topology $topo
    Assert-ZioskManagedPathsRenamable -Topology $topo -Inventory $inventory
    Assert-ZioskRootBindReady -Topology $topo
    $sentinels = @(Get-ZioskUnmanagedSentinels -LivePath $topo.LivePath)
    $runId = New-ZioskRunId
    $stagePath = "$($topo.StageParent)/ziosk.stage.$runId"
    $backupPath = "$($topo.StageParent)/ziosk.bak.$runId"
    Write-Step "Staging managed restaurant $DepotEntry at $stagePath (live root untouched)"
    try {
        Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", "$stagePath/content", "$stagePath/settings") -Context "mkdir staging" | Out-Null
        Invoke-AdbAdapter -AdbArgs @("push", (Join-Path $inventory.ContentPath "."), "$stagePath/content/") -Context "push staged content" | Out-Null
        if ($inventory.SettingsPath) {
            Invoke-AdbAdapter -AdbArgs @("push", (Join-Path $inventory.SettingsPath "."), "$stagePath/settings/") -Context "push staged settings" | Out-Null
        }
        if ($inventory.DevSettingsPath) {
            Invoke-AdbAdapter -AdbArgs @("push", $inventory.DevSettingsPath, "$stagePath/Settings_Developer.xml") -Context "push staged Settings_Developer.xml" | Out-Null
        }
        Assert-ZioskStagedTree -Inventory $inventory -StagePath $stagePath
        Invoke-ZioskRestaurantActivate -Topology $topo -Inventory $inventory -StagePath $stagePath -BackupPath $backupPath -RunId $runId -Sentinels $sentinels
        Write-Ok "Activated $DepotEntry managed paths (content/settings$(if ($inventory.DevSettingsPath) { '/Settings_Developer.xml' } else { '' })); unmanaged root state preserved. Previous backup removed after verification."
    }
    catch {
        $orig = $_.Exception.Message
        if ($orig -match "Restaurant activation failed") {
            throw
        }
        try {
            if (Test-DevicePath -Path $stagePath -Test "-e") {
                Remove-ZioskRunScopedDevicePath -Path $stagePath -RunId $runId
            }
        }
        catch { }
        Write-Fail $orig
    }
}

function Assert-TripleContentRoot {
    param([switch]$RequireContent)
    $id = Get-ZioskFollowedRootsIdentity
    if (-not $id.Ok -or -not $id.Unified) {
        Write-Fail "Followed content roots must share one inode and device (/data/ziosk, /data/media/0/ziosk, /sdcard/ziosk). $($id.Detail)"
    }
    $probeScript = 'f=$(find -L /data/ziosk/content -type f 2>/dev/null | head -1); if [ -n "$f" ]; then rel=${f#/data/ziosk/}; echo FILE:$rel; if [ -e "/sdcard/ziosk/$rel" ] && [ -e "/data/media/0/ziosk/$rel" ]; then echo SPOT:OK; else echo SPOT:MISS; fi; else echo FILE:; echo SPOT:EMPTY; fi'
    $probe = Invoke-AdbOutput -AdbArgs @("shell", $probeScript) -Context "content spot-check" -AllowedExitCodes @(0, 1)
    if ($probe -match "SPOT:MISS") {
        Write-Step "sdcardfs may be caching stale directory listing; dropping caches and retrying..."
        Invoke-AdbAdapter -AdbArgs @("shell", "echo 3 > /proc/sys/vm/drop_caches") -Context "drop pagecache for sdcardfs" -AllowedExitCodes @(0, 1) | Out-Null
        Invoke-AdbAdapter -AdbArgs @("shell", "ls /sdcard/ziosk/content/") -Context "force sdcardfs re-read" -AllowedExitCodes @(0, 1) | Out-Null
        $retryDeadline = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $retryDeadline) {
            Start-Sleep -Seconds 2
            $probe = Invoke-AdbOutput -AdbArgs @("shell", $probeScript) -Context "content spot-check retry" -AllowedExitCodes @(0, 1)
            if ($probe -notmatch "SPOT:MISS") { break }
        }
    }
    if ($probe -match "SPOT:MISS") {
        Write-Fail "Home/content file exists under /data/ziosk but not on sdcard after cache drop and retries. Probe:`n$probe"
    }
    if (($RequireContent -or $DepotEntry) -and $probe -match "SPOT:EMPTY") {
        Write-Fail "Content tree is empty under /data/ziosk/content. Pass -DepotEntry or load-emulator-content first. Probe:`n$probe"
    }
    Write-Ok "Followed content root inode $($id.Inode) device $($id.Device); spot-check ok"
    Write-ZioskVerifyFact -Name "bind_unified" -Value "ok"
}

function Test-ZioskContentRootsUnified {
    $id = Get-ZioskFollowedRootsIdentity
    return [bool]($id.Ok -and $id.Unified)
}

function Ensure-ContentBindMount {
    Write-Step "Unify /data/ziosk and /sdcard/ziosk..."
    $id = Get-ZioskFollowedRootsIdentity
    if ($id.Ok -and $id.Unified) {
        Write-Ok "Content roots already unified ($($id.Detail))"
        Assert-TripleContentRoot
        return
    }
    $topo = Get-ZioskRestaurantTopology
    if ($topo.Kind -eq "Unsupported") {
        Write-Fail $topo.Reason
    }
    Ensure-ZioskFollowedRootsUnified -Topology $topo
    Assert-TripleContentRoot
}

function Ensure-A11yProp {
    Write-Step "Setting debug.ziosk.a11y=1 (does not survive reboot; zapp must start AFTER this)..."
    Invoke-AdbAdapter -AdbArgs @("shell", "setprop", "debug.ziosk.a11y", "1") -Context "setprop debug.ziosk.a11y" | Out-Null
    $val = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "debug.ziosk.a11y") -Context "getprop debug.ziosk.a11y").Trim()
    if ($val -ne "1") {
        Write-Fail "Expected debug.ziosk.a11y=1, got '$val'"
    }
    Write-Ok "debug.ziosk.a11y=$val"
}

function Resolve-WinExe([string]$CommandName) {
    $cmd = Get-Command $CommandName -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    $path = [string]$cmd.Source
    if ($path -match "\.ps1$") {
        $sibling = [System.IO.Path]::ChangeExtension($path, ".cmd")
        if (Test-Path $sibling) { return $sibling }
        $cmdSibling = Join-Path (Split-Path $path) ($CommandName + ".cmd")
        if (Test-Path $cmdSibling) { return $cmdSibling }
        $exeSibling = [System.IO.Path]::ChangeExtension($path, ".exe")
        if (Test-Path $exeSibling) { return $exeSibling }
        Write-Fail "Refusing to Start-Process $path (PowerShell shim). Pass -AppiumCmd to a .cmd/.exe."
    }
    return $path
}

function Resolve-AppiumCommand {
    if ($ResolvedAppiumCmd) {
        if (-not (Test-Path $ResolvedAppiumCmd)) {
            Write-Fail "-AppiumCmd path does not exist: $ResolvedAppiumCmd"
        }
        if ($ResolvedAppiumCmd -match "\.ps1$") {
            Write-Fail "-AppiumCmd cannot be a PowerShell shim (.ps1). Pass appium.cmd or appium.exe."
        }
        return @{ File = $ResolvedAppiumCmd; Args = @() }
    }
    $appium = Resolve-WinExe "appium"
    if ($appium) {
        return @{ File = $appium; Args = @() }
    }
    $npx = Resolve-WinExe "npx"
    if ($npx) {
        return @{ File = $npx; Args = @("--yes", "appium") }
    }
    Write-Fail "Appium not found. Install Appium so appium.cmd is on PATH, or pass -AppiumCmd <path-to-appium.cmd>."
}

function Test-UiAutomator2DriverAvailable {
    param([string]$StatusBody)
    if ($script:UiAutomator2Probe) {
        return [bool](& $script:UiAutomator2Probe $StatusBody)
    }
    if (Test-Appium1StatusBody $StatusBody) {
        return $true
    }
    $homeCandidates = @(
        $(if ($env:APPIUM_HOME) { Join-Path $env:APPIUM_HOME "node_modules\appium-uiautomator2-driver" }),
        (Join-Path $env:USERPROFILE ".appium\node_modules\appium-uiautomator2-driver")
    )
    foreach ($path in $homeCandidates) {
        if ($path -and (Test-Path $path)) { return $true }
    }
    $appium = Resolve-AppiumCommand
    if ($appium.Args -contains "--yes") {
        return $false
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $json = & $appium.File @($appium.Args + @("driver", "list", "--installed", "--json")) 2>&1 | Out-String
    $exit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($exit -ne 0) {
        return $false
    }
    return Test-UiAutomator2FromDriverListJson $json
}

function Assert-AppiumHealthy {
    param([string]$StatusBody)
    if (-not (Test-AppiumStatusBody $StatusBody)) {
        Write-Fail "Port $AppiumPort responded but the body is not an Appium /status payload."
    }
    if (-not (Test-UiAutomator2DriverAvailable -StatusBody $StatusBody)) {
        Write-Fail "Appium is up but UiAutomator2 driver availability could not be established from local appium driver list or APPIUM_HOME / ~/.appium."
    }
}

function Get-AppiumStatusBody {
    $resp = Invoke-HttpGet -Uri "http://${AppiumHost}:${AppiumPort}/status" -TimeoutSec 5
    if ($resp.StatusCode -lt 200 -or $resp.StatusCode -ge 300) {
        Write-Fail "Appium /status HTTP $($resp.StatusCode)"
    }
    return [string]$resp.Content
}

function Ensure-Appium {
    $serviceLock = $null
    try {
        $serviceLock = Acquire-ServiceStartLock -ServiceName "appium-$AppiumPort"
        if (Test-PortListening $AppiumHost $AppiumPort) {
            try {
                $body = Get-AppiumStatusBody
                Assert-AppiumHealthy -StatusBody $body
                Write-Ok "Appium already listening with Appium /status and UiAutomator2 available"
                return
            }
            catch {
                Write-Fail "Port $AppiumPort is open but is not a usable Appium+UiAutomator2 server. $($_.Exception.Message)"
            }
        }
        $appium = Resolve-AppiumCommand
        Write-Step "Starting Appium on ${AppiumHost}:${AppiumPort} via $($appium.File)..."
        $owned = Start-OwnedProcess -Name "appium" -FilePath $appium.File -ArgumentList (@($appium.Args) + @("--address", $AppiumHost, "--port", "$AppiumPort")) -CaptureLog

        $deadline = (Get-Date).AddSeconds(45)
        $lastError = ""
        while ((Get-Date) -lt $deadline) {
            if (Test-PortListening $AppiumHost $AppiumPort) {
                try {
                    $body = Get-AppiumStatusBody
                    Assert-AppiumHealthy -StatusBody $body
                    $owned.Ready = $true
                    Write-Ok "Appium /status is Appium; UiAutomator2 available (pid=$($owned.Id))"
                    return
                }
                catch {
                    $lastError = $_.Exception.Message
                }
            }
            Start-Sleep -Seconds 2
        }
        Write-Fail "Appium did not become a healthy Appium+UiAutomator2 server at ${AppiumHost}:${AppiumPort} within 45s. $lastError`n$(Get-OwnedProcessDiagnostics)"
    }
    finally {
        Release-ServiceStartLock -Mutex $serviceLock
    }
}

function Assert-MetroHealthy {
    param(
        [string]$StatusBody,
        [string]$Worktree,
        [switch]$StartedByThisRun
    )
    if (-not (Test-MetroStatusBody $StatusBody)) {
        Write-Fail "Port $MetroPort responded but is not Metro (missing packager-status:running)."
    }
    if (-not $Worktree -or $StartedByThisRun) {
        return
    }
    $proc = Get-ListenProcessOnPort -Port $MetroPort
    $command = $(if ($proc) { [string]$proc.CommandLine } else { "" })
    if (-not (Test-MetroWorktreeCommandLine -CommandLine $command -Worktree $Worktree)) {
        $pidText = $(if ($proc) { $proc.ProcessId } else { "unknown" })
        Write-Fail "Port $MetroPort is Metro but not from worktree '$Worktree' (pid=$pidText). Stop the other bundler or pass the matching -MetroWorktree."
    }
}

function Get-MetroStatusBody {
    $resp = Invoke-HttpGet -Uri "http://127.0.0.1:${MetroPort}/status" -TimeoutSec 5
    if ($resp.StatusCode -lt 200 -or $resp.StatusCode -ge 300) {
        Write-Fail "Metro /status HTTP $($resp.StatusCode)"
    }
    return [string]$resp.Content
}

function Ensure-Metro {
    if (-not $MetroWorktree) {
        Write-Step "Metro: -MetroWorktree not supplied - skip"
        return
    }
    if (-not (Test-Path $MetroWorktree)) {
        Write-Fail "MetroWorktree path does not exist: $MetroWorktree"
    }
    $serviceLock = $null
    try {
        $serviceLock = Acquire-ServiceStartLock -ServiceName "metro-$MetroPort"
        if (Test-PortListening "127.0.0.1" $MetroPort) {
            try {
                $body = Get-MetroStatusBody
                Assert-MetroHealthy -StatusBody $body -Worktree $MetroWorktree
                Write-Ok "Metro already listening for $MetroWorktree"
                return
            }
            catch {
                Write-Fail "Port $MetroPort is open but is not Metro for '$MetroWorktree'. $($_.Exception.Message)"
            }
        }
        Write-Step "Starting Metro (npx react-native start --port $MetroPort) in $MetroWorktree..."
        $npx = Resolve-WinExe "npx"
        if (-not $npx) {
            Write-Fail "npx not found; cannot start Metro."
        }
        $owned = Start-OwnedProcess -Name "metro" -FilePath $npx -ArgumentList @("react-native", "start", "--port", "$MetroPort") -WorkingDirectory $MetroWorktree -CaptureLog

        $deadline = (Get-Date).AddSeconds(60)
        $lastError = ""
        while ((Get-Date) -lt $deadline) {
            if (Test-PortListening "127.0.0.1" $MetroPort) {
                try {
                    $body = Get-MetroStatusBody
                    Assert-MetroHealthy -StatusBody $body -Worktree $MetroWorktree -StartedByThisRun
                    $owned.Ready = $true
                    Write-Ok "Metro identity ok on port $MetroPort (pid=$($owned.Id))"
                    return
                }
                catch {
                    $lastError = $_.Exception.Message
                }
            }
            Start-Sleep -Seconds 2
        }
        Write-Fail "Metro did not become ready on port $MetroPort from $MetroWorktree within 60s. $lastError`n$(Get-OwnedProcessDiagnostics)"
    }
    finally {
        Release-ServiceStartLock -Mutex $serviceLock
    }
}

function Invoke-X86ApkScript {
    if (-not (Test-Path $BuildScript)) {
        Write-Fail "Build script missing: $BuildScript"
    }
    $serial = $script:PinnedSerial
    $isSetup = $script:ActiveWorkflowPlan -and [string]$script:ActiveWorkflowPlan.Profile -eq "Setup"
    $ensureApks = $isSetup -or [bool]$InstallX86Apks
    $buildParams = @{
        FrontendRepo   = $FrontendRepo
        RnzappRepo     = $RnzappRepo
        Jdk11          = $Jdk11
        Jdk17          = $Jdk17
        Target         = "Both"
        EmulatorSerial = $serial
        Install        = [bool]$InstallX86Apks
        SkipNpmCi      = [bool]$SkipNpmCi
        SkipBuild      = $false
        EnsureApks     = $ensureApks
    }
    Write-Step "Calling $BuildScript Target=$($buildParams.Target) Install=$($buildParams.Install) EnsureApks=$($buildParams.EnsureApks) SkipBuild=$($buildParams.SkipBuild) Serial=$serial"
    & $BuildScript @buildParams
    if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) {
        Write-Fail "Build-ZioskX86Apks.ps1 failed with exit $LASTEXITCODE"
    }
}

function Get-DeviceDeveloperSettingsPresence {
    param([string]$Path = $DevSettingsDevicePath)
    $scriptText = "if [ ! -e '$Path' ]; then echo MISSING; elif [ ! -r '$Path' ]; then echo UNREADABLE; else echo EXISTS; fi"
    $out = (Invoke-AdbOutput -AdbArgs @("shell", "sh", "-c", $scriptText) -Context "probe Settings_Developer.xml" -AllowedExitCodes @(0, 1)).Trim()
    if ($out -notmatch '^(MISSING|UNREADABLE|EXISTS)$') {
        Write-Fail "Could not determine Settings_Developer.xml presence (transport/probe failure). Device file preserved. Output: $out"
    }
    return $out
}

function Import-DeveloperSettingsRows {
    param([Parameter(Mandatory = $true)][string]$XmlPath)
    $doc = New-Object System.Xml.XmlDocument
    try {
        $doc.Load($XmlPath)
    }
    catch {
        Write-Fail "Settings_Developer.xml parse failed. Device file preserved. $($_.Exception.Message)"
    }
    if (-not $doc.DocumentElement -or $doc.DocumentElement.Name -ne "SettingPackage") {
        Write-Fail "Settings_Developer.xml parse failed (not a SettingPackage). Device file preserved."
    }
    $rows = New-Object System.Collections.Specialized.OrderedDictionary
    $settings = $doc.SelectNodes("/SettingPackage/Settings/Setting")
    foreach ($s in @($settings)) {
        $nameNode = $s["Name"]
        if (-not $nameNode -or -not $nameNode.InnerText) {
            continue
        }
        $attrs = @()
        $attrParent = $s["Attributes"]
        if ($attrParent) {
            foreach ($a in @($attrParent.SelectNodes("Attribute"))) {
                $attrs += [string]$a.InnerText
            }
        }
        $rows[[string]$nameNode.InnerText] = @{
            Value       = $(if ($s["Value"]) { [string]$s["Value"].InnerText } else { "" })
            DataType    = $(if ($s["DataType"]) { [string]$s["DataType"].InnerText } else { "string" })
            Description = $(if ($s["Description"]) { [string]$s["Description"].InnerText } else { "" })
            Attributes  = $attrs
        }
    }
    return $rows
}

function Set-ForcedDeveloperSetting {
    param(
        [Parameter(Mandatory = $true)]$Rows,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Value,
        [Parameter(Mandatory = $true)][string]$DataType,
        [string]$Description = ""
    )
    if ($Rows.Contains($Name)) {
        $Rows[$Name].Value = $Value
        $Rows[$Name].DataType = $DataType
    }
    else {
        $Rows[$Name] = @{
            Value       = $Value
            DataType    = $DataType
            Description = $Description
            Attributes  = @()
        }
    }
}

function Export-DeveloperSettingsXml {
    param(
        [Parameter(Mandatory = $true)]$Rows,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $ws = New-Object System.Xml.XmlWriterSettings
    $ws.Indent = $true
    $ws.Encoding = New-Object System.Text.UTF8Encoding $false
    $ws.OmitXmlDeclaration = $false
    $writer = [System.Xml.XmlWriter]::Create($Path, $ws)
    try {
        $writer.WriteStartDocument()
        $writer.WriteStartElement("SettingPackage")
        $writer.WriteStartElement("Header")
        $writer.WriteEndElement()
        $writer.WriteStartElement("Settings")
        foreach ($name in $Rows.Keys) {
            $r = $Rows[$name]
            $writer.WriteStartElement("Setting")
            $writer.WriteElementString("Name", [string]$name)
            $writer.WriteElementString("Value", [string]$r.Value)
            $writer.WriteElementString("DataType", [string]$r.DataType)
            $writer.WriteElementString("Description", [string]$r.Description)
            $writer.WriteStartElement("Attributes")
            foreach ($a in @($r.Attributes)) {
                $writer.WriteElementString("Attribute", [string]$a)
            }
            $writer.WriteEndElement()
            $writer.WriteEndElement()
        }
        $writer.WriteEndElement()
        $writer.WriteEndElement()
        $writer.WriteEndDocument()
    }
    finally {
        $writer.Dispose()
    }
}

function Assert-DeveloperSettingsForcedValues {
    param(
        [Parameter(Mandatory = $true)]$Rows,
        [Parameter(Mandatory = $true)][string]$DemoValue,
        [string]$ExpectedPosAddress
    )
    $checks = @(
        @{ Name = "global.RN.orderentry.enabled"; Value = "true" },
        @{ Name = "RN.orderentry.enabled"; Value = "true" },
        @{ Name = "rn.orderentry.enabled"; Value = "true" },
        @{ Name = "Global.DemoMode"; Value = $DemoValue },
        @{ Name = "Global.InactivityTimeout"; Value = "99999" }
    )
    if ($ExpectedPosAddress) {
        $checks += @{ Name = "dev.posaddressoverride"; Value = $ExpectedPosAddress }
    }
    foreach ($check in $checks) {
        if (-not $Rows.Contains($check.Name) -or [string]$Rows[$check.Name].Value -ne $check.Value) {
            Write-Fail "Settings_Developer.xml missing or mismatched forced value $($check.Name)"
        }
    }
}

function Undo-DeveloperSettingsReplace {
    param(
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][string]$StagePath,
        [Parameter(Mandatory = $true)][string]$RunId,
        [bool]$HadPrevious
    )
    try {
        $backupExists = Test-DevicePath -Path $BackupPath -Test "-e"
        if ($HadPrevious -and $backupExists) {
            Move-ZioskDevicePath -Source $BackupPath -Destination $DevSettingsDevicePath
            return "restored previous Settings_Developer.xml"
        }
        if (-not $HadPrevious -and (Test-DevicePath -Path $DevSettingsDevicePath -Test "-e")) {
            Move-ZioskDevicePath -Source $DevSettingsDevicePath -Destination $StagePath
            if (Test-DevicePath -Path $StagePath -Test "-e") {
                Remove-ZioskRunScopedDevicePath -Path $StagePath -RunId $RunId
            }
            return "removed failed first-create Settings_Developer.xml"
        }
        return "no previous file to restore"
    }
    catch {
        return "FAILED ($($_.Exception.Message))"
    }
}

function Push-DevSettingsIfRequested {
    if (-not $PushDevSettings) {
        Write-Step "Dev settings: -PushDevSettings not set - skip"
        return
    }

    Write-Step "Merging Settings_Developer.xml onto $DevSettingsDevicePath..."
    $runId = New-ZioskRunId
    $hostTemp = Join-Path $env:LOCALAPPDATA "Temp"
    if (-not [System.IO.Directory]::Exists($hostTemp)) {
        [void][System.IO.Directory]::CreateDirectory($hostTemp)
    }
    $tmpRoot = Join-Path $hostTemp "ziosk-devsettings-$runId"
    $deviceStage = "/data/ziosk/Settings_Developer.xml.stage.$runId"
    $deviceBackup = "/data/ziosk/Settings_Developer.xml.bak.$runId"
    $replaced = $false
    $hadPrevious = $false
    $tmpRoot = (New-Item -ItemType Directory -Force -Path $tmpRoot).FullName
    try {
        $pullPath = Join-Path $tmpRoot "pull.xml"
        $genPath = Join-Path $tmpRoot "generated.xml"
        $readbackPath = Join-Path $tmpRoot "readback.xml"
        $verifyPath = Join-Path $tmpRoot "verify.xml"

        $presence = Get-DeviceDeveloperSettingsPresence
        if ($presence -eq "UNREADABLE") {
            Write-Fail "Settings_Developer.xml is unreadable (permission). Device file preserved."
        }
        $rows = New-Object System.Collections.Specialized.OrderedDictionary
        if ($presence -eq "EXISTS") {
            $pull = Invoke-AdbAdapter -AdbArgs @("pull", $DevSettingsDevicePath, $pullPath) -Context "pull Settings_Developer.xml" -AllowedExitCodes @(0, 1)
            if ($pull.ExitCode -ne 0) {
                Write-Fail "pull Settings_Developer.xml failed (transport). Device file preserved. Output: $($pull.Output)"
            }
            if (-not (Test-Path -LiteralPath $pullPath) -or ((Get-Item -LiteralPath $pullPath).Length -le 0)) {
                Write-Fail "pull Settings_Developer.xml produced no local file (transport). Device file preserved."
            }
            $rows = Import-DeveloperSettingsRows -XmlPath $pullPath
        }

        $demoValue = if ($DemoMode) { "true" } else { "false" }
        Set-ForcedDeveloperSetting $rows "global.RN.orderentry.enabled" "true" "boolean" "DUI RN.orderentry.enabled"
        Set-ForcedDeveloperSetting $rows "RN.orderentry.enabled" "true" "boolean" "DUI lookup key without global. prefix"
        Set-ForcedDeveloperSetting $rows "rn.orderentry.enabled" "true" "boolean" "Legacy short name"
        Set-ForcedDeveloperSetting $rows "Global.DemoMode" $demoValue "bool" "Dining default false. Pass -DemoMode to enable."
        Set-ForcedDeveloperSetting $rows "Global.InactivityTimeout" "99999" "int" "Automation inactivity timeout"
        $expectedPos = $null
        if ($PosAddress) {
            Set-ForcedDeveloperSetting $rows "dev.posaddressoverride" $PosAddress "string" "Override posagent address."
            $expectedPos = $PosAddress
        }
        elseif (-not $rows.Contains("dev.posaddressoverride")) {
            Set-ForcedDeveloperSetting $rows "dev.posaddressoverride" "192.168.17.21:7720" "string" "Override posagent address."
            $expectedPos = "192.168.17.21:7720"
        }
        else {
            $expectedPos = [string]$rows["dev.posaddressoverride"].Value
        }
        if (-not $rows.Contains("global.table")) {
            Set-ForcedDeveloperSetting $rows "global.table" "27" "int" "Table number"
            $rows["global.table"].Attributes = @("SharedMemory", "Preserve")
        }
        if (-not $rows.Contains("global.loglevel")) {
            Set-ForcedDeveloperSetting $rows "global.loglevel" "0" "int" "Log level"
        }

        Export-DeveloperSettingsXml -Rows $rows -Path $genPath
        $localCheck = Import-DeveloperSettingsRows -XmlPath $genPath
        Assert-DeveloperSettingsForcedValues -Rows $localCheck -DemoValue $demoValue -ExpectedPosAddress $expectedPos

        Invoke-AdbAdapter -AdbArgs @("shell", "mkdir", "-p", "/data/ziosk") -Context "mkdir /data/ziosk" | Out-Null
        Invoke-AdbAdapter -AdbArgs @("push", $genPath, $deviceStage) -Context "push staged Settings_Developer.xml" | Out-Null
        $readback = Invoke-AdbAdapter -AdbArgs @("pull", $deviceStage, $readbackPath) -Context "readback staged Settings_Developer.xml" -AllowedExitCodes @(0, 1)
        if ($readback.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $readbackPath)) {
            Write-Fail "Staged Settings_Developer.xml readback failed. Live file preserved. Output: $($readback.Output)"
        }
        $stagedRows = Import-DeveloperSettingsRows -XmlPath $readbackPath
        try {
            Assert-DeveloperSettingsForcedValues -Rows $stagedRows -DemoValue $demoValue -ExpectedPosAddress $expectedPos
        }
        catch {
            if (Test-DevicePath -Path $deviceStage -Test "-e") {
                Remove-ZioskRunScopedDevicePath -Path $deviceStage -RunId $runId
            }
            Write-Fail "Staged Settings_Developer.xml readback mismatch. Live file preserved. $($_.Exception.Message)"
        }

        $hadPrevious = ($presence -eq "EXISTS")
        if ($hadPrevious) {
            Move-ZioskDevicePath -Source $DevSettingsDevicePath -Destination $deviceBackup
        }
        Move-ZioskDevicePath -Source $deviceStage -Destination $DevSettingsDevicePath
        $replaced = $true

        $post = Invoke-AdbAdapter -AdbArgs @("pull", $DevSettingsDevicePath, $verifyPath) -Context "verify live Settings_Developer.xml" -AllowedExitCodes @(0, 1)
        if ($post.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $verifyPath)) {
            Write-Fail "post-replace pull of Settings_Developer.xml failed"
        }
        $liveRows = Import-DeveloperSettingsRows -XmlPath $verifyPath
        Assert-DeveloperSettingsForcedValues -Rows $liveRows -DemoValue $demoValue -ExpectedPosAddress $expectedPos

        if ($hadPrevious) {
            Remove-ZioskRunScopedDevicePath -Path $deviceBackup -RunId $runId
        }
        Write-Ok "Pushed $DevSettingsDevicePath (DemoMode=$demoValue, global.RN.orderentry.enabled=true). Manual zapp restart required."
    }
    catch {
        $orig = $_.Exception.Message
        if ($replaced) {
            $rb = Undo-DeveloperSettingsReplace -BackupPath $deviceBackup -StagePath $deviceStage -RunId $runId -HadPrevious $hadPrevious
            Write-Fail "Settings_Developer.xml replace failed: $orig Rollback: $rb."
        }
        else {
            try {
                if (Test-DevicePath -Path $deviceStage -Test "-e") {
                    Remove-ZioskRunScopedDevicePath -Path $deviceStage -RunId $runId
                }
            }
            catch { }
            Write-Fail $orig
        }
    }
    finally {
        try {
            if ($tmpRoot -and [System.IO.Directory]::Exists($tmpRoot)) {
                [System.IO.Directory]::Delete($tmpRoot, $true)
            }
        }
        catch { }
    }
}

function Show-VerificationSummary {
    Write-Host ""
    Write-Host "======== Verification summary ========" -ForegroundColor Yellow

    $devices = Get-AdbDevicesOutput
    $emuLine = ($devices -split "`r?`n" | Where-Object { $_ -match "^$([regex]::Escape($script:PinnedSerial))\s+" } | Select-Object -First 1)
    if ($emuLine) {
        Write-Host "Device: $emuLine"
    }
    else {
        Write-Host "Device: (missing $($script:PinnedSerial))"
    }
    Write-Host "Pinned: serial=$($script:PinnedSerial) transport_id=$($script:PinnedTransportId) avd=$($script:PinnedAvdName)"

    $a11y = "(unavailable)"
    $inode = "(unavailable)"
    if (Test-EmulatorPresent) {
        $a11y = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "debug.ziosk.a11y") -Context "summary getprop a11y" -AllowedExitCodes @(0, 1)).Trim()
        $inode = (Get-ZioskFollowedRootsIdentity).Detail
    }
    Write-Host "debug.ziosk.a11y: $a11y"
    Write-Host "content inodes /data/ziosk + /sdcard/ziosk:`n$inode"

    $appiumStatus = "(not reachable)"
    try {
        $body = Get-AppiumStatusBody
        if (Test-AppiumStatusBody $body) {
            $appiumStatus = "Appium identity ok"
        }
        else {
            $appiumStatus = "HTTP reached but not Appium"
        }
    }
    catch {
        $appiumStatus = "error: $($_.Exception.Message)"
    }
    Write-Host "Appium /status: $appiumStatus"

    $metroState = "not listening"
    if (Test-PortListening "127.0.0.1" $MetroPort) {
        try {
            $metroBody = Get-MetroStatusBody
            $metroState = $(if (Test-MetroStatusBody $metroBody) { "Metro identity ok" } else { "LISTENING but not Metro" })
        }
        catch {
            $metroState = "LISTENING but /status failed"
        }
    }
    Write-Host "Metro port ${MetroPort}: $metroState"

    foreach ($entry in @($script:OwnedProcesses)) {
        Write-Host ("Started {0}: pid={1} ready={2} stdout={3}" -f $entry.Name, $entry.Id, $entry.Ready, $entry.StdOutLog)
    }

    Write-Host ""
    Write-Host "REMINDER: StartZapp launches zapp if stopped. If zapp is already running, invoke -Profile StartZapp to approve one force-stop of com.ttm.zapp." -ForegroundColor Magenta
    Write-Host "REMINDER: Never force-stop, restart, install, or uninstall com.ttm.rnzapp." -ForegroundColor Magenta
    if ($PushDevSettings) {
        Write-Host "REMINDER: Settings_Developer.xml changes need a user-approved zapp restart." -ForegroundColor Magenta
    }
    if ($InstallX86Apks) {
        Write-Host "REMINDER: After APK install, if zapp is already running, approve -Profile StartZapp so DUI re-enumerates packages." -ForegroundColor Magenta
    }
    Write-Host "Cold boot: re-run -Profile Boot or -Profile Setup -DepotEntry <entry> (nohup + setenforce 0 + content bind). Rebuild not required." -ForegroundColor Magenta
    Write-Host "======================================" -ForegroundColor Yellow
}

function Get-ForegroundActivityLine {
    $dump = Invoke-AdbOutput -AdbArgs @("shell", "dumpsys activity activities") -Context "dumpsys activity activities"
    $line = ($dump -split "`r?`n" | Where-Object { $_ -match "mResumedActivity[:=]|mCurrentFocus[:=]|mFocusedApp[:=]" } | Select-Object -First 3) -join "`n"
    return $line
}

function Test-ForegroundZActivity([string]$Line) {
    return ($Line -match "mResumedActivity[:=].*com\.ttm\.zapp/\.ZActivity" -or $Line -match "mCurrentFocus[:=].*com\.ttm\.zapp/\.ZActivity" -or $Line -match "mFocusedApp[:=].*com\.ttm\.zapp/\.ZActivity")
}

function Get-LogcatSinceMark {
    return (Invoke-AdbOutput -AdbArgs @("logcat", "-d", "-v", "time", "-t", "800") -Context "logcat -d -t 800")
}

function New-ZioskWorkflowRequestFromScript {
    return New-ZioskWorkflowRequest `
        -Profile $Profile `
        -PlanOnly:$PlanOnly `
        -DepotEntry $DepotEntry `
        -MetroWorktree $MetroWorktree `
        -PushDevSettings:$PushDevSettings `
        -DemoMode:$DemoMode `
        -BuildX86Apks:$BuildX86Apks `
        -InstallX86Apks:$InstallX86Apks `
        -RestartZapp:$RestartZapp `
        -BeginRnLaunchProof:$BeginRnLaunchProof `
        -CompleteRnLaunchProof:$CompleteRnLaunchProof `
        -RnLaunchProofToken $RnLaunchProofToken `
        -RnLaunchZtesterReceipt $RnLaunchZtesterReceipt `
        -ManualRnLaunchWait:$ManualRnLaunchWait `
        -RequireRnLaunch:$RequireRnLaunch `
        -PosAddress $PosAddress `
        -AppiumCmd $AppiumCmd
}

function Apply-ZioskWorkflowEffectiveSwitches {
    param([Parameter(Mandatory = $true)]$Plan)
    $script:DepotEntry = [string]$Plan.Effective.DepotEntry
    $DepotEntry = [string]$Plan.Effective.DepotEntry
    $script:PushDevSettings = [bool]$Plan.Effective.PushDevSettings
    $PushDevSettings = [bool]$Plan.Effective.PushDevSettings
    $script:DemoMode = [bool]$Plan.Effective.DemoMode
    $DemoMode = [bool]$Plan.Effective.DemoMode
    $script:BuildX86Apks = [bool]$Plan.Effective.BuildX86Apks
    $BuildX86Apks = [bool]$Plan.Effective.BuildX86Apks
    $script:InstallX86Apks = [bool]$Plan.Effective.InstallX86Apks
    $InstallX86Apks = [bool]$Plan.Effective.InstallX86Apks
    $script:BeginRnLaunchProof = [bool]$Plan.Effective.BeginRnLaunchProof
    $BeginRnLaunchProof = [bool]$Plan.Effective.BeginRnLaunchProof
    $script:CompleteRnLaunchProof = [bool]$Plan.Effective.CompleteRnLaunchProof
    $CompleteRnLaunchProof = [bool]$Plan.Effective.CompleteRnLaunchProof
    $script:ManualRnLaunchWait = [bool]$Plan.Effective.ManualRnLaunchWait
    $ManualRnLaunchWait = [bool]$Plan.Effective.ManualRnLaunchWait
    $script:RestartZapp = [bool]$Plan.Effective.RestartZapp
    $RestartZapp = [bool]$Plan.Effective.RestartZapp
}

function Write-ZioskWorkflowPlan {
    param([Parameter(Mandatory = $true)]$Plan)
    $script:LastWorkflowPlan = $Plan
    $map = ConvertTo-ZioskWorkflowPlanMap -Plan $Plan
    $json = ConvertTo-ZioskWorkflowPlanJson -Plan $Plan
    Write-ZioskWorkflowMachineBlock -Title "Workflow plan" -Map $map -Json $json
}

function Write-ZioskWorkflowResult {
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string]$TerminalState,
        [string[]]$Verification = @()
    )
    $effects = @($Plan.Effects)
    $map = ConvertTo-ZioskWorkflowResultMap -Plan $Plan -TerminalState $TerminalState -EffectsApplied $effects -Verification $Verification
    $script:LastWorkflowResult = [pscustomobject]@{
        Schema         = $map.SCHEMA
        Profile        = $map.PROFILE
        TerminalState  = $map.TERMINAL_STATE
        EffectsApplied = $effects
        Verification   = @($Verification)
        ReadyMeaning   = $map.READY_MEANING
        RestartRequired = ($map.RESTART_REQUIRED -eq "true")
    }
    Write-ZioskWorkflowMachineBlock -Title "Workflow result" -Map $map
    Write-Ok ("Profile {0} reached {1}." -f $Plan.Profile, $TerminalState)
}

function Invoke-ZioskWorkflowNamedStep {
    param([Parameter(Mandatory = $true)][string]$Name)
    switch ($Name) {
        "Start-AvdIfNeeded" { Start-AvdIfNeeded }
        "Wait-BootCompleted" { Wait-BootCompleted }
        "Assert-AvdName" { Assert-AvdName }
        "Ensure-NohupAndSelinux" { Ensure-NohupAndSelinux }
        "Invoke-EmulatorBoot" { Invoke-EmulatorBoot }
        "Push-DepotEntryIfRequested" { Push-DepotEntryIfRequested }
        "Ensure-ContentBindMount" { Ensure-ContentBindMount }
        "Invoke-X86ApkScript" { Invoke-X86ApkScript }
        "Ensure-A11yProp" { Ensure-A11yProp }
        "Ensure-Appium" { Ensure-Appium }
        "Ensure-Metro" { Ensure-Metro }
        "Push-DevSettingsIfRequested" { Push-DevSettingsIfRequested }
        "Grant-RnzappStoragePermissions" { Grant-RnzappStoragePermissions }
        "Restart-ZappIfRequested" { Restart-ZappIfRequested }
        "Invoke-StartZapp" { Invoke-StartZapp }
        "Assert-RunningAvdForProof" { Assert-RunningAvdForProof }
        "Assert-RunningAvdForVerify" { Assert-RunningAvdForVerify }
        "Assert-RunningAvdForRestart" { Assert-RunningAvdForRestart }
        "Assert-RunningAvdForStartZapp" { Assert-RunningAvdForStartZapp }
        "Start-RnLaunchProof" { Start-RnLaunchProof | Out-Null }
        "Complete-RnLaunchProof" { Complete-RnLaunchProof -Token $RnLaunchProofToken -ReceiptJson $RnLaunchZtesterReceipt }
        "Invoke-ManualRnLaunchWait" { Invoke-ManualRnLaunchWait }
        "Assert-DiningPackagesPresentReadOnly" { Assert-DiningPackagesPresentReadOnly }
        "Assert-RnzappStorageGranted" { Assert-RnzappStorageGranted }
        "Assert-RnzappLegacyStorageAllowed" { Assert-RnzappLegacyStorageAllowed }
        "Assert-ZActivityForegroundReadOnly" { Assert-ZActivityForegroundReadOnly }
        "Assert-TripleContentRoot" { Assert-TripleContentRoot -RequireContent }
        "Assert-DiningSettingsReadOnly" { Assert-DiningSettingsReadOnly }
        "Assert-DiningReady" { Assert-DiningReady }
        "Assert-BootstrapReadOnly" { Assert-BootstrapReadOnly }
        "Assert-BootReadOnly" { Assert-BootReadOnly }
        "Assert-SetupReadOnly" { Assert-SetupReadOnly }
        "Assert-BuildHostOnly" { Assert-BuildHostOnly }
        "Assert-InstallPackagesReadOnly" { Assert-InstallPackagesReadOnly }
        "Assert-ZioskEnvironmentReadOnly" { Assert-ZioskEnvironmentReadOnly }
        default { Write-Fail "Unknown workflow step '$Name'." }
    }
}

function Invoke-ZioskWorkflowApply {
    param([Parameter(Mandatory = $true)]$Plan)
    $script:WorkflowApplyLog = New-Object System.Collections.Generic.List[string]
    foreach ($step in @($Plan.ApplySteps)) {
        $script:WorkflowApplyLog.Add($step) | Out-Null
        Invoke-ZioskWorkflowNamedStep -Name $step
    }
}

function Invoke-ZioskWorkflowVerify {
    param([Parameter(Mandatory = $true)]$Plan)
    $script:WorkflowVerifyLog = New-Object System.Collections.Generic.List[string]
    $script:LastBootstrapVerifyFacts = [ordered]@{}
    foreach ($step in @($Plan.VerifySteps)) {
        $script:WorkflowVerifyLog.Add($step) | Out-Null
        Invoke-ZioskWorkflowNamedStep -Name $step
    }
}

function Get-ZioskPackagePathReadOnly {
    param([Parameter(Mandatory = $true)][string]$PackageName)
    return (Invoke-AdbOutput -AdbArgs @("shell", "pm path $PackageName") -Context "pm path $PackageName" -AllowedExitCodes @(0, 1))
}

function Assert-DiningPackagesPresentReadOnly {
    Write-Step "Read-only package presence (no permission grants, no install)"
    $zappPkg = Get-ZioskPackagePathReadOnly -PackageName "com.ttm.zapp"
    $rnPkg = Get-ZioskPackagePathReadOnly -PackageName "com.ttm.rnzapp"
    if ($zappPkg -notmatch "package:") {
        Write-Fail "com.ttm.zapp is not installed. Run -Profile Build then -Profile Install, or -Profile Setup -DepotEntry <entry>. pm: $zappPkg"
    }
    if ($rnPkg -notmatch "package:") {
        Write-Fail "com.ttm.rnzapp is not installed. Run -Profile Build then -Profile Install, or -Profile Setup -DepotEntry <entry>. pm: $rnPkg"
    }
    Write-Ok "com.ttm.zapp and com.ttm.rnzapp are installed (read-only pm path)"
    Write-ZioskVerifyFact -Name "package_zapp" -Value "present"
    Write-ZioskVerifyFact -Name "package_rnzapp" -Value "present"
}

function Test-ZioskExactBooleanSetting {
    param(
        [string]$Value,
        [bool]$Expected
    )
    if ($Expected) {
        return [bool]($Value -eq "true" -or $Value -eq "True" -or $Value -eq "TRUE")
    }
    return [bool]($Value -eq "false" -or $Value -eq "False" -or $Value -eq "FALSE")
}

function Assert-DiningSettingsReadOnly {
    $dev = Invoke-AdbOutput -AdbArgs @("shell", "cat /data/ziosk/Settings_Developer.xml") -Context "cat Settings_Developer.xml" -AllowedExitCodes @(0, 1)
    $wantDemo = $false
    if ($script:ActiveWorkflowPlan -and $script:ActiveWorkflowPlan.Profile -eq "Demo") {
        $wantDemo = $true
    }
    elseif ($script:ActiveWorkflowPlan -and $script:ActiveWorkflowPlan.Effective -and $null -ne $script:ActiveWorkflowPlan.Effective.DemoMode) {
        $wantDemo = [bool]$script:ActiveWorkflowPlan.Effective.DemoMode
    }
    $oe = Get-DeveloperSettingExactValueFromXml -XmlText $dev -Name "global.RN.orderentry.enabled"
    if ($oe.Malformed) {
        Write-Fail "Settings_Developer.xml is malformed; dining verify requires exact XML for global.RN.orderentry.enabled."
    }
    if ($oe.Missing -or $null -eq $oe.Value) {
        Write-Fail "Settings_Developer.xml missing global.RN.orderentry.enabled"
    }
    if (-not (Test-ZioskExactBooleanSetting -Value $oe.Value -Expected $true)) {
        Write-Fail "global.RN.orderentry.enabled must be true. Observed '$($oe.Value)'."
    }
    $demo = Get-DeveloperSettingExactValueFromXml -XmlText $dev -Name "Global.DemoMode"
    if ($demo.Malformed) {
        Write-Fail "Settings_Developer.xml is malformed; dining verify requires exact XML for Global.DemoMode."
    }
    if ($demo.Missing -or $null -eq $demo.Value) {
        Write-Fail "Settings_Developer.xml missing Global.DemoMode"
    }
    if (-not (Test-ZioskExactBooleanSetting -Value $demo.Value -Expected $wantDemo)) {
        $needed = $(if ($wantDemo) { "true" } else { "false" })
        Write-Fail "Global.DemoMode must be $needed for the active profile. Observed '$($demo.Value)'."
    }
    Write-Ok "Dining developer settings match the active profile (exact XML, read-only)"
    Write-ZioskVerifyFact -Name "settings" -Value "ok"
}

function Write-ZioskVerifyFact {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Value
    )
    if (-not $script:LastBootstrapVerifyFacts) {
        $script:LastBootstrapVerifyFacts = [ordered]@{}
    }
    $script:LastBootstrapVerifyFacts[$Name] = $Value
    Write-Host ("VERIFY_FACT {0}={1}" -f $Name, $Value)
}

function Assert-BootstrapInvariantsReadOnly {
    Write-Step "Read-only bootstrap invariants (no grants, mounts, settings, or process starts)"
    $script:LastBootstrapVerifyFacts = [ordered]@{}
    if (-not $script:PinnedSerial) {
        Write-Fail "Bootstrap/VerifyEnvironment requires a pinned emulator serial."
    }
    Assert-PinnedTargetStillValid
    Assert-AvdName
    Write-ZioskVerifyFact -Name "identity" -Value "ok"
    $boot = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "sys.boot_completed") -Context "getprop sys.boot_completed" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "boot_completed" -Value $boot
    if ($boot -ne "1") {
        Write-Fail "Expected sys.boot_completed=1, got '$boot'. Read-only; this path never waits for boot."
    }
    $uid = (Invoke-AdbOutput -AdbArgs @("shell", "id", "-u") -Context "id -u" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "root" -Value $uid
    if ($uid -ne "0") {
        Write-Fail "Expected root uid=0, got '$uid'. Read-only; this path never runs adb root."
    }
    $nohup = Invoke-AdbOutput -AdbArgs @("shell", "/system/xbin/nohup echo OK") -Context "nohup probe" -AllowedExitCodes @(0, 1, 127)
    $nohupOk = ($nohup -match "OK")
    Write-ZioskVerifyFact -Name "nohup" -Value $(if ($nohupOk) { "ok" } else { "missing" })
    if (-not $nohupOk) {
        Write-Fail "nohup is not working (/system/xbin/nohup echo OK). Read-only; this path never bind-mounts nohup. Output: $nohup"
    }
    $enforce = (Invoke-AdbOutput -AdbArgs @("shell", "getenforce") -Context "getenforce" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "selinux" -Value $enforce
    if ($enforce -notmatch "^(Permissive|Disabled)$") {
        Write-Fail "SELinux must be Permissive (plugin requires a permissive policy). Observed '$enforce'. Read-only; this path never changes SELinux."
    }
    Assert-TripleContentRoot
    Write-ZioskVerifyFact -Name "bind_unified" -Value "ok"
    $a11y = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "debug.ziosk.a11y") -Context "getprop debug.ziosk.a11y" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "a11y" -Value $a11y
    if ($a11y -ne "1") {
        Write-Fail "Expected debug.ziosk.a11y=1, got '$a11y'. Read-only; this path never setprop."
    }
    $body = Get-AppiumStatusBody
    if (-not (Test-AppiumStatusBody $body)) {
        Write-ZioskVerifyFact -Name "appium" -Value "not_appium"
        Write-Fail "Appium /status is not a recognized Appium identity. Read-only; this path never starts Appium."
    }
    Write-ZioskVerifyFact -Name "appium" -Value "ok"
    if (-not (Test-UiAutomator2DriverAvailable -StatusBody $body)) {
        Write-ZioskVerifyFact -Name "uiautomator2" -Value "missing"
        Write-Fail "Appium is up but UiAutomator2 is not available. Read-only; this path never installs or starts a driver."
    }
    Write-ZioskVerifyFact -Name "uiautomator2" -Value "ok"
    Write-Ok "Bootstrap invariants are observable (identity/boot/root/nohup/SELinux/bind/a11y/Appium+UiAutomator2)"
}

function Assert-BootstrapReadOnly {
    Write-Step "Bootstrap read-only checks (no grants, no settings writes, no content push)"
    Assert-BootstrapInvariantsReadOnly
}

function Assert-ZActivityForegroundReadOnly {
    Write-Step "StartZapp read-only ZActivity check (no grants, no content, no Appium start)"
    $focus = Get-ForegroundActivityLine
    if (-not (Test-ForegroundZActivity $focus)) {
        Write-Fail "Foreground is not com.ttm.zapp/.ZActivity. Focus:`n$focus"
    }
    Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity (read-only)"
    Write-ZioskVerifyFact -Name "foreground" -Value "zactivity"
}

function Assert-BuildHostOnly {
    if ($script:PinnedSerial) {
        Write-Fail "Build profile must not pin or use an emulator serial."
    }
    if ($script:WorkflowApplyLog -and ($script:WorkflowApplyLog -contains "Start-AvdIfNeeded")) {
        Write-Fail "Build profile must not start or reuse an AVD."
    }
    Write-Ok "Build profile stayed on the host (no AVD/Appium/content/settings)"
    Write-ZioskVerifyFact -Name "host_only" -Value "ok"
}

function Assert-InstallPackagesReadOnly {
    Assert-DiningPackagesPresentReadOnly
}

function Assert-RunningAvdAlreadyBooted {
    param([Parameter(Mandatory = $true)][string]$Caller)
    Write-Step "${Caller}: resolving already-running AVD '$AvdName' (never launches, never grants)"
    $rows = Get-AdbDeviceRows
    $offline = @($rows | Where-Object { $_.IsEmulator -and $_.State -eq "offline" })
    $matches = Find-AvdSerialMatches -TargetAvdName $AvdName
    $target = Resolve-AvdTargetFromMatches -Matches $matches -TargetAvdName $AvdName -RequestedSerial $EmulatorSerial
    if (-not $target) {
        $offlineText = ""
        if ($offline.Count -gt 0) {
            $offlineText = " Offline emulator serial(s): " + (($offline | ForEach-Object { "$($_.Serial) state=$($_.State)" }) -join "; ") + "."
        }
        Write-Fail ("{0}: AVD '{1}' is not running as an online emulator-*. Read-only; this path never launches an AVD.{2} Candidates: {3}" -f $Caller, $AvdName, $offlineText, (Format-AvdCandidateList $matches))
    }
    Set-PinnedAvdTarget -Target $target
    Write-Ok "$Caller pinned $($script:PinnedSerial) transport_id=$($script:PinnedTransportId) as AVD '$AvdName'"
    Assert-NotZ600
    Assert-AvdName
    $boot = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "sys.boot_completed") -Context "getprop sys.boot_completed" -AllowedExitCodes @(0, 1)).Trim()
    if ($boot -ne "1") {
        Write-Fail ("{0}: AVD '{1}' on {2} is not booted (sys.boot_completed='{3}'). Read-only; this path never waits for boot or launches an AVD." -f $Caller, $AvdName, $script:PinnedSerial, $boot)
    }
    Write-Ok "$Caller sys.boot_completed=1 on $($script:PinnedSerial)"
    Assert-PinnedTargetStillValid
}

function Assert-RunningAvdForVerify {
    Assert-RunningAvdAlreadyBooted -Caller "VerifyEnvironment"
}

function Assert-RunningAvdForRestart {
    Assert-RunningAvdAlreadyBooted -Caller "StartZapp"
}

function Assert-RunningAvdForStartZapp {
    Assert-RunningAvdAlreadyBooted -Caller "StartZapp"
}

function Assert-EmulatorUsableReadOnly {
    Write-Step "Read-only usable-emulator checks (no grants, mounts, settings, or process starts)"
    if (-not $script:LastBootstrapVerifyFacts) {
        $script:LastBootstrapVerifyFacts = [ordered]@{}
    }
    if (-not $script:PinnedSerial) {
        Write-Fail "Boot/VerifyEnvironment requires a pinned emulator serial."
    }
    Assert-PinnedTargetStillValid
    Assert-AvdName
    Write-ZioskVerifyFact -Name "identity" -Value "ok"
    $boot = (Invoke-AdbOutput -AdbArgs @("shell", "getprop", "sys.boot_completed") -Context "getprop sys.boot_completed" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "boot_completed" -Value $boot
    if ($boot -ne "1") {
        Write-Fail "Expected sys.boot_completed=1, got '$boot'. Read-only; this path never waits for boot."
    }
    $uid = (Invoke-AdbOutput -AdbArgs @("shell", "id", "-u") -Context "id -u" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "root" -Value $uid
    if ($uid -ne "0") {
        Write-Fail "Expected root uid=0, got '$uid'. Read-only; this path never runs adb root."
    }
    $nohup = Invoke-AdbOutput -AdbArgs @("shell", "/system/xbin/nohup echo OK") -Context "nohup probe" -AllowedExitCodes @(0, 1, 127)
    $nohupOk = ($nohup -match "OK")
    Write-ZioskVerifyFact -Name "nohup" -Value $(if ($nohupOk) { "ok" } else { "missing" })
    if (-not $nohupOk) {
        Write-Fail "nohup is not working (/system/xbin/nohup echo OK). Read-only; this path never bind-mounts nohup. Output: $nohup"
    }
    $enforce = (Invoke-AdbOutput -AdbArgs @("shell", "getenforce") -Context "getenforce" -AllowedExitCodes @(0, 1)).Trim()
    Write-ZioskVerifyFact -Name "selinux" -Value $enforce
    if ($enforce -notmatch "^(Permissive|Disabled)$") {
        Write-Fail "SELinux must be Permissive (plugin requires a permissive policy). Observed '$enforce'. Read-only; this path never changes SELinux."
    }
    Assert-TripleContentRoot
    Write-ZioskVerifyFact -Name "bind_unified" -Value "ok"
}

function Assert-BootReadOnly {
    Write-Step "Boot read-only checks (no grants, no settings writes, no content push, no Appium)"
    $script:LastBootstrapVerifyFacts = [ordered]@{}
    Assert-EmulatorUsableReadOnly
    Write-Ok "Boot invariants are observable (identity/boot/root/nohup/SELinux/bind)"
}

function Assert-SetupReadOnly {
    Write-Step "Setup verify: packages, unified content roots, and ZActivity when start completed"
    Assert-DiningPackagesPresentReadOnly
    Assert-TripleContentRoot -RequireContent
    if ($script:ZappRestartStillRequired) {
        Write-ZioskVerifyFact -Name "foreground" -Value "restart_required"
        Write-Ok "Packages and content roots verified; ZActivity deferred until approved -Profile StartZapp"
        return
    }
    Assert-ZActivityForegroundReadOnly
}

function Assert-ZioskEnvironmentReadOnly {
    Write-Step "Read-only environment baseline (no grants, no settings, no content, no process starts)"
    Assert-BootstrapInvariantsReadOnly
    $zappPkg = Get-ZioskPackagePathReadOnly -PackageName "com.ttm.zapp"
    $rnPkg = Get-ZioskPackagePathReadOnly -PackageName "com.ttm.rnzapp"
    $zappPresent = ($zappPkg -match "package:")
    $rnPresent = ($rnPkg -match "package:")
    Write-ZioskVerifyFact -Name "package_zapp" -Value $(if ($zappPresent) { "present" } else { "absent" })
    Write-ZioskVerifyFact -Name "package_rnzapp" -Value $(if ($rnPresent) { "present" } else { "absent" })
    Write-Host "zapp installed: $zappPresent (observation only; Boot/Setup do not require Appium)"
    Write-Host "rnzapp installed: $rnPresent (observation only; Boot/Setup do not require Appium)"
    Write-Ok "Read-only environment baseline passed"
}

function Get-ZioskWorkflowVerificationFactNames {
    param([Parameter(Mandatory = $true)]$Plan)
    switch ([string]$Plan.Profile) {
        "Setup" {
            return @("package_zapp", "package_rnzapp", "bind_unified", "foreground")
        }
        "Boot" {
            return @("identity", "boot_completed", "root", "nohup", "selinux", "bind_unified")
        }
        "LoadContent" {
            return @("bind_unified")
        }
        "Build" {
            return @("host_only")
        }
        "Install" {
            return @("package_zapp", "package_rnzapp")
        }
        "StartZapp" {
            return @("foreground")
        }
        "VerifyEnvironment" {
            return @("identity", "boot_completed", "root", "nohup", "selinux", "bind_unified", "a11y", "appium", "uiautomator2", "package_zapp", "package_rnzapp")
        }
        default {
            return @()
        }
    }
}

function Get-ZioskWorkflowVerificationSummary {
    param([Parameter(Mandatory = $true)]$Plan)
    $items = New-Object System.Collections.Generic.List[string]
    $facts = $script:LastBootstrapVerifyFacts
    if ($facts -and $facts.Count -gt 0) {
        foreach ($key in $facts.Keys) {
            $items.Add(("{0}={1}" -f $key, $facts[$key])) | Out-Null
        }
    }
    else {
        foreach ($name in Get-ZioskWorkflowVerificationFactNames -Plan $Plan) {
            $items.Add($name) | Out-Null
        }
    }
    if ($Plan.Profile -eq "Setup") {
        if ($script:ZappRestartStillRequired) {
            $items.Add("restart_still_required") | Out-Null
        }
    }
    elseif ($Plan.RestartRequired) {
        $items.Add("restart_still_required") | Out-Null
    }
    $items.Add("not_generic_test_env_ready") | Out-Null
    return @($items)
}

function Assert-RnLaunchSwitchContract {
    if ($RequireRnLaunch) {
        Write-Fail @"
-RequireRnLaunch is not a valid RN proof. The old 90s human-tap wait is not deterministic and is no longer accepted.

Use the two-phase proof:
  1. Start-ZioskTestEnv.ps1 -BeginRnLaunchProof
  2. ztester semantic observe/click on the live-hierarchy control expected to invoke rnzapp (not coordinates)
  3. Start-ZioskTestEnv.ps1 -CompleteRnLaunchProof -RnLaunchProofToken <token>

Optional human-only diagnostic (not automated proof): -ManualRnLaunchWait
"@
    }
    if ($BeginRnLaunchProof -and $CompleteRnLaunchProof) {
        Write-Fail "Cannot combine -BeginRnLaunchProof and -CompleteRnLaunchProof."
    }
    if ($ManualRnLaunchWait -and ($BeginRnLaunchProof -or $CompleteRnLaunchProof)) {
        Write-Fail "Cannot combine -ManualRnLaunchWait with the two-phase proof switches."
    }
    if ($CompleteRnLaunchProof -and [string]::IsNullOrWhiteSpace($RnLaunchProofToken)) {
        Write-Fail "-CompleteRnLaunchProof requires -RnLaunchProofToken."
    }
    if ($CompleteRnLaunchProof -and [string]::IsNullOrWhiteSpace($RnLaunchZtesterReceipt)) {
        Write-Fail "-CompleteRnLaunchProof requires -RnLaunchZtesterReceipt (structured ztester android_observe + android_click receipt). AUTOMATED=true is never claimed without it. Coordinate tap is rejected."
    }
    if ($RestartZapp -and ($BeginRnLaunchProof -or $CompleteRnLaunchProof -or $ManualRnLaunchWait)) {
        Write-Fail "Do not combine -RestartZapp with RN proof switches. Restart in its own invocation, then begin proof."
    }
}

function Get-RnLaunchProofDirectory {
    if ($script:RnLaunchProofDir) {
        return [string]$script:RnLaunchProofDir
    }
    return (Join-Path $env:LOCALAPPDATA "ziosk-emulator\rn-launch-proof")
}

function Test-RnLaunchProofTokenFormat([string]$Token) {
    return [bool]($Token -match '^[a-f0-9]{32}$')
}

function Get-RnLaunchProofRecordPath([string]$Token) {
    if (-not (Test-RnLaunchProofTokenFormat $Token)) {
        Write-Fail "RN proof token is malformed. Expected 32 hex characters."
    }
    return (Join-Path (Get-RnLaunchProofDirectory) ($Token + ".json"))
}

function Get-RnLaunchClock {
    $utc = $script:RnLaunchClockUtc
    if (-not $utc) {
        $utc = [datetime]::UtcNow
    }
    else {
        $utc = [datetime]$utc
        if ($utc.Kind -eq [DateTimeKind]::Unspecified) {
            $utc = [datetime]::SpecifyKind($utc, [DateTimeKind]::Utc)
        }
        else {
            $utc = $utc.ToUniversalTime()
        }
    }
    $mono = $script:RnLaunchClockMonoTicks
    if ($null -eq $mono) {
        $mono = [System.Diagnostics.Stopwatch]::GetTimestamp()
    }
    return [pscustomobject]@{
        Utc       = $utc
        MonoTicks = [int64]$mono
    }
}

function New-RnLaunchProofToken {
    if ($script:RnLaunchTokenOverride) {
        return [string]$script:RnLaunchTokenOverride
    }
    $bytes = New-Object byte[] 16
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
    }
    finally {
        $rng.Dispose()
    }
    return ([BitConverter]::ToString($bytes).Replace("-", "")).ToLowerInvariant()
}

function New-RnLaunchProofMarker {
    if ($script:RnLaunchMarkerOverride) {
        return [string]$script:RnLaunchMarkerOverride
    }
    return [guid]::NewGuid().ToString("N")
}

function Write-RnLaunchProofMachineOutput {
    param([System.Collections.IDictionary]$Map)
    $script:RnLaunchLastMachineOutput = $Map
    Write-Host "===== RN_LAUNCH_PROOF ====="
    foreach ($key in $Map.Keys) {
        Write-Host ("{0}={1}" -f $key, $Map[$key])
    }
    Write-Host "===== END_RN_LAUNCH_PROOF ====="
}

function Write-FileAtomically {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $dir = Split-Path -Parent $Path
    if (-not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $tmp = Join-Path $dir (".{0}.{1}.tmp" -f [guid]::NewGuid().ToString("N"), $PID)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    try {
        if ($script:RnLaunchAtomicWriteOverride) {
            & $script:RnLaunchAtomicWriteOverride $tmp $Content
        }
        else {
            [System.IO.File]::WriteAllText($tmp, $Content, $utf8)
        }
        [System.IO.File]::Move($tmp, $Path)
    }
    catch {
        try {
            if ([System.IO.File]::Exists($tmp)) {
                [System.IO.File]::Delete($tmp)
            }
        }
        catch { }
        throw
    }
}

function ConvertTo-RnLaunchProofJson($Record) {
    return ($Record | ConvertTo-Json -Depth 6 -Compress)
}

function Write-RnLaunchProofRecordAtomic {
    param([Parameter(Mandatory = $true)]$Record)
    $path = Get-RnLaunchProofRecordPath $Record.token
    try {
        Write-FileAtomically -Path $path -Content (ConvertTo-RnLaunchProofJson $Record)
    }
    catch {
        Write-Fail ("RN proof record was not persisted atomically (token already exists or write failed). {0}" -f $_.Exception.Message)
    }
    return $path
}

function Select-LogTextAfterRnLaunchMarker {
    param(
        [string]$Log,
        [string]$Marker
    )
    if (-not $Marker) {
        return $null
    }
    $needle = "RNLAUNCH_MARK=$Marker"
    $lines = @($Log -split "`r?`n")
    $last = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Contains($needle)) {
            $last = $i
        }
    }
    if ($last -lt 0) {
        return $null
    }
    if ($last -ge $lines.Count - 1) {
        return ""
    }
    return ($lines[($last + 1)..($lines.Count - 1)] -join "`n")
}

function Get-LogcatSinceRnLaunchBoundary {
    param(
        [string]$Marker,
        [string]$DeviceLogTime = ""
    )
    $adbArgs = @("logcat", "-d", "-v", "time")
    if ($DeviceLogTime -and $DeviceLogTime -match '^\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}') {
        $adbArgs += @("-T", $DeviceLogTime)
    }
    return [string](Invoke-AdbOutput -AdbArgs $adbArgs -Context "logcat since RN proof boundary")
}

function ConvertTo-RnLaunchUtcDateTime([string]$Text) {
    $dt = [datetime]::MinValue
    if ([string]::IsNullOrWhiteSpace($Text) -or -not [datetime]::TryParse($Text, [ref]$dt)) {
        return $null
    }
    if ($dt.Kind -eq [DateTimeKind]::Unspecified) {
        return [datetime]::SpecifyKind($dt, [DateTimeKind]::Utc)
    }
    return $dt.ToUniversalTime()
}

function Get-RnLaunchLogTimeReference {
    param($Record)
    if ($null -eq $Record) {
        return [datetime]::MinValue
    }
    $started = ConvertTo-RnLaunchUtcDateTime ([string]$Record.startedUtc)
    if ($null -eq $started) {
        return [datetime]::MinValue
    }
    $dev = [string]$Record.deviceLogTime
    $m = [regex]::Match($dev, '^(?<mm>\d{2})-(?<dd>\d{2})\s+(?<hh>\d{2}):(?<min>\d{2}):(?<ss>\d{2})')
    if ($m.Success) {
        try {
            $shaped = New-Object datetime ($started.Year, [int]$m.Groups["mm"].Value, [int]$m.Groups["dd"].Value, [int]$m.Groups["hh"].Value, [int]$m.Groups["min"].Value, [int]$m.Groups["ss"].Value)
            $shaped = [datetime]::SpecifyKind($shaped, [DateTimeKind]::Utc)
            if ($shaped -lt $started.AddDays(-180)) {
                $shaped = $shaped.AddYears(1)
            }
            elseif ($shaped -gt $started.AddDays(180)) {
                $shaped = $shaped.AddYears(-1)
            }
            if ([Math]::Abs(($shaped - $started).TotalDays) -gt 2) {
                return $started
            }
            return $shaped
        }
        catch {
        }
    }
    return $started
}

function Get-LogcatLineTimestamp {
    param(
        [string]$Line,
        [datetime]$ReferenceUtc = [datetime]::MinValue
    )
    $m = [regex]::Match([string]$Line, '^(?<mm>\d{2})-(?<dd>\d{2})\s+(?<hh>\d{2}):(?<min>\d{2}):(?<ss>\d{2})\.(?<ms>\d{3})\b')
    if (-not $m.Success) {
        return $null
    }
    $hasRef = $ReferenceUtc -gt [datetime]::MinValue
    $year = 2000
    if ($hasRef) {
        $year = $ReferenceUtc.Year
    }
    try {
        $candidate = (New-Object datetime ($year, [int]$m.Groups["mm"].Value, [int]$m.Groups["dd"].Value, [int]$m.Groups["hh"].Value, [int]$m.Groups["min"].Value, [int]$m.Groups["ss"].Value)).AddMilliseconds([int]$m.Groups["ms"].Value)
        $kind = $(if ($hasRef) { [DateTimeKind]::Utc } else { [DateTimeKind]::Unspecified })
        $candidate = [datetime]::SpecifyKind($candidate, $kind)
        if ($hasRef) {
            if ($candidate -lt $ReferenceUtc.AddDays(-180)) {
                $candidate = $candidate.AddYears(1)
            }
            elseif ($candidate -gt $ReferenceUtc.AddDays(180)) {
                $candidate = $candidate.AddYears(-1)
            }
        }
        return $candidate
    }
    catch {
        return $null
    }
}

function Get-RnLaunchCorrelateWindowSec {
    $window = 10
    if ($null -ne $script:RnLaunchProofCorrelateWindowSec) {
        $window = [int]$script:RnLaunchProofCorrelateWindowSec
    }
    if ($window -le 0) {
        $window = 10
    }
    $max = 30
    if ($null -ne $script:RnLaunchProofCorrelateWindowMaxSec -and [int]$script:RnLaunchProofCorrelateWindowMaxSec -gt 0) {
        $max = [int]$script:RnLaunchProofCorrelateWindowMaxSec
    }
    if ($window -gt $max) {
        $window = $max
    }
    return $window
}

function Test-RnLaunchPackageComponentLine([string]$Line) {
    return [bool]($Line -match '(Start proc|START u0|Displayed |am_proc_start|am_on_resume_called|ActivityTaskManager:\s*START|ActivityManager:\s*Start).{0,240}com\.ttm\.rnzapp' -or $Line -match 'cmp=com\.ttm\.rnzapp' -or $Line -match 'Starting: Intent.{0,240}com\.ttm\.rnzapp')
}

function Test-RnLaunchProcessLine([string]$Line) {
    return [bool](Test-RnLaunchPackageComponentLine $Line -or $Line -match '(Start proc|am_proc_start|am_on_resume_called|Displayed ).{0,240}com\.ttm\.rnzapp')
}

function Test-RnLaunchResumeProcessLine([string]$Line) {
    return [bool]($Line -match '(Start proc|am_proc_start|am_on_resume_called|Displayed ).{0,240}com\.ttm\.rnzapp')
}

function Test-ZioskStorageOrGuestContext([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }
    return [bool]($Text -match 'com\.ttm\.rnzapp' -or $Text -match 'com\.ttm\.zapp' -or $Text -match '/data/ziosk' -or $Text -match '/storage/emulated/0/ziosk' -or $Text -match '/sdcard/ziosk' -or $Text -match '/data/media/0/ziosk')
}

function Test-ZioskRelevantCrashOrEacces {
    param([string[]]$Lines)
    $crashHit = $false
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = [string]$Lines[$i]
        $isCrash = [bool]($line -match 'FATAL EXCEPTION|Fatal signal|AndroidRuntime:\s+FATAL')
        $isEacces = [bool]($line -match '\bEACCES\b')
        if (-not $isCrash -and -not $isEacces) {
            continue
        }
        $end = [Math]::Min($i + 8, $Lines.Count - 1)
        $window = ($Lines[$i..$end] -join "`n")
        if ($isEacces -and (Test-ZioskStorageOrGuestContext $window)) {
            $crashHit = $true
            break
        }
        if ($isCrash -and (Test-ZioskStorageOrGuestContext $window)) {
            $crashHit = $true
            break
        }
    }
    return $crashHit
}

function Get-JsonPropertyValue {
    param($Object, [string[]]$Names)
    if ($null -eq $Object) {
        return $null
    }
    foreach ($name in $Names) {
        $prop = $Object.PSObject.Properties[$name]
        if ($prop -and $null -ne $prop.Value -and [string]$prop.Value -ne "") {
            return $prop.Value
        }
    }
    return $null
}

function Test-RnLaunchCoordinateReceiptShape($Object) {
    if ($null -eq $Object) {
        return $false
    }
    $banned = @("x", "y", "x1", "y1", "x2", "y2")
    foreach ($name in $banned) {
        $prop = $Object.PSObject.Properties[$name]
        if ($prop -and $null -ne $prop.Value -and [string]$prop.Value -ne "") {
            return $true
        }
    }
    $by = [string](Get-JsonPropertyValue $Object @("by", "selectorBy"))
    if ($by -match '^(xy|coordinate|tap|point|android_tap|swipe|position)$') {
        return $true
    }
    $sel = Get-JsonPropertyValue $Object @("selector")
    if ($sel) {
        $selBy = [string](Get-JsonPropertyValue $sel @("by"))
        if ($selBy -match '^(xy|coordinate|tap|point|android_tap|swipe|position)$') {
            return $true
        }
    }
    return $false
}

function Get-RnLaunchScreenIdentity {
    param($Node, [string[]]$DirectNames)
    $direct = Get-JsonPropertyValue $Node $DirectNames
    if ($null -ne $direct -and [string]$direct -ne "" -and [string]$direct -ne "null") {
        return [string]$direct
    }
    $canonical = Get-JsonPropertyValue $Node @("canonical_screen", "canonicalScreen")
    if ($null -ne $canonical -and [string]$canonical -ne "" -and [string]$canonical -ne "null") {
        return [string]$canonical
    }
    $package = Get-JsonPropertyValue $Node @("package")
    $activity = Get-JsonPropertyValue $Node @("activity")
    if ($package -and $activity) {
        return ("{0}/{1}" -f [string]$package, [string]$activity)
    }
    if ($package) {
        return [string]$package
    }
    return $null
}

function Test-RnLaunchJsonFlagTrue($Value) {
    if ($null -eq $Value) {
        return $false
    }
    if ($Value -is [bool]) {
        return [bool]$Value
    }
    if ($Value -is [int] -or $Value -is [long]) {
        return ([int]$Value -ne 0)
    }
    $s = ([string]$Value).Trim()
    return [bool]($s -eq "true" -or $s -eq "True" -or $s -eq "TRUE" -or $s -eq "1")
}

function Test-RnLaunchRecognizedTransitionString([string]$Text) {
    return [bool](([string]$Text).Trim() -match '^(?i)(true|1|changed|change_detected|change-detected|package_changed|package-changed|hierarchy_changed|hierarchy-changed|ui_changed|screen_changed|navigated)$')
}

function Get-RnLaunchNormalizedTransitionIdentity {
    param($Node, [string]$FallbackScreen = "")
    $package = ""
    $activity = ""
    $canonical = ""
    if ($null -ne $Node) {
        $package = [string](Get-JsonPropertyValue $Node @("package"))
        $activity = [string](Get-JsonPropertyValue $Node @("activity"))
        $canonical = [string](Get-JsonPropertyValue $Node @("canonical_screen", "canonicalScreen", "screen"))
    }
    if ([string]::IsNullOrWhiteSpace($canonical) -and $FallbackScreen) {
        $canonical = $FallbackScreen
    }
    $norm = ("{0}|{1}|{2}" -f $package.Trim().ToLowerInvariant(), $activity.Trim().ToLowerInvariant(), $canonical.Trim().ToLowerInvariant())
    if ($norm -eq "||") {
        return ""
    }
    return $norm
}

function Get-RnLaunchTargetHumanLabel {
    param($Parsed, [string]$SelectorBy, [string]$SelectorValue)
    $label = [string](Get-JsonPropertyValue $Parsed @("target_label", "targetLabel", "contextual_label", "contextualLabel"))
    $targetNode = Get-JsonPropertyValue $Parsed @("target", "hierarchy_target", "hierarchyTarget")
    if ([string]::IsNullOrWhiteSpace($label) -and $targetNode) {
        $label = [string](Get-JsonPropertyValue $targetNode @("label", "target_label", "targetLabel", "text", "name"))
        if ([string]::IsNullOrWhiteSpace($label)) {
            $labels = Get-JsonPropertyValue $targetNode @("labels")
            if ($null -ne $labels) {
                foreach ($item in @($labels)) {
                    $text = [string]$item
                    if (-not [string]::IsNullOrWhiteSpace($text) -and $text -notmatch '^n\d+$') {
                        $label = $text
                        break
                    }
                }
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($label) -and $SelectorBy -eq "text" -and $SelectorValue -and $SelectorValue -notmatch '^n\d+$') {
        $label = $SelectorValue
    }
    if ([string]::IsNullOrWhiteSpace($label) -and $SelectorValue -and $SelectorValue -notmatch '^n\d+$' -and $SelectorBy -in @("accessibility_id", "id")) {
        $label = $SelectorValue
    }
    $label = $label.Trim()
    if ([string]::IsNullOrWhiteSpace($label) -or $label -match '^n\d+$') {
        return ""
    }
    return $label
}

function Test-RnLaunchRnzappDestination {
    param(
        [string]$DestScreen,
        [string]$DestPackage,
        [string]$DestActivity
    )
    if ($DestPackage -match 'com\.ttm\.rnzapp') {
        return $true
    }
    if ($DestActivity -match 'com\.ttm\.rnzapp') {
        return $true
    }
    if ($DestScreen -match 'com\.ttm\.rnzapp') {
        return $true
    }
    return $false
}

function ConvertFrom-RnLaunchZtesterReceipt {
    param([string]$Json)
    $result = [pscustomobject]@{
        Ok      = $false
        Reason  = "ztester_receipt_malformed"
        Receipt = $null
        Message = "ztester semantic-action receipt is malformed."
    }
    if ([string]::IsNullOrWhiteSpace($Json)) {
        $result.Reason = "ztester_receipt_missing"
        $result.Message = "ztester semantic-action receipt is missing. AUTOMATED=true is never claimed without android_observe + android_click evidence."
        return $result
    }
    $parsed = $null
    try {
        $parsed = $Json | ConvertFrom-Json
    }
    catch {
        $result.Message = "ztester semantic-action receipt is not valid JSON."
        return $result
    }
    if ($null -eq $parsed) {
        $result.Message = "ztester semantic-action receipt JSON is empty."
        return $result
    }
    if (Test-RnLaunchCoordinateReceiptShape $parsed) {
        $result.Reason = "ztester_receipt_coordinate"
        $result.Message = "ztester semantic-action receipt rejected coordinate input. Use android_click by=target_ref (or id/accessibility_id/text). android_tap/swipe is not proof."
        return $result
    }
    $okProp = Get-JsonPropertyValue $parsed @("ok")
    if ($null -ne $okProp -and [string]$okProp -and [string]$okProp -ne "true" -and [string]$okProp -ne "True") {
        $result.Message = "ztester semantic-action receipt ok is not true."
        return $result
    }
    $action = [string](Get-JsonPropertyValue $parsed @("action"))
    if ($action -and $action -ne "click") {
        $result.Message = "ztester semantic-action receipt action must be click (got '$action')."
        return $result
    }
    $before = [string](Get-JsonPropertyValue $parsed @("before_observation_id", "beforeObservationId", "observation_id"))
    if ($parsed.PSObject.Properties["observation"] -and $before -and $parsed.observation -and [string](Get-JsonPropertyValue $parsed.observation @("observation_id")) -eq $before) {
        $before = ""
    }
    if (-not $before) {
        $before = [string](Get-JsonPropertyValue $parsed @("before_observation_id", "beforeObservationId"))
    }
    $obs = Get-JsonPropertyValue $parsed @("observation")
    $after = [string](Get-JsonPropertyValue $parsed @("after_observation_id", "afterObservationId"))
    if (-not $after -and $obs) {
        $after = [string](Get-JsonPropertyValue $obs @("observation_id"))
    }
    $idPattern = '^[A-Za-z0-9_-]{8,128}$'
    if ($before -notmatch $idPattern) {
        $result.Message = "ztester receipt before observation_id is missing or malformed."
        return $result
    }
    if ($after -notmatch $idPattern) {
        $result.Message = "ztester receipt after observation.observation_id is missing or malformed."
        return $result
    }
    if ($before -eq $after) {
        $result.Message = "ztester receipt after observation must differ from the before observation_id."
        return $result
    }
    $selector = Get-JsonPropertyValue $parsed @("selector")
    $targetRef = [string](Get-JsonPropertyValue $parsed @("target_ref", "targetRef"))
    $by = [string](Get-JsonPropertyValue $parsed @("by", "selectorBy"))
    $value = [string](Get-JsonPropertyValue $parsed @("value", "selectorValue", "label", "target_label", "targetLabel"))
    if ($selector) {
        if (Test-RnLaunchCoordinateReceiptShape $selector) {
            $result.Reason = "ztester_receipt_coordinate"
            $result.Message = "ztester selector rejected coordinate input."
            return $result
        }
        $by = [string](Get-JsonPropertyValue $selector @("by"))
        $value = [string](Get-JsonPropertyValue $selector @("value"))
        if ($by -eq "target_ref") {
            $targetRef = $value
        }
    }
    $allowedBy = @("target_ref", "id", "accessibility_id", "text")
    if ($targetRef) {
        if ($targetRef -notmatch '^n\d+$') {
            $result.Message = "ztester receipt target_ref must look like n12 (hierarchy.targets[].ref)."
            return $result
        }
        if (-not $by) { $by = "target_ref" }
        if (-not $value) { $value = $targetRef }
    }
    elseif ($by -and $value) {
        if ($allowedBy -notcontains $by) {
            $result.Message = "ztester receipt selector by='$by' is not a semantic selector (target_ref, id, accessibility_id, text)."
            return $result
        }
        if ($by -eq "target_ref" -and $value -notmatch '^n\d+$') {
            $result.Message = "ztester receipt target_ref value must look like n12."
            return $result
        }
        $targetRef = $value
    }
    else {
        $result.Message = "ztester receipt needs target_ref (or selector by=target_ref|id|accessibility_id|text plus value/label)."
        return $result
    }
    $transition = Get-JsonPropertyValue $parsed @("transition")
    if ($null -eq $transition -or [string]$transition -eq "") {
        $result.Message = "ztester receipt needs android_click transition evidence."
        return $result
    }
    $sourceScreen = [string](Get-JsonPropertyValue $parsed @("source_screen", "sourceScreen", "canonical_source_screen"))
    $destScreen = [string](Get-JsonPropertyValue $parsed @("destination_screen", "destinationScreen", "canonical_destination_screen", "expected_screen"))
    $sourceNode = $null
    $destNode = $null
    $destPackage = [string](Get-JsonPropertyValue $parsed @("destination_package", "destinationPackage"))
    $destActivity = ""
    $changeDetected = $false
    if ($transition -is [string]) {
        if (-not (Test-RnLaunchRecognizedTransitionString $transition)) {
            $result.Message = "ztester receipt transition string is not a recognized change value."
            return $result
        }
        $changeDetected = $true
    }
    else {
        $sourceNode = Get-JsonPropertyValue $transition @("source")
        $destNode = Get-JsonPropertyValue $transition @("destination")
        $flagTrue = $false
        foreach ($flagName in @("change_detected", "changeDetected", "package_changed", "packageChanged", "hierarchy_changed", "hierarchyChanged")) {
            $prop = $transition.PSObject.Properties[$flagName]
            if ($prop -and (Test-RnLaunchJsonFlagTrue $prop.Value)) {
                $flagTrue = $true
                break
            }
        }
        if (-not $sourceScreen) {
            $sourceScreen = Get-RnLaunchScreenIdentity -Node $sourceNode -DirectNames @("canonical_screen", "canonicalScreen", "screen")
        }
        if (-not $destScreen) {
            $destScreen = Get-RnLaunchScreenIdentity -Node $destNode -DirectNames @("canonical_screen", "canonicalScreen", "screen")
        }
        if (-not $destScreen -and $obs) {
            $destScreen = Get-RnLaunchScreenIdentity -Node (Get-JsonPropertyValue $obs @("context")) -DirectNames @("canonical_screen", "canonicalScreen")
        }
        if (-not $destPackage -and $destNode) {
            $destPackage = [string](Get-JsonPropertyValue $destNode @("package"))
        }
        if ($destNode) {
            $destActivity = [string](Get-JsonPropertyValue $destNode @("activity"))
        }
        $sourceId = Get-RnLaunchNormalizedTransitionIdentity -Node $sourceNode -FallbackScreen $sourceScreen
        $destId = Get-RnLaunchNormalizedTransitionIdentity -Node $destNode -FallbackScreen $destScreen
        $distinct = ($sourceId -and $destId -and $sourceId -ne $destId)
        $changeDetected = $flagTrue -or $distinct
    }
    if (-not $sourceScreen) {
        $observeCtx = Get-JsonPropertyValue $parsed @("before_context", "source_context")
        $sourceScreen = Get-RnLaunchScreenIdentity -Node $observeCtx -DirectNames @("canonical_screen", "canonicalScreen")
    }
    if ([string]::IsNullOrWhiteSpace($sourceScreen) -or [string]::IsNullOrWhiteSpace($destScreen)) {
        $result.Message = "ztester receipt needs canonical source and destination screens (context.canonical_screen or transition.source/destination package+activity when canonical_screen is null)."
        return $result
    }
    if (-not $changeDetected) {
        $result.Message = "ztester receipt transition does not show a detected UI change."
        return $result
    }
    $targetLabel = Get-RnLaunchTargetHumanLabel -Parsed $parsed -SelectorBy $by -SelectorValue $value
    if (-not $destPackage -and $destScreen -match 'com\.ttm\.rnzapp') {
        $destPackage = "com.ttm.rnzapp"
    }
    if (-not $destPackage -and $destActivity -match 'com\.ttm\.rnzapp') {
        $destPackage = "com.ttm.rnzapp"
    }
    if (-not (Test-RnLaunchRnzappDestination -DestScreen $destScreen -DestPackage $destPackage -DestActivity $destActivity)) {
        $result.Message = "ztester receipt destination is not com.ttm.rnzapp (package/activity identity)."
        return $result
    }
    $receipt = [ordered]@{
        beforeObservationId  = $before
        afterObservationId   = $after
        targetRef            = $targetRef
        targetLabel          = $targetLabel
        selectorBy           = $by
        selectorValue        = $value
        sourceScreen         = $sourceScreen
        destinationScreen    = $destScreen
        destinationPackage   = $destPackage
        transition           = $transition
        changeDetected       = $true
    }
    $result.Ok = $true
    $result.Reason = "ok"
    $result.Receipt = [pscustomobject]$receipt
    $result.Message = ""
    return $result
}

function Bind-RnLaunchZtesterReceipt {
    param(
        $Receipt,
        $Record,
        [string]$Token
    )
    if ($null -eq $Receipt) {
        return $null
    }
    $bound = [ordered]@{
        beforeObservationId = [string]$Receipt.beforeObservationId
        afterObservationId  = [string]$Receipt.afterObservationId
        targetRef           = [string]$Receipt.targetRef
        targetLabel         = [string]$Receipt.targetLabel
        selectorBy          = [string]$Receipt.selectorBy
        selectorValue       = [string]$Receipt.selectorValue
        sourceScreen        = [string]$Receipt.sourceScreen
        destinationScreen   = [string]$Receipt.destinationScreen
        destinationPackage  = [string]$Receipt.destinationPackage
        changeDetected      = [bool]$Receipt.changeDetected
        token               = $Token
        serial              = $(if ($Record) { [string]$Record.serial } else { [string]$script:PinnedSerial })
        transportId         = $(if ($Record) { [string]$Record.transportId } else { [string]$script:PinnedTransportId })
        avdName             = $(if ($Record) { [string]$Record.avdName } else { [string]$script:PinnedAvdName })
    }
    return [pscustomobject]$bound
}

function Format-RnLaunchReceiptMachineMap($Bound) {
    $map = [ordered]@{}
    if ($null -eq $Bound) {
        return $map
    }
    $map["RN_LAUNCH_PROOF_ZTESTER_BEFORE_OBSERVATION_ID"] = [string]$Bound.beforeObservationId
    $map["RN_LAUNCH_PROOF_ZTESTER_AFTER_OBSERVATION_ID"] = [string]$Bound.afterObservationId
    $map["RN_LAUNCH_PROOF_ZTESTER_TARGET_REF"] = [string]$Bound.targetRef
    $map["RN_LAUNCH_PROOF_ZTESTER_TARGET_LABEL"] = [string]$Bound.targetLabel
    $map["RN_LAUNCH_PROOF_ZTESTER_SELECTOR_BY"] = [string]$Bound.selectorBy
    $map["RN_LAUNCH_PROOF_ZTESTER_SOURCE_SCREEN"] = [string]$Bound.sourceScreen
    $map["RN_LAUNCH_PROOF_ZTESTER_DESTINATION_SCREEN"] = [string]$Bound.destinationScreen
    $map["RN_LAUNCH_PROOF_ZTESTER_DESTINATION_PACKAGE"] = [string]$Bound.destinationPackage
    return $map
}

function Test-RnLaunchProofEvidence {
    param(
        [string]$Log,
        [string]$Marker,
        [string]$Foreground = "",
        [datetime]$ReferenceUtc = [datetime]::MinValue
    )
    $after = Select-LogTextAfterRnLaunchMarker -Log $Log -Marker $Marker
    $markerFound = ($null -ne $after)
    if (-not $markerFound) {
        $after = ""
    }
    $lines = @()
    if ($after) {
        $lines = @($after -split "`r?`n")
    }
    $windowSec = Get-RnLaunchCorrelateWindowSec
    $foregroundHit = [bool]($Foreground -match "com\.ttm\.rnzapp")
    $candidates = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = [string]$lines[$i]
        if ($line -notmatch "Launching External Application") {
            continue
        }
        $ts = Get-LogcatLineTimestamp -Line $line -ReferenceUtc $ReferenceUtc
        if ($null -eq $ts) {
            continue
        }
        $candidates.Add([pscustomobject]@{ Index = $i; Ts = $ts }) | Out-Null
    }
    $launchIndex = -1
    $launchTs = $null
    $packageIndex = -1
    $packageTs = $null
    $processAfterLaunch = $false
    foreach ($cand in $candidates) {
        $pkgIdx = -1
        $pkgTs = $null
        $procOk = $false
        for ($i = $cand.Index + 1; $i -lt $lines.Count; $i++) {
            $line = [string]$lines[$i]
            $ts = Get-LogcatLineTimestamp -Line $line -ReferenceUtc $ReferenceUtc
            if ($null -eq $ts) {
                continue
            }
            if ($ts -lt $cand.Ts) {
                continue
            }
            $elapsed = ($ts - $cand.Ts).TotalSeconds
            if ($elapsed -gt $windowSec) {
                continue
            }
            if ($pkgIdx -lt 0 -and (Test-RnLaunchPackageComponentLine $line)) {
                $pkgIdx = $i
                $pkgTs = $ts
                continue
            }
            if ($pkgIdx -ge 0 -and $i -gt $pkgIdx -and (Test-RnLaunchResumeProcessLine $line)) {
                if ($ts -ge $pkgTs) {
                    $procOk = $true
                }
            }
        }
        $pairOk = ($pkgIdx -ge 0) -and ($procOk -or $foregroundHit)
        if ($pairOk) {
            $launchIndex = $cand.Index
            $launchTs = $cand.Ts
            $packageIndex = $pkgIdx
            $packageTs = $pkgTs
            $processAfterLaunch = $procOk
            break
        }
        if ($pkgIdx -ge 0 -and $packageIndex -lt 0) {
            $launchIndex = $cand.Index
            $launchTs = $cand.Ts
            $packageIndex = $pkgIdx
            $packageTs = $pkgTs
            $processAfterLaunch = $procOk
        }
    }
    $launchMessage = ($candidates.Count -gt 0)
    $packageTransition = ($packageIndex -ge 0)
    $foregroundOrProcess = $foregroundHit -or $processAfterLaunch
    $crashAfter = Test-ZioskRelevantCrashOrEacces -Lines $lines
    $rules = [ordered]@{
        marker_found          = $markerFound
        launch_message        = $launchMessage
        package_transition    = $packageTransition
        foreground_or_process = $foregroundOrProcess
        no_crash_after_marker = (-not $crashAfter)
        correlated_window_sec = $windowSec
    }
    $passed = [bool]($markerFound -and $launchMessage -and $packageTransition -and $foregroundOrProcess -and (-not $crashAfter))
    $reason = "verified"
    if (-not $markerFound) {
        $reason = "missing_marker"
    }
    elseif ($crashAfter) {
        $reason = "crash_or_eacces_after_marker"
    }
    elseif (-not $launchMessage) {
        $reason = "missing_launch_message"
    }
    elseif (-not $packageTransition) {
        $reason = "uncorrelated_or_missing_package_transition"
    }
    elseif (-not $foregroundOrProcess) {
        $reason = "missing_foreground_or_process"
    }
    return [pscustomobject]@{
        Passed     = $passed
        ReasonCode = $reason
        Rules      = $rules
        AfterLog   = $after
        LaunchTs   = $launchTs
        PackageTs  = $packageTs
    }
}

function Save-RnLaunchProofDiagnostics {
    param(
        [string]$Token,
        [string]$ReasonCode,
        [string]$Message,
        [string]$Log = "",
        $Rules = $null
    )
    if (-not $Token) {
        return ""
    }
    $dir = Join-Path (Get-RnLaunchProofDirectory) "diagnostics"
    if (-not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $path = Join-Path $dir ($Token + ".log")
    $maxLines = 400
    $maxBytes = 131072
    $lines = @()
    if ($Log) {
        $lines = @($Log -split "`r?`n")
    }
    $excerpt = $lines
    if ($lines.Count -gt $maxLines) {
        $skip = $lines.Count - $maxLines
        $head = @($lines[0..49])
        $tail = @($lines[($lines.Count - 350)..($lines.Count - 1)])
        $excerpt = @($head + ("... [truncated {0} lines] ..." -f $skip) + $tail)
    }
    $ruleText = ""
    if ($Rules) {
        try {
            $ruleText = ($Rules | ConvertTo-Json -Compress)
        }
        catch {
            $ruleText = [string]$Rules
        }
    }
    $header = @(
        ("REASON={0}" -f $ReasonCode)
        ("MESSAGE={0}" -f $Message)
        ("RULES={0}" -f $ruleText)
        ("LOG_SOURCE_LINES={0}" -f $lines.Count)
        ("LOG_EXCERPT_LINES={0}" -f @($excerpt).Count)
        "----- log excerpt -----"
    )
    $body = (($header + $excerpt) -join "`n")
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $bytes = $utf8.GetBytes($body)
    if ($bytes.Length -gt $maxBytes) {
        $body = $utf8.GetString($bytes, 0, $maxBytes)
    }
    [System.IO.File]::WriteAllText($path, $body, $utf8)
    return $path
}

function Write-RnLaunchFailedSidecar {
    param(
        [string]$Token,
        [string]$ReasonCode,
        [string]$DiagnosticsPath = "",
        $Record = $null,
        $Receipt = $null
    )
    if (-not (Test-RnLaunchProofTokenFormat $Token)) {
        return
    }
    $path = Join-Path (Get-RnLaunchProofDirectory) ($Token + ".failed.json")
    $payload = [ordered]@{
        schema           = $script:RnLaunchProofSchema
        token            = $Token
        state            = "failed"
        consumed         = $true
        reason           = $ReasonCode
        diagnosticsPath  = $DiagnosticsPath
        failedUtc        = (Get-RnLaunchClock).Utc.ToString("o")
        original         = $Record
        ztesterReceipt   = $Receipt
    }
    try {
        Write-FileAtomically -Path $path -Content (ConvertTo-RnLaunchProofJson $payload)
    }
    catch {
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($path, (ConvertTo-RnLaunchProofJson $payload), $utf8)
    }
}

function Remove-RnLaunchProofFile([string]$Path) {
    if ($Path -and [System.IO.File]::Exists($Path)) {
        try { [System.IO.File]::Delete($Path) } catch { }
    }
}

function Fail-RnLaunchProof {
    param(
        [string]$Token,
        [string]$ReasonCode,
        [string]$Message,
        [string]$Log = "",
        $Rules = $null,
        $Record = $null,
        [string]$ClaimedPath = "",
        $Receipt = $null
    )
    $diag = ""
    if ($Token -and ($Log -or $Rules -or $ReasonCode)) {
        $diag = Save-RnLaunchProofDiagnostics -Token $Token -ReasonCode $ReasonCode -Message $Message -Log $Log -Rules $Rules
    }
    if ($Token -and (Test-RnLaunchProofTokenFormat $Token)) {
        Write-RnLaunchFailedSidecar -Token $Token -ReasonCode $ReasonCode -DiagnosticsPath $diag -Record $Record -Receipt $Receipt
    }
    Remove-RnLaunchProofFile $ClaimedPath
    $map = [ordered]@{
        RN_LAUNCH_PROOF_STATE       = "failed"
        RN_LAUNCH_PROOF_RESULT      = "fail"
        RN_LAUNCH_PROOF_REASON      = $ReasonCode
        RN_LAUNCH_PROOF_TOKEN       = $Token
        RN_LAUNCH_PROOF_VERIFIED    = "false"
        RN_LAUNCH_PROOF_AUTOMATED   = "false"
        RN_LAUNCH_PROOF_DIAGNOSTICS = $diag
    }
    $receiptMap = Format-RnLaunchReceiptMachineMap $Receipt
    foreach ($key in $receiptMap.Keys) {
        $map[$key] = $receiptMap[$key]
    }
    Write-RnLaunchProofMachineOutput $map
    $suffix = ""
    if ($diag) {
        $suffix = " Diagnostics: $diag"
    }
    Write-Fail ($Message + $suffix)
}

function Read-RnLaunchProofJson([string]$Path) {
    if (-not [System.IO.File]::Exists($Path)) {
        return $null
    }
    $raw = [System.IO.File]::ReadAllText($Path)
    try {
        return ($raw | ConvertFrom-Json)
    }
    catch {
        return $null
    }
}

function Test-RnLaunchProofRecordShape {
    param($Record)
    if (-not $Record) {
        return $false
    }
    $required = @("schema", "token", "marker", "serial", "transportId", "avdName", "startedUtc", "startedMonoTicks", "ttlMs", "state")
    foreach ($name in $required) {
        if (-not $Record.PSObject.Properties[$name]) {
            return $false
        }
        if ($null -eq $Record.$name -or [string]$Record.$name -eq "") {
            return $false
        }
    }
    if ([string]$Record.schema -ne $script:RnLaunchProofSchema) {
        return $false
    }
    if (-not (Test-RnLaunchProofTokenFormat ([string]$Record.token))) {
        return $false
    }
    if ([string]$Record.state -ne "begun") {
        return $false
    }
    return $true
}

function Get-RnLaunchProofExpiryState {
    param($Record)
    $clock = Get-RnLaunchClock
    $ttl = 600000
    if ($Record.ttlMs) {
        $ttl = [int64]$Record.ttlMs
    }
    $skew = 5000
    if ($null -ne $script:RnLaunchProofClockSkewMs -and [int64]$script:RnLaunchProofClockSkewMs -ge 0) {
        $skew = [int64]$script:RnLaunchProofClockSkewMs
    }
    $startedUtc = [datetime]::MinValue
    if (-not [datetime]::TryParse([string]$Record.startedUtc, [ref]$startedUtc)) {
        return [pscustomobject]@{ Expired = $true; Reason = "token_clock_invalid"; MonoUsable = $false }
    }
    if ($startedUtc.Kind -eq [DateTimeKind]::Unspecified) {
        $startedUtc = [datetime]::SpecifyKind($startedUtc, [DateTimeKind]::Utc)
    }
    else {
        $startedUtc = $startedUtc.ToUniversalTime()
    }
    $utcDeltaMs = [int64]($clock.Utc - $startedUtc).TotalMilliseconds
    if ($utcDeltaMs -lt (-1 * $skew)) {
        return [pscustomobject]@{ Expired = $true; Reason = "token_future_started"; MonoUsable = $false }
    }
    if ($utcDeltaMs -gt $ttl) {
        return [pscustomobject]@{ Expired = $true; Reason = "token_expired"; MonoUsable = $false }
    }
    $startedMono = 0L
    $monoUsable = $true
    try {
        $startedMono = [int64]$Record.startedMonoTicks
    }
    catch {
        $monoUsable = $false
    }
    $freq = [System.Diagnostics.Stopwatch]::Frequency
    if ($Record.monoFrequency) {
        try { $freq = [int64]$Record.monoFrequency } catch { $freq = 0 }
    }
    if ($freq -le 0) {
        $monoUsable = $false
    }
    if ($monoUsable -and $clock.MonoTicks -lt $startedMono) {
        $monoUsable = $false
    }
    if ($monoUsable) {
        $elapsedMs = [int64]((($clock.MonoTicks - $startedMono) * 1000.0) / $freq)
        if ($elapsedMs -gt $ttl) {
            return [pscustomobject]@{ Expired = $true; Reason = "token_expired"; MonoUsable = $true }
        }
    }
    return [pscustomobject]@{ Expired = $false; Reason = "ok"; MonoUsable = $monoUsable }
}

function Test-RnLaunchProofExpired {
    param($Record)
    return [bool]((Get-RnLaunchProofExpiryState $Record).Expired)
}

function Test-RnLaunchProofIdentity {
    param($Record)
    if (-not $script:PinnedSerial -or -not $script:PinnedTransportId -or -not $script:PinnedAvdName) {
        return $false
    }
    return (
        [string]$Record.serial -ceq [string]$script:PinnedSerial -and
        [string]$Record.transportId -ceq [string]$script:PinnedTransportId -and
        [string]$Record.avdName -ceq [string]$script:PinnedAvdName
    )
}

function Claim-RnLaunchProofRecord {
    param([Parameter(Mandatory = $true)][string]$Token)
    $active = Get-RnLaunchProofRecordPath $Token
    $claimed = $active + ".claimed"
    $failed = Join-Path (Get-RnLaunchProofDirectory) ($Token + ".failed.json")
    if (-not [System.IO.File]::Exists($active)) {
        if ([System.IO.File]::Exists($claimed) -or [System.IO.File]::Exists($failed)) {
            Fail-RnLaunchProof -Token $Token -ReasonCode "token_replayed" -Message "RN proof token was already consumed and cannot be reused."
        }
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_missing" -Message "RN proof token was not found."
    }
    try {
        [System.IO.File]::Move($active, $claimed)
    }
    catch {
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_replayed" -Message ("RN proof token could not be claimed exclusively. {0}" -f $_.Exception.Message)
    }
    $record = Read-RnLaunchProofJson $claimed
    if (-not (Test-RnLaunchProofRecordShape $record)) {
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_malformed" -Message "RN proof record is malformed." -ClaimedPath $claimed -Record $record
    }
    if ([string]$record.token -cne $Token) {
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_malformed" -Message "RN proof record token does not match the file." -ClaimedPath $claimed -Record $record
    }
    return [pscustomobject]@{
        Record = $record
        Path   = $claimed
    }
}

function Get-DeviceLogTimeForRnProof {
    $raw = (Invoke-AdbOutput -AdbArgs @("shell", "date '+%m-%d %H:%M:%S'") -Context "device time for RN proof" -AllowedExitCodes @(0, 1)).Trim()
    if ($raw -match '^\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}') {
        return $Matches[0]
    }
    return ""
}

function Start-RnLaunchProof {
    if (-not $script:PinnedSerial -or -not $script:PinnedTransportId -or -not $script:PinnedAvdName) {
        Write-Fail "RN proof begin requires a pinned emulator serial, transport_id, and AVD."
    }
    Assert-PinnedTargetStillValid
    Assert-RnLaunchProofReady
    $token = New-RnLaunchProofToken
    if (-not (Test-RnLaunchProofTokenFormat $token)) {
        Write-Fail "RN proof token generator produced a malformed token."
    }
    $marker = New-RnLaunchProofMarker
    $clock = Get-RnLaunchClock
    $ttl = [int]$script:RnLaunchProofTtlMs
    if ($ttl -le 0) {
        $ttl = 600000
    }
    Invoke-AdbAdapter -AdbArgs @("shell", "log -p i -t ZioskTestEnv RNLAUNCH_MARK=$marker") -Context "write RN launch marker" | Out-Null
    $deviceTime = Get-DeviceLogTimeForRnProof
    $expires = $clock.Utc.AddMilliseconds($ttl)
    $record = [ordered]@{
        schema            = $script:RnLaunchProofSchema
        token             = $token
        marker            = $marker
        serial            = [string]$script:PinnedSerial
        transportId       = [string]$script:PinnedTransportId
        avdName           = [string]$script:PinnedAvdName
        startedUtc        = $clock.Utc.ToString("o")
        startedMonoTicks  = [int64]$clock.MonoTicks
        monoFrequency     = [int64][System.Diagnostics.Stopwatch]::Frequency
        deviceLogTime     = $deviceTime
        expiresUtc        = $expires.ToString("o")
        ttlMs             = $ttl
        state             = "begun"
    }
    $path = Write-RnLaunchProofRecordAtomic -Record $record
    $map = [ordered]@{
        RN_LAUNCH_PROOF_STATE      = "begun"
        RN_LAUNCH_PROOF_RESULT     = "ready_for_semantic_click"
        RN_LAUNCH_PROOF_TOKEN      = $token
        RN_LAUNCH_PROOF_MARKER     = $marker
        RN_LAUNCH_PROOF_SERIAL     = [string]$script:PinnedSerial
        RN_LAUNCH_PROOF_TRANSPORT  = [string]$script:PinnedTransportId
        RN_LAUNCH_PROOF_AVD        = [string]$script:PinnedAvdName
        RN_LAUNCH_PROOF_EXPIRES_UTC = $expires.ToString("o")
        RN_LAUNCH_PROOF_RECORD     = $path
        RN_LAUNCH_PROOF_VERIFIED   = "false"
        RN_LAUNCH_PROOF_AUTOMATED  = "false"
    }
    Write-RnLaunchProofMachineOutput $map
    Write-Ok "RN proof begun. Token recorded; ztester semantic click is required before -CompleteRnLaunchProof. This is not behavioral proof."
    return $token
}

function Complete-RnLaunchProof {
    param(
        [Parameter(Mandatory = $true)][string]$Token,
        [string]$ReceiptJson = $RnLaunchZtesterReceipt
    )
    $script:RnLaunchLastZtesterReceipt = $null
    if (-not (Test-RnLaunchProofTokenFormat $Token)) {
        Write-RnLaunchProofMachineOutput ([ordered]@{
                RN_LAUNCH_PROOF_STATE     = "failed"
                RN_LAUNCH_PROOF_RESULT    = "fail"
                RN_LAUNCH_PROOF_REASON    = "token_malformed"
                RN_LAUNCH_PROOF_TOKEN     = $Token
                RN_LAUNCH_PROOF_VERIFIED  = "false"
                RN_LAUNCH_PROOF_AUTOMATED = "false"
            })
        Write-Fail "RN proof token is malformed. Expected 32 hex characters."
    }
    $parsedReceipt = ConvertFrom-RnLaunchZtesterReceipt -Json $ReceiptJson
    if (-not $parsedReceipt.Ok) {
        $map = [ordered]@{
            RN_LAUNCH_PROOF_STATE     = "failed"
            RN_LAUNCH_PROOF_RESULT    = "fail"
            RN_LAUNCH_PROOF_REASON    = $parsedReceipt.Reason
            RN_LAUNCH_PROOF_TOKEN     = $Token
            RN_LAUNCH_PROOF_VERIFIED  = "false"
            RN_LAUNCH_PROOF_AUTOMATED = "false"
        }
        Write-RnLaunchProofMachineOutput $map
        Write-Fail ($parsedReceipt.Message + " Log evaluation was not started. Token was not consumed.")
    }
    $claim = Claim-RnLaunchProofRecord -Token $Token
    $record = $claim.Record
    $boundReceipt = Bind-RnLaunchZtesterReceipt -Receipt $parsedReceipt.Receipt -Record $record -Token $Token
    $script:RnLaunchLastZtesterReceipt = $boundReceipt
    $expiry = Get-RnLaunchProofExpiryState $record
    if ($expiry.Expired) {
        $why = "RN proof token expired."
        if ($expiry.Reason -eq "token_future_started") {
            $why = "RN proof token startedUtc is in the future beyond the clock-skew allowance."
        }
        elseif ($expiry.Reason -eq "token_clock_invalid") {
            $why = "RN proof token clock fields are invalid."
        }
        Fail-RnLaunchProof -Token $Token -ReasonCode $expiry.Reason -Message $why -Record $record -ClaimedPath $claim.Path -Receipt $boundReceipt
    }
    if (-not (Test-RnLaunchProofIdentity $record)) {
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_identity_mismatch" -Message "RN proof token is bound to a different AVD/serial/transport." -Record $record -ClaimedPath $claim.Path -Receipt $boundReceipt
    }
    try {
        Assert-PinnedTargetStillValid
    }
    catch {
        Fail-RnLaunchProof -Token $Token -ReasonCode "token_identity_mismatch" -Message $_.Exception.Message -Record $record -ClaimedPath $claim.Path -Receipt $boundReceipt
    }
    $log = Get-LogcatSinceRnLaunchBoundary -Marker ([string]$record.marker) -DeviceLogTime ([string]$record.deviceLogTime)
    $foreground = ""
    try {
        $foreground = Get-ForegroundActivityLine
    }
    catch {
        $foreground = ""
    }
    $referenceUtc = Get-RnLaunchLogTimeReference -Record $record
    $evidence = Test-RnLaunchProofEvidence -Log $log -Marker ([string]$record.marker) -Foreground $foreground -ReferenceUtc $referenceUtc
    if (-not $evidence.Passed) {
        $why = "behavioral proof not completed ($($evidence.ReasonCode))"
        Fail-RnLaunchProof -Token $Token -ReasonCode $evidence.ReasonCode -Message $why -Log $evidence.AfterLog -Rules $evidence.Rules -Record $record -ClaimedPath $claim.Path -Receipt $boundReceipt
    }
    Remove-RnLaunchProofFile $claim.Path
    $map = [ordered]@{
        RN_LAUNCH_PROOF_STATE     = "verified"
        RN_LAUNCH_PROOF_RESULT    = "pass"
        RN_LAUNCH_PROOF_TOKEN     = $Token
        RN_LAUNCH_PROOF_MARKER    = [string]$record.marker
        RN_LAUNCH_PROOF_REASON    = "verified"
        RN_LAUNCH_PROOF_VERIFIED  = "true"
        RN_LAUNCH_PROOF_AUTOMATED = "true"
        RN_LAUNCH_PROOF_RULES     = (($evidence.Rules.GetEnumerator() | ForEach-Object { "{0}={1}" -f $_.Key, $_.Value }) -join ",")
    }
    $receiptMap = Format-RnLaunchReceiptMachineMap $boundReceipt
    foreach ($key in $receiptMap.Keys) {
        $map[$key] = $receiptMap[$key]
    }
    Write-RnLaunchProofMachineOutput $map
    Write-Ok "RN launch proof verified after marker $($record.marker)"
}

function Invoke-ManualRnLaunchWait {
    if (-not $script:PinnedSerial) {
        Write-Fail "Manual RN diagnostic requires a pinned emulator serial."
    }
    $mark = New-RnLaunchProofMarker
    Invoke-AdbAdapter -AdbArgs @("shell", "log -p i -t ZioskTestEnv RNLAUNCH_MARK=$mark") -Context "write RN launch marker" | Out-Null
    Write-Host "[Start-ZioskTestEnv] MANUAL diagnostic only. Not automated proof. Marker RNLAUNCH_MARK=$mark. Tap the live-hierarchy control expected to invoke rnzapp within 90s." -ForegroundColor Yellow
    Write-RnLaunchProofMachineOutput ([ordered]@{
            RN_LAUNCH_PROOF_STATE     = "manual_diagnostic"
            RN_LAUNCH_PROOF_RESULT    = "waiting"
            RN_LAUNCH_PROOF_MARKER    = $mark
            RN_LAUNCH_PROOF_VERIFIED  = "false"
            RN_LAUNCH_PROOF_AUTOMATED = "false"
        })
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        $log = Get-LogcatSinceRnLaunchBoundary -Marker $mark
        $focus = ""
        try { $focus = Get-ForegroundActivityLine } catch { }
        $evidence = Test-RnLaunchProofEvidence -Log $log -Marker $mark -Foreground $focus -ReferenceUtc (Get-RnLaunchClock).Utc
        if ($evidence.Passed) {
            Write-RnLaunchProofMachineOutput ([ordered]@{
                    RN_LAUNCH_PROOF_STATE     = "manual_diagnostic"
                    RN_LAUNCH_PROOF_RESULT    = "observed"
                    RN_LAUNCH_PROOF_MARKER    = $mark
                    RN_LAUNCH_PROOF_VERIFIED  = "false"
                    RN_LAUNCH_PROOF_AUTOMATED = "false"
                })
            Write-Ok "Manual RN diagnostic observed a launch after marker $mark. This is not automated proof."
            return
        }
        Start-Sleep -Seconds 3
    }
    Write-Fail "Manual RN diagnostic: no verified transition after RNLAUNCH_MARK=$mark. This is not automated proof."
}

function Test-ZappProcessRunning {
    $out = (Invoke-AdbOutput -AdbArgs @("shell", "pidof", "com.ttm.zapp") -Context "pidof com.ttm.zapp" -AllowedExitCodes @(0, 1)).Trim()
    return [bool]($out -match "\d+")
}

function Start-ZappLauncher {
    Invoke-AdbAdapter -AdbArgs @("shell", "monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1") -Context "launcher start zapp" | Out-Null
}

function Wait-ZActivityForeground {
    param([string]$FailurePrefix = "Foreground is not ZActivity")
    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline) {
        $line = Get-ForegroundActivityLine
        if (Test-ForegroundZActivity $line) {
            Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity"
            return
        }
        Start-Sleep -Seconds 2
    }
    Write-Fail "$FailurePrefix. Focus line:`n$(Get-ForegroundActivityLine)"
}

function Test-ZappForceStopApproved {
    if ($RestartZapp) {
        return $true
    }
    if ($script:ActiveWorkflowPlan -and [string]$script:ActiveWorkflowPlan.Profile -eq "StartZapp") {
        return $true
    }
    return $false
}

function Invoke-StartZapp {
    $running = Test-ZappProcessRunning
    $approved = Test-ZappForceStopApproved
    if (-not $running) {
        Write-Step "zapp is stopped: launcher start (no force-stop, rnzapp not touched)"
        Invoke-AdbAdapter -AdbArgs @("logcat", "-c") -Context "logcat -c" | Out-Null
        $script:ScopedLogcat = $true
        Start-ZappLauncher
        $focus = Get-ForegroundActivityLine
        if ($focus -match "ReviewPermissionsActivity") {
            Write-Host "[Start-ZioskTestEnv] Android is showing a permission review dialog after install. Dismiss it on the emulator, then run -Profile StartZapp." -ForegroundColor Yellow
            $script:ZappRestartStillRequired = $true
            return
        }
        Wait-ZActivityForeground -FailurePrefix "After launcher start, foreground is not ZActivity"
        $script:ZappRestartStillRequired = $false
        return
    }
    if ($approved) {
        Restart-ZappIfRequested
        $script:ZappRestartStillRequired = $false
        return
    }
    Write-Step "zapp is already running. Restart needs approval via -Profile StartZapp (one force-stop of com.ttm.zapp only). rnzapp is not stopped."
    $script:ZappRestartStillRequired = $true
}

function Restart-ZappIfRequested {
    if (-not (Test-ZappForceStopApproved)) {
        Write-Step "zapp restart: not approved - skip (ask, then invoke -Profile StartZapp)"
        return
    }
    Write-Step "User-approved zapp restart: force-stop com.ttm.zapp then launcher start (rnzapp not stopped)"
    Invoke-AdbAdapter -AdbArgs @("logcat", "-c") -Context "logcat -c" | Out-Null
    $script:ScopedLogcat = $true
    Invoke-AdbAdapter -AdbArgs @("shell", "am force-stop com.ttm.zapp") -Context "force-stop zapp" | Out-Null
    Start-Sleep -Seconds 2
    Start-ZappLauncher
    Wait-ZActivityForeground -FailurePrefix "After approved restart, foreground is not ZActivity"
}

function Grant-RnzappStoragePermissions {
    Write-Step "Granting rnzapp external storage (emulator scoped storage blocks /sdcard/ziosk)"
    $perms = @(
        "android.permission.READ_EXTERNAL_STORAGE",
        "android.permission.WRITE_EXTERNAL_STORAGE"
    )
    foreach ($perm in $perms) {
        Invoke-AdbAdapter -AdbArgs @("shell", "pm grant com.ttm.rnzapp $perm") -Context "pm grant $perm" -AllowedExitCodes @(0, 1, 255) | Out-Null
    }
    Invoke-AdbAdapter -AdbArgs @("shell", "appops set com.ttm.rnzapp LEGACY_STORAGE allow") -Context "appops LEGACY_STORAGE" -AllowedExitCodes @(0, 1, 255) | Out-Null
    Assert-RnzappStorageGranted
    Write-Ok "rnzapp READ/WRITE_EXTERNAL_STORAGE granted (restart rnzapp before it reloads settings)"
}

function Get-RnzappPackageDump {
    return (Invoke-AdbOutput -AdbArgs @("shell", "dumpsys package com.ttm.rnzapp") -Context "dumpsys package rnzapp" -AllowedExitCodes @(0, 1))
}

function Test-RnzappStorageGrantedFromDump([string]$Dump) {
    $readOk = $Dump -match "android.permission.READ_EXTERNAL_STORAGE: granted=true"
    $writeOk = $Dump -match "android.permission.WRITE_EXTERNAL_STORAGE: granted=true"
    return [bool]($readOk -and $writeOk)
}

function Test-RnzappLegacyStorageAllowed([string]$Output) {
    return [bool]($Output -match "(?i)LEGACY_STORAGE:\s*allow")
}

function Get-DeveloperSettingExactValueFromXml {
    param(
        [string]$XmlText,
        [string]$Name
    )
    $result = [pscustomobject]@{
        Ok        = $false
        Value     = $null
        Malformed = $false
        Missing   = $true
    }
    if ([string]::IsNullOrWhiteSpace($XmlText) -or [string]::IsNullOrWhiteSpace($Name)) {
        $result.Malformed = [string]::IsNullOrWhiteSpace($XmlText)
        return $result
    }
    $doc = New-Object System.Xml.XmlDocument
    $payload = $XmlText
    if ($XmlText -notmatch '<SettingPackage\b') {
        $payload = "<SettingPackage><Settings>$XmlText</Settings></SettingPackage>"
    }
    try {
        $doc.LoadXml($payload)
    }
    catch {
        $result.Malformed = $true
        return $result
    }
    if (-not $doc.DocumentElement) {
        $result.Malformed = $true
        return $result
    }
    $nodes = @($doc.SelectNodes("//Setting"))
    if ($nodes.Count -eq 0) {
        $result.Malformed = $true
        return $result
    }
    $result.Ok = $true
    foreach ($node in $nodes) {
        $nameNode = $node["Name"]
        if (-not $nameNode -or [string]$nameNode.InnerText -cne $Name) {
            continue
        }
        $result.Missing = $false
        if ($node["Value"]) {
            $result.Value = ([string]$node["Value"].InnerText).Trim()
        }
        else {
            $result.Value = ""
        }
        return $result
    }
    return $result
}

function Test-RnLaunchProofDeveloperSettings {
    param([string]$XmlText)
    $oe = Get-DeveloperSettingExactValueFromXml -XmlText $XmlText -Name "global.RN.orderentry.enabled"
    if ($oe.Malformed) {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_malformed"; Message = "Proof is not ready: Settings_Developer.xml is malformed." }
    }
    if ($oe.Missing -or $null -eq $oe.Value) {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_orderentry_missing"; Message = "Proof is not ready: Settings_Developer.xml missing global.RN.orderentry.enabled." }
    }
    if ($oe.Value -ne "true" -and $oe.Value -ne "True" -and $oe.Value -ne "TRUE") {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_orderentry_disabled"; Message = "Proof is not ready: global.RN.orderentry.enabled must be true." }
    }
    $demo = Get-DeveloperSettingExactValueFromXml -XmlText $XmlText -Name "Global.DemoMode"
    if ($demo.Malformed) {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_malformed"; Message = "Proof is not ready: Settings_Developer.xml is malformed." }
    }
    if ($demo.Missing -or $null -eq $demo.Value) {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_demomode_missing"; Message = "Proof is not ready: Settings_Developer.xml missing Global.DemoMode (dining proof requires false)." }
    }
    if ($demo.Value -ne "false" -and $demo.Value -ne "False" -and $demo.Value -ne "FALSE") {
        return [pscustomobject]@{ Passed = $false; Reason = "settings_demomode_enabled"; Message = "Proof is not ready: Global.DemoMode is not false; dining proof requires false unless the user asked for demo overlay." }
    }
    return [pscustomobject]@{ Passed = $true; Reason = "ok"; Message = "" }
}

function Assert-RnzappStorageGranted {
    $dump = Get-RnzappPackageDump
    if (-not (Test-RnzappStorageGrantedFromDump $dump)) {
        Write-Fail "rnzapp storage not granted. READ/WRITE_EXTERNAL_STORAGE must already be granted=true. OE will bounce (EACCES on /storage/emulated/0/ziosk)."
    }
    Write-ZioskVerifyFact -Name "permissions" -Value "granted"
}

function Assert-RnzappLegacyStorageAllowed {
    $ops = Invoke-AdbAdapter -AdbArgs @("shell", "appops get com.ttm.rnzapp LEGACY_STORAGE") -Context "appops get LEGACY_STORAGE" -AllowedExitCodes @(0, 1)
    if ($ops.ExitCode -ne 0) {
        Write-Fail ("Proof is not ready: appops get LEGACY_STORAGE failed (read-only; proof never grants). Output: {0}" -f $ops.Output)
    }
    if (-not (Test-RnzappLegacyStorageAllowed $ops.Output)) {
        Write-Fail ("Proof is not ready: rnzapp LEGACY_STORAGE is not allow (read-only appops get). Output: {0}" -f $ops.Output)
    }
    Write-ZioskVerifyFact -Name "legacy_storage" -Value "allow"
}

function Assert-RnLaunchProofReady {
    Write-Step "Proof-ready read-only checks (no grants, no settings mutation, no restart)"
    $zappPkg = Invoke-AdbOutput -AdbArgs @("shell", "pm path com.ttm.zapp") -Context "pm path zapp" -AllowedExitCodes @(0, 1)
    $rnPkg = Invoke-AdbOutput -AdbArgs @("shell", "pm path com.ttm.rnzapp") -Context "pm path rnzapp" -AllowedExitCodes @(0, 1)
    if ($zappPkg -notmatch "package:") {
        Write-Fail "Proof is not ready: com.ttm.zapp is not installed. pm: $zappPkg"
    }
    if ($rnPkg -notmatch "package:") {
        Write-Fail "Proof is not ready: com.ttm.rnzapp is not installed. pm: $rnPkg"
    }
    Assert-RnzappStorageGranted
    Write-Ok "rnzapp READ/WRITE_EXTERNAL_STORAGE already granted (read-only; proof never grants)"
    Assert-RnzappLegacyStorageAllowed
    Write-Ok "rnzapp LEGACY_STORAGE is allow (read-only appops get; proof never sets)"
    Assert-TripleContentRoot -RequireContent
    $dev = Invoke-AdbOutput -AdbArgs @("shell", "cat /data/ziosk/Settings_Developer.xml") -Context "cat Settings_Developer.xml" -AllowedExitCodes @(0, 1)
    $settings = Test-RnLaunchProofDeveloperSettings -XmlText $dev
    if (-not $settings.Passed) {
        Write-Fail $settings.Message
    }
    $focus = Get-ForegroundActivityLine
    if (-not (Test-ForegroundZActivity $focus)) {
        Write-Fail "Proof is not ready: foreground must be com.ttm.zapp/.ZActivity before begin. Focus:`n$focus"
    }
    Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity"
    Write-Ok "Proof-ready packages, content, settings, and ZActivity are observable"
}

function Assert-DiningReady {
    $plan = $script:ActiveWorkflowPlan
    if ($plan) {
        if ($plan.Profile -notin @("Dining", "Demo")) {
            Write-Step "Dining-ready checks skipped (profile $($plan.Profile) is not Dining/Demo)"
            return
        }
    }
    else {
        $wantDining = $DepotEntry -or $PushDevSettings -or $InstallX86Apks -or $RestartZapp
        if (-not $wantDining) {
            Write-Step "Dining-ready checks skipped (no content/APK/settings/restart flags)"
            return
        }
    }
    Write-Step "Dining-ready checks..."
    Assert-DiningPackagesPresentReadOnly
    Assert-RnzappStorageGranted
    Assert-RnzappLegacyStorageAllowed
    Assert-TripleContentRoot -RequireContent
    Assert-DiningSettingsReadOnly
    $focus = Get-ForegroundActivityLine
    if ($RestartZapp) {
        if (-not (Test-ForegroundZActivity $focus)) {
            Write-Fail "After -RestartZapp, foreground is not ZActivity:`n$focus"
        }
        Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity"
    }
    elseif ($focus -match "com\.ttm\.zapp" -and -not (Test-ForegroundZActivity $focus)) {
        Write-Fail "zapp is focused but not ZActivity:`n$focus"
    }
    elseif (Test-ForegroundZActivity $focus) {
        Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity"
    }
    else {
        Write-Host "[Start-ZioskTestEnv] zapp not foreground. After approved -RestartZapp, ZActivity is required. Focus:`n$focus" -ForegroundColor Yellow
    }

    $log = Get-LogcatSinceMark
    $videoMiss = $log -match "Attempting to play video file that does not exist: /data/ziosk/"
    if ($videoMiss -and ($RestartZapp -or $script:ScopedLogcat)) {
        Write-Fail "Logcat since this approved restart has missing /data/ziosk video. Bind or slim content is wrong."
    }
    Write-Host "[Start-ZioskTestEnv] Environment readiness is not RN behavioral proof. After an approved restart, run -BeginRnLaunchProof, use a ztester semantic click on the live-hierarchy control expected to invoke rnzapp, then -CompleteRnLaunchProof -RnLaunchProofToken <token>." -ForegroundColor Yellow
    if ($RestartZapp) {
        Write-Ok "Dining-ready package + bind + scoped log checks passed after approved restart"
    }
    else {
        Write-Ok "Dining configuration checks passed; approved -Profile RestartZapp is still required. No profile emits dining_ready."
    }
}

function Invoke-StartZioskTestEnvMain {
    $ErrorActionPreference = "Stop"
    $failed = $false
    $script:ActiveWorkflowPlan = $null
    $script:LastWorkflowPlan = $null
    $script:LastWorkflowResult = $null
    $script:WorkflowApplyLog = $null
    $script:WorkflowVerifyLog = $null
    $script:ZappRestartStillRequired = $false
    try {
        Assert-RnLaunchSwitchContract
        $plan = Resolve-ZioskWorkflowPlan -Request (New-ZioskWorkflowRequestFromScript)
        $script:ActiveWorkflowPlan = $plan
        $script:LastWorkflowPlan = $plan
        Write-ZioskWorkflowPlan -Plan $plan
        if ($PlanOnly) {
            return
        }
        Apply-ZioskWorkflowEffectiveSwitches -Plan $plan
        if ($plan.RequiresHostAdbTools -or $plan.RequiresHostEmulatorTools) {
            Assert-ToolsPresent -RequireAdb $plan.RequiresHostAdbTools -RequireEmulator $plan.RequiresHostEmulatorTools
        }
        if ($plan.RequiresAvdLock) {
            Acquire-AvdExecutionLock -Name $AvdName
        }
        if (Test-RnLaunchProofOnlyMode) {
            Assert-RunningAvdForProof
            if ($BeginRnLaunchProof) {
                Start-RnLaunchProof | Out-Null
                Write-ZioskWorkflowResult -Plan $plan -TerminalState "rn_proof_begun" -Verification @("proof_token_recorded", "not_behavioral_proof")
            }
            elseif ($CompleteRnLaunchProof) {
                Complete-RnLaunchProof -Token $RnLaunchProofToken -ReceiptJson $RnLaunchZtesterReceipt
                Write-ZioskWorkflowResult -Plan $plan -TerminalState "rn_launch_verified" -Verification @("ztester_receipt", "correlated_log_evidence")
            }
            else {
                Invoke-ManualRnLaunchWait
                Write-ZioskWorkflowResult -Plan $plan -TerminalState "manual_rn_diagnostic" -Verification @("human_diagnostic_only")
            }
            return
        }
        Invoke-ZioskWorkflowApply -Plan $plan
        if ($plan.ApplySteps -contains "Start-AvdIfNeeded" -or $plan.ApplySteps -contains "Invoke-EmulatorBoot") {
            Write-Step "Declared apply included Start-AvdIfNeeded"
        }
        Invoke-ZioskWorkflowVerify -Plan $plan
        if ($plan.Profile -in @("Setup", "Boot")) {
            Show-VerificationSummary
        }
        $terminal = [string]$plan.TerminalState
        if ($plan.Profile -eq "Setup") {
            $terminal = $(if ($script:ZappRestartStillRequired) { "restart_required" } else { "ready" })
        }
        Write-ZioskWorkflowResult -Plan $plan -TerminalState $terminal -Verification (Get-ZioskWorkflowVerificationSummary -Plan $plan)
    }
    catch {
        $failed = $true
        Write-Host "[Start-ZioskTestEnv] Startup diagnostics:`n$(Get-OwnedProcessDiagnostics)" -ForegroundColor Yellow
        throw
    }
    finally {
        if ($failed) {
            Stop-UnreadyOwnedProcesses
        }
        Release-AvdExecutionLock
    }
}

if ($MyInvocation.InvocationName -ne ".") {
    Invoke-StartZioskTestEnvMain
}
