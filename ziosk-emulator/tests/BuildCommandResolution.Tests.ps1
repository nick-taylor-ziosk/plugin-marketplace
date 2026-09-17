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

function Assert-Equal($Expected, $Actual, [string]$Name) {
    $ok = [string]$Expected -eq [string]$Actual
    $detail = ""
    if (-not $ok) {
        $detail = "expected '$Expected' actual '$Actual'"
    }
    Write-TestResult $ok $Name $detail
}

function Assert-SamePath([string]$Expected, [string]$Actual, [string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Expected) -or [string]::IsNullOrWhiteSpace($Actual)) {
        Write-TestResult $false $Name "Expected='$Expected' Actual='$Actual'"
        return
    }
    $left = [System.IO.Path]::GetFullPath($Expected)
    $right = [System.IO.Path]::GetFullPath($Actual)
    $ok = [string]::Equals($left, $right, [StringComparison]::OrdinalIgnoreCase)
    Write-TestResult $ok $Name $(if ($ok) { "" } else { "Expected='$left' Actual='$right'" })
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

function New-FakeNpmFile([string]$Directory, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Directory)) {
        New-Item -ItemType Directory -Path $Directory | Out-Null
    }
    $path = Join-Path $Directory $Name
    Set-Content -LiteralPath $path -Value "@echo off`r`n" -Encoding ASCII
    return $path
}

function Invoke-WithIsolatedPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][scriptblock]$Action
    )
    $previous = $env:PATH
    try {
        $env:PATH = $Path
        & $Action
    }
    finally {
        $env:PATH = $previous
    }
}

function Remove-LiteralFile([string]$Path) {
    if ([System.IO.File]::Exists($Path)) {
        [System.IO.File]::Delete($Path)
    }
}

function Remove-LiteralDirectory([string]$Path) {
    if (-not [System.IO.Directory]::Exists($Path)) {
        return
    }
    Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Attributes = "Normal" } catch { }
    }
    try {
        [System.IO.Directory]::Delete($Path, $true)
    }
    catch {
        Start-Sleep -Milliseconds 250
        try {
            [System.IO.Directory]::Delete($Path, $true)
        }
        catch { }
    }
}

function New-FakeX86Apk {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string[]]$NativeEntries = @("lib/x86/libdummy.so"),
        [byte]$Payload = 7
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
                $bytes = [byte[]]@($Payload, 8, 9, 10)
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
}

function New-GitFixtureRepo {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Kind
    )
    Remove-LiteralDirectory $Root
    New-Item -ItemType Directory -Path $Root | Out-Null
    Set-Content -LiteralPath (Join-Path $Root ".gitignore") -Value "*.apk`n*.provenance.json`n" -Encoding ASCII
    if ($Kind -eq "zApp") {
        $wrapperDir = Join-Path $Root "gradle\wrapper"
        New-Item -ItemType Directory -Path $wrapperDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $wrapperDir "gradle-wrapper.properties") -Value "distributionUrl=https://example/gradle-6.7.1-all.zip`n" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $Root "build.gradle") -Value "root {}`n" -Encoding ASCII
        New-FakeX86Apk -Path (Join-Path $Root "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk")
    }
    else {
        $androidWrapper = Join-Path $Root "android\gradle\wrapper"
        New-Item -ItemType Directory -Path $androidWrapper -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $Root "package-lock.json") -Value "{`"lockfileVersion`":1}`n" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $Root "package.json") -Value "{`"name`":`"rnzapp`"}`n" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $androidWrapper "gradle-wrapper.properties") -Value "distributionUrl=https://example/gradle-8.0-all.zip`n" -Encoding ASCII
        $ksDir = Join-Path $Root "android\app"
        New-Item -ItemType Directory -Path $ksDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $ksDir "debug.keystore") -Value "not-a-secret-fixture`n" -Encoding ASCII
        New-FakeX86Apk -Path (Join-Path $Root "android\app\build\outputs\apk\release\app-release-x86.apk") -NativeEntries @(
            "lib/x86/libreactnativequickcrypto.so",
            "lib/x86/libcrypto.so",
            "lib/x86/libhermes.so"
        )
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & git -C $Root init -q
    if ($LASTEXITCODE -ne 0) {
        $ErrorActionPreference = $prevEap
        throw "git init failed in $Root"
    }
    & git -C $Root add -A
    & git -C $Root -c user.email=ensuretest@example.com -c user.name=ensuretest commit -qm "fixture"
    $ErrorActionPreference = $prevEap
    return $Root
}

