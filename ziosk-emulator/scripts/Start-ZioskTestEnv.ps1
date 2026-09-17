<#
.SYNOPSIS
    Idempotent bootstrap for the Ziosk emulator Appium test environment.

.DESCRIPTION
    Boots the regression AVD if needed, applies nohup bind-mount + SELinux
    permissive, dual-root content bind, optional slim depot push, optional
    x86 APK build/install, writes Settings_Developer.xml onto /data/ziosk,
    sets debug.ziosk.a11y=1, and starts Appium (and optionally Metro).

    Does NOT launch, force-stop, kill, or restart com.ttm.zapp / com.ttm.rnzapp
    unless -RestartZapp is passed after explicit user permission.

.PARAMETER MetroWorktree
    Optional path to a React Native worktree. If set and host port 8081 is not
    listening, starts `npx react-native start --port 8081` from that directory.

.PARAMETER PushDevSettings
    Writes/merges Settings_Developer.xml onto /data/ziosk (unified tree).
    Sets global.RN.orderentry.enabled=true and legacy rn.orderentry.enabled=true.
    Global.DemoMode is false unless -DemoMode. Global.InactivityTimeout=99999.

.PARAMETER DemoMode
    Opt-in. When set with -PushDevSettings, Global.DemoMode=true. Dining/Cheddars
    default is false.

.PARAMETER DepotEntry
    Optional C:\system_depot\<entry> name (Cheddars, FogoPro, z_OliveGarden).
    Slim-pushes content/ + settings/ + Settings_Developer.xml to /data/ziosk,
    wiping leftover content/settings first. Skips jetstream/files, logs, log_storage, apk.

.PARAMETER DepotRoot
    Default C:\system_depot

.PARAMETER BuildX86Apks
    Calls sibling Build-ZioskX86Apks.ps1 -Target Both.

.PARAMETER InstallX86Apks
    Calls Build-ZioskX86Apks.ps1 -Install. Uses -SkipBuild only when both encoded
    APKs already exist; otherwise builds missing artifacts then installs.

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
    ONLY after the user approved a zapp restart. force-stop com.ttm.zapp then
    launcher start. Does not touch rnzapp.

.PARAMETER RequireRnLaunch
    Writes a logcat marker, then waits 90s for Launching External Application +
    com.ttm.rnzapp AFTER that marker. Tap an OE tile during the wait.

.PARAMETER AvdName
    AVD name to boot. Default: zapp-regression-api29-x86. Existing emulator-5554
    must report this name in ro.boot.qemu.avd_name.

.PARAMETER EmulatorSerial
    Expected emulator serial. Default: emulator-5554. Physical tablets are never targeted.
#>
[CmdletBinding()]
param(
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
    [switch]$RequireRnLaunch,
    [string]$AvdName = "zapp-regression-api29-x86",
    [string]$EmulatorSerial = "emulator-5554"
)

$ErrorActionPreference = "Stop"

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
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$BuildScript = Join-Path $ScriptDir "Build-ZioskX86Apks.ps1"
$AvdCreateHint = @"
AVD '$AvdName' is missing. Create it (do not run these blindly if the image is already installed):

  `"$SdkManager`" "system-images;android-29;google_apis;x86"
  `"$AvdManager`" create avd -n $AvdName -k "system-images;android-29;google_apis;x86" --device "pixel_c" --force
  Then set disk.dataPartition.size=10G in %USERPROFILE%\.android\avd\$AvdName.avd\config.ini

This script does not download system images or create AVDs.
"@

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
    if ($EmulatorSerial -notmatch "^emulator-\d+$") {
        Write-Fail "EmulatorSerial '$EmulatorSerial' is not emulator-*. Physical tablets are never targeted."
    }
}

function Get-AdbDevicesOutput {
    & $AdbExe devices -l 2>&1 | Out-String
}

function Test-EmulatorPresent {
    $out = Get-AdbDevicesOutput
    return ($out -match "(?m)^$([regex]::Escape($EmulatorSerial))\s+device\b")
}

function Assert-NotZ600 {
    if (-not (Test-EmulatorPresent)) { return }
    $model = (& $AdbExe -s $EmulatorSerial shell getprop ro.product.model 2>$null | Out-String).Trim()
    if ($model -eq "Z600") {
        Write-Fail "Refusing serial ${EmulatorSerial}: model is Z600."
    }
}

