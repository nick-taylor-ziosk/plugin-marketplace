<#
.SYNOPSIS
    Build x86 zApp and/or rnzapp APKs for the Ziosk emulator.

.DESCRIPTION
    Deterministic companion-APK builder. Pins JDK per project, Gradle tasks,
    rnzapp release signing via the debug keystore, and artifact paths.

    Does NOT force-stop, kill, or restart com.ttm.zapp / com.ttm.rnzapp.
    After -Install, a user-approved zapp restart is required so DUI re-enumerates
    com.ttm.preload (static RNMapping).

.PARAMETER FrontendRepo
    Legacy frontend repo that contains Applications/zApp. Default:
    C:\Users\Ryan.Vyas\source\repos\frontend

.PARAMETER RnzappRepo
    react-native-zapp repo root. Default:
    C:\ReposForAI\repos\ZioskNext.Frontend\react-native-zapp

.PARAMETER Jdk11
    JDK used only for zApp. Default: C:\Program Files\OpenLogic\jdk-11.0.30.7-hotspot

.PARAMETER Jdk17
    JDK used only for rnzapp. Default: C:\Program Files\Microsoft\jdk-17.0.19.10-hotspot

.PARAMETER Target
    Both | Zapp | Rnzapp. Default: Both

.PARAMETER Install
    adb install -r onto EmulatorSerial only. Refuses non-emulator / Z600.

.PARAMETER EmulatorSerial
    Default: emulator-5554

.PARAMETER SkipNpmCi
    Skip npm ci in the rnzapp repo when node_modules is already present.

.PARAMETER SkipBuild
    Do not compile. Resolve the encoded artifact paths and optionally -Install.
    Fails if those exact files are missing.
