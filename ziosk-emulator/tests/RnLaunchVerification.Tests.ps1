$ErrorActionPreference = "Stop"
$script:Failed = 0
$script:Passed = 0

$StartScript = Join-Path $PSScriptRoot "..\scripts\Start-ZioskTestEnv.ps1"
$StartScript = [System.IO.Path]::GetFullPath($StartScript)
$SkillPath = Join-Path $PSScriptRoot "..\skills\run-ziosk-emulator\SKILL.md"
$SkillPath = [System.IO.Path]::GetFullPath($SkillPath)

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) {
        $script:Passed++
        Write-Host "OK  $Name" -ForegroundColor Green
    }
    else {
        $script:Failed++
        Write-Host "FAIL $Name" -ForegroundColor Red
    }
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Match, [string]$Name)
    $threw = $false
    $msg = ""
    try {
        & $Action
    }
    catch {
        $threw = $true
        $msg = [string]$_.Exception.Message
    }
    $ok = $threw -and ($msg -match $Match)
    if (-not $ok) {
        Write-Host "  threw=$threw message=$msg" -ForegroundColor Yellow
    }
    Assert-True -Condition $ok -Name $Name
}

function Assert-NoParseErrors {
    param([string]$Path, [string]$Name)
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    Assert-True -Condition (@($errors).Count -eq 0) -Name $Name
    foreach ($err in @($errors)) {
        Write-Host "  parse: $($err.ToString())" -ForegroundColor Yellow
    }
}

function New-HexToken {
    param([int]$Seed = 1)
    return ("{0:x32}" -f $Seed).Substring(0, 32)
}

function Reset-RnLaunchState {
    $script:PinnedSerial = $null
    $script:PinnedTransportId = $null
    $script:PinnedAvdName = $null
    $script:EmulatorSerial = ""
    $script:AdbRunner = $null
    $script:RnLaunchTokenOverride = $null
    $script:RnLaunchMarkerOverride = $null
    $script:RnLaunchClockUtc = $null
    $script:RnLaunchClockMonoTicks = $null
    $script:RnLaunchLastMachineOutput = $null
    $script:RequireRnLaunch = $false
    $script:BeginRnLaunchProof = $false
    $script:CompleteRnLaunchProof = $false
    $script:ManualRnLaunchWait = $false
    $script:RestartZapp = $false
    $script:RnLaunchProofToken = ""
    $script:RnLaunchZtesterReceipt = ""
    $script:RnLaunchAtomicWriteOverride = $null
    $script:RnLaunchLastZtesterReceipt = $null
    $script:RnLaunchProofCorrelateWindowSec = 10
    $script:RnLaunchProofClockSkewMs = 5000
    $script:FakeLogcat = ""
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.zapp/.ZActivity t1}"
    $script:FakeBootCompleted = "1"
    $script:FakePmZapp = "package:/data/app/com.ttm.zapp.apk"
    $script:FakePmRnzapp = "package:/data/app/com.ttm.rnzapp.apk"
    $script:FakeRnzappDump = @"
Packages:
  Package [com.ttm.rnzapp]
    android.permission.READ_EXTERNAL_STORAGE: granted=true
    android.permission.WRITE_EXTERNAL_STORAGE: granted=true
"@
    $script:FakeDevSettings = @"
<Setting><Name>global.RN.orderentry.enabled</Name><Value>true</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>false</Value></Setting>
"@
    $script:FakeContentInode = "111`n"
    $script:FakeContentDevice = "33`n"
    $script:FakeContentProbe = "FILE:content/Home.fsp`nSPOT:OK`n"
    $script:FakeAppops = "Uid u0:`n  LEGACY_STORAGE: allow`n"
    $script:FakeAppopsExit = 0
    $script:LaunchAvd = $null
    $script:LaunchAvdCalls = 0
    $script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:4
"@
    $script:AdbPlan = New-Object System.Collections.Generic.List[string]
    $script:LastLogcatArgs = @()
    if ($script:AvdLockHeld) {
        Release-AvdExecutionLock
    }
}

function New-ProofDir {
    $root = Join-Path $env:LOCALAPPDATA ("Temp\ziosk-rnproof-" + [guid]::NewGuid().ToString("N"))
    [void][System.IO.Directory]::CreateDirectory($root)
    $script:RnLaunchProofDir = $root
    return $root
}

function Remove-ProofDir([string]$Root) {
    if ($Root -and [System.IO.Directory]::Exists($Root)) {
        try { [System.IO.Directory]::Delete($Root, $true) } catch { }
    }
    $script:RnLaunchProofDir = $null
}

function Set-RnLaunchAdb {
    $script:AdbRunner = {
        param($AllArgs)
        $joined = $AllArgs -join " "
        $script:AdbPlan.Add($joined) | Out-Null
        if ($joined -eq "devices -l") {
            return [pscustomobject]@{ ExitCode = 0; Output = $script:FakeDevicesText }
        }
        if ($joined -match "logcat") {
            $script:LastLogcatArgs = @($AllArgs)
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeLogcat }
        }
        if ($joined -match "dumpsys activity activities") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeForeground }
        }
        if ($joined -match "dumpsys package com\.ttm\.rnzapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeRnzappDump }
        }
        if ($joined -match "appops get") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeAppopsExit; Output = [string]$script:FakeAppops }
        }
        if ($joined -match "pm path com\.ttm\.zapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakePmZapp }
        }
        if ($joined -match "pm path com\.ttm\.rnzapp") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakePmRnzapp }
        }
        if ($joined -match "cat /data/ziosk/Settings_Developer.xml") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeDevSettings }
        }
        if ($joined -match "stat -L -c %i" -and ($joined -match "/data/ziosk" -or $joined -match "/data/media/0/ziosk" -or $joined -match "/sdcard/ziosk")) {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeContentInode }
        }
        if ($joined -match "stat -L -c %d" -and ($joined -match "/data/ziosk" -or $joined -match "/data/media/0/ziosk" -or $joined -match "/sdcard/ziosk")) {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeContentDevice }
        }
        if ($joined -match "find -L /data/ziosk/content" -or $joined -match "SPOT:") {
            return [pscustomobject]@{ ExitCode = 0; Output = [string]$script:FakeContentProbe }
        }
        if ($joined -match "getprop sys.boot_completed") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeBootCompleted)`n" }
        }
        if ($joined -match "getprop ro.kernel.qemu.avd_name" -or $joined -match "getprop ro.boot.qemu.avd_name") {
            return [pscustomobject]@{ ExitCode = 0; Output = "zapp-regression-api29-x86`n" }
        }
        if ($joined -match "getprop ro.product.model") {
            return [pscustomobject]@{ ExitCode = 0; Output = "sdk_gphone_x86`n" }
        }
        if ($joined -match "date ") {
            return [pscustomobject]@{ ExitCode = 0; Output = "09-17 13:10:00`n" }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "ok`n" }
    }
}

