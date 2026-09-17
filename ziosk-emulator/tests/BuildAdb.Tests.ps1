$ErrorActionPreference = "Stop"
$script:Passed = 0
$script:Failed = 0
$script:BuildScript = Join-Path $PSScriptRoot "..\scripts\Build-ZioskX86Apks.ps1"
$script:BuildScript = [System.IO.Path]::GetFullPath($script:BuildScript)

function Write-TestResult([bool]$Ok, [string]$Name, [string]$Detail) {
    if ($Ok) {
        $script:Passed++
        Write-Host "PASS  $Name" -ForegroundColor Green
    }
    else {
        $script:Failed++
        if ($Detail) {
            Write-Host "FAIL  $Name -- $Detail" -ForegroundColor Red
        }
        else {
            Write-Host "FAIL  $Name" -ForegroundColor Red
        }
    }
}

function Assert-True([bool]$Condition, [string]$Name, [string]$Detail = "") {
    Write-TestResult $Condition $Name $Detail
}

function Assert-False([bool]$Condition, [string]$Name, [string]$Detail = "") {
    Write-TestResult (-not $Condition) $Name $Detail
}

function Assert-Throws([scriptblock]$Action, [string]$Pattern, [string]$Name) {
    $message = $null
    try {
        & $Action
    }
    catch {
        $message = $_.Exception.Message
    }
    $ok = ($null -ne $message) -and ($message -match $Pattern)
    $detail = ""
    if (-not $ok) {
        if ($null -eq $message) {
            $detail = "no exception thrown"
        }
        else {
            $detail = "message did not match /$Pattern/: $message"
        }
    }
    Write-TestResult $ok $Name $detail
}

function Remove-LiteralFile([string]$Path) {
    if ([System.IO.File]::Exists($Path)) {
        [System.IO.File]::Delete($Path)
    }
}

function Remove-LiteralDirectory([string]$Path) {
    if ([System.IO.Directory]::Exists($Path)) {
        [System.IO.Directory]::Delete($Path, $true)
    }
}

function New-FakeX86Apk {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string[]]$NativeEntries = @("lib/x86/libdummy.so")
    )
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    Remove-LiteralFile $Path
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entryName in $NativeEntries) {
            $entry = $zip.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::NoCompression)
            $stream = $entry.Open()
            try {
                $bytes = [byte[]]@(7, 8, 9, 10)
                $stream.Write($bytes, 0, $bytes.Length)
            }
            finally {
                $stream.Dispose()
            }
        }
    }
    finally {
        $zip.Dispose()
    }
    return $Path
}

$script:HealthyDevices = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
544741BE82F7           device usb:1-1 product:z600 model:Z600 device:z600 transport_id:1
"@

function Reset-BuildAdbState {
    $script:BuildPinnedSerial = $null
    $script:BuildPinnedTransportId = $null
    $script:BuildAdbRunner = $null
    $script:SdkBuildToolsCache = @{}
    $script:FakeAdbCalls = New-Object System.Collections.Generic.List[object]
    $script:FakeDevicesText = $script:HealthyDevices
    $script:FakeDevicesExit = 0
    $script:FakeModel = "sdk_gphone_x86"
    $script:FakeModelExit = 0
    $script:FakeInstallExit = 0
    $script:FakeInstallOutput = "Performing Streamed Install`nSuccess`n"
    $script:FakePmPath = @{
        "com.ttm.zapp"   = "package:/data/app/com.ttm.zapp-1/base.apk`n"
        "com.ttm.rnzapp" = "package:/data/app/com.ttm.rnzapp-1/base.apk`n"
    }
    $script:FakePmPathExit = 0
    $script:FakeGrantExit = 0
    $script:FakeAppopsSetExit = 0
    $script:FakeAppopsGet = "LEGACY_STORAGE: allow`n"
    $script:FakeAppopsGetExit = 0
    $script:FakeDumpsys = @"
    android.permission.READ_EXTERNAL_STORAGE: granted=true
    android.permission.WRITE_EXTERNAL_STORAGE: granted=true
"@
    $script:FakeDumpsysExit = 0
    $script:FakeDefaultExit = 0
    $script:FakeDefaultOutput = "ok"
    $script:EmulatorSerial = "emulator-5554"
}