#>
[CmdletBinding()]
param(
    [string]$FrontendRepo = "C:\Users\Ryan.Vyas\source\repos\frontend",
    [string]$RnzappRepo = "C:\ReposForAI\repos\ZioskNext.Frontend\react-native-zapp",
    [string]$Jdk11 = "C:\Program Files\OpenLogic\jdk-11.0.30.7-hotspot",
    [string]$Jdk17 = "C:\Program Files\Microsoft\jdk-17.0.19.10-hotspot",
    [ValidateSet("Both", "Zapp", "Rnzapp")]
    [string]$Target = "Both",
    [switch]$Install,
    [string]$EmulatorSerial = "emulator-5554",
    [switch]$SkipNpmCi,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"

$SdkRoot = Join-Path $env:LOCALAPPDATA "Android\Sdk"
$AdbExe = Join-Path $SdkRoot "platform-tools\adb.exe"
$ZappTask = ":Applications:zApp:assembleX86Debug"
$ZappApkRel = "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
$RnzappTask = "assembleRelease"
$RnzappArchProp = "-PreactNativeArchitectures=x86"
$RnzappFatApkRel = "android\app\build\outputs\apk\release\app-release.apk"
$RnzappApkRel = "android\app\build\outputs\apk\release\app-release-x86.apk"
$DebugKeystoreRel = "android\app\debug.keystore"

function Write-Step([string]$Message) {
    Write-Host "[Build-ZioskX86Apks] $Message" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "[Build-ZioskX86Apks] OK: $Message" -ForegroundColor Green
}

function Write-Fail([string]$Message) {
    Write-Host "[Build-ZioskX86Apks] FAIL: $Message" -ForegroundColor Red
    throw $Message
}

function Test-JdkMajor([string]$JdkHome, [int]$Major) {
    $java = Join-Path $JdkHome "bin\java.exe"
    if (-not (Test-Path $java)) {
        Write-Fail "JDK $Major java.exe not found at $java. Install JDK $Major or pass -Jdk$Major."
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $ver = & $java -version 2>&1 | Out-String
    $ErrorActionPreference = $prevEap
    if ($ver -notmatch "version `"$Major\.") {
        Write-Fail "Expected JDK $Major at $JdkHome, got:`n$ver"
    }
}

function Invoke-WithJavaHome {
    param(
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList
    )
    $prevJava = $env:JAVA_HOME
    $prevPath = $env:PATH
    try {
        $env:JAVA_HOME = $JdkHome
        $env:PATH = "$(Join-Path $JdkHome 'bin');$prevPath"
        Write-Step "JAVA_HOME=$JdkHome"
        Write-Step "$FilePath $($ArgumentList -join ' ')  (cwd $WorkingDirectory)"
        $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -WorkingDirectory $WorkingDirectory -Wait -PassThru -NoNewWindow
        if ($p.ExitCode -ne 0) {
            Write-Fail "$FilePath failed with exit $($p.ExitCode) in $WorkingDirectory"
        }
    }
    finally {
        $env:JAVA_HOME = $prevJava
        $env:PATH = $prevPath
    }
}

function Get-EmulatorInstallSerial {
    if (-not (Test-Path $AdbExe)) {
        Write-Fail "adb not found at $AdbExe. Cannot -Install."
    }
    if ($EmulatorSerial -notmatch "^emulator-\d+$") {
        Write-Fail "Refusing install: EmulatorSerial '$EmulatorSerial' is not emulator-*."
    }
    $out = & $AdbExe devices -l 2>&1 | Out-String
    $line = ($out -split "`r?`n" | Where-Object { $_ -match "^$([regex]::Escape($EmulatorSerial))\s+device\b" } | Select-Object -First 1)
    if (-not $line) {
        Write-Fail "Emulator serial $EmulatorSerial is not listed as device. Output:`n$out"
    }
    if ($line -match "model:Z600" -or $line -notmatch "emulator-") {
        Write-Fail "Refusing install to non-emulator / Z600: $line"
    }
    $model = (& $AdbExe -s $EmulatorSerial shell getprop ro.product.model 2>$null | Out-String).Trim()
    if ($model -eq "Z600") {
        Write-Fail "Refusing install: $EmulatorSerial reports model Z600."
    }
    return $EmulatorSerial
}

function Get-ApkEntryNames([string]$ApkPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ApkPath)
    try {
        return @($zip.Entries | ForEach-Object { $_.FullName.Replace("\", "/") })
    }
    finally {
        $zip.Dispose()
    }
}

function Get-ApkNativeAbis([string[]]$EntryNames) {
    $abis = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $EntryNames) {
        if ($name -match "^lib/([^/]+)/[^/]+\.so$") {
            [void]$abis.Add($Matches[1])
        }
    }
    return @($abis)
}

function Assert-X86OnlyApk {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [string[]]$RequiredEntries = @()
    )
    $names = Get-ApkEntryNames $ApkPath
    $abis = @(Get-ApkNativeAbis $names | Sort-Object)
    if ($abis.Count -eq 0) {
        Write-Fail "$Label APK has no lib/<abi>/*.so entries. Emulator install requires x86 natives: $ApkPath"
    }
    $foreign = @($abis | Where-Object { $_ -ne "x86" })
    if ($foreign.Count -gt 0 -or ($abis -notcontains "x86")) {
        Write-Fail ("{0} APK native ABIs are [{1}]. Emulator install requires x86 only; reject arm/x86_64/fat APKs: {2}" -f $Label, ($abis -join ", "), $ApkPath)
    }
    $missing = @($RequiredEntries | Where-Object { $names -notcontains $_ })
    if ($missing.Count -gt 0) {
        Write-Fail ("{0} APK is x86 but missing required natives: {1}`nRebuild with -PreactNativeArchitectures=x86." -f $Label, ($missing -join ", "))
    }
    Write-Ok "$Label APK is x86-only"
}

function Assert-ZappX86Native([string]$ApkPath) {
    Assert-X86OnlyApk -ApkPath $ApkPath -Label "zApp"
}

function Assert-RnzappX86Native([string]$ApkPath) {
    Assert-X86OnlyApk -ApkPath $ApkPath -Label "rnzapp" -RequiredEntries @(
        "lib/x86/libreactnativequickcrypto.so",
        "lib/x86/libcrypto.so",
        "lib/x86/libhermes.so"
    )
}

function Find-SdkBuildTool([string]$FileName) {
    $root = Join-Path $SdkRoot "build-tools"
    if (-not (Test-Path $root)) {
        Write-Fail "Android build-tools not found at $root (need $FileName for x86 APK strip/sign)."
    }
    foreach ($dir in @(Get-ChildItem $root -Directory | Sort-Object Name -Descending)) {
        $candidate = Join-Path $dir.FullName $FileName
        if (Test-Path $candidate) {
            return $candidate
        }
    }
    Write-Fail "No $FileName under $root. Install Android SDK build-tools."
}

function Convert-ApkToX86Only {
    param(
        [Parameter(Mandatory = $true)][string]$SourceApk,
        [Parameter(Mandatory = $true)][string]$DestApk
    )
    $zipalign = Find-SdkBuildTool "zipalign.exe"
    $apksigner = Find-SdkBuildTool "apksigner.bat"
    $keystore = Join-Path $RnzappRepo $DebugKeystoreRel
    if (-not (Test-Path $keystore)) {
        Write-Fail "Debug keystore missing for x86 strip/sign: $keystore"
    }
    $destDir = Split-Path -Parent $DestApk
    if (-not (Test-Path $destDir)) {
        New-Item -ItemType Directory -Path $destDir | Out-Null
    }
    $work = Join-Path $destDir ("tmp-x86-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $stripped = Join-Path $work "stripped.apk"
        Copy-Item -Force $SourceApk $stripped
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::Open($stripped, [System.IO.Compression.ZipArchiveMode]::Update)
        try {
            $drop = @($zip.Entries | Where-Object {
                $_.FullName.Replace("\", "/") -match "^lib/(armeabi|armeabi-v7a|arm64-v8a|x86_64)/"
            })
            foreach ($entry in $drop) {
                $entry.Delete()
            }
        }
        finally {
            $zip.Dispose()
        }
        $aligned = Join-Path $work "aligned.apk"
        $align = Start-Process -FilePath $zipalign -ArgumentList @("-f", "-p", "4", $stripped, $aligned) -Wait -PassThru -NoNewWindow
        if ($align.ExitCode -ne 0) {
            Write-Fail "zipalign failed with exit $($align.ExitCode)"
        }
        if (Test-Path $DestApk) {
            Remove-Item -Force $DestApk
        }
        $signArgs = @(
            "sign",
            "--ks", $keystore,
            "--ks-pass", "pass:android",
            "--ks-key-alias", "androiddebugkey",
            "--key-pass", "pass:android",
            "--out", $DestApk,
            $aligned
        )
        $sign = Start-Process -FilePath $apksigner -ArgumentList $signArgs -Wait -PassThru -NoNewWindow
        if ($sign.ExitCode -ne 0 -or -not (Test-Path $DestApk)) {
            Write-Fail "apksigner failed with exit $($sign.ExitCode) writing $DestApk"
        }
        Write-Ok "Stripped non-x86 ABIs and signed $DestApk"
        return (Resolve-Path $DestApk).Path
    }
    finally {
        try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop } catch { }
    }
}

function Resolve-RnzappInstallApk {
    $x86 = Join-Path $RnzappRepo $RnzappApkRel
    $fat = Join-Path $RnzappRepo $RnzappFatApkRel
    if (Test-Path $x86) {
        return (Resolve-Path $x86).Path
    }
    if (Test-Path $fat) {
        Write-Step "Gradle output is fat; encoding x86-only APK at $x86"
        return (Convert-ApkToX86Only -SourceApk (Resolve-Path $fat).Path -DestApk $x86)
    }
    Write-Fail "rnzapp artifact missing. Expected $x86 (or fat $fat to strip)."
}

function Install-Apk {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [string[]]$RequiredEntries = @()
    )
    Assert-X86OnlyApk -ApkPath $ApkPath -Label $Label -RequiredEntries $RequiredEntries
    $serial = Get-EmulatorInstallSerial
    Write-Step "adb -s $serial install -r $ApkPath"
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $output = & $AdbExe -s $serial install -r $ApkPath 2>&1 | Out-String
    $exit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($exit -ne 0 -or $output -notmatch "Success") {
        Write-Fail "install -r failed ($exit): $output"
    }
    Write-Ok "Installed $ApkPath on $serial (apps not restarted)"
}

function Build-Zapp {
    if (-not (Test-Path (Join-Path $FrontendRepo "gradlew.bat"))) {
        Write-Fail "FrontendRepo missing gradlew.bat: $FrontendRepo"
    }
    Test-JdkMajor $Jdk11 11
    $gradlew = Join-Path $FrontendRepo "gradlew.bat"
    Invoke-WithJavaHome -JdkHome $Jdk11 -WorkingDirectory $FrontendRepo -FilePath $gradlew -ArgumentList @($ZappTask, "--no-daemon")
    $apk = Join-Path $FrontendRepo $ZappApkRel
    if (-not (Test-Path $apk)) {
        Write-Fail "zApp artifact missing after $ZappTask : $apk"
    }
    $resolved = (Resolve-Path $apk).Path
    Assert-ZappX86Native $resolved
    Write-Ok "zApp x86 debug: $resolved"
    return $resolved
}

function Get-RnzappShortRoot {
    $target = (Resolve-Path $RnzappRepo).Path.TrimEnd("\")
    $maps = @()
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $maps = @(subst)
    $ErrorActionPreference = $prevEap
    foreach ($letter in @("R", "S", "T", "Q", "P")) {
        $hit = $maps | Where-Object { $_ -match "^${letter}:\\:\s*=>\s*(.+)$" }
        if ($hit) {
            $mapped = ($hit -replace "^${letter}:\\:\s*=>\s*", "").Trim().TrimEnd("\")
            if ([string]::Equals($mapped, $target, [StringComparison]::OrdinalIgnoreCase)) {
                Write-Ok "Using existing subst ${letter}: -> $target"
                return @{ Root = "${letter}:\"; Letter = $null }
            }
            continue
        }
        $ErrorActionPreference = "Continue"
        subst "${letter}:" $target
        $ok = ($LASTEXITCODE -eq 0)
        $ErrorActionPreference = $prevEap
        if ($ok) {
            Write-Ok "subst ${letter}: -> $target (Reanimated ninja needs a short path)"
            return @{ Root = "${letter}:\"; Letter = $letter }
        }
    }
    Write-Fail "Could not subst a drive letter onto $target. Reanimated x86 CMake fails on long Windows paths."
}

function Remove-RnzappSubst([string]$Letter) {
    if (-not $Letter) { return }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    subst "${Letter}:" /d | Out-Null
    $ErrorActionPreference = $prevEap
}

function Build-Rnzapp {
    $androidDir = Join-Path $RnzappRepo "android"
    $gradlew = Join-Path $androidDir "gradlew.bat"
    if (-not (Test-Path $gradlew)) {
        Write-Fail "RnzappRepo missing android\gradlew.bat: $RnzappRepo"
    }
    Test-JdkMajor $Jdk17 17
    $keystore = Join-Path $RnzappRepo $DebugKeystoreRel
    if (-not (Test-Path $keystore)) {
        Write-Fail "Debug keystore missing: $keystore"
    }
    $nodeModules = Join-Path $RnzappRepo "node_modules"
    if (-not $SkipNpmCi) {
        Write-Step "npm ci in $RnzappRepo"
        $npm = Start-Process -FilePath "npm" -ArgumentList @("ci") -WorkingDirectory $RnzappRepo -Wait -PassThru -NoNewWindow
        if ($npm.ExitCode -ne 0) {
            Write-Fail "npm ci failed with exit $($npm.ExitCode)"
        }
    }
    elseif (-not (Test-Path $nodeModules)) {
        Write-Fail "-SkipNpmCi set but $nodeModules is missing. Run without -SkipNpmCi."
    }

    $short = Get-RnzappShortRoot
    try {
        $shortAndroid = Join-Path $short.Root "android"
        $shortGradlew = Join-Path $shortAndroid "gradlew.bat"
        $shortKey = (Join-Path $short.Root $DebugKeystoreRel).Replace("\", "/")
        if (-not (Test-Path $shortGradlew)) {
            Write-Fail "subst root missing android\gradlew.bat: $shortGradlew"
        }
        $gradleArgs = @(
            $RnzappTask,
            $RnzappArchProp,
            "-Pstorefile_path=$shortKey",
            "-Pkey_password=android",
            "-Pkey_alias=androiddebugkey",
            "--no-daemon"
        )
        Invoke-WithJavaHome -JdkHome $Jdk17 -WorkingDirectory $shortAndroid -FilePath $shortGradlew -ArgumentList $gradleArgs
    }
    finally {
        Remove-RnzappSubst $short.Letter
    }
    $fat = Join-Path $RnzappRepo $RnzappFatApkRel
    if (-not (Test-Path $fat)) {
        Write-Fail "rnzapp Gradle output missing after $RnzappTask $RnzappArchProp : expected $fat"
    }
    $x86 = Join-Path $RnzappRepo $RnzappApkRel
    $resolved = Convert-ApkToX86Only -SourceApk (Resolve-Path $fat).Path -DestApk $x86
    Assert-RnzappX86Native $resolved
    Write-Ok "rnzapp x86 release (debug keystore): $resolved"
    return $resolved
}

function Resolve-EncodedApk([string]$Repo, [string]$Rel, [string]$Label) {
    $apk = Join-Path $Repo $Rel
    if (-not (Test-Path $apk)) {
        Write-Fail "$Label artifact missing at encoded path: $apk"
    }
    return (Resolve-Path $apk).Path
}

# ---- main ----
$buildZapp = $Target -in @("Both", "Zapp")
$buildRnzapp = $Target -in @("Both", "Rnzapp")
$zappApk = $null
$rnzappApk = $null

if ($SkipBuild) {
    if ($buildZapp) { $zappApk = Resolve-EncodedApk $FrontendRepo $ZappApkRel "zApp" }
    if ($buildRnzapp) { $rnzappApk = Resolve-RnzappInstallApk }
}
else {
    if ($buildZapp) { $zappApk = Build-Zapp }
    if ($buildRnzapp) { $rnzappApk = Build-Rnzapp }
}

if ($zappApk) { Assert-ZappX86Native $zappApk }
if ($rnzappApk) { Assert-RnzappX86Native $rnzappApk }

if ($Install) {
    if ($zappApk) { Install-Apk -ApkPath $zappApk -Label "zApp" }
    if ($rnzappApk) {
        Install-Apk -ApkPath $rnzappApk -Label "rnzapp" -RequiredEntries @(
            "lib/x86/libreactnativequickcrypto.so",
            "lib/x86/libcrypto.so",
            "lib/x86/libhermes.so"
        )
    }
    foreach ($perm in @("android.permission.READ_EXTERNAL_STORAGE", "android.permission.WRITE_EXTERNAL_STORAGE")) {
        & $AdbExe -s $EmulatorSerial shell "pm grant com.ttm.rnzapp $perm" | Out-Null
    }
    & $AdbExe -s $EmulatorSerial shell "appops set com.ttm.rnzapp LEGACY_STORAGE allow" | Out-Null
    Write-Host "REMINDER: Do not force-stop apps. Ask the user before restarting zapp so DUI re-enumerates com.ttm.rnzapp (static RNMapping)." -ForegroundColor Magenta
    Write-Host "REMINDER: After install, rnzapp needs an approved restart so it re-reads /sdcard/ziosk with storage granted." -ForegroundColor Magenta
}

if ($zappApk) { Write-Output "ZAPP_APK=$zappApk" }
if ($rnzappApk) { Write-Output "RNZAPP_APK=$rnzappApk" }
Write-Ok "Build complete (Target=$Target Install=$Install)."