function New-ValidZtesterReceipt {
    param(
        [string]$Before = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        [string]$After = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        [string]$TargetRef = "n12",
        [string]$TargetLabel = "Launch RN target",
        [string]$Source = "SampleConcept",
        [string]$Destination = "SampleRnHost",
        [string]$DestPackage = "com.ttm.rnzapp",
        [string]$DestActivity = ".MainActivity"
    )
    $obj = [ordered]@{
        before_observation_id = $Before
        target_ref            = $TargetRef
        target_label          = $TargetLabel
        source_screen         = $Source
        destination_screen    = $Destination
        after_observation_id  = $After
        transition            = [ordered]@{
            change_detected = $true
            package_changed = $true
            source          = [ordered]@{ package = "com.ttm.zapp"; activity = ".ZActivity"; canonical_screen = $Source }
            destination     = [ordered]@{ package = $DestPackage; activity = $DestActivity; canonical_screen = $Destination }
        }
    }
    return ($obj | ConvertTo-Json -Compress -Depth 6)
}

function Complete-TestRnLaunchProof([string]$Token) {
    if ([string]::IsNullOrWhiteSpace($RnLaunchZtesterReceipt)) {
        $script:RnLaunchZtesterReceipt = New-ValidZtesterReceipt
    }
    Complete-RnLaunchProof -Token $Token -ReceiptJson $RnLaunchZtesterReceipt
}

function Pin-RnLaunchAvd {
    Set-PinnedAvdTarget -Target ([pscustomobject]@{
            Serial      = "emulator-5556"
            TransportId = "4"
            AvdName     = "zapp-regression-api29-x86"
        })
}

function New-ProofLog {
    param(
        [Parameter(Mandatory = $true)][string]$Marker,
        [int]$JunkBefore = 20,
        [int]$JunkAfterMarker = 20,
        [int]$GapAfterLaunch = 20,
        [switch]$IncludeLaunch,
        [switch]$IncludePackage,
        [switch]$IncludeDisplayed,
        [switch]$CrashAfter,
        [switch]$EaccesAfter,
        [switch]$UnrelatedCrashAfter,
        [switch]$RnzappFatalAfter,
        [string]$LaunchTime = "09-17 13:10:01.000",
        [string]$PackageTime = "09-17 13:10:02.000",
        [string]$DisplayedTime = "09-17 13:10:02.200",
        [string]$CrashTime = "09-17 13:10:03.000",
        [string]$MarkerTime = "09-17 13:10:00.000",
        [string]$PriorUnrelatedLaunchTime = "",
        [switch]$ReorderPackageBeforeLaunch,
        [string]$ExtraAfter = ""
    )
    $lines = New-Object System.Collections.Generic.List[string]
    for ($i = 1; $i -le $JunkBefore; $i++) {
        $lines.Add("09-17 13:09:00.000 I/spam: before $i") | Out-Null
    }
    $lines.Add("$MarkerTime I/ZioskTestEnv: RNLAUNCH_MARK=$Marker") | Out-Null
    for ($i = 1; $i -le $JunkAfterMarker; $i++) {
        $lines.Add("09-17 13:10:00.100 I/spam: after-mark $i") | Out-Null
    }
    if ($PriorUnrelatedLaunchTime) {
        $lines.Add("$PriorUnrelatedLaunchTime I/DUI: Launching External Application") | Out-Null
        $lines.Add("$PriorUnrelatedLaunchTime I/ActivityTaskManager: START u0 {cmp=com.android.chrome/.Main}") | Out-Null
    }
    $launchLine = "$LaunchTime I/DUI: Launching External Application"
    $packageLine = "$PackageTime I/ActivityTaskManager: START u0 {cmp=com.ttm.rnzapp/.MainActivity}"
    if ($ReorderPackageBeforeLaunch) {
        if ($IncludePackage) { $lines.Add($packageLine) | Out-Null }
        for ($i = 1; $i -le $GapAfterLaunch; $i++) {
            $lines.Add("09-17 13:10:01.100 I/spam: after-launch $i") | Out-Null
        }
        if ($IncludeLaunch) { $lines.Add($launchLine) | Out-Null }
    }
    else {
        if ($IncludeLaunch) { $lines.Add($launchLine) | Out-Null }
        for ($i = 1; $i -le $GapAfterLaunch; $i++) {
            $lines.Add("09-17 13:10:01.100 I/spam: after-launch $i") | Out-Null
        }
        if ($IncludePackage) { $lines.Add($packageLine) | Out-Null }
    }
    if ($IncludeDisplayed) {
        $lines.Add("$DisplayedTime I/ActivityManager: Displayed com.ttm.rnzapp/.MainActivity: +120ms") | Out-Null
    }
    if ($ExtraAfter) {
        $lines.Add($ExtraAfter) | Out-Null
    }
    if ($CrashAfter) {
        $lines.Add("$CrashTime E/AndroidRuntime: FATAL EXCEPTION: main") | Out-Null
    }
    if ($RnzappFatalAfter) {
        $lines.Add("$CrashTime E/AndroidRuntime: FATAL EXCEPTION: main") | Out-Null
        $lines.Add("$CrashTime E/AndroidRuntime: Process: com.ttm.rnzapp, PID: 4321") | Out-Null
    }
    if ($UnrelatedCrashAfter) {
        $lines.Add("$CrashTime E/AndroidRuntime: FATAL EXCEPTION: main") | Out-Null
        $lines.Add("$CrashTime E/AndroidRuntime: Process: com.android.chrome, PID: 99") | Out-Null
    }
    if ($EaccesAfter) {
        $lines.Add("$CrashTime E/rnzapp: open failed: EACCES (Permission denied) /storage/emulated/0/ziosk") | Out-Null
    }
    return ($lines -join "`n")
}

function Get-Machine([string]$Key) {
    if (-not $script:RnLaunchLastMachineOutput) {
        return $null
    }
    return $script:RnLaunchLastMachineOutput[$Key]
}

Assert-NoParseErrors -Path $StartScript -Name "Start-ZioskTestEnv.ps1 parses"
Assert-NoParseErrors -Path $PSCommandPath -Name "RnLaunchVerification.Tests.ps1 parses"

. $StartScript