Write-Host "Parser validation" -ForegroundColor Cyan
$tokens = $null
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($script:BuildScript, [ref]$tokens, [ref]$errors)
Assert-True ($errors.Count -eq 0) "Build-ZioskX86Apks.ps1 parses" ($(if ($errors) { $errors[0].ToString() } else { "" }))
$testTokens = $null
$testErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$testTokens, [ref]$testErrors)
Assert-True ($testErrors.Count -eq 0) "BuildCommandResolution.Tests.ps1 parses" ($(if ($testErrors) { $testErrors[0].ToString() } else { "" }))

$BuildZioskX86ApksSkipMain = $true
. $script:BuildScript
Assert-True ($script:BuildZioskX86ApksSkipMain -eq $true) "Dot-source skips main"

$work = Join-Path $env:TEMP ("ziosk-npm-resolve-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $work | Out-Null
$prevRunner = $script:BuildCommandProcessRunner
$prevRepo = $RnzappRepo

try {
    Write-Host "npm command resolution" -ForegroundColor Cyan

    $siblingDir = Join-Path $work "sibling"
    New-FakeNpmFile $siblingDir "npm.ps1" | Out-Null
    $siblingCmd = New-FakeNpmFile $siblingDir "npm.cmd"
    Invoke-WithIsolatedPath -Path $siblingDir -Action {
        $generic = Get-Command -Name "npm" -ErrorAction SilentlyContinue | Select-Object -First 1
        Assert-True ($null -ne $generic) "generic Get-Command npm finds a command"
        Assert-True ($generic.Source -match '(?i)npm\.ps1$') "generic lookup prefers npm.ps1 when a sibling cmd exists" $generic.Source
        $resolved = Resolve-StartProcessNpmCommand
        Assert-SamePath $siblingCmd $resolved "sibling npm.cmd is selected instead of npm.ps1"
        Assert-True ($resolved -notmatch '(?i)\.ps1$') "resolved npm is not a PowerShell shim"
    }

    $explicitDir = Join-Path $work "explicit-cmd"
    $explicitCmd = New-FakeNpmFile $explicitDir "npm.cmd"
    Invoke-WithIsolatedPath -Path $explicitDir -Action {
        $byName = Get-Command -Name "npm.cmd" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        Assert-True ($null -ne $byName) "Get-Command npm.cmd -CommandType Application finds PATH npm.cmd"
        Assert-SamePath $explicitCmd $byName.Source "explicit Application lookup returns the PATH npm.cmd"
        $resolved = Resolve-StartProcessNpmCommand
        Assert-SamePath $explicitCmd $resolved "explicit npm.cmd on PATH is selected"
    }

    $ps1OnlyDir = Join-Path $work "ps1-only"
    New-FakeNpmFile $ps1OnlyDir "npm.ps1" | Out-Null
    Invoke-WithIsolatedPath -Path $ps1OnlyDir -Action {
        $generic = Get-Command -Name "npm" -ErrorAction SilentlyContinue | Select-Object -First 1
        Assert-True ($null -ne $generic -and $generic.Source -match '(?i)npm\.ps1$') "ps1-only PATH still resolves generic npm to npm.ps1" $generic.Source
        Assert-Throws { Resolve-StartProcessNpmCommand | Out-Null } "No Start-Process-compatible npm command found" "only npm.ps1 with no cmd/exe fails"
        try {
            Resolve-StartProcessNpmCommand | Out-Null
        }
        catch {
            $msg = $_.Exception.Message
            Assert-True ($msg -match "Get-Command npm\.cmd -CommandType Application") "failure names npm.cmd Application lookup" $msg
            Assert-True ($msg -match "Get-Command npm\.exe -CommandType Application") "failure names npm.exe Application lookup" $msg
            Assert-True ($msg -match "Get-Command npm") "failure names generic npm lookup" $msg
            Assert-True ($msg -match '(?i)ps1-only[\\/]+npm\.cmd') "failure names sibling npm.cmd path" $msg
            Assert-True ($msg -match '(?i)ps1-only[\\/]+npm\.exe') "failure names sibling npm.exe path" $msg
            Assert-True ($msg -match "Searched:") "failure lists what was searched" $msg
        }
    }

    Write-Host "npm process invocation seam" -ForegroundColor Cyan
    $rnzappDir = Join-Path $work "rnzapp-repo"
    New-Item -ItemType Directory -Path $rnzappDir | Out-Null
    $RnzappRepo = $rnzappDir
    $script:LastBuildCommand = $null
    $script:BuildCommandProcessRunner = {
        param($FilePath, $ArgumentList, $WorkingDirectory)
        $script:LastBuildCommand = [pscustomobject]@{
            FilePath         = [string]$FilePath
            ArgumentList     = @($ArgumentList)
            WorkingDirectory = [string]$WorkingDirectory
        }
        return 0
    }
    Invoke-WithIsolatedPath -Path $explicitDir -Action {
        Invoke-RnzappNpmCi
    }
    Assert-True ($null -ne $script:LastBuildCommand) "runner was invoked"
    Assert-SamePath $explicitCmd $script:LastBuildCommand.FilePath "runner receives the resolved npm.cmd"
    Assert-True (@($script:LastBuildCommand.ArgumentList).Count -eq 1 -and $script:LastBuildCommand.ArgumentList[0] -eq "ci") "runner receives ci" ("args=$($script:LastBuildCommand.ArgumentList -join ',')")
    Assert-SamePath $rnzappDir $script:LastBuildCommand.WorkingDirectory "runner receives rnzapp working directory"

    $script:BuildCommandProcessRunner = {
        param($FilePath, $ArgumentList, $WorkingDirectory)
        $script:LastBuildCommand = [pscustomobject]@{
            FilePath         = [string]$FilePath
            ArgumentList     = @($ArgumentList)
            WorkingDirectory = [string]$WorkingDirectory
        }
        return 7
    }
    Invoke-WithIsolatedPath -Path $explicitDir -Action {
        Assert-Throws { Invoke-RnzappNpmCi } "npm ci failed with exit 7" "nonzero npm exit fails"
    }
}
finally {
    $script:BuildCommandProcessRunner = $prevRunner
    $RnzappRepo = $prevRepo
    Remove-LiteralDirectory $work
}

$ensureWork = Join-Path $env:TEMP ("ziosk-ensure-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $ensureWork | Out-Null
$prevFrontend = $FrontendRepo
$prevRnzappRepo = $RnzappRepo
$prevTarget = $Target
$prevJdk11 = $Jdk11
$prevJdk17 = $Jdk17
$prevZappRunner = $script:BuildZappRunner
$prevRnzappRunner = $script:BuildRnzappRunner
try {
    Write-Host "Ensure APK mode" -ForegroundColor Cyan

    $FrontendRepo = New-GitFixtureRepo -Root (Join-Path $ensureWork "zapp-repo") -Kind "zApp"
    $RnzappRepo = New-GitFixtureRepo -Root (Join-Path $ensureWork "rnzapp-repo") -Kind "rnzapp"
    $Target = "Both"
    $Jdk11 = "C:\fake-jdk-11"
    $Jdk17 = "C:\fake-jdk-17"
    $zappPackage = [ordered]@{ packageName = "com.ttm.zapp"; versionCode = "1"; versionName = "debug" }
    $rnPackage = [ordered]@{ packageName = "com.ttm.rnzapp"; versionCode = "1"; versionName = "1.0" }
    $zappApkPath = Join-Path $FrontendRepo $ZappApkRel
    $rnApkPath = Join-Path $RnzappRepo $RnzappApkRel

    function Write-EnsureTestSidecars {
        $zappProv = New-ArtifactProvenance -Label "zApp" -RepoPath $FrontendRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApkPath -JdkHome $Jdk11 -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
        Write-ArtifactProvenanceSidecar -Provenance $zappProv -SidecarPath (Get-ProvenanceSidecarPath $zappApkPath) | Out-Null
        $rnTools = Find-SdkBuildTools -Optional
        $rnRecipe = Get-RnzappRecipe -RepoPath $RnzappRepo -BuildTools $rnTools
        $rnProv = New-ArtifactProvenance -Label "rnzapp" -RepoPath $RnzappRepo -ArtifactRelativePath $RnzappApkRel -ApkPath $rnApkPath -JdkHome $Jdk17 -JdkVersion "17.0.19" -Recipe $rnRecipe -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage
        Write-ArtifactProvenanceSidecar -Provenance $rnProv -SidecarPath (Get-ProvenanceSidecarPath $rnApkPath) | Out-Null
    }

    function Invoke-EnsureUnderTest {
        return Invoke-EnsureX86Apks -ZappJdkVersion "11.0.30" -RnzappJdkVersion "17.0.19" -ZappPackage $zappPackage -RnzappPackage $rnPackage
    }

    $script:ZappBuildCount = 0
    $script:RnzappBuildCount = 0
    $script:BuildZappRunner = {
        $script:ZappBuildCount++
        New-FakeX86Apk -Path $zappApkPath
        return (Resolve-Path -LiteralPath $zappApkPath).Path
    }
    $script:BuildRnzappRunner = {
        $script:RnzappBuildCount++
        New-FakeX86Apk -Path $rnApkPath -NativeEntries @(
            "lib/x86/libreactnativequickcrypto.so",
            "lib/x86/libcrypto.so",
            "lib/x86/libhermes.so"
        )
        return (Resolve-Path -LiteralPath $rnApkPath).Path
    }

    Write-EnsureTestSidecars
    $script:ZappBuildCount = 0
    $script:RnzappBuildCount = 0
    $reused = Invoke-EnsureUnderTest
    Assert-Equal 0 $script:ZappBuildCount "ensure reuses matching provenance (zapp not built)"
    Assert-Equal 0 $script:RnzappBuildCount "ensure reuses matching provenance (rnzapp not built)"
    Assert-SamePath $zappApkPath $reused.zappApk "ensure reuse returns zapp encoded path"
    Assert-SamePath $rnApkPath $reused.rnzappApk "ensure reuse returns rnzapp encoded path"

    Remove-LiteralFile $zappApkPath
    Remove-LiteralFile (Get-ProvenanceSidecarPath $zappApkPath)
    Remove-LiteralFile $rnApkPath
    Remove-LiteralFile (Get-ProvenanceSidecarPath $rnApkPath)
    Assert-Throws {
        Assert-ReusableEncodedApk -Label "zApp" -RepoPath $FrontendRepo -ArtifactRelativePath $ZappApkRel -JdkHome $Jdk11 -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    } "artifact missing" "SkipBuild still fail-closes when the encoded APK is missing"
    $script:ZappBuildCount = 0
    $script:RnzappBuildCount = 0
    $builtMissing = Invoke-EnsureUnderTest
    Assert-Equal 1 $script:ZappBuildCount "ensure builds missing zapp"
    Assert-Equal 1 $script:RnzappBuildCount "ensure builds missing rnzapp"
    Assert-SamePath $zappApkPath $builtMissing.zappApk "ensure missing build returns zapp path"
    Assert-SamePath $rnApkPath $builtMissing.rnzappApk "ensure missing build returns rnzapp path"
    Assert-True (Test-Path -LiteralPath $builtMissing.zappApk -PathType Leaf) "ensure missing build produced zapp APK"
    Assert-True (Test-Path -LiteralPath $builtMissing.rnzappApk -PathType Leaf) "ensure missing build produced rnzapp APK"

    Write-EnsureTestSidecars
    $wrapper = Join-Path $FrontendRepo "gradle\wrapper\gradle-wrapper.properties"
    $wrapperBackup = Join-Path $ensureWork "gradle-wrapper.properties.bak"
    [System.IO.File]::Copy($wrapper, $wrapperBackup, $true)
    Set-Content -LiteralPath $wrapper -Value "distributionUrl=https://example/gradle-CHANGED.zip`n" -Encoding ASCII
    $script:ZappBuildCount = 0
    $script:RnzappBuildCount = 0
    $stale = Invoke-EnsureUnderTest
    Assert-Equal 1 $script:ZappBuildCount "ensure rebuilds stale zapp"
    Assert-Equal 0 $script:RnzappBuildCount "ensure leaves matching rnzapp unbuilt when only zapp is stale"
    Assert-SamePath $zappApkPath $stale.zappApk "ensure stale rebuild returns zapp path"
    Assert-SamePath $rnApkPath $stale.rnzappApk "ensure stale path still returns matching rnzapp"
    [System.IO.File]::Copy($wrapperBackup, $wrapper, $true)

    Write-EnsureTestSidecars
    Remove-LiteralFile (Get-ProvenanceSidecarPath $zappApkPath)
    Remove-LiteralFile (Get-ProvenanceSidecarPath $rnApkPath)
    $script:ZappBuildCount = 0
    $script:RnzappBuildCount = 0
    $noSidecar = Invoke-EnsureUnderTest
    Assert-Equal 1 $script:ZappBuildCount "ensure builds zapp when no sidecar"
    Assert-Equal 1 $script:RnzappBuildCount "ensure builds rnzapp when no sidecar"
    Assert-SamePath $zappApkPath $noSidecar.zappApk "ensure no-sidecar build returns zapp path"
    Assert-SamePath $rnApkPath $noSidecar.rnzappApk "ensure no-sidecar build returns rnzapp path"

    Assert-True (-not [string]::IsNullOrWhiteSpace($reused.zappApk) -and -not [string]::IsNullOrWhiteSpace($reused.rnzappApk)) "ensure succeeds and returns both APK paths on reuse"
    Assert-True (-not [string]::IsNullOrWhiteSpace($builtMissing.zappApk) -and -not [string]::IsNullOrWhiteSpace($builtMissing.rnzappApk)) "ensure succeeds and returns both APK paths after build"
    $mainSrc = ${function:Invoke-BuildZioskX86ApksMain}.ToString()
    Assert-True ($mainSrc -match "EnsureApks") "main honors -EnsureApks"
    Assert-True ($mainSrc -match "Invoke-EnsureX86Apks") "main Setup path calls Invoke-EnsureX86Apks"
    Assert-True ($mainSrc -match "SkipBuild") "main keeps -SkipBuild reuse path"
    $zappSrc = ${function:Build-Zapp}.ToString()
    $rnSrc = ${function:Build-Rnzapp}.ToString()
    Assert-True ($zappSrc -notmatch "npm\s+ci") "Build-Zapp path is unchanged (no npm)"
    Assert-True ($rnSrc -match "Invoke-RnzappNpmCi") "Build-Rnzapp still uses existing npm ci helper"
}
finally {
    $FrontendRepo = $prevFrontend
    $RnzappRepo = $prevRnzappRepo
    $Target = $prevTarget
    $Jdk11 = $prevJdk11
    $Jdk17 = $prevJdk17
    $script:BuildZappRunner = $prevZappRunner
    $script:BuildRnzappRunner = $prevRnzappRunner
    Remove-LiteralDirectory $ensureWork
}

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