function Set-BuildFakeAdb {
    $script:BuildAdbRunner = {
        param($AllArgs)
        $joined = $AllArgs -join " "
        $script:FakeAdbCalls.Add([pscustomobject]@{
                Args   = @($AllArgs)
                Joined = $joined
            }) | Out-Null
        if ($joined -eq "devices -l") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeDevicesExit; Output = [string]$script:FakeDevicesText }
        }
        if ($joined -match "getprop ro.product.model") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeModelExit; Output = "$($script:FakeModel)`n" }
        }
        if ($AllArgs -contains "install") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeInstallExit; Output = [string]$script:FakeInstallOutput }
        }
        if ($joined -match "pm path\s+(\S+)") {
            $pkg = $Matches[1]
            $out = ""
            if ($script:FakePmPath.ContainsKey($pkg)) {
                $out = [string]$script:FakePmPath[$pkg]
            }
            return [pscustomobject]@{ ExitCode = [int]$script:FakePmPathExit; Output = $out }
        }
        if ($joined -match "pm grant") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeGrantExit; Output = "" }
        }
        if ($joined -match "appops set") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeAppopsSetExit; Output = "" }
        }
        if ($joined -match "appops get") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeAppopsGetExit; Output = [string]$script:FakeAppopsGet }
        }
        if ($joined -match "dumpsys package") {
            return [pscustomobject]@{ ExitCode = [int]$script:FakeDumpsysExit; Output = [string]$script:FakeDumpsys }
        }
        return [pscustomobject]@{ ExitCode = [int]$script:FakeDefaultExit; Output = [string]$script:FakeDefaultOutput }
    }
}

function Test-FakeCallMatch([string]$Pattern) {
    return [bool](@($script:FakeAdbCalls | Where-Object { $_.Joined -match $Pattern }).Count -gt 0)
}

Write-Host "Parser validation" -ForegroundColor Cyan
$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($script:BuildScript, [ref]$tokens, [ref]$errors)
Assert-True ($errors.Count -eq 0) "Build-ZioskX86Apks.ps1 parses" ($(if ($errors) { $errors[0].ToString() } else { "" }))
$testTokens = $null
$testErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$testTokens, [ref]$testErrors)
Assert-True ($testErrors.Count -eq 0) "BuildAdb.Tests.ps1 parses" ($(if ($testErrors) { $testErrors[0].ToString() } else { "" }))

$BuildZioskX86ApksSkipMain = $true
. $script:BuildScript
Assert-True ($script:BuildZioskX86ApksSkipMain -eq $true) "Dot-source skips main"

