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
        $apk = Join-Path $Root "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
        New-FakeX86Apk -Path $apk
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
        $apk = Join-Path $Root "android\app\build\outputs\apk\release\app-release-x86.apk"
        New-FakeX86Apk -Path $apk -NativeEntries @(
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
    & git -C $Root -c user.email=provtest@example.com -c user.name=provtest commit -qm "fixture"
    $ErrorActionPreference = $prevEap
    return $Root
}

function New-BuildToolsTree([string]$Root, $Versions) {
    Remove-LiteralDirectory $Root
    New-Item -ItemType Directory -Path $Root | Out-Null
    foreach ($ver in $Versions) {
        $dir = Join-Path $Root $ver.Name
        New-Item -ItemType Directory -Path $dir | Out-Null
        if ($ver.Zipalign) {
            Set-Content -LiteralPath (Join-Path $dir "zipalign.exe") -Value "zip" -Encoding ASCII
        }
        if ($ver.Apksigner) {
            Set-Content -LiteralPath (Join-Path $dir "apksigner.bat") -Value "@echo off" -Encoding ASCII
        }
    }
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
Assert-True ($testErrors.Count -eq 0) "ArtifactProvenance.Tests.ps1 parses" ($(if ($testErrors) { $testErrors[0].ToString() } else { "" }))

$BuildZioskX86ApksSkipMain = $true
. $script:BuildScript
Assert-True ($script:BuildZioskX86ApksSkipMain -eq $true) "Dot-source skips main"

$work = Join-Path $env:TEMP ("ziosk-prov-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    Write-Host "Semantic build-tools selection" -ForegroundColor Cyan
    $lexicalTrap = New-BuildToolsTree (Join-Path $work "sdk-lexical") @(
        @{ Name = "9.0.0"; Zipalign = $true; Apksigner = $true }
        @{ Name = "34.0.0"; Zipalign = $true; Apksigner = $true }
        @{ Name = "35.0.0-rc1"; Zipalign = $true; Apksigner = $false }
        @{ Name = "28.0.3"; Zipalign = $false; Apksigner = $true }
        @{ Name = "latest"; Zipalign = $true; Apksigner = $true }
    )
    $script:SdkBuildToolsCache = @{}
    $chosen = Find-SdkBuildTools -BuildToolsRoot $lexicalTrap
    Assert-Equal "34.0.0" $chosen.Version.Name "Lexical 9.0.0 loses to semantic 34.0.0"
    Assert-True (Test-Path -LiteralPath $chosen.Zipalign) "Chosen directory has zipalign.exe"
    Assert-True (Test-Path -LiteralPath $chosen.Apksigner) "Chosen directory has apksigner.bat"

    $releaseWins = New-BuildToolsTree (Join-Path $work "sdk-release") @(
        @{ Name = "35.0.0-rc1"; Zipalign = $true; Apksigner = $true }
        @{ Name = "35.0.0"; Zipalign = $true; Apksigner = $true }
        @{ Name = "34.0.0"; Zipalign = $true; Apksigner = $true }
    )
    $script:SdkBuildToolsCache = @{}
    $chosenRelease = Find-SdkBuildTools -BuildToolsRoot $releaseWins
    Assert-Equal "35.0.0" $chosenRelease.Version.Name "Release 35.0.0 beats 35.0.0-rc1"

    $rcNewest = New-BuildToolsTree (Join-Path $work "sdk-rc") @(
        @{ Name = "34.0.0"; Zipalign = $true; Apksigner = $true }
        @{ Name = "35.0.0-rc1"; Zipalign = $true; Apksigner = $true }
    )
    $script:SdkBuildToolsCache = @{}
    $chosenRc = Find-SdkBuildTools -BuildToolsRoot $rcNewest
    Assert-Equal "35.0.0-rc1" $chosenRc.Version.Name "Newest prerelease wins when it has both tools"

    $v34 = ConvertTo-AndroidBuildToolsVersion "34.0.0"
    $v9 = ConvertTo-AndroidBuildToolsVersion "9.0.0"
    Assert-True ($v34.SortKey -gt $v9.SortKey) "Sort key 34.0.0 > 9.0.0"
    Assert-True ($null -eq (ConvertTo-AndroidBuildToolsVersion "latest")) "Unparseable build-tools name is ignored"

    $rc2 = ConvertTo-AndroidBuildToolsVersion "35.0.0-rc2"
    $rc10 = ConvertTo-AndroidBuildToolsVersion "35.0.0-rc10"
    Assert-True ($rc10.SortKey -gt $rc2.SortKey) "Sort key 35.0.0-rc10 > 35.0.0-rc2"
    Assert-Equal 35 $rc10.Major "35.0.0-rc10 Major is 35"
    Assert-Equal 0 $rc10.Minor "35.0.0-rc10 Minor is 0"
    Assert-Equal 0 $rc10.Patch "35.0.0-rc10 Patch is 0"
    Assert-Equal "rc10" $rc10.Prerelease "35.0.0-rc10 Prerelease is rc10"
    $unknownA = ConvertTo-AndroidBuildToolsVersion "35.0.0-preview"
    $unknownB = ConvertTo-AndroidBuildToolsVersion "35.0.0-preview"
    Assert-Equal $unknownA.SortKey $unknownB.SortKey "Unknown prerelease suffix is stable"
    Assert-Equal 35 $unknownA.Major "Unknown prerelease Major is 35"
    Assert-Equal 0 $unknownA.Minor "Unknown prerelease Minor is 0"
    Assert-Equal 0 $unknownA.Patch "Unknown prerelease Patch is 0"
    Assert-Equal "preview" $unknownA.Prerelease "Unknown prerelease suffix is preserved"
    $preview2 = ConvertTo-AndroidBuildToolsVersion "35.0.0-preview2"
    Assert-Equal 35 $preview2.Major "Unknown numeric-suffix prerelease Major is 35"
    Assert-Equal 0 $preview2.Minor "Unknown numeric-suffix prerelease Minor is 0"
    Assert-Equal 0 $preview2.Patch "Unknown numeric-suffix prerelease Patch is 0"
    Assert-Equal "preview2" $preview2.Prerelease "Unknown numeric-suffix prerelease is preserved"
    $rcTree = New-BuildToolsTree (Join-Path $work "sdk-rc-numeric") @(
        @{ Name = "35.0.0-rc2"; Zipalign = $true; Apksigner = $true }
        @{ Name = "35.0.0-rc10"; Zipalign = $true; Apksigner = $true }
    )
    $script:SdkBuildToolsCache = @{}
    $chosenRcNumeric = Find-SdkBuildTools -BuildToolsRoot $rcTree
    Assert-Equal "35.0.0-rc10" $chosenRcNumeric.Version.Name "Numeric prerelease rc10 beats rc2"

    $badging = "package: name='com.ttm.zapp' versionCode='72' versionName='7.2.32' platformBuildVersionName='29'"
    $pkg = ConvertFrom-AaptBadgingPackage $badging
    Assert-Equal "com.ttm.zapp" $pkg.packageName "aapt badging package name"
    Assert-Equal "72" $pkg.versionCode "aapt badging versionCode"
    Assert-Equal "7.2.32" $pkg.versionName "aapt badging versionName"

    Write-Host "Deterministic fingerprints" -ForegroundColor Cyan
    $zappRepo = New-GitFixtureRepo -Root (Join-Path $work "zapp-repo") -Kind "zApp"
    $zappApk = Join-Path $zappRepo "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
    $zappPackage = [ordered]@{ packageName = "com.ttm.zapp"; versionCode = "1"; versionName = "debug" }
    $provA = New-ArtifactProvenance -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    $provB = New-ArtifactProvenance -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    $jsonA = ConvertTo-CanonicalJson (Get-ProvenanceIdentity $provA)
    $jsonB = ConvertTo-CanonicalJson (Get-ProvenanceIdentity $provB)
    Assert-Equal $jsonA $jsonB "Repeated provenance identity JSON is identical"
    Assert-Equal $provA.fingerprint $provB.fingerprint "Repeated fingerprint matches"
    Assert-True ($jsonA -notmatch "20\d{2}-") "Identity JSON has no timestamp-like year field"

    $reordered = [ordered]@{
        artifact      = $provA.artifact
        recipe        = $provA.recipe
        jdk           = $provA.jdk
        lockfiles     = $provA.lockfiles
        repository    = $provA.repository
        label         = $provA.label
        schemaVersion = $provA.schemaVersion
    }
    Assert-Equal (Get-ProvenanceFingerprint $provA) (Get-ProvenanceFingerprint $reordered) "Fingerprint ignores property insertion order"

    $sidecar = Get-ProvenanceSidecarPath $zappApk
    Write-ArtifactProvenanceSidecar -Provenance $provA -SidecarPath $sidecar | Out-Null
    $bytes1 = [System.IO.File]::ReadAllBytes($sidecar)
    Write-ArtifactProvenanceSidecar -Provenance $provB -SidecarPath $sidecar | Out-Null
    $bytes2 = [System.IO.File]::ReadAllBytes($sidecar)
    Assert-True (@(Compare-Object $bytes1 $bytes2).Count -eq 0) "Sidecar bytes are deterministic across writes"
    Assert-True ($bytes1[0] -ne 0xEF) "Sidecar is UTF-8 without BOM"

    $match = Test-ArtifactProvenanceMatch -Stored $provA -Current $provB
    Assert-True $match.Match "Matching provenance compares equal"

    Write-Host "SkipBuild fail-closed cases" -ForegroundColor Cyan
    $reused = Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    Assert-Equal ((Resolve-Path $zappApk).Path) $reused "Matching sidecar allows reuse"

    $movedSidecar = "$sidecar.bak"
    if ([System.IO.File]::Exists($movedSidecar)) {
        [System.IO.File]::Delete($movedSidecar)
    }
    [System.IO.File]::Move($sidecar, $movedSidecar)
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage } "sidecar missing" "Missing sidecar fails closed"
    [System.IO.File]::Move($movedSidecar, $sidecar)

    Set-Content -LiteralPath $sidecar -Value "{not-json" -Encoding ASCII
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage } "malformed" "Malformed sidecar fails closed"
    Write-ArtifactProvenanceSidecar -Provenance $provA -SidecarPath $sidecar | Out-Null

    $lockMutated = Get-ProvenanceIdentity $provA
    $lockMutated.lockfiles[0].sha256 = ("0" * 64)
    $lockCompare = Test-ArtifactProvenanceMatch -Stored $provA -Current $lockMutated
    Assert-True (-not $lockCompare.Match) "Lockfile digest mismatch is detected"
    Assert-Equal "lockfiles" $lockCompare.Reason "Lockfile mismatch reason is lockfiles"

    $wrapper = Join-Path $zappRepo "gradle\wrapper\gradle-wrapper.properties"
    $wrapperBackup = Join-Path $work "gradle-wrapper.properties.bak"
    [System.IO.File]::Copy($wrapper, $wrapperBackup, $true)
    Set-Content -LiteralPath $wrapper -Value "distributionUrl=https://example/gradle-CHANGED.zip`n" -Encoding ASCII
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage } "rebuild without -SkipBuild" "Changed lockfile fails closed"
    [System.IO.File]::Copy($wrapperBackup, $wrapper, $true)

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & git -C $zappRepo -c user.email=provtest@example.com -c user.name=provtest commit --allow-empty -qm "drift"
    $ErrorActionPreference = $prevEap
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage } "repository.head" "HEAD mismatch fails closed"

    $ErrorActionPreference = "Continue"
    & git -C $zappRepo reset --hard HEAD~1
    $ErrorActionPreference = $prevEap
    $provFresh = New-ArtifactProvenance -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    Write-ArtifactProvenanceSidecar -Provenance $provFresh -SidecarPath $sidecar | Out-Null

    $digestMutated = Get-ProvenanceIdentity $provFresh
    $digestMutated.artifact.sha256 = ("ab" * 32)
    $digestCompare = Test-ArtifactProvenanceMatch -Stored $provFresh -Current $digestMutated
    Assert-True (-not $digestCompare.Match) "APK digest mismatch is detected"
    Assert-Equal "artifact.sha256" $digestCompare.Reason "APK digest mismatch reason is artifact.sha256"

    Write-Host "APK digest mismatch" -ForegroundColor Cyan
    $otherApk = Join-Path $work "other.apk"
    New-FakeX86Apk -Path $otherApk -Payload 99
    [System.IO.File]::Copy($otherApk, $zappApk, $true)
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage } "artifact.sha256" "APK digest mismatch fails closed"
    New-FakeX86Apk -Path $zappApk
    $provFresh = New-ArtifactProvenance -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    Write-ArtifactProvenanceSidecar -Provenance $provFresh -SidecarPath $sidecar | Out-Null

    $dirtyFile = Join-Path $zappRepo "Applications\zApp\dirty.cpp"
    New-Item -ItemType Directory -Path (Split-Path $dirtyFile) -Force | Out-Null
    Set-Content -LiteralPath $dirtyFile -Value "one`n" -Encoding ASCII
    $dirtyOne = Get-GitSourceBinding -RepoPath $zappRepo
    Set-Content -LiteralPath $dirtyFile -Value "two`n" -Encoding ASCII
    $dirtyTwo = Get-GitSourceBinding -RepoPath $zappRepo
    Assert-True ($dirtyOne.dirty -eq $true) "Dirty tree is recorded"
    Assert-True ($dirtyOne.dirtyDigest -ne $dirtyTwo.dirtyDigest) "Dirty digest changes when the same path is edited"
    Assert-True (@($dirtyOne.dirtyEntries).Count -ge 1) "Dirty entries are enumerated"

    $ungovernedRoot = Join-Path $work "no-git"
    New-Item -ItemType Directory -Path $ungovernedRoot | Out-Null
    $ungoverned = Get-GitSourceBinding -RepoPath $ungovernedRoot
    Assert-Equal "unavailable" $ungoverned.kind "Non-git directory is unavailable"
    $storedUngoverned = [ordered]@{
        schemaVersion = 1
        label         = "zApp"
        repository    = $ungoverned
        lockfiles     = @()
        jdk           = [ordered]@{ home = "C:\fake-jdk-11"; version = "11.0.30" }
        recipe        = Get-ZappRecipe
        artifact      = [ordered]@{
            relativePath    = "Applications/zApp/build/outputs/apk/x86/debug/zApp-x86-debug.apk"
            sha256          = "abc"
            packageName     = "com.ttm.zapp"
            versionCode     = "1"
            versionName     = "debug"
            nativeAbis      = @("x86")
            requiredEntries = @()
        }
    }
    $sidecarUngoverned = Join-Path $work "ungoverned.apk.provenance.json"
    Write-ArtifactProvenanceSidecar -Provenance $storedUngoverned -SidecarPath $sidecarUngoverned | Out-Null
    $plainApk = Join-Path $ungovernedRoot "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
    New-FakeX86Apk -Path $plainApk
    $wrapperDir = Join-Path $ungovernedRoot "gradle\wrapper"
    New-Item -ItemType Directory -Path $wrapperDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $wrapperDir "gradle-wrapper.properties") -Value "distributionUrl=https://example/gradle-6.7.1-all.zip`n" -Encoding ASCII
    [System.IO.File]::Copy($sidecarUngoverned, (Get-ProvenanceSidecarPath $plainApk), $true)
    Assert-Throws { Assert-ReusableEncodedApk -Label "zApp" -RepoPath $ungovernedRoot -ArtifactRelativePath $ZappApkRel -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles @() -Package $zappPackage } "not git-bound" "Git-less sidecar cannot be reused"

    $rnzappRepo = New-GitFixtureRepo -Root (Join-Path $work "rnzapp-repo") -Kind "rnzapp"
    $rnApk = Join-Path $rnzappRepo "android\app\build\outputs\apk\release\app-release-x86.apk"
    $rnPackage = [ordered]@{ packageName = "com.ttm.rnzapp"; versionCode = "1"; versionName = "1.0" }
    $rnProv = New-ArtifactProvenance -Label "rnzapp" -RepoPath $rnzappRepo -ArtifactRelativePath $RnzappApkRel -ApkPath $rnApk -JdkHome "C:\fake-jdk-17" -JdkVersion "17.0.19" -Recipe (Get-RnzappRecipe -RepoPath $rnzappRepo) -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage
    Assert-Equal "androiddebugkey" $rnProv.recipe.signing "rnzapp recipe records debug alias only"
    Assert-True (-not ($rnProv.recipe.Keys -contains "keystorePassword")) "Recipe does not store keystore password"
    $rnJson = ConvertTo-CanonicalJson (Get-ProvenanceIdentity $rnProv)
    Assert-True ($rnJson -notmatch "pass:android|key_password|ks-pass|key-pass") "Canonical identity does not embed debug keystore passwords"

    Write-ArtifactProvenanceSidecar -Provenance $rnProv -SidecarPath (Get-ProvenanceSidecarPath $rnApk) | Out-Null
    $rnReuse = Assert-ReusableEncodedApk -Label "rnzapp" -RepoPath $rnzappRepo -ArtifactRelativePath $RnzappApkRel -JdkHome "C:\fake-jdk-17" -JdkVersion "17.0.19" -Recipe (Get-RnzappRecipe -RepoPath $rnzappRepo) -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage
    Assert-Equal ((Resolve-Path $rnApk).Path) $rnReuse "rnzapp matching sidecar allows reuse"

    $mismatchHead = Test-ArtifactProvenanceMatch -Stored $provFresh -Current $rnProv
    Assert-True (-not $mismatchHead.Match) "Cross-artifact identities do not match"

    Write-Host "Credential-free remotes" -ForegroundColor Cyan
    $secretUserinfo = "https://user:ghp_secrettokenABC123@github.com/org/repo.git?token=querySecret#fragToken"
    $secretAdo = "https://ado:p8q9r0secrettoken@dev.azure.com/org/proj/_git/repo"
    $bareToken = "ghp_bareSecretToken999"
    $encodedUserinfo = "https://user%3Aghp_encodedSecret99@github.com/org/repo.git?token=encQuery#encFrag"
    $scpGit = "git@host:org/repo"
    $scpUser = "username@host:org/repo"
    $scpToken = "ghp_secret@host:org/repo"
    $scpQuery = "username@host:org/repo.git?token=scpQuery#scpFrag"
    $cleanHttps = ConvertTo-CredentialFreeRemoteIdentity $secretUserinfo
    $cleanAdo = ConvertTo-CredentialFreeRemoteIdentity $secretAdo
    $cleanBare = ConvertTo-CredentialFreeRemoteIdentity $bareToken
    $cleanEncoded = ConvertTo-CredentialFreeRemoteIdentity $encodedUserinfo
    $cleanScpGit = ConvertTo-CredentialFreeRemoteIdentity $scpGit
    $cleanScpUser = ConvertTo-CredentialFreeRemoteIdentity $scpUser
    $cleanScpToken = ConvertTo-CredentialFreeRemoteIdentity $scpToken
    $cleanScpQuery = ConvertTo-CredentialFreeRemoteIdentity $scpQuery
    Assert-Equal "https://github.com/org/repo.git" $cleanHttps "HTTPS userinfo/query/fragment is stripped"
    Assert-Equal "https://dev.azure.com/org/proj/_git/repo" $cleanAdo "ADO userinfo is stripped"
    Assert-Equal "" $cleanBare "Bare token-like remote is omitted"
    Assert-Equal "https://github.com/org/repo.git" $cleanEncoded "URL-encoded HTTPS userinfo/query/fragment is stripped"
    Assert-Equal "host:org/repo" $cleanScpGit "SCP git@ user is stripped"
    Assert-Equal "host:org/repo" $cleanScpUser "SCP username is stripped"
    Assert-Equal "host:org/repo" $cleanScpToken "SCP token userinfo is stripped"
    Assert-Equal "host:org/repo.git" $cleanScpQuery "SCP query/fragment is stripped"
    Assert-True ($cleanHttps -notmatch "ghp_secrettokenABC123|querySecret|fragToken|user:") "Sanitized HTTPS remote has no secrets"
    Assert-True ($cleanAdo -notmatch "p8q9r0secrettoken|ado:") "Sanitized ADO remote has no secrets"
    Assert-True ($cleanEncoded -notmatch "user%3A|ghp_encodedSecret99|encQuery|encFrag") "Sanitized encoded HTTPS remote has no secrets"
    Assert-True ($cleanScpGit -match "host:org/repo") "SCP git identity keeps host/path"
    Assert-True ($cleanScpGit -notmatch "git@") "SCP git identity drops git user"
    Assert-True ($cleanScpUser -match "host:org/repo") "SCP username identity keeps host/path"
    Assert-True ($cleanScpUser -notmatch "username") "SCP username identity drops username"
    Assert-True ($cleanScpToken -match "host:org/repo") "SCP token identity keeps host/path"
    Assert-True ($cleanScpToken -notmatch "ghp_secret") "SCP token identity drops token user"
    Assert-Equal "host:org/repo" (ConvertTo-CredentialFreeRemoteIdentity $cleanScpGit) "SCP sanitization is idempotent for git@"
    Assert-Equal "host:org/repo" (ConvertTo-CredentialFreeRemoteIdentity $cleanScpUser) "SCP sanitization is idempotent for username"
    Assert-Equal "host:org/repo" (ConvertTo-CredentialFreeRemoteIdentity $cleanScpToken) "SCP sanitization is idempotent for token user"

    $remoteRepo = New-GitFixtureRepo -Root (Join-Path $work "remote-repo") -Kind "zApp"
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & git -C $remoteRepo remote add origin $secretUserinfo
    & git -C $remoteRepo remote add ado $secretAdo
    & git -C $remoteRepo remote add tokenish $bareToken
    & git -C $remoteRepo remote add encoded $encodedUserinfo
    & git -C $remoteRepo remote add scpgit $scpGit
    & git -C $remoteRepo remote add scpuser $scpUser
    & git -C $remoteRepo remote add scptoken $scpToken
    $ErrorActionPreference = $prevEap
    $remoteApk = Join-Path $remoteRepo "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
    $remoteProv = New-ArtifactProvenance -Label "zApp" -RepoPath $remoteRepo -ArtifactRelativePath $ZappApkRel -ApkPath $remoteApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage
    $remoteSidecar = Get-ProvenanceSidecarPath $remoteApk
    Write-ArtifactProvenanceSidecar -Provenance $remoteProv -SidecarPath $remoteSidecar | Out-Null
    $remoteJson = ConvertTo-CanonicalJson (Get-ProvenanceIdentity $remoteProv)
    $sidecarText = [System.IO.File]::ReadAllText($remoteSidecar)
    $secretNeedle = "ghp_secrettokenABC123|querySecret|fragToken|p8q9r0secrettoken|ghp_bareSecretToken999|user:ghp_|ado:p8q9|ghp_encodedSecret99|user%3A|encQuery|encFrag|git@host|username@host|ghp_secret@host|username|ghp_secret"
    Assert-True ($remoteJson -notmatch $secretNeedle) "Identity JSON does not contain remote secrets"
    Assert-True ($sidecarText -notmatch $secretNeedle) "Sidecar does not contain remote secrets"
    Assert-True ($remoteJson -match "host:org/repo") "Identity JSON keeps SCP host/path"
    Assert-True ($sidecarText -match "host:org/repo") "Sidecar keeps SCP host/path"
    $remoteIdentity = Get-ProvenanceIdentity $remoteProv
    $storedSidecar = Read-ArtifactProvenanceSidecar $remoteSidecar
    Assert-Equal "https://github.com/org/repo.git" $remoteProv.repository.remotes.origin "Sidecar origin is credential-free"
    Assert-Equal "https://github.com/org/repo.git" $remoteProv.repository.remotes.encoded "Sidecar encoded origin is credential-free"
    Assert-Equal "host:org/repo" $remoteProv.repository.remotes.scpgit "Binding SCP git remote is credential-free"
    Assert-Equal "host:org/repo" $remoteProv.repository.remotes.scpuser "Binding SCP username remote is credential-free"
    Assert-Equal "host:org/repo" $remoteProv.repository.remotes.scptoken "Binding SCP token remote is credential-free"
    Assert-Equal "host:org/repo" $remoteIdentity.repository.remotes.scpgit "Identity SCP git remote keeps host/path"
    Assert-Equal "host:org/repo" $remoteIdentity.repository.remotes.scpuser "Identity SCP username remote keeps host/path"
    Assert-Equal "host:org/repo" $remoteIdentity.repository.remotes.scptoken "Identity SCP token remote keeps host/path"
    Assert-Equal "host:org/repo" $storedSidecar.repository.remotes.scpgit "Sidecar SCP git remote keeps host/path"
    Assert-Equal "host:org/repo" $storedSidecar.repository.remotes.scpuser "Sidecar SCP username remote keeps host/path"
    Assert-Equal "host:org/repo" $storedSidecar.repository.remotes.scptoken "Sidecar SCP token remote keeps host/path"
    Assert-True ([string]$remoteIdentity.repository.remotes.scpgit -notmatch "git@|username|ghp_secret") "Identity SCP remotes have no user/token"
    Assert-True ([string]$storedSidecar.repository.remotes.scpgit -notmatch "git@|username|ghp_secret") "Sidecar SCP remotes have no user/token"

    Write-Host "Pre/post source drift" -ForegroundColor Cyan
    $driftRepo = New-GitFixtureRepo -Root (Join-Path $work "drift-repo") -Kind "zApp"
    $driftApk = Join-Path $driftRepo "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
    $driftSidecar = Get-ProvenanceSidecarPath $driftApk
    $preDrift = Get-SourceInputToolIdentity -Label "zApp" -RepoPath $driftRepo -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles
    Set-Content -LiteralPath (Join-Path $driftRepo "mid-build.cpp") -Value "changed-after-compile`n" -Encoding ASCII
    $postDrift = Get-SourceInputToolIdentity -Label "zApp" -RepoPath $driftRepo -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles
    Assert-True (-not (Test-SourceInputIdentityMatch -Before $preDrift -After $postDrift).Match) "Pre/post source identity detects mid-build edit"
    Assert-Throws { Confirm-UnchangedSourceIdentity -Before $preDrift -After $postDrift -Label "zApp" } "identity changed during the build" "Pre/post drift confirm fails closed"
    Assert-Throws { Save-BuiltArtifactProvenance -Label "zApp" -RepoPath $driftRepo -ArtifactRelativePath $ZappApkRel -ApkPath $driftApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $zappPackage -PreSourceIdentity $preDrift } "identity changed during the build" "Drift during Save writes no sidecar"
    Assert-True (-not (Test-Path -LiteralPath $driftSidecar)) "No trusted sidecar after pre/post source drift"

    Write-Host "Build-tools transform identity" -ForegroundColor Cyan
    $sdkRel = Join-Path $work "sdk-ident"
    $tools34Dir = Join-Path $sdkRel "build-tools\34.0.0"
    $tools35Dir = Join-Path $sdkRel "build-tools\35.0.0"
    New-Item -ItemType Directory -Path $tools34Dir -Force | Out-Null
    New-Item -ItemType Directory -Path $tools35Dir -Force | Out-Null
    $tools34 = [pscustomobject]@{
        Version   = [pscustomobject]@{ Name = "34.0.0" }
        Directory = $tools34Dir
    }
    $tools35 = [pscustomobject]@{
        Version   = [pscustomobject]@{ Name = "35.0.0" }
        Directory = $tools35Dir
    }
    $record34 = Get-BuildToolsProvenanceRecord -Tools $tools34 -SdkRootPath $sdkRel
    Assert-Equal "34.0.0" $record34.version "Build-tools version is recorded"
    Assert-Equal "build-tools/34.0.0" $record34.identity "Build-tools identity is SDK-relative"
    $rnRecipe34 = Get-RnzappRecipe -RepoPath $rnzappRepo -BuildTools $tools34
    $rnRecipe35 = Get-RnzappRecipe -RepoPath $rnzappRepo -BuildTools $tools35
    Assert-Equal "34.0.0" $rnRecipe34.buildToolsVersion "rnzapp recipe records build-tools version"
    Assert-Equal "build-tools/34.0.0" $rnRecipe34.buildToolsIdentity "rnzapp recipe records SDK-relative identity"
    $rnProv34 = New-ArtifactProvenance -Label "rnzapp" -RepoPath $rnzappRepo -ArtifactRelativePath $RnzappApkRel -ApkPath $rnApk -JdkHome "C:\fake-jdk-17" -JdkVersion "17.0.19" -Recipe $rnRecipe34 -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage
    $rnProv35 = New-ArtifactProvenance -Label "rnzapp" -RepoPath $rnzappRepo -ArtifactRelativePath $RnzappApkRel -ApkPath $rnApk -JdkHome "C:\fake-jdk-17" -JdkVersion "17.0.19" -Recipe $rnRecipe35 -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage
    $toolsCompare = Test-ArtifactProvenanceMatch -Stored $rnProv34 -Current $rnProv35
    Assert-True (-not $toolsCompare.Match) "Transform tool identity change fails reuse compare"
    Assert-Equal "recipe" $toolsCompare.Reason "Build-tools identity mismatch reason is recipe"
    Write-ArtifactProvenanceSidecar -Provenance $rnProv34 -SidecarPath (Get-ProvenanceSidecarPath $rnApk) | Out-Null
    Assert-Throws { Assert-ReusableEncodedApk -Label "rnzapp" -RepoPath $rnzappRepo -ArtifactRelativePath $RnzappApkRel -JdkHome "C:\fake-jdk-17" -JdkVersion "17.0.19" -Recipe $rnRecipe35 -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -Package $rnPackage } "recipe" "Reuse fails closed when build-tools identity changes"

    Write-Host "Package identity" -ForegroundColor Cyan
    $wrongPkg = [ordered]@{ packageName = "com.evil.app"; versionCode = "1"; versionName = "x" }
    $wrongSidecar = Get-ProvenanceSidecarPath $zappApk
    $wrongBefore = $null
    if (Test-Path -LiteralPath $wrongSidecar) {
        $wrongBefore = [System.IO.File]::ReadAllBytes($wrongSidecar)
    }
    Assert-Throws { New-ArtifactProvenance -Label "zApp" -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel -ApkPath $zappApk -JdkHome "C:\fake-jdk-11" -JdkVersion "11.0.30" -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -Package $wrongPkg } "does not match expected" "Wrong package fails before sidecar write"
    if ($null -eq $wrongBefore) {
        Assert-True (-not (Test-Path -LiteralPath $wrongSidecar)) "Wrong package produced no sidecar"
    }
    else {
        $wrongAfter = [System.IO.File]::ReadAllBytes($wrongSidecar)
        Assert-True (@(Compare-Object $wrongBefore $wrongAfter).Count -eq 0) "Wrong package left previous sidecar unchanged"
    }
    Assert-Throws { Assert-ExpectedApkPackage -Package $wrongPkg -Label "rnzapp" } "com.ttm.rnzapp" "rnzapp expected package is com.ttm.rnzapp"
    Assert-ExpectedApkPackage -Package $null -Label "zApp"
    Assert-True $true "Missing package tooling does not fail"

    Write-Host "Host build lock" -ForegroundColor Cyan
    $lockName = Get-X86ApkBuildLockName -RepoPath $zappRepo -ArtifactRelativePath $ZappApkRel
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
        }).AddArgument($lockName).AddArgument($heldEvent).AddArgument($releaseEvent)
    $holderAsync = $holderPs.BeginInvoke()
    if (-not $heldEvent.Wait(5000)) {
        $releaseEvent.Set()
        throw "Build lock holder thread did not acquire the mutex"
    }
    try {
        Assert-Throws { Acquire-X86ApkBuildLock -Name $lockName -Label "zApp" } "build lock" "Concurrent build lock fails before mutation"
    }
    finally {
        $releaseEvent.Set()
        $null = $holderPs.EndInvoke($holderAsync)
        $holderPs.Dispose()
        $heldEvent.Dispose()
        $releaseEvent.Dispose()
    }

    Write-Host "Atomic conversion and sidecar replace" -ForegroundColor Cyan
    $convertFn = (Get-Command Convert-ApkToX86Only).ScriptBlock.ToString()
    Assert-True ($convertFn -notmatch 'File\]::Delete\(\$DestApk\)') "Convert-ApkToX86Only does not delete dest before sign"
    Assert-True ($convertFn -match "Move-TrustedFileReplace") "Convert-ApkToX86Only replaces dest after staged verify"
    Assert-True ($convertFn -match "verify") "Convert-ApkToX86Only verifies the staged APK"
    $sidecarFn = (Get-Command Write-ArtifactProvenanceSidecar).ScriptBlock.ToString()
    Assert-True ($sidecarFn -notmatch 'File\]::Delete\(\$SidecarPath\)') "Sidecar write does not delete the previous sidecar first"
    Assert-True ($sidecarFn -match "Move-TrustedFileReplace") "Sidecar write uses safe replace"

    $prevDest = Join-Path $work "trusted-dest.txt"
    $prevSidecar = Join-Path $work "trusted-dest.txt.provenance.json"
    Set-Content -LiteralPath $prevDest -Value "trusted-apk`n" -Encoding ASCII
    Set-Content -LiteralPath $prevSidecar -Value "{`"trusted`":true}`n" -Encoding ASCII
    $missingStage = Join-Path $work "missing-stage.txt"
    Assert-Throws { Move-TrustedFileReplace -SourcePath $missingStage -DestinationPath $prevDest } "Trusted replace source is missing" "Replace with missing source fails"
    Assert-Equal "trusted-apk" ([System.IO.File]::ReadAllText($prevDest).Trim()) "Failed replace preserves destination"
    Assert-Equal "{`"trusted`":true}" ([System.IO.File]::ReadAllText($prevSidecar).Trim()) "Failed replace leaves sidecar file untouched"

    $stageOk = Join-Path $work "stage-ok.txt"
    Set-Content -LiteralPath $stageOk -Value "replacement`n" -Encoding ASCII
    Move-TrustedFileReplace -SourcePath $stageOk -DestinationPath $prevDest
    Assert-Equal "replacement" ([System.IO.File]::ReadAllText($prevDest).Trim()) "Successful replace updates destination"
    Assert-True (-not (Test-Path -LiteralPath $stageOk)) "Successful replace consumes the staged file"

    $prevRnzappRepo = $RnzappRepo
    $prevRunner = $script:BuildToolProcessRunner
    try {
        $RnzappRepo = $rnzappRepo
        $trustedX86 = Join-Path $rnzappRepo "android\app\build\outputs\apk\release\app-release-x86.apk"
        $trustedSidecar = Get-ProvenanceSidecarPath $trustedX86
        $trustedApkBytes = [System.IO.File]::ReadAllBytes($trustedX86)
        $trustedSidecarBytes = [System.IO.File]::ReadAllBytes($trustedSidecar)
        $fat = Join-Path $rnzappRepo "android\app\build\outputs\apk\release\app-release.apk"
        New-FakeX86Apk -Path $fat -NativeEntries @(
            "lib/x86/libreactnativequickcrypto.so",
            "lib/x86/libcrypto.so",
            "lib/x86/libhermes.so",
            "lib/armeabi-v7a/libcrypto.so"
        ) -Payload 55
        $fakeToolsRoot = New-BuildToolsTree (Join-Path $work "sdk-convert") @(
            @{ Name = "34.0.0"; Zipalign = $true; Apksigner = $true }
        )
        $script:SdkBuildToolsCache = @{}
        $convertTools = Find-SdkBuildTools -BuildToolsRoot $fakeToolsRoot
        $script:BuildToolProcessLog = New-Object System.Collections.Generic.List[object]
        $script:FakeVerifyFail = $true
        $script:FakeSignFail = $false
        $script:BuildToolProcessRunner = {
            param($FilePath, $ArgumentList)
            $destStillThere = [System.IO.File]::Exists($script:ConvertDestApk)
            $script:BuildToolProcessLog.Add([pscustomobject]@{
                    File           = $FilePath
                    Args           = @($ArgumentList)
                    DestExisted    = $destStillThere
                    Command        = $ArgumentList[0]
                }) | Out-Null
            if ($FilePath -match "zipalign") {
                Copy-Item -LiteralPath $ArgumentList[3] -Destination $ArgumentList[4] -Force
                return 0
            }
            if ($ArgumentList -contains "sign") {
                if ($script:FakeSignFail) {
                    return 1
                }
                $outIdx = [array]::IndexOf($ArgumentList, "--out")
                Copy-Item -LiteralPath $ArgumentList[-1] -Destination $ArgumentList[$outIdx + 1] -Force
                return 0
            }
            if ($ArgumentList -contains "verify") {
                if ($script:FakeVerifyFail) {
                    return 1
                }
                return 0
            }
            return 1
        }
        $script:ConvertDestApk = $trustedX86
        Assert-Throws { Convert-ApkToX86Only -SourceApk $fat -DestApk $trustedX86 -Tools $convertTools } "apksigner verify failed" "Staged verify failure aborts conversion"
        Assert-True (@(Compare-Object $trustedApkBytes ([System.IO.File]::ReadAllBytes($trustedX86))).Count -eq 0) "Verify failure preserves trusted APK"
        Assert-True (@(Compare-Object $trustedSidecarBytes ([System.IO.File]::ReadAllBytes($trustedSidecar))).Count -eq 0) "Verify failure preserves trusted sidecar"
        $signEntry = @($script:BuildToolProcessLog | Where-Object { $_.Args -contains "sign" } | Select-Object -First 1)
        Assert-True ($null -ne $signEntry) "Sign was invoked on the staged path"
        Assert-True $signEntry.DestExisted "Destination APK still existed when sign ran"
        $signOutIdx = [array]::IndexOf(@($signEntry.Args), "--out")
        $stagedOut = $signEntry.Args[$signOutIdx + 1]
        Assert-True ($stagedOut -ne $trustedX86) "Sign --out is a staged destination, not the trusted APK"
        $verifyEntry = @($script:BuildToolProcessLog | Where-Object { $_.Args -contains "verify" } | Select-Object -First 1)
        Assert-Equal $stagedOut $verifyEntry.Args[-1] "Verify runs against the staged APK"

        $script:FakeVerifyFail = $false
        $script:FakeSignFail = $true
        Assert-Throws { Convert-ApkToX86Only -SourceApk $fat -DestApk $trustedX86 -Tools $convertTools } "apksigner failed" "Sign failure aborts conversion"
        Assert-True (@(Compare-Object $trustedApkBytes ([System.IO.File]::ReadAllBytes($trustedX86))).Count -eq 0) "Sign failure preserves trusted APK"
        Assert-True (@(Compare-Object $trustedSidecarBytes ([System.IO.File]::ReadAllBytes($trustedSidecar))).Count -eq 0) "Sign failure preserves trusted sidecar"
    }
    finally {
        $RnzappRepo = $prevRnzappRepo
        $script:BuildToolProcessRunner = $prevRunner
        $script:FakeVerifyFail = $false
        $script:FakeSignFail = $false
        $script:ConvertDestApk = $null
    }
}
finally {
    try { Remove-LiteralDirectory $work } catch { }
}

Write-Host ""
Write-Host "Passed=$script:Passed Failed=$script:Failed" -ForegroundColor $(if ($script:Failed -eq 0) { "Green" } else { "Red" })
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
