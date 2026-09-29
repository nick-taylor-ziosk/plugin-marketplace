$ErrorActionPreference = "Stop"
$script:Failed = 0
$script:Passed = 0

$StartScript = Join-Path $PSScriptRoot "..\scripts\Start-ZioskTestEnv.ps1"
$StartScript = [System.IO.Path]::GetFullPath($StartScript)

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

function Reset-DeviceContextState {
    $script:PinnedSerial = $null
    $script:PinnedTransportId = $null
    $script:PinnedAvdName = $null
    $script:EmulatorSerial = ""
    $script:AdbRunner = $null
    $script:HttpGet = $null
    $script:ListenProcessLookup = $null
    $script:UiAutomator2Probe = $null
    $script:LaunchAvd = $null
    $script:ListAvds = $null
    $script:PortProbe = $null
    $script:OwnedProcesses = @()
    if ($script:AvdLockHeld) {
        Release-AvdExecutionLock
    }
}

Assert-NoParseErrors -Path $StartScript -Name "Start-ZioskTestEnv.ps1 parses"
Assert-NoParseErrors -Path $PSCommandPath -Name "DeviceContext.Tests.ps1 parses"

. $StartScript

$Avd = "zapp-regression-api29-x86"

$ListingTwoEmus = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:4
544741BE82F7           device usb:1-1 product:z600 model:Z600 device:z600 transport_id:1
"@

$rows = ConvertFrom-AdbDevicesListing -Text $ListingTwoEmus
Assert-True -Condition ($rows.Count -eq 3) -Name "devices listing parses three rows"
Assert-True -Condition ($rows[0].Serial -eq "emulator-5554" -and $rows[0].TransportId -eq "3" -and $rows[0].IsEmulator) -Name "5554 is emulator with transport_id 3"
Assert-True -Condition ($rows[1].Serial -eq "emulator-5556" -and $rows[1].TransportId -eq "4" -and $rows[1].IsEmulator) -Name "5556 is emulator with transport_id 4"
Assert-True -Condition ($rows[2].Serial -eq "544741BE82F7" -and -not $rows[2].IsEmulator) -Name "physical Z600 is never an emulator candidate"

$picked = @(Select-AvdMatches -DeviceRows $rows -TargetAvdName $Avd -AvdNameBySerial @{
        "emulator-5554" = "other-avd"
        "emulator-5556" = $Avd
        "544741BE82F7"  = ""
    })
Assert-True -Condition ($picked.Count -eq 1 -and $picked[0].Serial -eq "emulator-5556") -Name "AVD discovery selects 5556 when 5554 has another AVD"

$target = Resolve-AvdTargetFromMatches -Matches $picked -TargetAvdName $Avd
Assert-True -Condition ($target.Serial -eq "emulator-5556" -and $target.TransportId -eq "4") -Name "single AVD match pins whichever serial it received"

$dupes = Select-AvdMatches -DeviceRows $rows -TargetAvdName $Avd -AvdNameBySerial @{
    "emulator-5554" = $Avd
    "emulator-5556" = $Avd
}
Assert-True -Condition ($dupes.Count -eq 2) -Name "duplicate AVD claims are both listed"
Assert-Throws -Action { Resolve-AvdTargetFromMatches -Matches $dupes -TargetAvdName $Avd } -Match "Multiple running emulators claim AVD" -Name "duplicate AVD name fails closed"

Assert-Throws -Action { Resolve-AvdTargetFromMatches -Matches $picked -TargetAvdName $Avd -RequestedSerial "emulator-5554" } -Match "Requested serial emulator-5554 is not AVD" -Name "explicit serial must match the requested AVD"
Assert-Throws -Action { Resolve-AvdTargetFromMatches -Matches $picked -TargetAvdName $Avd -RequestedSerial "544741BE82F7" } -Match "Physical tablets are never targeted" -Name "explicit physical serial is rejected"