$work = Join-Path $env:TEMP ("ziosk-buildadb-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $work | Out-Null
$SdkRoot = Join-Path $work "empty-sdk"
$script:SdkBuildToolsCache = @{}
$zappApk = New-FakeX86Apk -Path (Join-Path $work "zApp-x86-debug.apk")
$rnzappApk = New-FakeX86Apk -Path (Join-Path $work "app-release-x86.apk") -NativeEntries @(
    "lib/x86/libreactnativequickcrypto.so",
    "lib/x86/libcrypto.so",
    "lib/x86/libhermes.so"
)

try {
    Write-Host "Adapter injection seam" -ForegroundColor Cyan
    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:BuildPinnedSerial = "emulator-5554"
    $script:BuildPinnedTransportId = "3"
    $script:FakeDefaultExit = 1
    $script:FakeDefaultOutput = "denied"
    Assert-Throws { Invoke-BuildAdbExecutable -AdbArgs @("shell", "echo fail") -Context "strict fail" | Out-Null } "failed with exit 1" "adapter fails closed on undeclared nonzero exit"
    $script:FakeDefaultExit = 4
    $allowed = Invoke-BuildAdbExecutable -AdbArgs @("shell", "echo allowed") -AllowedExitCodes @(0, 4) -Context "allowed fail"
    Assert-True ($allowed.ExitCode -eq 4 -and $allowed.Context -eq "allowed fail" -and $allowed.Serial -eq "emulator-5554" -and $allowed.Duration -is [TimeSpan]) "adapter captures exit, output, context, serial, and duration when allowed"

    Write-Host "Install target discovery" -ForegroundColor Cyan
    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeDevicesExit = 1
    $script:FakeDevicesText = "adb: failed to start daemon"
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "devices -l failed with exit 1" "devices listing failure fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeDevicesText = @"
List of devices attached
544741BE82F7           device usb:1-1 product:z600 model:Z600 device:z600 transport_id:1
"@
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "is not listed as device" "missing requested serial fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          offline product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
"@
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "is 'offline', not device" "offline serial fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:EmulatorSerial = "544741BE82F7"
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "Physical tablets are never targeted" "physical serial is rejected"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86
"@
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "no numeric transport_id" "missing transport_id fails closed"
    Assert-True ($null -eq $script:BuildPinnedSerial) "failed missing transport_id leaves no pin"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:tid
"@
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "no numeric transport_id" "non-numeric transport_id fails closed"
    Assert-True ($null -eq $script:BuildPinnedSerial) "failed non-numeric transport_id leaves no pin"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeModel = ""
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "empty model" "empty model query fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeModelExit = 1
    $script:FakeModel = "sdk_gphone_x86"
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "getprop ro.product.model failed with exit 1" "model-query nonzero exit fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeModel = "Z600"
    Assert-Throws { Get-EmulatorInstallSerial | Out-Null } "reports model Z600" "Z600 model is rejected"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $pinned = Get-EmulatorInstallSerial
    Assert-True ($pinned -eq "emulator-5554" -and $script:BuildPinnedSerial -eq "emulator-5554" -and $script:BuildPinnedTransportId -eq "3") "healthy discovery pins requested emulator serial and transport_id"

    $script:FakeDevicesText = @"
List of devices attached
emulator-5554          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:9
"@
    Assert-Throws { Invoke-BuildAdbExecutable -AdbArgs @("install", "-r", $zappApk) -Context "replaced" | Out-Null } "transport_id changed 3 -> 9" "transport replacement between calls fails closed"
    Assert-True ($script:BuildPinnedTransportId -eq "3") "failed transport check does not silently repin"

    $script:FakeDevicesText = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:3
"@
    Assert-Throws { Invoke-BuildAdbExecutable -AdbArgs @("install", "-r", $zappApk) -Context "gone" | Out-Null } "disappeared from adb devices" "disconnect between calls fails closed"

    Write-Host "Install verification" -ForegroundColor Cyan
    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeInstallExit = 1
    $script:FakeInstallOutput = "Failure [INSTALL_FAILED_OLDER_SDK]"
    Assert-Throws { Install-Apk -ApkPath $zappApk -Label "zApp" -BuildToolsDirectory (Join-Path $work "no-tools") } "failed with exit 1 \(allowed: 0; install -r zApp\)" "install nonzero exit fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakeInstallExit = 0
    $script:FakeInstallOutput = "Performing Streamed Install`n"
    Assert-Throws { Install-Apk -ApkPath $zappApk -Label "zApp" -BuildToolsDirectory (Join-Path $work "no-tools") } "without a Success response" "exit-0 install without Success fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakePmPath["com.ttm.zapp"] = ""
    Assert-Throws { Install-Apk -ApkPath $zappApk -Label "zApp" -BuildToolsDirectory (Join-Path $work "no-tools") } "is not installed after adb install" "missing installed package fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    $script:FakePmPath["com.ttm.zapp"] = "package:/data/app/com.other.app-1/base.apk`n"
    Assert-Throws { Install-Apk -ApkPath $zappApk -Label "zApp" -BuildToolsDirectory (Join-Path $work "no-tools") } "does not match 'com.ttm.zapp'" "wrong installed package fails closed"

    Write-Host "Permission verification" -ForegroundColor Cyan
    Reset-BuildAdbState
    Set-BuildFakeAdb
    Get-EmulatorInstallSerial | Out-Null
    $script:FakeGrantExit = 1
    Assert-Throws { Grant-BuildRnzappStoragePermissions } "pm grant com.ttm.rnzapp android.permission.READ_EXTERNAL_STORAGE failed with exit 1" "pm grant failure fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    Get-EmulatorInstallSerial | Out-Null
    $script:FakeAppopsSetExit = 1
    Assert-Throws { Grant-BuildRnzappStoragePermissions } "appops set com.ttm.rnzapp LEGACY_STORAGE allow failed with exit 1" "appops set failure fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    Get-EmulatorInstallSerial | Out-Null
    $script:FakeDumpsys = @"
    android.permission.READ_EXTERNAL_STORAGE: granted=false
    android.permission.WRITE_EXTERNAL_STORAGE: granted=true
"@
    Assert-Throws { Grant-BuildRnzappStoragePermissions } "READ granted=False" "READ grant verification failure fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    Get-EmulatorInstallSerial | Out-Null
    $script:FakeDumpsys = @"
    android.permission.READ_EXTERNAL_STORAGE: granted=true
    android.permission.WRITE_EXTERNAL_STORAGE: granted=false
"@
    Assert-Throws { Grant-BuildRnzappStoragePermissions } "WRITE granted=False" "WRITE grant verification failure fails closed"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    Get-EmulatorInstallSerial | Out-Null
    $script:FakeAppopsGet = "LEGACY_STORAGE: ignore`n"
    Assert-Throws { Grant-BuildRnzappStoragePermissions } "LEGACY_STORAGE app-op is not allow" "app-op verification failure fails closed"

    Write-Host "Install phase targeting" -ForegroundColor Cyan
    Reset-BuildAdbState
    Set-BuildFakeAdb
    Invoke-BuildInstallPhase -ZappApk $zappApk
    Assert-False (Test-FakeCallMatch "pm grant com.ttm.rnzapp") "Target=Zapp does not grant rnzapp permissions"
    Assert-False (Test-FakeCallMatch "appops set com.ttm.rnzapp") "Target=Zapp does not set rnzapp LEGACY_STORAGE"
    Assert-True (Test-FakeCallMatch "install -r") "Target=Zapp still installs the zapp APK"
    Assert-True (Test-FakeCallMatch "pm path com.ttm.zapp") "Target=Zapp verifies the zapp package"

    Reset-BuildAdbState
    Set-BuildFakeAdb
    Invoke-BuildInstallPhase -RnzappApk $rnzappApk
    Assert-True (Test-FakeCallMatch "install -r") "successful rnzapp install issues adb install"
    Assert-True (Test-FakeCallMatch "pm path com.ttm.rnzapp") "successful rnzapp install verifies pm path"
    Assert-True (Test-FakeCallMatch "pm grant com.ttm.rnzapp android.permission.READ_EXTERNAL_STORAGE") "successful rnzapp install grants READ"
    Assert-True (Test-FakeCallMatch "pm grant com.ttm.rnzapp android.permission.WRITE_EXTERNAL_STORAGE") "successful rnzapp install grants WRITE"
    Assert-True (Test-FakeCallMatch "appops set com.ttm.rnzapp LEGACY_STORAGE allow") "successful rnzapp install sets LEGACY_STORAGE"
    Assert-True (Test-FakeCallMatch "dumpsys package com.ttm.rnzapp") "successful rnzapp install verifies dumpsys grants"
    Assert-True (Test-FakeCallMatch "appops get com.ttm.rnzapp LEGACY_STORAGE") "successful rnzapp install verifies LEGACY_STORAGE app-op"
    Assert-True ($script:BuildPinnedSerial -eq "emulator-5554" -and $script:BuildPinnedTransportId -eq "3") "successful rnzapp install keeps the pinned transport"

    $mainSrc = ${function:Invoke-BuildZioskX86ApksMain}.ToString()
    Assert-True ($mainSrc -match "Invoke-BuildInstallPhase") "main install path uses the install phase"
    Assert-True ($mainSrc -notmatch 'am\s+(force-stop|kill)\s+com\.ttm\.(zapp|rnzapp)') "main does not stop zapp or rnzapp"
    $installSrc = ${function:Install-Apk}.ToString()
    Assert-True ($installSrc -notmatch 'am\s+(force-stop|kill)\s+com\.ttm\.(zapp|rnzapp)') "Install-Apk does not stop zapp or rnzapp"
    $grantSrc = ${function:Grant-BuildRnzappStoragePermissions}.ToString()
    Assert-True ($grantSrc -notmatch 'am\s+(force-stop|kill)\s+com\.ttm\.(zapp|rnzapp)') "permission grant does not stop zapp or rnzapp"
}
finally {
    Remove-LiteralDirectory $work
}

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