function Assert-AvdName {
    if (-not (Test-EmulatorPresent)) { return }
    $name = (& $AdbExe -s $EmulatorSerial shell getprop ro.kernel.qemu.avd_name 2>$null | Out-String).Trim()
    if (-not $name) {
        $name = (& $AdbExe -s $EmulatorSerial shell getprop ro.boot.qemu.avd_name 2>$null | Out-String).Trim()
    }
    if (-not $name) {
        Write-Fail "Could not read ro.kernel.qemu.avd_name or ro.boot.qemu.avd_name on $EmulatorSerial."
    }
    if ($name -ne $AvdName) {
        Write-Fail "Serial $EmulatorSerial is AVD '$name', expected '$AvdName'."
    }
    Write-Ok "AVD name $name matches -AvdName"
}

function Invoke-EmuAdb {
    param(
        [Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)]
        [string[]]$AdbArgs
    )
    if (-not (Test-EmulatorPresent)) {
        Write-Fail "Emulator serial $EmulatorSerial is not listed as 'device' in adb devices. Refusing to run adb (physical tablets must never be targeted)."
    }
    Assert-NotZ600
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

function Invoke-EmuAdbSoft {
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

function Wait-BootCompleted {
    Write-Step "Waiting for sys.boot_completed=1 (timeout ${BootTimeoutSec}s)..."
    $deadline = (Get-Date).AddSeconds($BootTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-EmulatorPresent) {
            $boot = (& $AdbExe -s $EmulatorSerial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
            if ($boot -eq "1") {
                Write-Ok "Emulator boot completed"
                Assert-NotZ600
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
        Assert-NotZ600
        Assert-AvdName
        return
    }

    Write-Step "Booting AVD '$AvdName'..."
    $listed = & $EmulatorExe -list-avds 2>&1 | Out-String
    if ($listed -notmatch "(?m)^\s*$([regex]::Escape($AvdName))\s*$") {
        Write-Fail ($AvdCreateHint + "`nAvailable:`n$listed")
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

function Ensure-NohupAndSelinux {
    Write-Step "adb root + nohup bind-mount + setenforce 0..."
    Invoke-EmuAdb root | Out-Null
    Start-Sleep -Seconds 1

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

function Assert-DataSpaceForPush {
    param(
        [string]$ContentDir,
        [string]$SettingsDir
    )
    $need = 0L
    foreach ($dir in @($ContentDir, $SettingsDir)) {
        if ($dir -and (Test-Path $dir)) {
            $need += [int64]((Get-ChildItem $dir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum)
        }
    }
    $need = [int64]($need * 1.1)
    $df = Invoke-EmuAdbSoft shell "df"
    Write-Step "df:`n$df"
    $dataLine = ($df -split "`r?`n" | Where-Object { $_ -match "(?m)\s/data\s*$" } | Select-Object -First 1)
    if (-not $dataLine) {
        Write-Fail "Could not parse df line mounted on /data. Output:`n$df"
    }
    $cols = @($dataLine -split "\s+" | Where-Object { $_ })
    # Filesystem 1K-blocks Used Available Use% Mounted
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
        Write-Fail ("Not enough free /data for slim push. Need {0:N0} bytes (source+10%), have {1:N0}." -f $need, $availBytes)
    }
    Write-Ok ("Disk ok: /data {0:N0}K total, {1:N0}K free, slim source needs {2:N0} bytes" -f $totalKb, $availKb, $need)
}

function Push-DepotEntryIfRequested {
    if (-not $DepotEntry) {
        Write-Step "Depot: -DepotEntry not set - skip slim push"
        return
    }
    $src = Join-Path $DepotRoot $DepotEntry
    if (-not (Test-Path $src)) {
        $kids = Get-ChildItem $DepotRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }
        Write-Fail "Depot entry missing: $src`nAvailable:`n$($kids -join "`n")"
    }
    $contentSrc = Join-Path $src "content"
    $settingsSrc = Join-Path $src "settings"
    if (-not (Test-Path $contentSrc)) {
        Write-Fail "Depot entry has no content\: $contentSrc"
    }

    Write-Step "Wiping leftover /data/ziosk/content, /data/ziosk/settings, and Settings_Developer.xml"
    Invoke-EmuAdb shell "mkdir -p /data/ziosk; rm -rf /data/ziosk/content /data/ziosk/settings /data/ziosk/Settings_Developer.xml; mkdir -p /data/ziosk/content /data/ziosk/settings" | Out-Null
    Assert-DataSpaceForPush -ContentDir $contentSrc -SettingsDir $settingsSrc

    Write-Step "Slim-pushing $src"

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $push1 = & $AdbExe -s $EmulatorSerial push (Join-Path $contentSrc ".") "/data/ziosk/content/" 2>&1
    $exit1 = $LASTEXITCODE
    $exit2 = 0
    $push2 = ""
    if (Test-Path $settingsSrc) {
        $push2 = & $AdbExe -s $EmulatorSerial push (Join-Path $settingsSrc ".") "/data/ziosk/settings/" 2>&1
        $exit2 = $LASTEXITCODE
    }
    $devSrc = Join-Path $src "Settings_Developer.xml"
    $exit3 = 0
    $push3 = ""
    if (Test-Path $devSrc) {
        $push3 = & $AdbExe -s $EmulatorSerial push $devSrc $DevSettingsDevicePath 2>&1
        $exit3 = $LASTEXITCODE
    }
    $ErrorActionPreference = $prevEap
    if ($exit1 -ne 0) { Write-Fail "content push failed ($exit1): $($push1 | Out-String)" }
    if ($exit2 -ne 0) { Write-Fail "settings push failed ($exit2): $($push2 | Out-String)" }
    if ($exit3 -ne 0) { Write-Fail "Settings_Developer push failed ($exit3): $($push3 | Out-String)" }
    Write-Ok "Slim-pushed $DepotEntry (skipped jetstream/files, logs, log_storage, apk)"
}

function Assert-TripleContentRoot {
    param([switch]$RequireContent)
    $after = Invoke-EmuAdbSoft shell "stat -L -c %i /data/ziosk; stat -L -c %i /data/media/0/ziosk; stat -L -c %i /sdcard/ziosk"
    $inodes = @($after -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "^\d+$" })
    if ($inodes.Count -lt 3 -or $inodes[0] -ne $inodes[1] -or $inodes[1] -ne $inodes[2]) {
        Write-Fail "Followed content roots must share one inode (/data/ziosk, /data/media/0/ziosk, /sdcard/ziosk). stat -L:`n$after"
    }
    $probe = Invoke-EmuAdbSoft shell 'f=$(find -L /data/ziosk/content -type f 2>/dev/null | head -1); if [ -n "$f" ]; then rel=${f#/data/ziosk/}; echo FILE:$rel; if [ -e "/sdcard/ziosk/$rel" ] && [ -e "/data/media/0/ziosk/$rel" ]; then echo SPOT:OK; else echo SPOT:MISS; fi; else echo FILE:; echo SPOT:EMPTY; fi'
    if ($probe -match "SPOT:MISS") {
        Write-Fail "Home/content file exists under /data/ziosk but not on sdcard. Probe:`n$probe"
    }
    if (($RequireContent -or $DepotEntry) -and $probe -match "SPOT:EMPTY") {
        Write-Fail "Dining content tree is empty under /data/ziosk/content. Pass -DepotEntry or load-emulator-content first. Probe:`n$probe"
    }
    Write-Ok "Followed content root inode $($inodes[0]); spot-check ok"
}

function Ensure-ContentBindMount {
    Write-Step "Unify /data/ziosk and /sdcard/ziosk..."
    Invoke-EmuAdb shell "mkdir -p /data/media/0/ziosk" | Out-Null
    $link = Invoke-EmuAdbSoft shell "readlink /data/ziosk"
    if ($link -match "sdcard/ziosk|media/0/ziosk|storage/emulated") {
        Write-Ok "/data/ziosk already symlinks to sdcard ($($link.Trim()))"
        Assert-TripleContentRoot
        return
    }
    Invoke-EmuAdb shell "mkdir -p /data/ziosk /data/media/0/ziosk" | Out-Null
    Invoke-EmuAdbSoft shell "umount /data/media/0/ziosk" | Out-Null
    Invoke-EmuAdb shell "mount --bind /data/ziosk /data/media/0/ziosk" | Out-Null
    Assert-TripleContentRoot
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

function Ensure-Appium {
    if (Test-PortListening $AppiumHost $AppiumPort) {
        try {
            $resp = Invoke-WebRequest -Uri "http://${AppiumHost}:${AppiumPort}/status" -UseBasicParsing -TimeoutSec 5
            if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 300) {
                Write-Ok "Appium already listening; /status HTTP $($resp.StatusCode)"
                return
            }
        }
        catch { }
        Write-Fail "Port $AppiumPort is open but Appium /status failed. Stop the other listener or pass the correct -AppiumCmd."
    }
    $appium = Resolve-AppiumCommand
    Write-Step "Starting Appium on ${AppiumHost}:${AppiumPort} via $($appium.File)..."
    Start-Process -FilePath $appium.File -ArgumentList (@($appium.Args) + @("--address", $AppiumHost, "--port", "$AppiumPort")) -WindowStyle Minimized | Out-Null

    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline) {
        if (Test-PortListening $AppiumHost $AppiumPort) {
            try {
                $resp = Invoke-WebRequest -Uri "http://${AppiumHost}:${AppiumPort}/status" -UseBasicParsing -TimeoutSec 5
                if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 300) {
                    Write-Ok "Appium /status HTTP $($resp.StatusCode)"
                    return
                }
            }
            catch {
                Start-Sleep -Seconds 2
                continue
            }
        }
        Start-Sleep -Seconds 2
    }
    Write-Fail "Appium did not return HTTP 2xx on /status at ${AppiumHost}:${AppiumPort} within 45s."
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

function Invoke-X86ApkScript {
    if (-not (Test-Path $BuildScript)) {
        Write-Fail "Build script missing: $BuildScript"
    }
    $buildParams = @{
        FrontendRepo   = $FrontendRepo
        RnzappRepo     = $RnzappRepo
        Jdk11          = $Jdk11
        Jdk17          = $Jdk17
        Target         = "Both"
        EmulatorSerial = $EmulatorSerial
        Install        = [bool]$InstallX86Apks
        SkipNpmCi      = [bool]$SkipNpmCi
        SkipBuild      = $false
    }
    $encodedZapp = Join-Path $FrontendRepo "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
    $encodedRn = Join-Path $RnzappRepo "android\app\build\outputs\apk\release\app-release-x86.apk"
    $encodedRnFat = Join-Path $RnzappRepo "android\app\build\outputs\apk\release\app-release.apk"
    $rnReady = (Test-Path $encodedRn) -or (Test-Path $encodedRnFat)
    if ($InstallX86Apks -and -not $BuildX86Apks -and (Test-Path $encodedZapp) -and $rnReady) {
        $buildParams.SkipBuild = $true
    }
    Write-Step "Calling $BuildScript Target=$($buildParams.Target) Install=$($buildParams.Install) SkipBuild=$($buildParams.SkipBuild)"
    & $BuildScript @buildParams
    if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) {
        Write-Fail "Build-ZioskX86Apks.ps1 failed with exit $LASTEXITCODE"
    }
}

function Push-DevSettingsIfRequested {
    if (-not $PushDevSettings) {
        Write-Step "Dev settings: -PushDevSettings not set - skip"
        return
    }

    Write-Step "Merging Settings_Developer.xml onto $DevSettingsDevicePath..."
    $rows = [ordered]@{}
    $tmpPull = Join-Path $env:TEMP "ziosk-Settings_Developer-pull.xml"
    $tmpPush = Join-Path $env:TEMP "ziosk-Settings_Developer-push.xml"
    Remove-Item -Force -ErrorAction SilentlyContinue $tmpPull, $tmpPush

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $AdbExe -s $EmulatorSerial pull $DevSettingsDevicePath $tmpPull 2>&1 | Out-Null
    $ErrorActionPreference = $prevEap
    if ((Test-Path $tmpPull) -and ((Get-Item $tmpPull).Length -gt 0)) {
        try {
            [xml]$existing = Get-Content -Raw $tmpPull
            foreach ($s in $existing.SettingPackage.Settings.Setting) {
                if ($s.Name) {
                    $attrs = @()
                    if ($s.Attributes -and $s.Attributes.Attribute) {
                        $attrs = @($s.Attributes.Attribute | ForEach-Object { [string]$_ })
                    }
                    $rows[[string]$s.Name] = @{
                        Value       = [string]$s.Value
                        DataType    = $(if ($s.DataType) { [string]$s.DataType } else { "string" })
                        Description = [string]$s.Description
                        Attributes  = $attrs
                    }
                }
            }
        }
        catch {
            Write-Host "[Start-ZioskTestEnv] WARN: could not parse existing Settings_Developer.xml; starting from dining defaults" -ForegroundColor Yellow
        }
    }

    $demoValue = if ($DemoMode) { "true" } else { "false" }
    function Set-ForcedRow([string]$Name, [string]$Value, [string]$DataType, [string]$Description) {
        if ($rows.Contains($Name)) {
            $rows[$Name].Value = $Value
            $rows[$Name].DataType = $DataType
        }
        else {
            $rows[$Name] = @{ Value = $Value; DataType = $DataType; Description = $Description; Attributes = @() }
        }
    }
    Set-ForcedRow "global.RN.orderentry.enabled" "true" "boolean" "DUI RN.orderentry.enabled"
    Set-ForcedRow "RN.orderentry.enabled" "true" "boolean" "DUI lookup key without global. prefix"
    Set-ForcedRow "rn.orderentry.enabled" "true" "boolean" "Legacy short name"
    Set-ForcedRow "Global.DemoMode" $demoValue "bool" "Dining default false. Pass -DemoMode to enable."
    Set-ForcedRow "Global.InactivityTimeout" "99999" "int" "Automation inactivity timeout"
    if ($PosAddress) {
        Set-ForcedRow "dev.posaddressoverride" $PosAddress "string" "Override posagent address."
    }
    elseif (-not $rows.Contains("dev.posaddressoverride")) {
        Set-ForcedRow "dev.posaddressoverride" "192.168.17.21:7720" "string" "Override posagent address."
    }
    if (-not $rows.Contains("global.table")) {
        Set-ForcedRow "global.table" "27" "int" "Table number"
        $rows["global.table"].Attributes = @("SharedMemory", "Preserve")
    }
    if (-not $rows.Contains("global.loglevel")) {
        Set-ForcedRow "global.loglevel" "0" "int" "Log level"
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<?xml version="1.0"?>')
    [void]$sb.AppendLine('<SettingPackage>')
    [void]$sb.AppendLine("`t<Header/>")
    [void]$sb.AppendLine("`t<Settings>")
    foreach ($name in $rows.Keys) {
        $r = $rows[$name]
        $val = [System.Security.SecurityElement]::Escape($r.Value)
        $desc = [System.Security.SecurityElement]::Escape($r.Description)
        [void]$sb.AppendLine("`t`t<Setting>")
        [void]$sb.AppendLine("`t`t`t<Name>$name</Name>")
        [void]$sb.AppendLine("`t`t`t<Value>$val</Value>")
        [void]$sb.AppendLine("`t`t`t<DataType>$($r.DataType)</DataType>")
        [void]$sb.AppendLine("`t`t`t<Description>$desc</Description>")
        if ($r.Attributes -and $r.Attributes.Count -gt 0) {
            [void]$sb.AppendLine("`t`t`t<Attributes>")
            foreach ($a in $r.Attributes) {
                [void]$sb.AppendLine("`t`t`t`t<Attribute>$a</Attribute>")
            }
            [void]$sb.AppendLine("`t`t`t</Attributes>")
        }
        else {
            [void]$sb.AppendLine("`t`t`t<Attributes/>")
        }
        [void]$sb.AppendLine("`t`t</Setting>")
    }
    [void]$sb.AppendLine("`t</Settings>")
    [void]$sb.AppendLine("</SettingPackage>")
    $xml = $sb.ToString()
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($tmpPush, $xml, $utf8NoBom)

    Invoke-EmuAdb shell "mkdir -p /data/ziosk" | Out-Null
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $pushOut = & $AdbExe -s $EmulatorSerial push $tmpPush $DevSettingsDevicePath 2>&1
    $pushExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($pushExit -ne 0) {
        Write-Fail "adb push Settings_Developer.xml failed ($pushExit): $($pushOut | Out-String)"
    }
    Write-Ok "Pushed $DevSettingsDevicePath (DemoMode=$demoValue, global.RN.orderentry.enabled=true). Manual zapp restart required."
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
    $inode = "(unavailable)"
    if (Test-EmulatorPresent) {
        $a11y = (& $AdbExe -s $EmulatorSerial shell getprop debug.ziosk.a11y 2>&1 | Out-String).Trim()
        $inode = (Invoke-EmuAdbSoft shell "stat -L -c %i /data/ziosk; stat -L -c %i /sdcard/ziosk").Trim()
    }
    Write-Host "debug.ziosk.a11y: $a11y"
    Write-Host "content inodes /data/ziosk + /sdcard/ziosk:`n$inode"

    $appiumStatus = "(not reachable)"
    try {
        $resp = Invoke-WebRequest -Uri "http://${AppiumHost}:${AppiumPort}/status" -UseBasicParsing -TimeoutSec 5
        $appiumStatus = "HTTP $($resp.StatusCode)"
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
        Write-Host "REMINDER: Settings_Developer.xml changes need a user-approved zapp restart." -ForegroundColor Magenta
    }
    if ($InstallX86Apks) {
        Write-Host "REMINDER: After APK install, ask before restarting zapp so DUI re-enumerates rnzapp." -ForegroundColor Magenta
    }
    Write-Host "Cold boot: re-run this script (nohup + setenforce 0 + content bind). Rebuild not required." -ForegroundColor Magenta
    Write-Host "======================================" -ForegroundColor Yellow
}

function Get-ForegroundActivityLine {
    $dump = Invoke-EmuAdbSoft shell "dumpsys activity activities"
    $line = ($dump -split "`r?`n" | Where-Object { $_ -match "mResumedActivity[:=]|mCurrentFocus[:=]|mFocusedApp[:=]" } | Select-Object -First 3) -join "`n"
    return $line
}

function Test-ForegroundZActivity([string]$Line) {
    return ($Line -match "mResumedActivity[:=].*com\.ttm\.zapp/\.ZActivity" -or $Line -match "mCurrentFocus[:=].*com\.ttm\.zapp/\.ZActivity" -or $Line -match "mFocusedApp[:=].*com\.ttm\.zapp/\.ZActivity")
}

function Get-LogcatSinceMark {
    # Last 800 time-stamped lines only — never the whole buffer.
    return (Invoke-EmuAdbSoft logcat -d -v time -t 800)
}

function Test-RecentRnLaunch([string]$Log) {
    $lines = @($Log -split "`r?`n")
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "Launching External Application") {
            $window = ($lines[$i..([Math]::Min($i + 5, $lines.Count - 1))] -join "`n")
            if ($window -match "com\.ttm\.rnzapp") { return $true }
        }
    }
    return $false
}

function Get-LogcatAfterMarker([string]$Mark) {
    $raw = Invoke-EmuAdbSoft logcat -d -v time -t 2000
    $lines = @($raw -split "`r?`n")
    $last = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "ZioskTestEnv" -and $lines[$i] -match "RNLAUNCH_MARK=$Mark") {
            $last = $i
        }
    }
    if ($last -lt 0) { return "" }
    if ($last -ge $lines.Count - 1) { return "" }
    return ($lines[($last + 1)..($lines.Count - 1)] -join "`n")
}