$none = Resolve-AvdTargetFromMatches -Matches @() -TargetAvdName $Avd
Assert-True -Condition ($null -eq $none) -Name "absent AVD returns no target so the caller can launch"

$lockName = "devicecontext-lock-$PID-$(Get-Random)"
$mutexName = Get-AvdLockName $lockName
$heldEvent = New-Object System.Threading.ManualResetEventSlim $false
$releaseEvent = New-Object System.Threading.ManualResetEventSlim $false
$holderPs = [powershell]::Create()
$null = $holderPs.AddScript({
        param($Name, $Held, $Release)
        $owned = New-Object System.Threading.Mutex($true, $Name)
        $Held.Set()
        [void]$Release.Wait(15000)
        $owned.ReleaseMutex()
        $owned.Dispose()
    }).AddArgument($mutexName).AddArgument($heldEvent).AddArgument($releaseEvent)
$holderAsync = $holderPs.BeginInvoke()
if (-not $heldEvent.Wait(5000)) {
    $releaseEvent.Set()
    throw "Lock holder thread did not acquire the mutex"
}
try {
    Assert-Throws -Action { Acquire-AvdExecutionLock -Name $lockName } -Match "execution lock" -Name "concurrent AVD lock fails before mutation"
}
finally {
    $releaseEvent.Set()
    $null = $holderPs.EndInvoke($holderAsync)
    $holderPs.Dispose()
    $heldEvent.Dispose()
    $releaseEvent.Dispose()
}

Acquire-AvdExecutionLock -Name "$lockName-free"
Assert-True -Condition $script:AvdLockHeld -Name "lock acquired when free"
Release-AvdExecutionLock
Assert-True -Condition (-not $script:AvdLockHeld) -Name "lock released in cleanup"

function Set-FakeAdb {
    param(
        [string]$DevicesText,
        [hashtable]$AvdBySerial,
        [int]$CommandExit = 0,
        [string]$CommandOutput = "ok",
        [string]$BootCompleted,
        [string]$ProductModel
    )
    $script:FakeDevicesText = $DevicesText
    $script:FakeAvdBySerial = $AvdBySerial
    $script:FakeCommandExit = $CommandExit
    $script:FakeCommandOutput = $CommandOutput
    $script:FakeBootCompleted = $(if ($PSBoundParameters.ContainsKey("BootCompleted")) { $BootCompleted } else { $null })
    $script:FakeProductModel = $(if ($PSBoundParameters.ContainsKey("ProductModel")) { $ProductModel } else { $null })
    $script:AdbRunner = {
        param($AllArgs)
        $joined = $AllArgs -join " "
        if ($joined -eq "devices -l") {
            return [pscustomobject]@{ ExitCode = 0; Output = $script:FakeDevicesText }
        }
        $serial = ""
        if ($AllArgs.Count -ge 2 -and $AllArgs[0] -eq "-s") { $serial = $AllArgs[1] }
        if ($joined -match "getprop ro.kernel.qemu.avd_name" -or $joined -match "getprop ro.boot.qemu.avd_name") {
            $name = ""
            if ($serial -and $script:FakeAvdBySerial.ContainsKey($serial)) {
                $name = [string]$script:FakeAvdBySerial[$serial]
            }
            return [pscustomobject]@{ ExitCode = 0; Output = "$name`n" }
        }
        if ($joined -match "getprop sys.boot_completed" -and $null -ne $script:FakeBootCompleted) {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeBootCompleted)`n" }
        }
        if ($joined -match "getprop ro.product.model" -and $null -ne $script:FakeProductModel) {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($script:FakeProductModel)`n" }
        }
        return [pscustomobject]@{ ExitCode = [int]$script:FakeCommandExit; Output = [string]$script:FakeCommandOutput }
    }
}

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{
    "emulator-5554" = "other-avd"
    "emulator-5556" = $Avd
}
$live = Find-AvdSerialMatches -TargetAvdName $Avd
$liveTarget = Resolve-AvdTargetFromMatches -Matches $live -TargetAvdName $Avd
Assert-True -Condition ($liveTarget.Serial -eq "emulator-5556") -Name "live discovery via fake adb prefers 5556"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{
    "emulator-5554" = $Avd
    "emulator-5556" = $Avd
}
Assert-Throws -Action { Resolve-AvdTargetFromMatches -Matches (Find-AvdSerialMatches -TargetAvdName $Avd) -TargetAvdName $Avd } -Match "Multiple running emulators claim AVD" -Name "live duplicate AVD discovery fails closed"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" } -CommandExit 1 -CommandOutput "denied"
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
Assert-Throws -Action { Invoke-AdbAdapter -AdbArgs @("shell", "echo fail") -Context "strict fail" | Out-Null } -Match "failed with exit 1" -Name "adapter fails closed on undeclared nonzero exit"

