<#
.SYNOPSIS
    Idempotent bootstrap for the Ziosk emulator Appium test environment.

.DESCRIPTION
    Boots the regression AVD if needed, applies the nohup bind-mount + SELinux
    permissive fix, sets debug.ziosk.a11y=1 for DUI accessibility, and starts
    Appium (and optionally Metro) when ports are free.

    Does NOT launch, force-stop, kill, or restart com.ttm.zapp / com.ttm.rnzapp.
    After a11y / Settings_Developer changes, restart zapp manually.

.PARAMETER MetroWorktree
    Optional path to a React Native worktree. If set and host port 8081 is not
    listening, starts `npx react-native start --port 8081` from that directory.

.PARAMETER PushDevSettings
    Optional. Writes/merges a known-good Settings_Developer.xml onto the emulator
    (rn.orderentry.enabled, Global.DemoMode, Global.InactivityTimeout=99999).
    Takes effect only after a manual zapp restart.

.PARAMETER AvdName
    AVD name to boot when the emulator is not already present. Default:
    zapp-regression-api29-x86.

.PARAMETER EmulatorSerial
    Expected emulator serial. Default: emulator-5554. Physical tablets are never targeted.
#>
[CmdletBinding()]
param(
    [string]$MetroWorktree,
    [switch]$PushDevSettings,
    [string]$AvdName = "zapp-regression-api29-x86",
    [string]$EmulatorSerial = "emulator-5554"
)

$ErrorActionPreference = "Stop"

$SdkRoot = Join-Path $env:LOCALAPPDATA "Android\Sdk"
$EmulatorExe = Join-Path $SdkRoot "emulator\emulator.exe"
$AdbExe = Join-Path $SdkRoot "platform-tools\adb.exe"
$AppiumCmd = Join-Path $env:LOCALAPPDATA "npm-cache\_npx\87826a530ba940cc\node_modules\.bin\appium.cmd"
$AppiumHost = "127.0.0.1"
$AppiumPort = 4723
$MetroPort = 8081
$BootTimeoutSec = 180
$DevSettingsDevicePath = "/sdcard/ziosk/Settings_Developer.xml"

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
    try {
        $tnc = Test-NetConnection -ComputerName $TargetHost -Port $Port -WarningAction SilentlyContinue
        return [bool]$tnc.TcpTestSucceeded
    }
    catch {
        $netstat = netstat -an | Select-String -Pattern "^\s*TCP\s+$([regex]::Escape($TargetHost)):$Port\s+.*LISTENING"
        if (-not $netstat) {
            $netstat = netstat -an | Select-String -Pattern "^\s*TCP\s+0\.0\.0\.0:$Port\s+.*LISTENING"
        }
        if (-not $netstat) {
            $netstat = netstat -an | Select-String -Pattern "^\s*TCP\s+\[::\]:$Port\s+.*LISTENING"
        }
        return [bool]$netstat
    }
}

function Assert-ToolsPresent {
    if (-not (Test-Path $AdbExe)) {
        Write-Fail "adb not found at $AdbExe. Install Android platform-tools."
    }
    if (-not (Test-Path $EmulatorExe)) {
        Write-Fail "emulator.exe not found at $EmulatorExe. Install Android emulator package."
    }
}

function Get-AdbDevicesOutput {
    & $AdbExe devices -l 2>&1 | Out-String
}

function Test-EmulatorPresent {
    $out = Get-AdbDevicesOutput
    return ($out -match "(?m)^$([regex]::Escape($EmulatorSerial))\s+device\b")
}

function Invoke-EmuAdb {
    param(
        [Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)]
        [string[]]$AdbArgs
    )
    if (-not (Test-EmulatorPresent)) {
        Write-Fail "Emulator serial $EmulatorSerial is not listed as 'device' in adb devices. Refusing to run adb (physical tablets must never be targeted)."
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $AdbExe -s $EmulatorSerial @AdbArgs 2>&1
    $exit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($exit -ne 0) {
        Write-Fail ("adb -s {0} {1} failed with exit code {2}. Output: {3}" -f $EmulatorSerial, ($AdbArgs -join " "), $exit, ($output | Out-String))
    }
    return $output
}