function Wait-RnLaunchAfterMarker {
    $mark = ([guid]::NewGuid().ToString("N")).Substring(0, 12)
    Invoke-EmuAdb shell "log -p i -t ZioskTestEnv RNLAUNCH_MARK=$mark" | Out-Null
    Write-Host "[Start-ZioskTestEnv] Marker RNLAUNCH_MARK=$mark written. Tap a Cheddars OE/drinks tile within 90s." -ForegroundColor Yellow
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        if (Test-RecentRnLaunch (Get-LogcatAfterMarker $mark)) {
            Write-Ok "RN launch after marker $mark"
            return
        }
        Start-Sleep -Seconds 3
    }
    Write-Fail "No Launching External Application + com.ttm.rnzapp after RNLAUNCH_MARK=$mark. Tap OE during the wait, or rnzapp crashed."
}

function Restart-ZappIfRequested {
    if (-not $RestartZapp) {
        Write-Step "zapp restart: -RestartZapp not set - skip (ask the user first, then pass the switch)"
        return
    }
    Write-Step "User-approved zapp restart: force-stop com.ttm.zapp then launcher start (rnzapp not stopped)"
    Invoke-EmuAdbSoft logcat -c | Out-Null
    $script:ScopedLogcat = $true
    Invoke-EmuAdb shell "am force-stop com.ttm.zapp" | Out-Null
    Start-Sleep -Seconds 2
    Invoke-EmuAdb shell "monkey -p com.ttm.zapp -c android.intent.category.LAUNCHER 1" | Out-Null
    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline) {
        $line = Get-ForegroundActivityLine
        if (Test-ForegroundZActivity $line) {
            Write-Ok "Foreground activity is com.ttm.zapp/.ZActivity"
            return
        }
        Start-Sleep -Seconds 2
    }
    Write-Fail "After approved restart, foreground is not ZActivity. Focus line:`n$(Get-ForegroundActivityLine)"
}