$result = Invoke-AdbAdapter -AdbArgs @("shell", "umount /data/media/0/ziosk") -AllowedExitCodes @(0, 1, 32) -Context "umount allowed"
Assert-True -Condition ($result.ExitCode -eq 1 -and $result.Context -eq "umount allowed" -and $result.Serial -eq "emulator-5556" -and $result.Duration -is [TimeSpan]) -Name "adapter returns exit, output, duration, and context when allowed"

Assert-Throws -Action { Invoke-AdbAdapter -AdbArgs @("-s", "544741BE82F7", "shell", "echo") -Context "physical" | Out-Null } -Match "physical tablets are never targeted" -Name "adapter refuses a physical -s even after pin"

$script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:9
"@
Assert-Throws -Action { Invoke-AdbAdapter -AdbArgs @("shell", "echo") -Context "gone" | Out-Null } -Match "disappeared from adb devices" -Name "adapter detects pinned serial disconnect"

$appium2 = '{"value":{"ready":true,"message":"The server is ready to accept new connections","build":{"version":"2.11.0"}},"sessionId":null}'
$appium1 = '{"status":0,"value":{"build":{"version":"1.22.3"}}}'
$selenium = '{"value":{"ready":true,"message":"Selenium Grid ready.","nodes":[]}}'
$nginx = "<html><body>Welcome to nginx</body></html>"
$metroOk = "packager-status:running"
$webpack = "webpack-dev-server"
$driverJson = '{"uiautomator2":{"pkgName":"appium-uiautomator2-driver","version":"3.0.0","installType":"npm"}}'
$driverMissing = '{"xcuitest":{"pkgName":"appium-xcuitest-driver"}}'

Assert-True -Condition (Test-AppiumStatusBody $appium2) -Name "Appium 2 /status is accepted"
Assert-True -Condition (Test-AppiumStatusBody $appium1) -Name "Appium 1 /status is accepted"
Assert-True -Condition (-not (Test-AppiumStatusBody $selenium)) -Name "Selenium on the Appium port is rejected"
Assert-True -Condition (-not (Test-AppiumStatusBody $nginx)) -Name "HTML on the Appium port is rejected"
Assert-True -Condition (Test-MetroStatusBody $metroOk) -Name "Metro packager-status is accepted"
Assert-True -Condition (-not (Test-MetroStatusBody $webpack)) -Name "open port with a non-Metro body is rejected"
Assert-True -Condition (-not (Test-MetroStatusBody $nginx)) -Name "nginx on 8081 is rejected"
Assert-True -Condition (Test-UiAutomator2FromDriverListJson $driverJson) -Name "local driver-list JSON shows UiAutomator2"
Assert-True -Condition (-not (Test-UiAutomator2FromDriverListJson $driverMissing)) -Name "driver-list without uiautomator2 is rejected"

$script:UiAutomator2Probe = { param($body) $true }
Assert-AppiumHealthy -StatusBody $appium2
Assert-True -Condition $true -Name "healthy Appium+UiAutomator2 assertion passes"