function Wait-BootCompleted {
    Write-Step "Waiting for sys.boot_completed=1 (timeout ${BootTimeoutSec}s)..."
    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-EmulatorPresent) {
            $boot = (& $AdbExe -s $EmulatorSerial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
            if ($boot -eq "1") {
                Write-Ok "Emulator boot completed"
                return
            }
        }
        Start-Sleep -Seconds 3
    }
    Write-Fail "Timed out waiting for $EmulatorSerial boot_completed. Check AVD window / qemu logs."
}

function Start-AvdIfNeeded {
    if (Test-EmulatorPresent) {
        Write-Ok "AVD already present as $EmulatorSerial - skip boot"
        return
    }

    Write-Step "Booting AVD '$AvdName'..."
    $listed = & $EmulatorExe -list-avds 2>&1 | Out-String
    if ($listed -notmatch "(?m)^\s*$([regex]::Escape($AvdName))\s*$") {
        Write-Fail "AVD '$AvdName' not found. Available:`n$listed"
    }

    Start-Process -FilePath $EmulatorExe -ArgumentList @("-avd", $AvdName) -WindowStyle Normal | Out-Null
    Write-Step "Emulator process started; polling adb..."

    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-EmulatorPresent) { break }
        Start-Sleep -Seconds 3
    }
    if (-not (Test-EmulatorPresent)) {
        Write-Fail "AVD started but $EmulatorSerial never appeared in adb devices."
    }
}

function Invoke-EmuAdbSoft {
    # Like Invoke-EmuAdb but never throws on nonzero exit / stderr noise; for probe-style calls.
    param(
        [Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)]
        [string[]]$AdbArgs
    )
    if (-not (Test-EmulatorPresent)) {
        Write-Fail "Emulator serial $EmulatorSerial is not listed as 'device' in adb devices. Refusing to run adb (physical tablets must never be targeted)."
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $AdbExe -s $EmulatorSerial @AdbArgs 2>&1 | Out-String
    $ErrorActionPreference = $prevEap
    return $output
}

function Ensure-NohupAndSelinux {
    Write-Step "adb root + nohup bind-mount + setenforce 0..."
    Invoke-EmuAdb root | Out-Null
    Start-Sleep -Seconds 1

    # Re-check after root (adb may briefly disconnect)
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        if (Test-EmulatorPresent) { break }
        Start-Sleep -Seconds 1
    }
    if (-not (Test-EmulatorPresent)) {
        Write-Fail "Lost $EmulatorSerial after adb root."
    }

    $nohupCheck = Invoke-EmuAdbSoft shell "/system/xbin/nohup echo OK"
    if ($nohupCheck -notmatch "OK") {
        Write-Step "Applying nohup bind-mount overlay..."
        $nohupShim = 'mkdir -p /data/local/tmp/xbin_new; cp -a /system/xbin/. /data/local/tmp/xbin_new/; ln -sf /system/bin/toybox /data/local/tmp/xbin_new/nohup; mount --bind /data/local/tmp/xbin_new /system/xbin'
        Invoke-EmuAdb shell $nohupShim | Out-Null
        $nohupCheck = Invoke-EmuAdbSoft shell "/system/xbin/nohup echo OK"
        if ($nohupCheck -notmatch "OK") {
            Write-Fail "nohup shim still broken after bind-mount. Output: $nohupCheck"
        }
        Write-Ok "nohup bind-mount applied"
    }
    else {
        Write-Ok "nohup already works - skip bind-mount"
    }

    Invoke-EmuAdb shell setenforce 0 | Out-Null
    Write-Ok "setenforce 0"
}

function Ensure-A11yProp {
    Write-Step "Setting debug.ziosk.a11y=1 (does not survive reboot; zapp must start AFTER this)..."
    Invoke-EmuAdb shell setprop debug.ziosk.a11y 1 | Out-Null
    $val = (& $AdbExe -s $EmulatorSerial shell getprop debug.ziosk.a11y 2>&1 | Out-String).Trim()
    if ($val -ne "1") {
        Write-Fail "Expected debug.ziosk.a11y=1, got '$val'"
    }
    Write-Ok "debug.ziosk.a11y=$val"
}