function Grant-RnzappStoragePermissions {
    Write-Step "Granting rnzapp external storage (emulator scoped storage blocks /sdcard/ziosk)"
    $perms = @(
        "android.permission.READ_EXTERNAL_STORAGE",
        "android.permission.WRITE_EXTERNAL_STORAGE"
    )
    foreach ($perm in $perms) {
        Invoke-EmuAdbSoft shell "pm grant com.ttm.rnzapp $perm" | Out-Null
    }
    Invoke-EmuAdbSoft shell "appops set com.ttm.rnzapp LEGACY_STORAGE allow" | Out-Null
    $dump = Invoke-EmuAdbSoft shell "dumpsys package com.ttm.rnzapp"
    $readOk = $dump -match "android.permission.READ_EXTERNAL_STORAGE: granted=true"
    $writeOk = $dump -match "android.permission.WRITE_EXTERNAL_STORAGE: granted=true"
    if (-not $readOk -or -not $writeOk) {
        Write-Fail "rnzapp storage not granted. READ granted=$readOk WRITE granted=$writeOk. OE will bounce (EACCES on /storage/emulated/0/ziosk)."
    }
    Write-Ok "rnzapp READ/WRITE_EXTERNAL_STORAGE granted (restart rnzapp before it reloads settings)"
}