$script:UiAutomator2Probe = { param($body) $false }
Assert-Throws -Action { Assert-AppiumHealthy -StatusBody $appium2 } -Match "UiAutomator2" -Name "Appium without UiAutomator2 fails closed"
Assert-Throws -Action { Assert-AppiumHealthy -StatusBody $nginx } -Match "not an Appium" -Name "wrong service on Appium port fails closed"

Assert-MetroHealthy -StatusBody $metroOk
Assert-True -Condition $true -Name "Metro identity without worktree accepts packager-status"
Assert-Throws -Action { Assert-MetroHealthy -StatusBody $nginx } -Match "not Metro" -Name "wrong service on Metro port fails closed"

$otherTree = "C:\not-the-requested-worktree"
$wantedTree = "C:\wanted-metro-worktree"
$script:ListenProcessLookup = {
    param($Port)
    return [pscustomobject]@{
        ProcessId   = 4242
        CommandLine = "node $otherTree\node_modules\react-native\cli.js start --port 8081"
    }
}
Assert-Throws -Action { Assert-MetroHealthy -StatusBody $metroOk -Worktree $wantedTree } -Match "not from worktree" -Name "Metro from another worktree is rejected"
$script:ListenProcessLookup = {
    param($Port)
    return [pscustomobject]@{
        ProcessId   = 4242
        CommandLine = "node $wantedTree\node_modules\react-native\cli.js start --port 8081"
    }
}
Assert-MetroHealthy -StatusBody $metroOk -Worktree $wantedTree
Assert-True -Condition $true -Name "Metro command line matching MetroWorktree is accepted"

Assert-True -Condition (Test-MetroWorktreeCommandLine -CommandLine "node C:\repo\node_modules\react-native\cli.js start --port 8081" -Worktree "C:\repo") -Name "Metro worktree match requires a path boundary after the tree"
Assert-True -Condition (-not (Test-MetroWorktreeCommandLine -CommandLine "node C:\repo-old\node_modules\react-native\cli.js start --port 8081" -Worktree "C:\repo")) -Name "Metro worktree C:\repo does not match C:\repo-old"
Assert-True -Condition (-not (Test-MetroWorktreeCommandLine -CommandLine "node C:\repository\node_modules\react-native\cli.js start --port 8081" -Worktree "C:\repo")) -Name "Metro worktree C:\repo does not match C:\repository"
$script:ListenProcessLookup = {
    param($Port)
    return [pscustomobject]@{
        ProcessId   = 77
        CommandLine = "node C:\repo-old\node_modules\react-native\cli.js start --port 8081"
    }
}
Assert-Throws -Action { Assert-MetroHealthy -StatusBody $metroOk -Worktree "C:\repo" } -Match "not from worktree" -Name "Metro prefix-collision command line is rejected"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" }
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
$script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:11
"@
Assert-Throws -Action { Assert-PinnedTargetStillValid } -Match "transport_id changed 4 -> 11" -Name "unexpected same-name transport_id change fails closed"
Assert-True -Condition ($script:PinnedTransportId -eq "4") -Name "failed transport check does not silently repin"

$script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86
"@
Assert-Throws -Action { Assert-PinnedTargetStillValid } -Match "lost transport_id 4" -Name "unexpected transport_id disappearance fails closed"

$script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:11
"@
Wait-PinnedSerialReappear -TimeoutSec 2
Assert-True -Condition ($script:PinnedTransportId -eq "11") -Name "adb-root reconnect path may repin transport_id"