function Ensure-Appium {
    if (Test-PortListening $AppiumHost $AppiumPort) {
        Write-Ok "Appium already listening on ${AppiumHost}:${AppiumPort} - skip start"
        return
    }
    if (-not (Test-Path $AppiumCmd)) {
        Write-Fail "Appium not found at $AppiumCmd. Install via npx appium or update the path in this script."
    }
    Write-Step "Starting Appium on ${AppiumHost}:${AppiumPort}..."
    Start-Process -FilePath $AppiumCmd -ArgumentList @("--address", $AppiumHost, "--port", "$AppiumPort") -WindowStyle Minimized | Out-Null

    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline) {
        if (Test-PortListening $AppiumHost $AppiumPort) {
            Write-Ok "Appium is listening"
            return
        }
        Start-Sleep -Seconds 2
    }
    Write-Fail "Appium did not open ${AppiumHost}:${AppiumPort} within 45s."
}

function Ensure-Metro {
    if (-not $MetroWorktree) {
        Write-Step "Metro: -MetroWorktree not supplied - skip"
        return
    }
    if (-not (Test-Path $MetroWorktree)) {
        Write-Fail "MetroWorktree path does not exist: $MetroWorktree"
    }
    if (Test-PortListening "127.0.0.1" $MetroPort) {
        Write-Ok "Metro/host port $MetroPort already listening - skip start"
        return
    }
    Write-Step "Starting Metro (npx react-native start --port $MetroPort) in $MetroWorktree..."
    Start-Process -FilePath "npx" -ArgumentList @("react-native", "start", "--port", "$MetroPort") -WorkingDirectory $MetroWorktree -WindowStyle Minimized | Out-Null

    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        if (Test-PortListening "127.0.0.1" $MetroPort) {
            Write-Ok "Metro listening on port $MetroPort"
            return
        }
        Start-Sleep -Seconds 2
    }
    Write-Fail "Metro did not open port $MetroPort within 60s from $MetroWorktree"
}

function Push-DevSettingsIfRequested {
    if (-not $PushDevSettings) {
        Write-Step "Dev settings: -PushDevSettings not set - skip"
        return
    }

    Write-Step "Merging known-good Settings_Developer.xml onto device..."
    $preserve = @{}
    $tmpPull = Join-Path $env:TEMP "ziosk-Settings_Developer-pull.xml"
    $tmpPush = Join-Path $env:TEMP "ziosk-Settings_Developer-push.xml"

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $AdbExe -s $EmulatorSerial pull $DevSettingsDevicePath $tmpPull 2>&1 | Out-Null
    $ErrorActionPreference = $prevEap
    if ((Test-Path $tmpPull) -and ((Get-Item $tmpPull).Length -gt 0)) {
        try {
            [xml]$existing = Get-Content -Raw $tmpPull
            foreach ($s in $existing.SettingPackage.Settings.Setting) {
                if ($s.Name -and $null -ne $s.Value) {
                    $preserve[$s.Name] = [string]$s.Value
                }
            }
        }
        catch {
            Write-Host "[Start-ZioskTestEnv] WARN: could not parse existing Settings_Developer.xml; rewriting known-good defaults" -ForegroundColor Yellow
        }
    }

    # Force automation-critical values even when merging
    $preserve["rn.orderentry.enabled"] = "true"
    $preserve["Global.DemoMode"] = "true"
    $preserve["Global.InactivityTimeout"] = "99999"

    $rnOe = if ($preserve.ContainsKey("rn.orderentry.enabled")) { $preserve["rn.orderentry.enabled"] } else { "true" }
    $demo = if ($preserve.ContainsKey("Global.DemoMode")) { $preserve["Global.DemoMode"] } else { "true" }
    $inact = $preserve["Global.InactivityTimeout"]
    $pos = if ($preserve.ContainsKey("dev.posaddressoverride")) { $preserve["dev.posaddressoverride"] } else { "192.168.17.21:7720" }
    $table = if ($preserve.ContainsKey("global.table")) { $preserve["global.table"] } else { "27" }
    $logLevel = if ($preserve.ContainsKey("global.loglevel")) { $preserve["global.loglevel"] } else { "0" }

    $xml = @"
<?xml version="1.0"?>
<SettingPackage>
	<Header/>
	<Settings>
		<Setting>
			<Name>rn.orderentry.enabled</Name>
			<Value>$rnOe</Value>
			<DataType>boolean</DataType>
			<Description>Enabled if OrderEntry links should go to the RN OrderEntry</Description>
			<Attributes/>
		</Setting>
		<Setting>
			<Name>Global.DemoMode</Name>
			<Value>$demo</Value>
			<DataType>bool</DataType>
			<Description>Indicates if this device should be in demo mode or not.</Description>
			<Attributes/>
		</Setting>
		<Setting>
			<Name>Global.InactivityTimeout</Name>
			<Value>$inact</Value>
			<DataType>int</DataType>
			<Description>Timeout in minutes before DUI inactivity attract playlist. Huge value for automation.</Description>
			<Attributes/>
		</Setting>
		<Setting>
			<Name>global.loglevel</Name>
			<Value>$logLevel</Value>
			<DataType>int</DataType>
			<Description>Log level 0 silent through 5 verbose.</Description>
			<Attributes/>
		</Setting>
		<Setting>
			<Name>dev.posaddressoverride</Name>
			<Value>$pos</Value>
			<DataType>string</DataType>
			<Description>Override posagent address.</Description>
			<Attributes/>
		</Setting>
		<Setting>
			<Name>global.table</Name>
			<Value>$table</Value>
			<DataType>int</DataType>
			<Description>The table number that the device is configured for.</Description>
			<Attributes>
				<Attribute>SharedMemory</Attribute>
				<Attribute>Preserve</Attribute>
			</Attributes>
		</Setting>
	</Settings>
</SettingPackage>
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($tmpPush, $xml, $utf8NoBom)

    Invoke-EmuAdb shell 'mkdir -p /sdcard/ziosk' | Out-Null
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $pushOut = & $AdbExe -s $EmulatorSerial push $tmpPush $DevSettingsDevicePath 2>&1
    $pushExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($pushExit -ne 0) {
        Write-Fail "adb push Settings_Developer.xml failed ($pushExit): $($pushOut | Out-String)"
    }
    Write-Ok "Pushed $DevSettingsDevicePath (Global.InactivityTimeout=99999). Manual zapp restart required for it to take effect."
}