function Assert-DiningReady {
    $wantDining = $DepotEntry -or $PushDevSettings -or $InstallX86Apks -or $BuildX86Apks -or $RestartZapp -or $RequireRnLaunch
    if (-not $wantDining) {
        Write-Step "Dining-ready checks skipped (no content/APK/settings/restart flags)"
        return
    }
    Write-Step "Dining-ready checks..."
    $zappPkg = Invoke-EmuAdbSoft shell "pm path com.ttm.zapp"
    $rnPkg = Invoke-EmuAdbSoft shell "pm path com.ttm.rnzapp"
    if ($zappPkg -notmatch "package:") {
        Write-Fail "com.ttm.zapp is not installed. Run Build-ZioskX86Apks.ps1 -Install. pm: $zappPkg"
    }
    if ($rnPkg -notmatch "package:") {
        Write-Fail "com.ttm.rnzapp is not installed. Run Build-ZioskX86Apks.ps1 -Install. pm: $rnPkg"
    }
    Grant-RnzappStoragePermissions
    Assert-TripleContentRoot -RequireContent
    $dev = Invoke-EmuAdbSoft shell "cat /data/ziosk/Settings_Developer.xml"
    if ($PushDevSettings -and $dev -notmatch "global\.RN\.orderentry\.enabled") {
        Write-Fail "Settings_Developer.xml missing global.RN.orderentry.enabled"
    }
    if ($PushDevSettings -and -not $DemoMode -and $dev -match "<Name>Global.DemoMode</Name>\s*<Value>true</Value>") {
        Write-Fail "Global.DemoMode is true; dining fast path requires false unless -DemoMode"
    }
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
    if ($RequireRnLaunch) {
        Wait-RnLaunchAfterMarker
    }
    else {
        Write-Host "[Start-ZioskTestEnv] To prove OE: .\scripts\Start-ZioskTestEnv.ps1 -RequireRnLaunch  (then tap a drinks tile during the 90s wait)" -ForegroundColor Yellow
    }
    Write-Ok "Dining-ready package + bind + scoped log checks passed"
}

# ---- main ----
Assert-ToolsPresent
Start-AvdIfNeeded
Wait-BootCompleted
Assert-AvdName
Ensure-NohupAndSelinux
Push-DepotEntryIfRequested
Ensure-ContentBindMount
if ($BuildX86Apks -or $InstallX86Apks) {
    Invoke-X86ApkScript
}
Ensure-A11yProp
Ensure-Appium
Ensure-Metro
Push-DevSettingsIfRequested
Restart-ZappIfRequested
Assert-DiningReady
Show-VerificationSummary
Write-Ok "Test env ready."