$script:FakeDevicesText = @"
List of devices attached
54474155CB49           device usb:1-2 product:ziosk model:Z600 device:ziosk transport_id:22
544741BE82F7           device usb:1-1 product:ziosk model:Z600 device:ziosk transport_id:24
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:27
"@
Wait-PinnedSerialReappear -TimeoutSec 2
Assert-True -Condition ($script:PinnedSerial -eq "emulator-5556" -and $script:PinnedTransportId -eq "27") -Name "adb-root reconnect repins only the emulator row while physical tablets are attached"
Assert-True -Condition (Test-EmulatorPresent) -Name "emulator presence check works while physical tablets are attached"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" }
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
$script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:11
"@
$script:FakeAvdBySerial = @{ "emulator-5556" = ""; "emulator-5554" = "other-avd" }
Assert-Throws -Action { Wait-PinnedSerialReappear -TimeoutSec 2 } -Match "did not return with AVD" -Name "empty qemu AVD name after adb root keeps polling then fails"
Assert-True -Condition ($script:PinnedTransportId -eq "4") -Name "empty qemu AVD name does not repin transport_id"

$script:FakeAvdBySerial = @{ "emulator-5556" = "other-avd"; "emulator-5554" = "other-avd" }
$mismatchSw = [System.Diagnostics.Stopwatch]::StartNew()
Assert-Throws -Action { Wait-PinnedSerialReappear -TimeoutSec 8 } -Match "is AVD 'other-avd', expected" -Name "mismatched qemu AVD name after adb root fails immediately"
$mismatchSw.Stop()
Assert-True -Condition ($mismatchSw.Elapsed.TotalSeconds -lt 2) -Name "AVD mismatch after adb root does not wait for timeout"
Assert-True -Condition ($script:PinnedTransportId -eq "4") -Name "mismatched qemu AVD name does not repin transport_id"

Reset-DeviceContextState
$ListingNoTid = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86
"@
$rowsNoTid = ConvertFrom-AdbDevicesListing -Text $ListingNoTid
Assert-True -Condition ($rowsNoTid.Count -eq 1 -and $null -eq $rowsNoTid[0].TransportId) -Name "devices listing without transport_id leaves TransportId empty"
$pickedNoTid = @(Select-AvdMatches -DeviceRows $rowsNoTid -TargetAvdName $Avd -AvdNameBySerial @{ "emulator-5556" = $Avd })
$targetNoTid = Resolve-AvdTargetFromMatches -Matches $pickedNoTid -TargetAvdName $Avd
Assert-True -Condition ($targetNoTid.Serial -eq "emulator-5556" -and -not $targetNoTid.TransportId) -Name "discovery can resolve a row that still lacks transport_id"
Assert-Throws -Action { Set-PinnedAvdTarget -Target $targetNoTid } -Match "no numeric transport_id" -Name "pin of discovery row without transport_id fails closed"
Assert-Throws -Action { Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = ""; AvdName = $Avd }) } -Match "Upgrade Android platform-tools or reconnect adb" -Name "empty transport_id pin points at adb upgrade/reconnect"
Assert-Throws -Action { Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "tid"; AvdName = $Avd }) } -Match "no numeric transport_id" -Name "non-numeric transport_id pin fails closed"
Assert-True -Condition ($null -eq $script:PinnedSerial) -Name "failed pin leaves no serial"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingNoTid -AvdBySerial @{ "emulator-5556" = $Avd }
$liveNoTid = Resolve-AvdTargetFromMatches -Matches (Find-AvdSerialMatches -TargetAvdName $Avd) -TargetAvdName $Avd
Assert-Throws -Action { Set-PinnedAvdTarget -Target $liveNoTid } -Match "transport_id:<n>" -Name "live discovery without transport_id cannot pin"

$startAvdSrc = ${function:Start-AvdIfNeeded}.ToString()
$bootSrc = ${function:Wait-BootCompleted}.ToString()
Assert-True -Condition ($startAvdSrc -notmatch 'Ready\s*=\s*\$true') -Name "Start-AvdIfNeeded does not mark owned emulator Ready"
Assert-True -Condition ($bootSrc -match 'sys\.boot_completed' -and $bootSrc -match 'Ready\s*=\s*\$true') -Name "Wait-BootCompleted marks owned emulator Ready after boot_completed"