$diningSrc = ${function:Assert-DiningReady}.ToString()
$mainSrc = ${function:Invoke-StartZioskTestEnvMain}.ToString()
$gatherSrc = ${function:Get-LogcatSinceRnLaunchBoundary}.ToString()
$restartSrc = ${function:Restart-ZappIfRequested}.ToString()
$manualSrc = ${function:Invoke-ManualRnLaunchWait}.ToString()
$beginSrc = ${function:Start-RnLaunchProof}.ToString()
$completeSrc = ${function:Complete-RnLaunchProof}.ToString()
$skillText = Get-Content -LiteralPath $SkillPath -Raw -Encoding UTF8

Assert-True -Condition ($diningSrc -notmatch "Start-Sleep") -Name "dining-ready has no wait"
Assert-True -Condition ($diningSrc -notmatch "Wait-RnLaunch|RequireRnLaunch|90s") -Name "dining-ready has no manual tap path"
Assert-True -Condition ($diningSrc -match "not RN behavioral proof") -Name "dining-ready says setup is not RN proof"
Assert-True -Condition ($mainSrc -match "Assert-RnLaunchSwitchContract") -Name "main rejects -RequireRnLaunch before setup"
Assert-True -Condition ($mainSrc -match "Test-RnLaunchProofOnlyMode" -and $mainSrc -match "Assert-RunningAvdForProof") -Name "main proof-only path resolves a running AVD"
$proofPinIdx = $mainSrc.IndexOf("Assert-RunningAvdForProof")
$startAvdIdx = $mainSrc.IndexOf("Start-AvdIfNeeded")
Assert-True -Condition ($proofPinIdx -ge 0 -and $startAvdIdx -gt $proofPinIdx) -Name "proof-only AVD resolve happens before any AVD launch"
Assert-True -Condition ($beginSrc -match "Assert-RnLaunchProofReady") -Name "begin requires proof-ready preconditions"
Assert-True -Condition ($beginSrc -notmatch "pm grant" -and ${function:Assert-RnLaunchProofReady}.ToString() -notmatch "pm grant") -Name "begin proof-ready checks do not grant permissions"
Assert-True -Condition (${function:Assert-RnLaunchProofReady}.ToString() -match "Assert-RnzappLegacyStorageAllowed") -Name "begin proof-ready checks LEGACY_STORAGE via helper"
Assert-True -Condition (${function:Assert-RnzappLegacyStorageAllowed}.ToString() -match "appops get" -and ${function:Assert-RnzappLegacyStorageAllowed}.ToString() -notmatch "appops set") -Name "LEGACY_STORAGE proof check is read-only appops get"
Assert-True -Condition (${function:Assert-RnLaunchProofReady}.ToString() -notmatch "appops set") -Name "proof-ready does not set appops"
Assert-True -Condition (${function:Assert-RnLaunchProofReady}.ToString() -match "Test-RnLaunchProofDeveloperSettings") -Name "proof-ready parses developer setting values"
Assert-True -Condition ($completeSrc -match "Get-RnLaunchLogTimeReference" -and $completeSrc -match "ReferenceUtc") -Name "complete threads record UTC into evidence"
Assert-True -Condition ($completeSrc -match "ConvertFrom-RnLaunchZtesterReceipt") -Name "complete requires a ztester receipt"
Assert-True -Condition ($completeSrc.IndexOf("ConvertFrom-RnLaunchZtesterReceipt") -lt $completeSrc.IndexOf("Get-LogcatSinceRnLaunchBoundary")) -Name "complete rejects a bad receipt before log evaluation"
Assert-True -Condition ($mainSrc -match "BeginRnLaunchProof" -and $mainSrc -match "CompleteRnLaunchProof") -Name "main branches to two-phase proof"
Assert-True -Condition ($gatherSrc -notmatch '-t 2000' -and $gatherSrc -notmatch '-t", "2000' -and $gatherSrc -notmatch "-t', '2000") -Name "proof logcat gatherer has no fixed -t count"
Assert-True -Condition ($gatherSrc -match 'logcat", "-d", "-v", "time"') -Name "proof logcat uses dump + time format"
Assert-True -Condition ($restartSrc -match "force-stop com\.ttm\.zapp" -and $restartSrc -notmatch "force-stop com\.ttm\.rnzapp") -Name "restart gate is unchanged"
Assert-True -Condition ($beginSrc -notmatch "Start-Sleep" -and $completeSrc -notmatch "Start-Sleep") -Name "begin/complete do not wait for a tap"
Assert-True -Condition ($manualSrc -match "manual_diagnostic" -and $manualSrc -match "AUTOMATED" -and $manualSrc -match "not automated proof") -Name "manual wait is labeled diagnostic only"
Assert-True -Condition ($manualSrc -notmatch "RN_LAUNCH_PROOF_STATE\s*=\s*`"verified`"" -and $manualSrc -match 'VERIFIED\s+=\s+"false"') -Name "manual wait never reports verified automated proof"
Assert-True -Condition ($skillText -notmatch "tap a Cheddars OE / drinks tile during the 90s wait") -Name "skill no longer asks a human to tap during a 90s wait"
Assert-True -Condition ($skillText -match "BeginRnLaunchProof" -and $skillText -match "CompleteRnLaunchProof" -and $skillText -match "ztester") -Name "skill encodes begin then ztester then complete"
Assert-True -Condition ($skillText -match "behavioral proof not completed") -Name "skill fails closed without ztester/semantic target"
Assert-True -Condition ($skillText -match "target_ref" -and $skillText -match "canonical" -and $skillText -match "target_label") -Name "skill requires semantic target confirmation"
Assert-True -Condition ($skillText -match "appops get" -and $skillText -match "LEGACY_STORAGE") -Name "skill requires read-only LEGACY_STORAGE appops get"
Assert-True -Condition ($skillText -match "live hierarchy" -and $skillText -match "com\.ttm\.rnzapp") -Name "skill selects a live-hierarchy rnzapp control"
Assert-True -Condition ($skillText -notmatch "Cheddars OE/drinks" -and $skillText -notmatch "known Cheddars OE") -Name "skill proof steps are not restaurant-tile specific"
Assert-True -Condition (${function:Test-RnLaunchRnzappDestination}.ToString() -notmatch "orderentry|drinks|rnoe") -Name "rnzapp destination contract does not match restaurant vocabulary"
Assert-True -Condition (${function:ConvertFrom-RnLaunchZtesterReceipt}.ToString() -notmatch "human/contextual label" -and ${function:ConvertFrom-RnLaunchZtesterReceipt}.ToString() -match "Test-RnLaunchRnzappDestination") -Name "receipt validation does not require a content-specific label"
Assert-True -Condition ($skillText -match "Do not coordinate-tap" -or $skillText -match "Do not android_tap") -Name "skill forbids coordinate tap as proof"
Assert-True -Condition ($skillText -match "RnLaunchZtesterReceipt" -and $skillText -match "before_observation_id" -and $skillText -match "after_observation_id") -Name "skill complete command requires the ztester receipt fields"
Assert-True -Condition ($skillText -match "never launch an AVD" -or $skillText -match "never launches an AVD") -Name "skill says proof-only never launches an AVD"

Reset-RnLaunchState
$RequireRnLaunch = $true
Assert-Throws -Action { Assert-RnLaunchSwitchContract } -Match "two-phase proof" -Name "-RequireRnLaunch fails with migration guidance"
$RequireRnLaunch = $false
$BeginRnLaunchProof = $true
$CompleteRnLaunchProof = $true
Assert-Throws -Action { Assert-RnLaunchSwitchContract } -Match "Cannot combine" -Name "begin+complete in one invocation fails"
$CompleteRnLaunchProof = $false
$RestartZapp = $true
Assert-Throws -Action { Assert-RnLaunchSwitchContract } -Match "Restart in its own invocation" -Name "restart cannot share an invocation with proof"
$RestartZapp = $false
$BeginRnLaunchProof = $false
$CompleteRnLaunchProof = $true
$RnLaunchProofToken = ""
Assert-Throws -Action { Assert-RnLaunchSwitchContract } -Match "RnLaunchProofToken" -Name "complete without token fails closed"
$RnLaunchProofToken = (New-HexToken 1)
$RnLaunchZtesterReceipt = ""
Assert-Throws -Action { Assert-RnLaunchSwitchContract } -Match "RnLaunchZtesterReceipt" -Name "complete without ztester receipt fails closed"
$CompleteRnLaunchProof = $false
$RnLaunchProofToken = ""

$proofRoot = New-ProofDir
try {
    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd

    $t1 = Start-RnLaunchProof
    $firstPath = Join-Path $proofRoot ($t1 + ".json")
    $firstJson = Get-Content -LiteralPath $firstPath -Raw -Encoding UTF8
    $firstRecord = $firstJson | ConvertFrom-Json
    Assert-True -Condition (Test-RnLaunchProofTokenFormat $t1) -Name "begin token is 32 hex chars"
    Assert-True -Condition ($t1 -ne (Start-RnLaunchProof)) -Name "begin tokens are random across runs"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -eq "begun") -Name "begin machine output state is begun"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_VERIFIED") -eq "false") -Name "begin is never represented as verified proof"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_AUTOMATED") -eq "false") -Name "begin is not automated proof"
    Assert-True -Condition ($firstRecord.serial -eq "emulator-5556" -and $firstRecord.transportId -eq "4" -and $firstRecord.avdName -eq "zapp-regression-api29-x86") -Name "begin record is identity-bound"
    Assert-True -Condition ($firstRecord.marker -and $firstRecord.startedUtc -and $firstRecord.startedMonoTicks -and $firstRecord.state -eq "begun") -Name "begin record has marker and clock boundary"
    Assert-True -Condition ([System.IO.File]::Exists($firstPath)) -Name "begin record is persisted"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $fixed = New-HexToken 42
    $script:RnLaunchTokenOverride = $fixed
    $preexisting = Join-Path $proofRoot ($fixed + ".json")
    [System.IO.File]::WriteAllText($preexisting, "do-not-overwrite")
    Assert-Throws -Action { Start-RnLaunchProof } -Match "not persisted atomically" -Name "begin refuses to overwrite an existing token file"
    Assert-True -Condition ([System.IO.File]::ReadAllText($preexisting) -eq "do-not-overwrite") -Name "failed atomic begin leaves the existing file unchanged"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "markinterleave001"
    $tokenBig = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "markinterleave001" -JunkBefore 100 -JunkAfterMarker 2100 -GapAfterLaunch 80 -IncludeLaunch -IncludePackage -IncludeDisplayed
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.rnzapp/.MainActivity t9}"
    Complete-TestRnLaunchProof $tokenBig
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -eq "verified") -Name "complete succeeds with interleaved >2000-line logs"
    $joinedLogcat = $script:LastLogcatArgs -join " "
    Assert-True -Condition ($joinedLogcat -match "logcat" -and $joinedLogcat -notmatch "-t 2000" -and $joinedLogcat -notmatch "-t 800") -Name "complete logcat does not use a fixed tail count"
    Assert-True -Condition (-not [System.IO.File]::Exists((Join-Path $proofRoot ($tokenBig + ".json")))) -Name "success consumes the begun record"
    Assert-True -Condition (-not [System.IO.File]::Exists((Join-Path $proofRoot ($tokenBig + ".json.claimed")))) -Name "success removes the claimed record"
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenBig } -Match "not found|already consumed" -Name "successful token cannot be completed again"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "markseparated002"
    $tokenSep = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "markseparated002" -JunkAfterMarker 30 -GapAfterLaunch 500 -IncludeLaunch -IncludePackage -IncludeDisplayed
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.zapp/.ZActivity t1}"
    Complete-TestRnLaunchProof $tokenSep
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -eq "verified") -Name "launch and package separated by many lines still succeeds"

    $fiveLine = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "adj" -JunkAfterMarker 2 -GapAfterLaunch 40 -IncludeLaunch -IncludePackage -IncludeDisplayed) -Marker "adj" -Foreground ""
    Assert-True -Condition ($fiveLine.Passed) -Name "evidence does not require five-line adjacency"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    Assert-Throws -Action { Complete-TestRnLaunchProof (New-HexToken 99) } -Match "not found" -Name "missing token fails"
    Assert-Throws -Action { Complete-TestRnLaunchProof "not-a-token" } -Match "malformed" -Name "malformed token format fails"

    $script:RnLaunchMarkerOverride = "markmalformed003"
    $tokenBad = Start-RnLaunchProof
    [System.IO.File]::WriteAllText((Join-Path $proofRoot ($tokenBad + ".json")), "{not-json")
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenBad } -Match "malformed" -Name "malformed proof record fails"
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenBad } -Match "already consumed|not found" -Name "malformed failed token cannot be replayed"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchClockUtc = [datetime]::UtcNow
    $script:RnLaunchClockMonoTicks = [System.Diagnostics.Stopwatch]::GetTimestamp()
    $script:RnLaunchMarkerOverride = "markstale004"
    $tokenStale = Start-RnLaunchProof
    $script:RnLaunchClockUtc = $script:RnLaunchClockUtc.AddMinutes(11)
    $script:RnLaunchClockMonoTicks = [int64]$script:RnLaunchClockMonoTicks + ([int64][System.Diagnostics.Stopwatch]::Frequency * 11 * 60)
    $script:FakeLogcat = New-ProofLog -Marker "markstale004" -IncludeLaunch -IncludePackage -IncludeDisplayed
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenStale } -Match "expired" -Name "stale/expired token fails"
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenStale } -Match "already consumed|not found" -Name "expired token cannot be replayed"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "markmismatch005"
    $tokenMis = Start-RnLaunchProof
    $script:PinnedSerial = "emulator-5554"
    $script:PinnedTransportId = "3"
    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
"@
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenMis } -Match "different AVD/serial/transport" -Name "mismatched identity fails"
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenMis } -Match "already consumed|not found" -Name "mismatched token cannot be replayed"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "markcrash006"
    $tokenCrash = Start-RnLaunchProof
    $huge = New-ProofLog -Marker "markcrash006" -JunkAfterMarker 2500 -IncludeLaunch -IncludePackage -IncludeDisplayed -EaccesAfter
    $script:FakeLogcat = $huge
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.rnzapp/.MainActivity t9}"
    $crashMsg = ""
    try {
        Complete-TestRnLaunchProof $tokenCrash
    }
    catch {
        $crashMsg = [string]$_.Exception.Message
    }
    Assert-True -Condition ($crashMsg -match "EACCES|crash_or_eacces|behavioral proof not completed") -Name "EACCES after marker fails"
    Assert-True -Condition ($crashMsg -notmatch "after-mark 1") -Name "failure message does not dump unlimited logcat"
    $diag = Get-Machine "RN_LAUNCH_PROOF_DIAGNOSTICS"
    Assert-True -Condition ($diag -and [System.IO.File]::Exists($diag)) -Name "failure writes a bounded diagnostics path"
    $diagItem = Get-Item -LiteralPath $diag
    Assert-True -Condition ($diagItem.Length -le 131072) -Name "diagnostics artifact is byte-bounded"
    $diagText = [System.IO.File]::ReadAllText($diag)
    Assert-True -Condition ($diagText -match "REASON=" -and $diagText -match "EACCES|crash_or_eacces") -Name "diagnostics include a machine-readable reason"
    Assert-True -Condition ([System.IO.File]::Exists((Join-Path $proofRoot ($tokenCrash + ".failed.json")))) -Name "failed complete retains a consumed failed sidecar"
    Assert-True -Condition (-not [System.IO.File]::Exists((Join-Path $proofRoot ($tokenCrash + ".json")))) -Name "failed complete does not leave a reusable begun record"
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenCrash } -Match "already consumed|not found" -Name "failed token cannot be replayed"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "marknosemantic007"
    $tokenNone = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "marknosemantic007" -JunkAfterMarker 40
    $noClick = ""
    try {
        Complete-TestRnLaunchProof $tokenNone
    }
    catch {
        $noClick = [string]$_.Exception.Message
    }
    Assert-True -Condition ($noClick -match "behavioral proof not completed") -Name "complete without a semantic transition is not proof"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_VERIFIED") -eq "false") -Name "no-click complete never sets verified"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -ne "verified") -Name "no-click complete state is not verified"

    $emptyEvidence = Test-RnLaunchProofEvidence -Log "noise only" -Marker "never" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition (-not $emptyEvidence.Passed -and $emptyEvidence.ReasonCode -eq "missing_marker") -Name "foreground without a post-marker window is not proof"

    $pureEval = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "eval" -IncludeLaunch -IncludePackage -IncludeDisplayed) -Marker "eval" -Foreground ""
    Assert-True -Condition ($pureEval.Passed -and $pureEval.Rules.marker_found -and $pureEval.Rules.launch_message -and $pureEval.Rules.package_transition -and $pureEval.Rules.foreground_or_process -and $pureEval.Rules.no_crash_after_marker) -Name "evidence rules are explicit and machine-readable"

    $distant = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "dist" -IncludeLaunch -IncludePackage -IncludeDisplayed -PackageTime "09-17 13:10:25.000" -DisplayedTime "09-17 13:10:26.000") -Marker "dist" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition (-not $distant.Passed -and $distant.ReasonCode -eq "uncorrelated_or_missing_package_transition") -Name "unrelated launch plus distant rnzapp noise fails correlation"

    $reordered = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "reord" -IncludeLaunch -IncludePackage -ReorderPackageBeforeLaunch) -Marker "reord" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition (-not $reordered.Passed) -Name "reordered launch/package lines fail correlation"

    $twoLaunch = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "two1" -IncludeLaunch -IncludePackage -IncludeDisplayed -PriorUnrelatedLaunchTime "09-17 13:10:01.000" -LaunchTime "09-17 13:10:12.000" -PackageTime "09-17 13:10:12.200" -DisplayedTime "09-17 13:10:12.400") -Marker "two1" -Foreground ""
    Assert-True -Condition ($twoLaunch.Passed) -Name "unrelated first launch then valid RN launch passes"

    $yearRef = [datetime]::SpecifyKind((New-Object datetime (2026, 12, 31, 23, 59, 0)), [DateTimeKind]::Utc)
    $rollPass = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "ny1" -IncludeLaunch -IncludePackage -IncludeDisplayed -MarkerTime "12-31 23:59:00.000" -LaunchTime "12-31 23:59:55.000" -PackageTime "01-01 00:00:02.000" -DisplayedTime "01-01 00:00:03.000") -Marker "ny1" -Foreground "" -ReferenceUtc $yearRef
    Assert-True -Condition ($rollPass.Passed) -Name "Dec31-to-Jan1 correlated launch passes with inferred year"

    $rollFail = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "ny2" -IncludeLaunch -IncludePackage -IncludeDisplayed -MarkerTime "12-31 23:59:00.000" -LaunchTime "01-01 00:00:05.000" -PackageTime "12-31 23:59:50.000" -DisplayedTime "12-31 23:59:51.000") -Marker "ny2" -Foreground "com.ttm.rnzapp/.MainActivity" -ReferenceUtc $yearRef
    Assert-True -Condition (-not $rollFail.Passed) -Name "genuinely reordered Dec31/Jan1 timestamps fail correlation"

    $interleaved = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "inter" -JunkAfterMarker 80 -GapAfterLaunch 120 -IncludeLaunch -IncludePackage -IncludeDisplayed) -Marker "inter" -Foreground ""
    Assert-True -Condition ($interleaved.Passed) -Name "heavily interleaved but time-correlated lines pass"

    $unrelatedCrash = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "uchrome" -IncludeLaunch -IncludePackage -IncludeDisplayed -UnrelatedCrashAfter) -Marker "uchrome" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition ($unrelatedCrash.Passed) -Name "unrelated app crash after marker does not fail RN proof"

    $rnFatal = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "rnfatal" -IncludeLaunch -IncludePackage -IncludeDisplayed -RnzappFatalAfter) -Marker "rnfatal" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition (-not $rnFatal.Passed -and $rnFatal.ReasonCode -eq "crash_or_eacces_after_marker") -Name "rnzapp AndroidRuntime FATAL fails RN proof"

    $eacces = Test-RnLaunchProofEvidence -Log (New-ProofLog -Marker "eacces" -IncludeLaunch -IncludePackage -IncludeDisplayed -EaccesAfter) -Marker "eacces" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition (-not $eacces.Passed) -Name "EACCES on Ziosk storage fails RN proof"

    $unrelatedEaccesLog = New-ProofLog -Marker "ueacc" -IncludeLaunch -IncludePackage -IncludeDisplayed -ExtraAfter "09-17 13:10:03.000 E/chrome: open failed: EACCES (Permission denied) /data/data/com.android.chrome/files"
    $unrelatedEacces = Test-RnLaunchProofEvidence -Log $unrelatedEaccesLog -Marker "ueacc" -Foreground "com.ttm.rnzapp/.MainActivity"
    Assert-True -Condition ($unrelatedEacces.Passed) -Name "unrelated EACCES does not fail RN proof"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    $script:LaunchAvd = { $script:LaunchAvdCalls++ }
    $script:FakeDevicesText = "List of devices attached`n"
    Assert-Throws -Action { Assert-RunningAvdForProof } -Match "never launches an AVD|not running" -Name "proof-only fails when the AVD is absent"
    Assert-True -Condition ($script:LaunchAvdCalls -eq 0) -Name "absent AVD proof-only path does not launch"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    $script:LaunchAvd = { $script:LaunchAvdCalls++ }
    $script:FakeDevicesText = @"
List of devices attached
emulator-5556          offline product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:4
"@
    Assert-Throws -Action { Assert-RunningAvdForProof } -Match "offline|never launches" -Name "proof-only fails when the emulator is offline"
    Assert-True -Condition ($script:LaunchAvdCalls -eq 0) -Name "offline AVD proof-only path does not launch"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    $script:LaunchAvd = { $script:LaunchAvdCalls++ }
    $script:FakeBootCompleted = "0"
    Assert-Throws -Action { Assert-RunningAvdForProof } -Match "not booted" -Name "proof-only fails when boot_completed is not 1"
    Assert-True -Condition ($script:LaunchAvdCalls -eq 0) -Name "unbooted AVD proof-only path does not launch"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    $script:LaunchAvd = { $script:LaunchAvdCalls++ }
    Assert-RunningAvdForProof
    Assert-True -Condition ($script:PinnedSerial -eq "emulator-5556" -and $script:PinnedTransportId -eq "4") -Name "proof-only pins the already-running AVD and numeric transport"
    Assert-True -Condition ($script:LaunchAvdCalls -eq 0) -Name "running booted AVD is not launched in proof-only mode"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.google.android.apps.nexuslauncher/.NexusLauncherActivity t1}"
    $beforeBegin = @(Get-ChildItem -LiteralPath $proofRoot -Filter "*.json").Count
    Assert-Throws -Action { Start-RnLaunchProof } -Match "ZActivity" -Name "begin fails when ZActivity is not foreground"
    $afterBegin = @(Get-ChildItem -LiteralPath $proofRoot -Filter "*.json").Count
    Assert-True -Condition ($afterBegin -eq $beforeBegin) -Name "begin does not write a token when not proof-ready"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakePmRnzapp = ""
    Assert-Throws -Action { Start-RnLaunchProof } -Match "rnzapp is not installed" -Name "begin fails when rnzapp is missing"
    Assert-True -Condition (@($script:AdbPlan | Where-Object { $_ -match "pm grant" }).Count -eq 0) -Name "failed begin does not grant permissions"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "markreceipt008"
    $tokenReceipt = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "markreceipt008" -IncludeLaunch -IncludePackage -IncludeDisplayed
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.rnzapp/.MainActivity t9}"
    $begunPath = Join-Path $proofRoot ($tokenReceipt + ".json")
    Assert-Throws -Action { Complete-RnLaunchProof -Token $tokenReceipt -ReceiptJson "" } -Match "receipt is missing" -Name "complete without receipt fails before log evaluation"
    Assert-True -Condition ([System.IO.File]::Exists($begunPath)) -Name "missing receipt does not consume the token"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_AUTOMATED") -eq "false") -Name "missing receipt never claims AUTOMATED=true"

    $coord = '{"before_observation_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","after_observation_id":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","x":412,"y":880,"target_ref":"n12","source_screen":"home","destination_screen":"oe","transition":{"change_detected":true}}'
    Assert-Throws -Action { Complete-RnLaunchProof -Token $tokenReceipt -ReceiptJson $coord } -Match "coordinate" -Name "coordinate receipt is rejected"
    Assert-True -Condition ([System.IO.File]::Exists($begunPath)) -Name "coordinate receipt does not consume the token"

    $script:RnLaunchZtesterReceipt = New-ValidZtesterReceipt
    Complete-TestRnLaunchProof $tokenReceipt
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_AUTOMATED") -eq "true") -Name "valid receipt plus correlated logs claims AUTOMATED=true"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_ZTESTER_TARGET_REF") -eq "n12") -Name "machine output includes the ztester target_ref"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_ZTESTER_TARGET_LABEL") -eq "Launch RN target") -Name "machine output records optional diagnostic target label"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_ZTESTER_DESTINATION_PACKAGE") -eq "com.ttm.rnzapp") -Name "machine output includes the destination package"
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_ZTESTER_BEFORE_OBSERVATION_ID") -eq "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") -Name "machine output includes the before observation id"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchMarkerOverride = "marksidecarrx"
    $tokenSide = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "marksidecarrx" -JunkAfterMarker 40
    try { Complete-TestRnLaunchProof $tokenSide } catch { }
    $side = Get-Content -LiteralPath (Join-Path $proofRoot ($tokenSide + ".failed.json")) -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True -Condition ($side.ztesterReceipt.targetRef -eq "n12" -and $side.ztesterReceipt.token -eq $tokenSide) -Name "failed sidecar binds the ztester receipt to the token/identity"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $startUtc = [datetime]::UtcNow
    $startMono = [System.Diagnostics.Stopwatch]::GetTimestamp()
    $script:RnLaunchClockUtc = $startUtc
    $script:RnLaunchClockMonoTicks = $startMono
    $script:RnLaunchMarkerOverride = "markmonoback"
    $tokenMono = Start-RnLaunchProof
    $script:RnLaunchClockUtc = $startUtc.AddSeconds(2)
    $script:RnLaunchClockMonoTicks = [int64]($startMono - ([System.Diagnostics.Stopwatch]::Frequency * 5))
    $script:FakeLogcat = New-ProofLog -Marker "markmonoback" -IncludeLaunch -IncludePackage -IncludeDisplayed
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.rnzapp/.MainActivity t9}"
    Complete-TestRnLaunchProof $tokenMono
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -eq "verified") -Name "backward monotonic clock falls back to valid UTC"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $futureStart = [datetime]::UtcNow
    $script:RnLaunchClockUtc = $futureStart
    $script:RnLaunchClockMonoTicks = [System.Diagnostics.Stopwatch]::GetTimestamp()
    $script:RnLaunchMarkerOverride = "markfuture"
    $tokenFuture = Start-RnLaunchProof
    $script:RnLaunchClockUtc = $futureStart.AddMinutes(-2)
    $script:FakeLogcat = New-ProofLog -Marker "markfuture" -IncludeLaunch -IncludePackage -IncludeDisplayed
    Assert-Throws -Action { Complete-TestRnLaunchProof $tokenFuture } -Match "future" -Name "future-started records are rejected beyond clock skew"

    $settingsTrue = Test-RnLaunchProofDeveloperSettings -XmlText $script:FakeDevSettings
    Assert-True -Condition ($settingsTrue.Passed) -Name "developer settings true/false dining pair is valid"

    $settingsOeFalse = Test-RnLaunchProofDeveloperSettings -XmlText @"