function Show-VerificationSummary {
    Write-Host ""
    Write-Host "======== Verification summary ========" -ForegroundColor Yellow

    $devices = Get-AdbDevicesOutput
    $emuLine = ($devices -split "`r?`n" | Where-Object { $_ -match "^$([regex]::Escape($EmulatorSerial))\s+" } | Select-Object -First 1)
    if ($emuLine) {
        Write-Host "Device: $emuLine"
    }
    else {
        Write-Host "Device: (missing $EmulatorSerial)"
    }

    $a11y = "(unavailable)"
    if (Test-EmulatorPresent) {
        $a11y = (& $AdbExe -s $EmulatorSerial shell getprop debug.ziosk.a11y 2>&1 | Out-String).Trim()
    }
    Write-Host "debug.ziosk.a11y: $a11y"

    $appiumStatus = "(not reachable)"
    try {
        $resp = Invoke-WebRequest -Uri "http://${AppiumHost}:${AppiumPort}/status" -UseBasicParsing -TimeoutSec 5
        $appiumStatus = "HTTP $($resp.StatusCode) $($resp.Content)"
    }
    catch {
        $appiumStatus = "error: $($_.Exception.Message)"
    }
    Write-Host "Appium /status: $appiumStatus"

    $metroState = if (Test-PortListening "127.0.0.1" $MetroPort) { "LISTENING" } else { "not listening" }
    Write-Host "Metro port ${MetroPort}: $metroState"

    Write-Host ""
    Write-Host "REMINDER: zapp must be (re)started AFTER debug.ziosk.a11y=1 for DUI a11y nodes." -ForegroundColor Magenta
    Write-Host "REMINDER: This script intentionally does NOT start/stop/restart com.ttm.zapp or com.ttm.rnzapp." -ForegroundColor Magenta
    if ($PushDevSettings) {
        Write-Host "REMINDER: Settings_Developer.xml changes need a manual zapp restart to apply." -ForegroundColor Magenta
    }
    Write-Host "======================================" -ForegroundColor Yellow
}

# ---- main ----
Assert-ToolsPresent
Start-AvdIfNeeded
Wait-BootCompleted
Ensure-NohupAndSelinux
Ensure-A11yProp
Ensure-Appium
Ensure-Metro
Push-DevSettingsIfRequested
Show-VerificationSummary
Write-Ok "Test env ready (apps left untouched)."