Reset-DeviceContextState
Set-FakeAdb -DevicesText "List of devices attached`n" -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" } -CommandOutput "1"
$script:ListAvds = { [pscustomobject]@{ ExitCode = 0; Output = "$Avd`n" } }
$script:LaunchAvd = {
    $script:FakeDevicesText = $ListingTwoEmus
    $null = New-OwnedProcessEntry -Name "emulator" -FilePath "fake-emulator.exe"
}
Start-AvdIfNeeded
$ownedEmu = $script:OwnedProcesses | Where-Object { $_.Name -eq "emulator" } | Select-Object -Last 1
Assert-True -Condition ($script:PinnedSerial -eq "emulator-5556") -Name "launched AVD is pinned when serial appears"
Assert-True -Condition (($null -ne $ownedEmu) -and ($ownedEmu.Ready -eq $false)) -Name "owned emulator is not Ready before sys.boot_completed"
Wait-BootCompleted
Assert-True -Condition ($ownedEmu.Ready -eq $true) -Name "owned emulator becomes Ready only after Wait-BootCompleted"

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" } -BootCompleted "1" -ProductModel "sdk_gphone_x86"
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
$script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:11
"@
$prevBootTimeout = $BootTimeoutSec
$BootTimeoutSec = 6
$bootReplaceSw = [System.Diagnostics.Stopwatch]::StartNew()
Assert-Throws -Action { Wait-BootCompleted } -Match "transport_id changed 4 -> 11" -Name "Wait-BootCompleted propagates transport replacement immediately"
$bootReplaceSw.Stop()
Assert-True -Condition ($bootReplaceSw.Elapsed.TotalSeconds -lt 3) -Name "transport replacement during boot is not converted into a timeout"
$BootTimeoutSec = $prevBootTimeout

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" } -BootCompleted "1" -ProductModel "Z600"
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
$prevBootTimeout = $BootTimeoutSec
$BootTimeoutSec = 6
$z600Sw = [System.Diagnostics.Stopwatch]::StartNew()
Assert-Throws -Action { Wait-BootCompleted } -Match "model is Z600" -Name "Wait-BootCompleted does not swallow Assert-NotZ600"
$z600Sw.Stop()
Assert-True -Condition ($z600Sw.Elapsed.TotalSeconds -lt 3) -Name "Z600 refusal during boot is not converted into a timeout"
$BootTimeoutSec = $prevBootTimeout

Reset-DeviceContextState
Set-FakeAdb -DevicesText $ListingTwoEmus -AvdBySerial @{ "emulator-5556" = $Avd; "emulator-5554" = "other-avd" } -BootCompleted "" -ProductModel "sdk_gphone_x86"
Set-PinnedAvdTarget -Target ([pscustomobject]@{ Serial = "emulator-5556"; TransportId = "4"; AvdName = $Avd })
$script:FakeBootReads = 0
$innerAdb = $script:AdbRunner
$script:AdbRunner = {
    param($AllArgs)
    $joined = $AllArgs -join " "
    if ($joined -match "getprop sys.boot_completed") {
        $script:FakeBootReads++
        $val = $(if ($script:FakeBootReads -ge 2) { "1" } else { "" })
        return [pscustomobject]@{ ExitCode = 0; Output = "$val`n" }
    }
    & $innerAdb $AllArgs
}
$prevBootTimeout = $BootTimeoutSec
$BootTimeoutSec = 10
Wait-BootCompleted
$BootTimeoutSec = $prevBootTimeout
Assert-True -Condition ($script:FakeBootReads -ge 2) -Name "empty sys.boot_completed stays pollable through allowed getprop outcomes"