<Setting><Name>global.RN.orderentry.enabled</Name><Value>false</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>false</Value></Setting>
"@
    Assert-True -Condition (-not $settingsOeFalse.Passed -and $settingsOeFalse.Reason -eq "settings_orderentry_disabled") -Name "developer settings reject orderentry false"

    $settingsDemoTrue = Test-RnLaunchProofDeveloperSettings -XmlText @"
<Setting><Name>global.RN.orderentry.enabled</Name><Value>true</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>true</Value></Setting>
"@
    Assert-True -Condition (-not $settingsDemoTrue.Passed -and $settingsDemoTrue.Reason -eq "settings_demomode_enabled") -Name "developer settings reject DemoMode true"

    $settingsLoose = Test-RnLaunchProofDeveloperSettings -XmlText @"
<Setting><Name>notes</Name><Value>see global.RN.orderentry.enabled</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>false</Value></Setting>
"@
    Assert-True -Condition (-not $settingsLoose.Passed -and $settingsLoose.Reason -eq "settings_orderentry_missing") -Name "developer settings do not accept the key inside another value"

    $settingsBad = Test-RnLaunchProofDeveloperSettings -XmlText "{not-xml"
    Assert-True -Condition (-not $settingsBad.Passed -and $settingsBad.Reason -eq "settings_malformed") -Name "developer settings reject malformed XML"

    Assert-True -Condition (Test-RnzappLegacyStorageAllowed "LEGACY_STORAGE: allow") -Name "LEGACY_STORAGE allow is accepted"
    Assert-True -Condition (-not (Test-RnzappLegacyStorageAllowed "LEGACY_STORAGE: ignore")) -Name "LEGACY_STORAGE ignore is rejected"
    Assert-True -Condition (-not (Test-RnzappLegacyStorageAllowed "error: unknown op")) -Name "LEGACY_STORAGE error text is rejected"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakeDevSettings = @"