Assert-Throws -Action { Assert-AvdPresentInList -Name $Avd -ListResult ([pscustomobject]@{ ExitCode = 1; Output = "$Avd`n" }) } -Match "list-avds failed with exit 1" -Name "failed emulator -list-avds is not treated as a missing AVD"
Assert-Throws -Action { Assert-AvdPresentInList -Name $Avd -ListResult ([pscustomobject]@{ ExitCode = 0; Output = "other-avd`n" }) } -Match "is missing" -Name "successful list-avds without the AVD is missing"
Assert-AvdPresentInList -Name $Avd -ListResult ([pscustomobject]@{ ExitCode = 0; Output = "$Avd`n" })
Assert-True -Condition $true -Name "successful list-avds containing the AVD is accepted"

$portFn = ${function:Test-PortListening}.ToString()
Assert-True -Condition ($portFn -notmatch "Test-NetConnection") -Name "Test-PortListening does not use Test-NetConnection"
Assert-True -Condition ($script:PortProbeTimeoutMs -gt 0 -and $script:PortProbeTimeoutMs -le 2000) -Name "port probe timeout is bounded to <= 2s"
Assert-True -Condition ($portFn -match "PortProbeTimeoutMs") -Name "port probe uses the explicit timeout variable"
$prevProbeMs = $script:PortProbeTimeoutMs
$script:PortProbeTimeoutMs = 200
$script:PortProbe = $null
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $null = Test-PortListening "192.0.2.1" 9
    $sw.Stop()
    Assert-True -Condition ($sw.ElapsedMilliseconds -lt 1500) -Name "bounded TCP probe returns within 1500ms"
}
finally {
    $script:PortProbeTimeoutMs = $prevProbeMs
}

$appiumSrc = ${function:Ensure-Appium}.ToString()
$metroSrc = ${function:Ensure-Metro}.ToString()
Assert-True -Condition ($appiumSrc -match "Acquire-ServiceStartLock" -and $appiumSrc -match "Release-ServiceStartLock" -and $appiumSrc -match "finally") -Name "Ensure-Appium holds a short-lived service-start lock around check/start"
Assert-True -Condition ($metroSrc -match "Acquire-ServiceStartLock" -and $metroSrc -match "Release-ServiceStartLock" -and $metroSrc -match "finally") -Name "Ensure-Metro holds a short-lived service-start lock around check/start"
Assert-True -Condition ($appiumSrc -notmatch "Kill\(" -and $metroSrc -notmatch "Kill\(") -Name "service ensure paths do not kill existing Appium/Metro"

$svcName = "devicecontext-svc-$PID-$(Get-Random)"
$svcMutexName = Get-ServiceStartLockName $svcName
$svcHeld = New-Object System.Threading.ManualResetEventSlim $false
$svcRelease = New-Object System.Threading.ManualResetEventSlim $false
$svcPs = [powershell]::Create()
$null = $svcPs.AddScript({
        param($Name, $Held, $Release)
        $owned = New-Object System.Threading.Mutex($true, $Name)
        $Held.Set()
        [void]$Release.Wait(15000)
        $owned.ReleaseMutex()
        $owned.Dispose()
    }).AddArgument($svcMutexName).AddArgument($svcHeld).AddArgument($svcRelease)
$svcAsync = $svcPs.BeginInvoke()
if (-not $svcHeld.Wait(5000)) {
    $svcRelease.Set()
    throw "Service lock holder thread did not acquire the mutex"
}
try {
    Assert-Throws -Action { Acquire-ServiceStartLock -ServiceName $svcName -TimeoutMs 0 | Out-Null } -Match "start lock" -Name "contended service-start lock fails closed without starting a second copy"
}
finally {
    $svcRelease.Set()
    $null = $svcPs.EndInvoke($svcAsync)
    $svcPs.Dispose()
    $svcHeld.Dispose()
    $svcRelease.Dispose()
}
$freeLock = Acquire-ServiceStartLock -ServiceName "$svcName-free" -TimeoutMs 0
Assert-True -Condition ($null -ne $freeLock) -Name "service-start lock acquired when free"
Release-ServiceStartLock -Mutex $freeLock
Assert-True -Condition $true -Name "service-start lock released after setup window"

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