<Setting><Name>global.RN.orderentry.enabled</Name><Value>false</Value></Setting>
<Setting><Name>Global.DemoMode</Name><Value>false</Value></Setting>
"@
    Assert-Throws -Action { Start-RnLaunchProof } -Match "orderentry.enabled must be true" -Name "begin fails when orderentry setting is false"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakeDevSettings = "{broken"
    Assert-Throws -Action { Start-RnLaunchProof } -Match "malformed" -Name "begin fails when Settings_Developer.xml is malformed"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakeAppops = "LEGACY_STORAGE: ignore"
    Assert-Throws -Action { Start-RnLaunchProof } -Match "LEGACY_STORAGE is not allow" -Name "begin fails when LEGACY_STORAGE is ignore"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:FakeAppopsExit = 1
    $script:FakeAppops = "error: cannot get"
    Assert-Throws -Action { Start-RnLaunchProof } -Match "appops get LEGACY_STORAGE failed" -Name "begin fails when appops get errors"
    Assert-True -Condition (@($script:AdbPlan | Where-Object { $_ -match "appops set" }).Count -eq 0) -Name "failed appops get begin does not set appops"

    Assert-True -Condition (Test-RnLaunchRnzappDestination -DestScreen "SampleRnHost" -DestPackage "com.ttm.rnzapp" -DestActivity ".MainActivity") -Name "rnzapp package identity is the destination contract"
    Assert-True -Condition (-not (Test-RnLaunchRnzappDestination -DestScreen "order_entry" -DestPackage "" -DestActivity "drinks")) -Name "content-screen wording is not an rnzapp destination contract"

    $okReceipt = ConvertFrom-RnLaunchZtesterReceipt -Json (New-ValidZtesterReceipt)
    Assert-True -Condition ($okReceipt.Ok -and $okReceipt.Receipt.destinationPackage -eq "com.ttm.rnzapp") -Name "receipt with rnzapp destination package is accepted"
    Assert-True -Condition ($okReceipt.Receipt.targetLabel -eq "Launch RN target") -Name "optional diagnostic target label is recorded without vocabulary matching"

    $arbitrary = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        target_label          = "Launch other app"
        source_screen         = "SampleConcept"
        destination_screen    = "other_host"
        transition            = @{
            change_detected = $true
            source          = @{ package = "com.ttm.zapp"; activity = ".ZActivity"; canonical_screen = "SampleConcept" }
            destination     = @{ package = "com.android.chrome"; activity = ".Main"; canonical_screen = "other_host" }
        }
    } | ConvertTo-Json -Compress -Depth 6
    $arb = ConvertFrom-RnLaunchZtesterReceipt -Json $arbitrary
    Assert-True -Condition (-not $arb.Ok -and $arb.Message -match "com\.ttm\.rnzapp") -Name "arbitrary click receipt to another app is rejected"

    $namedScreenOnly = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        source_screen         = "SampleConcept"
        destination_screen    = "SampleOtherHost"
        transition            = @{
            change_detected = $true
            source          = @{ package = "com.ttm.zapp"; activity = ".ZActivity"; canonical_screen = "SampleConcept" }
            destination     = @{ package = "com.android.chrome"; activity = ".Main"; canonical_screen = "SampleOtherHost" }
        }
    } | ConvertTo-Json -Compress -Depth 6
    $namedOnly = ConvertFrom-RnLaunchZtesterReceipt -Json $namedScreenOnly
    Assert-True -Condition (-not $namedOnly.Ok) -Name "destination canonical screen name alone is not rnzapp proof"

    $noLabel = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        source_screen         = "SampleConcept"
        destination_screen    = "SampleRnHost"
        transition            = @{
            change_detected = $true
            source          = @{ package = "com.ttm.zapp"; activity = ".ZActivity"; canonical_screen = "SampleConcept" }
            destination     = @{ package = "com.ttm.rnzapp"; activity = ".MainActivity"; canonical_screen = "SampleRnHost" }
        }
    } | ConvertTo-Json -Compress -Depth 6
    $missingLabel = ConvertFrom-RnLaunchZtesterReceipt -Json $noLabel
    Assert-True -Condition ($missingLabel.Ok) -Name "receipt without a diagnostic label is accepted when selector and rnzapp dest exist"

    $identical = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        target_label          = "Launch RN target"
        source_screen         = "SampleRnHost"
        destination_screen    = "SampleRnHost"
        transition            = @{
            source      = @{ package = "com.ttm.rnzapp"; activity = ".MainActivity"; canonical_screen = "SampleRnHost" }
            destination = @{ package = "com.ttm.rnzapp"; activity = ".MainActivity"; canonical_screen = "SampleRnHost" }
        }
    } | ConvertTo-Json -Compress -Depth 6
    $sameId = ConvertFrom-RnLaunchZtesterReceipt -Json $identical
    Assert-True -Condition (-not $sameId.Ok -and $sameId.Message -match "detected UI change") -Name "identical source and destination without a change flag is rejected"

    $identicalFlag = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        target_label          = "Launch RN target"
        source_screen         = "SampleRnHost"
        destination_screen    = "SampleRnHost"
        transition            = @{
            change_detected = $true
            source          = @{ package = "com.ttm.rnzapp"; activity = ".MainActivity"; canonical_screen = "SampleRnHost" }
            destination     = @{ package = "com.ttm.rnzapp"; activity = ".MainActivity"; canonical_screen = "SampleRnHost" }
        }
    } | ConvertTo-Json -Compress -Depth 6
    $sameFlag = ConvertFrom-RnLaunchZtesterReceipt -Json $identicalFlag
    Assert-True -Condition ($sameFlag.Ok) -Name "identical identity with explicit change_detected true is accepted"

    $stringOk = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        target_label          = "Launch RN target"
        source_screen         = "SampleConcept"
        destination_screen    = "com.ttm.rnzapp/.MainActivity"
        transition            = "package_changed"
    } | ConvertTo-Json -Compress -Depth 6
    $strPass = ConvertFrom-RnLaunchZtesterReceipt -Json $stringOk
    Assert-True -Condition ($strPass.Ok) -Name "recognized string transition is accepted"

    $stringBad = @{
        before_observation_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        after_observation_id  = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        target_ref            = "n12"
        target_label          = "Launch RN target"
        source_screen         = "SampleConcept"
        destination_screen    = "com.ttm.rnzapp/.MainActivity"
        transition            = "clicked something"
    } | ConvertTo-Json -Compress -Depth 6
    $strFail = ConvertFrom-RnLaunchZtesterReceipt -Json $stringBad
    Assert-True -Condition (-not $strFail.Ok -and $strFail.Message -match "recognized change value") -Name "arbitrary string transition is rejected"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $script:RnLaunchClockUtc = [datetime]::SpecifyKind((New-Object datetime (2026, 12, 31, 23, 59, 0)), [DateTimeKind]::Utc)
    $script:RnLaunchClockMonoTicks = [System.Diagnostics.Stopwatch]::GetTimestamp()
    $script:RnLaunchMarkerOverride = "markyearroll"
    $tokenYear = Start-RnLaunchProof
    $script:FakeLogcat = New-ProofLog -Marker "markyearroll" -IncludeLaunch -IncludePackage -IncludeDisplayed -MarkerTime "12-31 23:59:00.000" -LaunchTime "12-31 23:59:55.000" -PackageTime "01-01 00:00:02.000" -DisplayedTime "01-01 00:00:03.000"
    $script:FakeForeground = "mResumedActivity: ActivityRecord{u0 com.ttm.rnzapp/.MainActivity t9}"
    $script:RnLaunchClockUtc = [datetime]::SpecifyKind((New-Object datetime (2026, 12, 31, 23, 59, 30)), [DateTimeKind]::Utc)
    Complete-TestRnLaunchProof $tokenYear
    Assert-True -Condition ((Get-Machine "RN_LAUNCH_PROOF_STATE") -eq "verified") -Name "complete threads startedUtc so Dec31-to-Jan1 evidence verifies"

    Reset-RnLaunchState
    $script:RnLaunchProofDir = $proofRoot
    Set-RnLaunchAdb
    Pin-RnLaunchAvd
    $tokenAllow = Start-RnLaunchProof
    Assert-True -Condition (@($script:AdbPlan | Where-Object { $_ -match "appops get com\.ttm\.rnzapp LEGACY_STORAGE" }).Count -ge 1) -Name "successful begin performs read-only appops get"
    Assert-True -Condition (@($script:AdbPlan | Where-Object { $_ -match "appops set" }).Count -eq 0) -Name "successful begin does not set appops"
    Remove-RnLaunchProofFile (Join-Path $proofRoot ($tokenAllow + ".json"))

    $atomicDir = Join-Path $proofRoot "atomic-write"
    [void][System.IO.Directory]::CreateDirectory($atomicDir)
    $atomicDest = Join-Path $atomicDir "out.json"
    $script:RnLaunchAtomicWriteOverride = {
        param($tmp, $content)
        [System.IO.File]::WriteAllText($tmp, $content)
        throw "WriteAllText boom"
    }
    Assert-Throws -Action { Write-FileAtomically -Path $atomicDest -Content "hello" } -Match "WriteAllText boom" -Name "Write-FileAtomically surfaces WriteAllText failures"
    Assert-True -Condition (-not [System.IO.File]::Exists($atomicDest)) -Name "failed WriteAllText does not publish the destination"
    $leftoverTmp = @(Get-ChildItem -LiteralPath $atomicDir -Filter "*.tmp" -Force)
    Assert-True -Condition ($leftoverTmp.Count -eq 0) -Name "Write-FileAtomically deletes the temp if WriteAllText throws"
}
finally {
    Remove-ProofDir $proofRoot
}

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
