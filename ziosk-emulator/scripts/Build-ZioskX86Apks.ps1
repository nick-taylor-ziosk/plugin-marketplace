<#
.SYNOPSIS
    Build x86 zApp and/or rnzapp APKs for the Ziosk emulator.

.DESCRIPTION
    Deterministic companion-APK builder. Pins JDK per project, Gradle tasks,
    rnzapp release signing via the debug keystore, and artifact paths.

    Captures source/input/tool identity before each build and again after
    artifact validation. A sidecar is written only when that identity is
    unchanged. The sidecar binds repository state, lockfiles, JDK, recipe,
    transform-tool identity (rnzapp), APK digest, and package/ABI identity.
    -SkipBuild reuses an artifact only when that sidecar matches current inputs.
    -EnsureApks (Setup) reuses a matching sidecar or builds when the artifact is
    missing or provenance is stale. It is not an existence-only skip.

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
    Do not compile. Reuse the encoded artifact only when an adjacent
    provenance sidecar matches the current repository, lockfiles, JDK,
    recipe, APK digest, and package/ABI identity. Missing, malformed,
    stale, or mismatched provenance fails closed; rebuild without -SkipBuild.

.PARAMETER EnsureApks
    Setup mode. Reuse encoded x86 APKs when provenance sidecars match current
    source, lockfiles, JDK, recipe, and tool identity; otherwise build the
    missing or stale artifacts. Unlike -SkipBuild, a missing APK does not fail.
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
    [switch]$SkipBuild,
    [switch]$EnsureApks
)

$ErrorActionPreference = "Stop"
$script:BuildZioskX86ApksSkipMain = ($MyInvocation.InvocationName -eq ".") -or $BuildZioskX86ApksSkipMain
$script:SdkBuildToolsCache = @{}
$script:BuildToolProcessRunner = $null
$script:BuildCommandProcessRunner = $null
$script:BuildAdbRunner = $null
$script:BuildZappRunner = $null
$script:BuildRnzappRunner = $null
$script:BuildPinnedSerial = $null
$script:BuildPinnedTransportId = $null
$script:X86ApkBuildLocks = @()
$ZappExpectedPackage = "com.ttm.zapp"
$RnzappExpectedPackage = "com.ttm.rnzapp"

$SdkRoot = Join-Path $env:LOCALAPPDATA "Android\Sdk"
$AdbExe = Join-Path $SdkRoot "platform-tools\adb.exe"
$ZappTask = ":Applications:zApp:assembleX86Debug"
$ZappApkRel = "Applications\zApp\build\outputs\apk\x86\debug\zApp-x86-debug.apk"
$RnzappTask = "assembleRelease"
$RnzappArchProp = "-PreactNativeArchitectures=x86"
$RnzappFatApkRel = "android\app\build\outputs\apk\release\app-release.apk"
$RnzappApkRel = "android\app\build\outputs\apk\release\app-release-x86.apk"
$DebugKeystoreRel = "android\app\debug.keystore"
$ProvenanceSchemaVersion = 1
$ZappRequiredLockfiles = @("gradle/wrapper/gradle-wrapper.properties")
$ZappOptionalLockfiles = @(
    "gradle.properties",
    "settings.gradle",
    "settings.gradle.kts",
    "build.gradle",
    "build.gradle.kts",
    "Applications/zApp/build.gradle",
    "Applications/zApp/build.gradle.kts"
)
$RnzappRequiredLockfiles = @(
    "package-lock.json",
    "android/gradle/wrapper/gradle-wrapper.properties"
)
$RnzappOptionalLockfiles = @(
    "package.json",
    "android/gradle.properties",
    "android/settings.gradle",
    "android/settings.gradle.kts",
    "android/build.gradle",
    "android/build.gradle.kts",
    "android/app/build.gradle",
    "android/app/build.gradle.kts"
)
$RnzappRequiredEntries = @(
    "lib/x86/libreactnativequickcrypto.so",
    "lib/x86/libcrypto.so",
    "lib/x86/libhermes.so"
)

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

function Get-RebuildHint([string]$Label) {
    return "${Label}: rebuild without -SkipBuild."
}

if (-not ("NativeLongPath" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class NativeLongPath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int GetLongPathName(string shortPath, StringBuilder longPath, int buffer);
}
"@
}

function Get-NormalizedFullPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ""
    }
    $full = [System.IO.Path]::GetFullPath($Path)
    $buffer = New-Object System.Text.StringBuilder 1024
    $written = [NativeLongPath]::GetLongPathName($full, $buffer, $buffer.Capacity)
    if ($written -gt 0) {
        return $buffer.ToString()
    }
    return $full
}

function Get-Sha256File([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-Sha256Text([string]$Text) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-ObjectArray($Value) {
    if ($null -eq $Value) {
        return @()
    }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [ValueType]) {
        return @($Value)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        return @($Value)
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return @($Value)
    }
    return @($Value)
}

function ConvertTo-CanonicalObject($Value) {
    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [char]) {
        return $Value
    }
    if ($Value -is [ValueType]) {
        if ($Value -is [double] -or $Value -is [float] -or $Value -is [decimal]) {
            return $Value
        }
        return [int64]$Value
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $ordered = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object { "$_" })) {
            $ordered["$key"] = ConvertTo-CanonicalObject $Value[$key]
        }
        return $ordered
    }
    $names = @($Value.PSObject.Properties | Where-Object { $_.MemberType -eq "NoteProperty" } | ForEach-Object { $_.Name })
    if ($names.Count -gt 0) {
        $ordered = [ordered]@{}
        foreach ($key in ($names | Sort-Object)) {
            $ordered[$key] = ConvertTo-CanonicalObject $Value.$key
        }
        return $ordered
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Value) {
            $items.Add((ConvertTo-CanonicalObject $item)) | Out-Null
        }
        return , $items.ToArray()
    }
    return "$Value"
}

function ConvertTo-CanonicalJson($Value) {
    $canonical = ConvertTo-CanonicalObject $Value
    return ($canonical | ConvertTo-Json -Depth 40 -Compress)
}

function ConvertTo-CredentialFreeRemoteIdentity([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) {
        return ""
    }
    $text = $Raw.Trim()
    $uri = $null
    try {
        $uri = New-Object System.Uri($text)
    }
    catch {
        $uri = $null
    }
    if ($uri -and $uri.IsAbsoluteUri -and ($uri.Scheme -eq "http" -or $uri.Scheme -eq "https" -or $uri.Scheme -eq "ssh" -or $uri.Scheme -eq "git")) {
        $path = $uri.AbsolutePath
        if (($uri.Scheme -eq "http" -and $uri.Port -eq 80) -or ($uri.Scheme -eq "https" -and $uri.Port -eq 443) -or $uri.IsDefaultPort) {
            return "{0}://{1}{2}" -f $uri.Scheme, $uri.Host, $path
        }
        return "{0}://{1}:{2}{3}" -f $uri.Scheme, $uri.Host, $uri.Port, $path
    }
    $scpHost = $null
    $scpPath = $null
    if ($text -match "^[^@/\s]+@(?<host>[^:/\s]+):(?<path>.+)$") {
        $scpHost = [string]$Matches["host"]
        $scpPath = [string]$Matches["path"]
    }
    elseif ($text -notmatch "://" -and $text -match "^(?<host>[^:/\s]+):(?<path>[^/\\].+)$") {
        $scpHost = [string]$Matches["host"]
        $scpPath = [string]$Matches["path"]
    }
    if ($scpHost) {
        $hash = $scpPath.IndexOf("#")
        if ($hash -ge 0) {
            $scpPath = $scpPath.Substring(0, $hash)
        }
        $query = $scpPath.IndexOf("?")
        if ($query -ge 0) {
            $scpPath = $scpPath.Substring(0, $query)
        }
        if ($scpPath) {
            return "{0}:{1}" -f $scpHost, $scpPath
        }
        return ""
    }
    if ($text -notmatch "://" -and $text -notmatch "^[^@]+@[^:]+:.+") {
        return ""
    }
    $stripped = $text
    if ($stripped -match "^[a-zA-Z][a-zA-Z0-9+.-]*://[^/]*@") {
        $stripped = [regex]::Replace($stripped, "(^[a-zA-Z][a-zA-Z0-9+.-]*://)[^/]*@", '$1')
    }
    $hash = $stripped.IndexOf("#")
    if ($hash -ge 0) {
        $stripped = $stripped.Substring(0, $hash)
    }
    $query = $stripped.IndexOf("?")
    if ($query -ge 0) {
        $stripped = $stripped.Substring(0, $query)
    }
    return $stripped
}

function ConvertTo-CredentialFreeRemotes($Remotes) {
    $clean = [ordered]@{}
    if ($null -eq $Remotes) {
        return $clean
    }
    if ($Remotes -is [System.Collections.IDictionary]) {
        foreach ($key in @($Remotes.Keys | Sort-Object { "$_" })) {
            $identity = ConvertTo-CredentialFreeRemoteIdentity ([string]$Remotes[$key])
            if ($identity) {
                $clean["$key"] = $identity
            }
        }
        return $clean
    }
    foreach ($prop in @($Remotes.PSObject.Properties | Where-Object { $_.MemberType -eq "NoteProperty" } | Sort-Object Name)) {
        $identity = ConvertTo-CredentialFreeRemoteIdentity ([string]$prop.Value)
        if ($identity) {
            $clean[$prop.Name] = $identity
        }
    }
    return $clean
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

function Test-StartProcessCompatibleNpmPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }
    if (-not [System.IO.File]::Exists($Path)) {
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($Path)
    return [string]::Equals($ext, ".cmd", [StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($ext, ".exe", [StringComparison]::OrdinalIgnoreCase)
}

function Resolve-StartProcessNpmCommand {
    $searched = New-Object System.Collections.Generic.List[string]
    foreach ($name in @("npm.cmd", "npm.exe")) {
        $searched.Add("Get-Command $name -CommandType Application")
        $cmd = Get-Command -Name $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd -and (Test-StartProcessCompatibleNpmPath ([string]$cmd.Source))) {
            return [string]$cmd.Source
        }
    }

    $searched.Add("Get-Command npm")
    $generic = Get-Command -Name "npm" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($generic -and $generic.Source) {
        $source = [string]$generic.Source
        if (Test-StartProcessCompatibleNpmPath $source) {
            return $source
        }
        $dir = Split-Path -Parent $source
        foreach ($siblingName in @("npm.cmd", "npm.exe")) {
            $sibling = Join-Path $dir $siblingName
            $searched.Add($sibling)
            if (Test-StartProcessCompatibleNpmPath $sibling) {
                return $sibling
            }
        }
    }

    Write-Fail ("No Start-Process-compatible npm command found. Searched: {0}." -f ($searched -join ", "))
}

function Invoke-BuildCommandProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory
    )
    if ($script:BuildCommandProcessRunner) {
        return [int](& $script:BuildCommandProcessRunner $FilePath $ArgumentList $WorkingDirectory)
    }
    $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -WorkingDirectory $WorkingDirectory -Wait -PassThru -NoNewWindow
    return [int]$p.ExitCode
}

function Invoke-RnzappNpmCi {
    param([string]$RepoPath = $RnzappRepo)
    $npm = Resolve-StartProcessNpmCommand
    Write-Step "npm ci in $RepoPath"
    $exit = Invoke-BuildCommandProcess -FilePath $npm -ArgumentList @("ci") -WorkingDirectory $RepoPath
    if ($exit -ne 0) {
        Write-Fail "npm ci failed with exit $exit"
    }
}

function Move-TrustedFileReplace {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath
    )
    if (-not [System.IO.File]::Exists($SourcePath)) {
        Write-Fail "Trusted replace source is missing: $SourcePath"
    }
    $backup = $null
    try {
        if ([System.IO.File]::Exists($DestinationPath)) {
            $backup = "{0}.{1}.bak" -f $DestinationPath, [guid]::NewGuid().ToString("N")
            [System.IO.File]::Replace($SourcePath, $DestinationPath, $backup)
            if ([System.IO.File]::Exists($backup)) {
                [System.IO.File]::Delete($backup)
            }
            $backup = $null
        }
        else {
            [System.IO.File]::Move($SourcePath, $DestinationPath)
        }
    }
    finally {
        if ($backup -and [System.IO.File]::Exists($backup)) {
            try { [System.IO.File]::Delete($backup) } catch { }
        }
    }
}

function Get-X86ApkBuildLockName {
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath
    )
    $canon = "{0}|{1}" -f (Get-NormalizedFullPath $RepoPath).ToLowerInvariant(), (($ArtifactRelativePath -replace "\\", "/").ToLowerInvariant())
    return "Global\ZioskX86ApkBuild-$(Get-Sha256Text $canon)"
}

function Acquire-X86ApkBuildLock {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Label = "artifact"
    )
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($false, $Name, [ref]$createdNew)
    $acquired = $false
    try {
        $acquired = $mutex.WaitOne(0)
    }
    catch [System.Threading.AbandonedMutexException] {
        $acquired = $true
    }
    if (-not $acquired) {
        $mutex.Dispose()
        Write-Fail "Another Build-ZioskX86Apks run holds the $Label build lock. Refusing npm/Gradle/subst/artifact mutation."
    }
    return $mutex
}

function Acquire-X86ApkBuildLocks {
    param(
        [Parameter(Mandatory = $true)]$Pairs
    )
    $specs = @()
    foreach ($pair in @(Get-ObjectArray $Pairs)) {
        $repo = [string]$pair.Repo
        $rel = [string]$pair.Rel
        $specs += [pscustomobject]@{
            Name  = Get-X86ApkBuildLockName -RepoPath $repo -ArtifactRelativePath $rel
            Label = [string]$pair.Label
        }
    }
    $specs = @($specs | Sort-Object Name)
    $held = @()
    foreach ($spec in $specs) {
        try {
            $held += Acquire-X86ApkBuildLock -Name $spec.Name -Label $spec.Label
        }
        catch {
            Release-X86ApkBuildLocks -Locks $held
            throw
        }
    }
    return $held
}

function Release-X86ApkBuildLocks {
    param($Locks)
    foreach ($mutex in @(Get-ObjectArray $Locks)) {
        if (-not $mutex) {
            continue
        }
        try {
            $mutex.ReleaseMutex()
        }
        catch { }
        try {
            $mutex.Dispose()
        }
        catch { }
    }
}

function Get-BuildToolsProvenanceRecord {
    param(
        [Parameter(Mandatory = $true)]$Tools,
        [string]$SdkRootPath = $SdkRoot
    )
    $version = [string]$Tools.Version.Name
    $identity = "build-tools/$version"
    if ($SdkRootPath -and $Tools.Directory) {
        $normSdk = Get-NormalizedFullPath $SdkRootPath
        $normDir = Get-NormalizedFullPath $Tools.Directory
        if ($normSdk -and $normDir -and $normDir.StartsWith($normSdk, [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = $normDir.Substring($normSdk.Length).TrimStart("\", "/")
            if ($rel) {
                $identity = ($rel -replace "\\", "/")
            }
        }
    }
    return [ordered]@{
        version  = $version
        identity = $identity
    }
}

function ConvertTo-AndroidBuildToolsVersion([string]$Name) {
    if ($Name -notmatch "^(?<maj>\d+)\.(?<min>\d+)\.(?<pat>\d+)(?:-(?<pre>.+))?$") {
        return $null
    }
    $maj = [int]$Matches["maj"]
    $min = [int]$Matches["min"]
    $pat = [int]$Matches["pat"]
    $pre = ""
    if ($Matches.ContainsKey("pre") -and $Matches["pre"]) {
        $pre = [string]$Matches["pre"]
    }
    $isRelease = 1
    $kindRank = 0
    $preNum = 0
    $preRest = ""
    if ($pre) {
        $isRelease = 0
        if ($pre -match "^(?<kind>alpha|beta|rc)(?<num>\d*)$") {
            switch ($Matches["kind"]) {
                "alpha" { $kindRank = 1 }
                "beta" { $kindRank = 2 }
                "rc" { $kindRank = 3 }
            }
            if ($Matches["num"]) {
                $preNum = [int]$Matches["num"]
            }
        }
        elseif ($pre -match "^(?<text>.*?)(?<num>\d+)$") {
            $kindRank = 4
            $preRest = [string]$Matches["text"]
            $preNum = [int]$Matches["num"]
        }
        else {
            $kindRank = 4
            $preRest = $pre
        }
    }
    $sortKey = "{0:D8}.{1:D8}.{2:D8}.{3}.{4:D4}.{5:D8}.{6}" -f $maj, $min, $pat, $isRelease, $kindRank, $preNum, $preRest
    return [pscustomobject]@{
        Name       = $Name
        Major      = $maj
        Minor      = $min
        Patch      = $pat
        Prerelease = $pre
        SortKey    = $sortKey
    }
}

function Find-SdkBuildTools {
    param(
        [string]$BuildToolsRoot,
        [switch]$Optional,
        [switch]$Refresh
    )
    if (-not $BuildToolsRoot) {
        $BuildToolsRoot = Join-Path $SdkRoot "build-tools"
    }
    $cacheKey = Get-NormalizedFullPath $BuildToolsRoot
    if ($Refresh -and $script:SdkBuildToolsCache.ContainsKey($cacheKey)) {
        $script:SdkBuildToolsCache.Remove($cacheKey)
    }
    if ($script:SdkBuildToolsCache.ContainsKey($cacheKey)) {
        return $script:SdkBuildToolsCache[$cacheKey]
    }
    if (-not (Test-Path -LiteralPath $BuildToolsRoot)) {
        if ($Optional) {
            return $null
        }
        Write-Fail "Android build-tools not found at $BuildToolsRoot (need one directory containing zipalign.exe and apksigner.bat)."
    }
    $candidates = @()
    foreach ($dir in @(Get-ChildItem -LiteralPath $BuildToolsRoot -Directory)) {
        $zipalign = Join-Path $dir.FullName "zipalign.exe"
        $apksigner = Join-Path $dir.FullName "apksigner.bat"
        if (-not (Test-Path -LiteralPath $zipalign) -or -not (Test-Path -LiteralPath $apksigner)) {
            continue
        }
        $ver = ConvertTo-AndroidBuildToolsVersion $dir.Name
        if (-not $ver) {
            continue
        }
        $candidates += [pscustomobject]@{
            Version     = $ver
            Directory   = $dir.FullName
            Zipalign    = $zipalign
            Apksigner   = $apksigner
            Aapt        = Join-Path $dir.FullName "aapt.exe"
            Aapt2       = Join-Path $dir.FullName "aapt2.exe"
        }
    }
    if ($candidates.Count -eq 0) {
        if ($Optional) {
            return $null
        }
        Write-Fail "No semantically versioned build-tools directory under $BuildToolsRoot contains both zipalign.exe and apksigner.bat. Install Android SDK build-tools."
    }
    $chosen = @($candidates | Sort-Object { $_.Version.SortKey } -Descending)[0]
    Write-Step "Selected Android SDK build-tools $($chosen.Version.Name) at $($chosen.Directory)"
    $script:SdkBuildToolsCache[$cacheKey] = $chosen
    return $chosen
}

function ConvertFrom-AaptBadgingPackage([string]$Badging) {
    if ($Badging -notmatch "package: name='([^']+)'") {
        return $null
    }
    $name = $Matches[1]
    $versionCode = $null
    $versionName = $null
    if ($Badging -match "versionCode='([^']+)'") {
        $versionCode = $Matches[1]
    }
    if ($Badging -match "versionName='([^']+)'") {
        $versionName = $Matches[1]
    }
    return [ordered]@{
        packageName = $name
        versionCode = $versionCode
        versionName = $versionName
        tool        = "aapt"
    }
}

function Get-ExpectedPackageName([string]$Label) {
    switch ($Label) {
        "zApp" { return $ZappExpectedPackage }
        "rnzapp" { return $RnzappExpectedPackage }
        default { return $null }
    }
}

function Assert-ExpectedApkPackage {
    param(
        $Package,
        [Parameter(Mandatory = $true)][string]$Label,
        [string]$ExpectedPackageName
    )
    if (-not $ExpectedPackageName) {
        $ExpectedPackageName = Get-ExpectedPackageName $Label
    }
    if (-not $ExpectedPackageName) {
        return
    }
    if ($null -eq $Package -or [string]::IsNullOrWhiteSpace([string]$Package.packageName)) {
        return
    }
    if ([string]$Package.packageName -ne $ExpectedPackageName) {
        Write-Fail "$Label APK package '$($Package.packageName)' does not match expected '$ExpectedPackageName'."
    }
}

function Get-ApkPackageIdentity {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [string]$BuildToolsDirectory
    )
    if (-not $BuildToolsDirectory) {
        return $null
    }
    $aapt = Join-Path $BuildToolsDirectory "aapt.exe"
    $aapt2 = Join-Path $BuildToolsDirectory "aapt2.exe"
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        if (Test-Path -LiteralPath $aapt) {
            $badging = (& $aapt dump badging $ApkPath 2>$null | Out-String)
            if ($LASTEXITCODE -eq 0) {
                $parsed = ConvertFrom-AaptBadgingPackage $badging
                if ($parsed) {
                    return $parsed
                }
            }
        }
        if (Test-Path -LiteralPath $aapt2) {
            $badging2 = (& $aapt2 dump badging $ApkPath 2>$null | Out-String)
            if ($LASTEXITCODE -eq 0) {
                $parsed2 = ConvertFrom-AaptBadgingPackage $badging2
                if ($parsed2) {
                    $parsed2["tool"] = "aapt2"
                    return $parsed2
                }
            }
            $name = (& $aapt2 dump packagename $ApkPath 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -eq 0 -and $name) {
                return [ordered]@{
                    packageName = $name
                    versionCode = $null
                    versionName = $null
                    tool        = "aapt2"
                }
            }
        }
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
    return $null
}

function Get-JdkVersionToken {
    param(
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [string]$JdkVersion
    )
    if ($JdkVersion) {
        return $JdkVersion
    }
    $java = Join-Path $JdkHome "bin\java.exe"
    if (-not (Test-Path -LiteralPath $java)) {
        Write-Fail "JDK java.exe not found at $java. Cannot establish provenance."
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $ver = & $java -version 2>&1 | Out-String
    $ErrorActionPreference = $prevEap
    if ($ver -match 'version "([^"]+)"') {
        return $Matches[1]
    }
    Write-Fail "Could not parse JDK version from ${JdkHome}:`n$ver"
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

function ConvertFrom-BuildAdbDevicesListing {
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

function Assert-BuildAdbArgsAreEmulatorScoped {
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

function Invoke-BuildAdbExecutable {
    param(
        [Parameter(Mandatory = $true)][string[]]$AdbArgs,
        [int[]]$AllowedExitCodes = @(0),
        [string]$Context = "",
        [switch]$Discovery
    )
    if (-not $AllowedExitCodes -or $AllowedExitCodes.Count -eq 0) {
        $AllowedExitCodes = @(0)
    }
    $serial = ""
    $fullArgs = @($AdbArgs)
    if (-not $Discovery) {
        if (-not $script:BuildPinnedSerial) {
            Write-Fail "Build ADB adapter requires a pinned emulator serial."
        }
        Assert-BuildInstallTargetStillValid
        $fullArgs = @("-s", $script:BuildPinnedSerial) + @($AdbArgs)
        $serial = $script:BuildPinnedSerial
    }
    Assert-BuildAdbArgsAreEmulatorScoped -AdbArgs $fullArgs
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($script:BuildAdbRunner) {
        $raw = & $script:BuildAdbRunner $fullArgs
        $exit = [int]$raw.ExitCode
        $output = [string]$raw.Output
    }
    else {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $output = & $AdbExe @fullArgs 2>&1
        $exit = $LASTEXITCODE
        $ErrorActionPreference = $prevEap
        $output = ($output | Out-String)
    }
    $sw.Stop()
    $result = [pscustomobject]@{
        ExitCode         = $exit
        Output           = $output
        Duration         = $sw.Elapsed
        Context          = $Context
        Serial           = $serial
        AllowedExitCodes = @($AllowedExitCodes)
        AdbArgs          = @($AdbArgs)
    }
    if ($AllowedExitCodes -notcontains $result.ExitCode) {
        $scope = $(if ($serial) { "adb -s $serial" } else { "adb" })
        Write-Fail ("{0} {1} failed with exit {2} (allowed: {3}; {4}). Output: {5}" -f $scope, ($AdbArgs -join " "), $result.ExitCode, ($AllowedExitCodes -join ","), $Context, $result.Output)
    }
    return $result
}

function Get-BuildAdbDeviceRows {
    $listed = Invoke-BuildAdbExecutable -AdbArgs @("devices", "-l") -Context "adb devices -l" -Discovery
    return ConvertFrom-BuildAdbDevicesListing -Text $listed.Output
}

function Assert-BuildNumericTransportId {
    param(
        [string]$TransportId,
        [string]$Serial
    )
    if ([string]$TransportId -notmatch '^\d+$') {
        Write-Fail "$Serial has no numeric transport_id. Upgrade Android platform-tools or reconnect adb so 'adb devices -l' shows transport_id:<n>. Without it, device replacement cannot be detected."
    }
}

function Assert-BuildInstallTargetStillValid {
    if (-not $script:BuildPinnedSerial) {
        Write-Fail "No emulator target is pinned. Discover the install serial before adb mutations."
    }
    $rows = Get-BuildAdbDeviceRows
    $row = @($rows | Where-Object { $_.Serial -eq $script:BuildPinnedSerial }) | Select-Object -First 1
    if (-not $row) {
        Write-Fail "Pinned serial $($script:BuildPinnedSerial) disappeared from adb devices. Device disconnect; refusing to continue."
    }
    if (-not $row.IsEmulator) {
        Write-Fail "Pinned serial $($script:BuildPinnedSerial) is not emulator-*. Physical tablets are never targeted."
    }
    if ($row.State -ne "device") {
        Write-Fail "Pinned serial $($script:BuildPinnedSerial) is '$($row.State)', not device. Refusing to continue."
    }
    Assert-BuildNumericTransportId -TransportId $script:BuildPinnedTransportId -Serial $script:BuildPinnedSerial
    if (-not $row.TransportId) {
        Write-Fail "Pinned serial $($script:BuildPinnedSerial) lost transport_id $($script:BuildPinnedTransportId). Treating as device replacement."
    }
    elseif ($row.TransportId -ne $script:BuildPinnedTransportId) {
        Write-Fail "Pinned serial $($script:BuildPinnedSerial) transport_id changed $($script:BuildPinnedTransportId) -> $($row.TransportId). Treating as device replacement."
    }
}

function Get-EmulatorInstallSerial {
    if ($EmulatorSerial -notmatch "^emulator-\d+$") {
        Write-Fail "Refusing install: EmulatorSerial '$EmulatorSerial' is not emulator-*. Physical tablets are never targeted."
    }
    if (-not $script:BuildAdbRunner -and -not (Test-Path $AdbExe)) {
        Write-Fail "adb not found at $AdbExe. Cannot -Install."
    }
    if ($script:BuildPinnedSerial) {
        if ($script:BuildPinnedSerial -ne $EmulatorSerial) {
            Write-Fail "Pinned serial $($script:BuildPinnedSerial) does not match requested $EmulatorSerial."
        }
        Assert-BuildInstallTargetStillValid
        return $script:BuildPinnedSerial
    }

    $listed = Invoke-BuildAdbExecutable -AdbArgs @("devices", "-l") -Context "adb devices -l" -Discovery
    $rows = ConvertFrom-BuildAdbDevicesListing -Text $listed.Output
    $row = @($rows | Where-Object { $_.Serial -eq $EmulatorSerial }) | Select-Object -First 1
    if (-not $row) {
        Write-Fail "Emulator serial $EmulatorSerial is not listed as device. Output:`n$($listed.Output)"
    }
    if (-not $row.IsEmulator -or $row.Line -match "model:Z600" -or $row.Line -notmatch "emulator-") {
        Write-Fail "Refusing install to non-emulator / Z600: $($row.Line)"
    }
    if ($row.State -ne "device") {
        Write-Fail "Emulator serial $EmulatorSerial is '$($row.State)', not device. Output:`n$($listed.Output)"
    }
    Assert-BuildNumericTransportId -TransportId $row.TransportId -Serial $EmulatorSerial
    $script:BuildPinnedSerial = $EmulatorSerial
    $script:BuildPinnedTransportId = [string]$row.TransportId

    $modelResult = Invoke-BuildAdbExecutable -AdbArgs @("shell", "getprop", "ro.product.model") -Context "getprop ro.product.model"
    $model = $modelResult.Output.Trim()
    if ([string]::IsNullOrWhiteSpace($model)) {
        Write-Fail "Refusing install: $EmulatorSerial reported an empty model."
    }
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
    Assert-X86OnlyApk -ApkPath $ApkPath -Label "rnzapp" -RequiredEntries $RnzappRequiredEntries
}

function Get-ApkValidationRecord {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [string[]]$RequiredEntries = @()
    )
    $names = Get-ApkEntryNames $ApkPath
    $abis = @(Get-ApkNativeAbis $names | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object)
    return [ordered]@{
        nativeAbis       = @(Get-ObjectArray $abis)
        requiredEntries  = @(Get-ObjectArray ($RequiredEntries | Sort-Object))
    }
}

function Convert-ApkToX86Only {
    param(
        [Parameter(Mandatory = $true)][string]$SourceApk,
        [Parameter(Mandatory = $true)][string]$DestApk,
        $Tools
    )
    if (-not $Tools) {
        $Tools = Find-SdkBuildTools
    }
    $zipalign = $Tools.Zipalign
    $apksigner = $Tools.Apksigner
    $keystore = Join-Path $RnzappRepo $DebugKeystoreRel
    if (-not (Test-Path $keystore)) {
        Write-Fail "Debug keystore missing for x86 strip/sign: $keystore"
    }
    $destDir = Split-Path -Parent $DestApk
    if (-not (Test-Path $destDir)) {
        New-Item -ItemType Directory -Path $destDir | Out-Null
    }
    $work = Join-Path $destDir ("tmp-x86-" + [guid]::NewGuid().ToString("N"))
    $staged = Join-Path $destDir ("{0}.{1}.staged.apk" -f [System.IO.Path]::GetFileName($DestApk), [guid]::NewGuid().ToString("N"))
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
        $alignExit = Invoke-BuildToolProcess -FilePath $zipalign -ArgumentList @("-f", "-p", "4", $stripped, $aligned)
        if ($alignExit -ne 0) {
            Write-Fail "zipalign failed with exit $alignExit"
        }
        $signArgs = @(
            "sign",
            "--ks", $keystore,
            "--ks-pass", "pass:android",
            "--ks-key-alias", "androiddebugkey",
            "--key-pass", "pass:android",
            "--out", $staged,
            $aligned
        )
        $signExit = Invoke-BuildToolProcess -FilePath $apksigner -ArgumentList $signArgs
        if ($signExit -ne 0 -or -not [System.IO.File]::Exists($staged)) {
            Write-Fail "apksigner failed with exit $signExit writing $staged"
        }
        Assert-X86OnlyApk -ApkPath $staged -Label "rnzapp" -RequiredEntries $RnzappRequiredEntries
        $verifyExit = Invoke-BuildToolProcess -FilePath $apksigner -ArgumentList @("verify", $staged)
        if ($verifyExit -ne 0) {
            Write-Fail "apksigner verify failed with exit $verifyExit for $staged"
        }
        Move-TrustedFileReplace -SourcePath $staged -DestinationPath $DestApk
        Write-Ok "Stripped non-x86 ABIs and signed $DestApk using build-tools $($Tools.Version.Name)"
        return (Resolve-Path $DestApk).Path
    }
    finally {
        try { if ([System.IO.File]::Exists($staged)) { [System.IO.File]::Delete($staged) } } catch { }
        try { if ([System.IO.Directory]::Exists($work)) { [System.IO.Directory]::Delete($work, $true) } } catch { }
    }
}

function Assert-InstalledPackage {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        $Package
    )
    $expectedFromLabel = Get-ExpectedPackageName $Label
    $expected = $expectedFromLabel
    if ($Package -and -not [string]::IsNullOrWhiteSpace([string]$Package.packageName)) {
        $expected = [string]$Package.packageName
        if ($expectedFromLabel -and $expected -ne $expectedFromLabel) {
            Write-Fail "$Label APK package '$expected' does not match expected '$expectedFromLabel'."
        }
    }
    if (-not $expected) {
        Write-Fail "Cannot verify installed package: no expected package name for $Label."
    }
    $result = Invoke-BuildAdbExecutable -AdbArgs @("shell", "pm path $expected") -Context "pm path $expected"
    if ($result.Output -notmatch "package:") {
        Write-Fail "$Label package '$expected' is not installed after adb install. pm path: $($result.Output)"
    }
    if ($result.Output -notmatch [regex]::Escape($expected)) {
        Write-Fail "$Label installed package does not match '$expected'. pm path: $($result.Output)"
    }
}

function Install-Apk {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [string[]]$RequiredEntries = @(),
        [string]$BuildToolsDirectory
    )
    Assert-X86OnlyApk -ApkPath $ApkPath -Label $Label -RequiredEntries $RequiredEntries
    $toolsDir = $BuildToolsDirectory
    if (-not $toolsDir) {
        $tools = Find-SdkBuildTools -Optional
        if ($tools) {
            $toolsDir = $tools.Directory
        }
    }
    $package = Get-ApkPackageIdentity -ApkPath $ApkPath -BuildToolsDirectory $toolsDir
    Assert-ExpectedApkPackage -Package $package -Label $Label
    $serial = Get-EmulatorInstallSerial
    Write-Step "adb -s $serial install -r $ApkPath"
    $result = Invoke-BuildAdbExecutable -AdbArgs @("install", "-r", $ApkPath) -Context "install -r $Label"
    if ($result.Output -notmatch "Success") {
        Write-Fail "install -r failed: adb reported exit $($result.ExitCode) without a Success response. Output: $($result.Output)"
    }
    Assert-InstalledPackage -Label $Label -Package $package
    Write-Ok "Installed $ApkPath on $serial (apps not restarted)"
}

function Grant-BuildRnzappStoragePermissions {
    $perms = @(
        "android.permission.READ_EXTERNAL_STORAGE",
        "android.permission.WRITE_EXTERNAL_STORAGE"
    )
    foreach ($perm in $perms) {
        Invoke-BuildAdbExecutable -AdbArgs @("shell", "pm grant com.ttm.rnzapp $perm") -Context "pm grant $perm" | Out-Null
    }
    Invoke-BuildAdbExecutable -AdbArgs @("shell", "appops set com.ttm.rnzapp LEGACY_STORAGE allow") -Context "appops LEGACY_STORAGE" | Out-Null
    $dump = Invoke-BuildAdbExecutable -AdbArgs @("shell", "dumpsys package com.ttm.rnzapp") -Context "dumpsys package rnzapp"
    $readOk = $dump.Output -match "android.permission.READ_EXTERNAL_STORAGE: granted=true"
    $writeOk = $dump.Output -match "android.permission.WRITE_EXTERNAL_STORAGE: granted=true"
    if (-not $readOk -or -not $writeOk) {
        Write-Fail "rnzapp storage not granted. READ granted=$readOk WRITE granted=$writeOk."
    }
    $ops = Invoke-BuildAdbExecutable -AdbArgs @("shell", "appops get com.ttm.rnzapp LEGACY_STORAGE") -Context "appops get LEGACY_STORAGE"
    if ($ops.Output -notmatch "(?i)LEGACY_STORAGE:\s*allow") {
        Write-Fail "rnzapp LEGACY_STORAGE app-op is not allow. Output: $($ops.Output)"
    }
    Write-Ok "rnzapp READ/WRITE_EXTERNAL_STORAGE and LEGACY_STORAGE granted (apps not restarted)"
}

function Invoke-BuildInstallPhase {
    param(
        [string]$ZappApk,
        [string]$RnzappApk
    )
    if ($ZappApk) {
        Install-Apk -ApkPath $ZappApk -Label "zApp"
    }
    if ($RnzappApk) {
        Install-Apk -ApkPath $RnzappApk -Label "rnzapp" -RequiredEntries $RnzappRequiredEntries
        Grant-BuildRnzappStoragePermissions
    }
}

function Get-LockfileBinding {
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [string[]]$RequiredRelativePaths = @(),
        [string[]]$OptionalRelativePaths = @()
    )
    $rows = @()
    foreach ($rel in $RequiredRelativePaths) {
        $unix = ($rel -replace "\\", "/")
        $full = Join-Path $RepoPath ($unix -replace "/", "\")
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
            Write-Fail "Cannot establish provenance: required lockfile/input missing: $full. $(Get-RebuildHint "Inputs")"
        }
        $rows += [ordered]@{
            path   = $unix
            sha256 = Get-Sha256File $full
        }
    }
    foreach ($rel in $OptionalRelativePaths) {
        $unix = ($rel -replace "\\", "/")
        $full = Join-Path $RepoPath ($unix -replace "/", "\")
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $rows += [ordered]@{
                path   = $unix
                sha256 = Get-Sha256File $full
            }
        }
    }
    return @(Get-ObjectArray ($rows | Sort-Object { $_["path"] }))
}

function Get-GitSourceBinding {
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath
    )
    $resolved = Get-NormalizedFullPath $RepoPath
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if (-not $gitCmd) {
        return [ordered]@{
            kind   = "unavailable"
            path   = $resolved
            reason = "git-executable-missing"
        }
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $inside = (& git -C $resolved rev-parse --is-inside-work-tree 2>$null | Out-String).Trim()
    $ErrorActionPreference = $prevEap
    if ($inside -ne "true") {
        return [ordered]@{
            kind   = "unavailable"
            path   = $resolved
            reason = "not-a-git-work-tree"
        }
    }
    $ErrorActionPreference = "Continue"
    $head = (& git -C $resolved rev-parse HEAD 2>$null | Out-String).Trim()
    $headExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($headExit -ne 0 -or $head -notmatch "^[0-9a-f]{40}$") {
        return [ordered]@{
            kind   = "unavailable"
            path   = $resolved
            reason = "git-head-unavailable"
        }
    }
    $toplevel = ((& git -C $resolved rev-parse --show-toplevel).Trim() -replace "/", "\")
    $toplevel = Get-NormalizedFullPath $toplevel
    $remoteLines = @(& git -C $resolved remote -v 2>$null)
    $rawRemotes = [ordered]@{}
    foreach ($line in $remoteLines) {
        if ($line -match "^(\S+)\s+(\S+)\s+\(fetch\)$") {
            $rawRemotes[$Matches[1]] = $Matches[2]
        }
    }
    $remotes = ConvertTo-CredentialFreeRemotes $rawRemotes
    $porcelain = @(& git -C $resolved --no-optional-locks status --porcelain=v1 --untracked-files=all)
    $entries = @()
    foreach ($line in $porcelain) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        $status = $line.Substring(0, [Math]::Min(2, $line.Length))
        $pathPart = $line.Substring([Math]::Min(2, $line.Length)).Trim()
        if ($pathPart -match " -> ") {
            $pathPart = ($pathPart -split " -> ", 2)[1]
        }
        $pathPart = $pathPart.Trim('"')
        $unixPath = ($pathPart -replace "\\", "/")
        $full = Join-Path $resolved ($unixPath -replace "/", "\")
        $objectName = "missing"
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $ErrorActionPreference = "Continue"
            $hashed = (& git -C $resolved hash-object -- $unixPath 2>$null | Out-String).Trim()
            $ErrorActionPreference = $prevEap
            if ($hashed) {
                $objectName = $hashed
            }
        }
        elseif (Test-Path -LiteralPath $full -PathType Container) {
            $objectName = "dir"
        }
        $entries += [ordered]@{
            status     = $status
            path       = $unixPath
            objectName = $objectName
        }
    }
    $entries = @(Get-ObjectArray ($entries | Sort-Object { $_["path"] }, { $_["status"] }))
    $dirtyDigest = Get-Sha256Text (ConvertTo-CanonicalJson $entries)
    return [ordered]@{
        kind         = "git"
        path         = $resolved
        toplevel     = $toplevel
        head         = $head
        remotes      = $remotes
        dirty        = [bool]($entries.Count -gt 0)
        dirtyEntries = $entries
        dirtyDigest  = $dirtyDigest
    }
}

function Get-ZappRecipe {
    return [ordered]@{
        gradleTask   = $ZappTask
        architecture = "x86"
        variant      = "x86Debug"
        signing      = "gradle-debug"
    }
}

function Get-RnzappRecipe {
    param(
        [string]$RepoPath = $RnzappRepo,
        $BuildTools
    )
    $keystore = Join-Path $RepoPath $DebugKeystoreRel
    $keystoreSha = $null
    if (Test-Path -LiteralPath $keystore -PathType Leaf) {
        $keystoreSha = Get-Sha256File $keystore
    }
    $recipe = [ordered]@{
        gradleTask             = $RnzappTask
        architecture           = "x86"
        architecturesProperty  = $RnzappArchProp
        signing                = "androiddebugkey"
        keystoreRelativePath   = ($DebugKeystoreRel -replace "\\", "/")
        keystoreSha256         = $keystoreSha
    }
    if ($BuildTools) {
        $toolsId = Get-BuildToolsProvenanceRecord -Tools $BuildTools
        $recipe["buildToolsVersion"] = $toolsId.version
        $recipe["buildToolsIdentity"] = $toolsId.identity
    }
    return $recipe
}

function Get-ProvenanceSidecarPath([string]$ApkPath) {
    return "$ApkPath.provenance.json"
}

function Get-ProvenanceIdentity($Provenance) {
    $identity = Get-SourceInputIdentity $Provenance
    $artifact = $Provenance.artifact
    $packageName = $null
    if ($artifact.packageName) {
        $packageName = [string]$artifact.packageName
    }
    elseif ($artifact.package -and $artifact.package.packageName) {
        $packageName = [string]$artifact.package.packageName
    }
    $versionCode = $null
    $versionName = $null
    if ($artifact.versionCode) {
        $versionCode = [string]$artifact.versionCode
    }
    elseif ($artifact.package -and $artifact.package.versionCode) {
        $versionCode = [string]$artifact.package.versionCode
    }
    if ($artifact.versionName) {
        $versionName = [string]$artifact.versionName
    }
    elseif ($artifact.package -and $artifact.package.versionName) {
        $versionName = [string]$artifact.package.versionName
    }
    $identity["artifact"] = [ordered]@{
        relativePath    = [string]$artifact.relativePath
        sha256          = ([string]$artifact.sha256).ToLowerInvariant()
        packageName     = [string]$packageName
        versionCode     = [string]$versionCode
        versionName     = [string]$versionName
        nativeAbis      = @(Get-ObjectArray $artifact.nativeAbis)
        requiredEntries = @(Get-ObjectArray $artifact.requiredEntries)
    }
    return $identity
}

function Get-ProvenanceFingerprint($Provenance) {
    $identity = Get-ProvenanceIdentity $Provenance
    return Get-Sha256Text (ConvertTo-CanonicalJson $identity)
}

function Find-ProvenanceMismatchReason($StoredIdentity, $CurrentIdentity) {
    $pairs = @(
        @{ Name = "schemaVersion"; A = $StoredIdentity.schemaVersion; B = $CurrentIdentity.schemaVersion }
        @{ Name = "label"; A = $StoredIdentity.label; B = $CurrentIdentity.label }
        @{ Name = "repository.kind"; A = $StoredIdentity.repository.kind; B = $CurrentIdentity.repository.kind }
        @{ Name = "repository.path"; A = $StoredIdentity.repository.path; B = $CurrentIdentity.repository.path }
        @{ Name = "repository.head"; A = $StoredIdentity.repository.head; B = $CurrentIdentity.repository.head }
        @{ Name = "repository.dirtyDigest"; A = $StoredIdentity.repository.dirtyDigest; B = $CurrentIdentity.repository.dirtyDigest }
        @{ Name = "repository.remotes"; A = $StoredIdentity.repository.remotes; B = $CurrentIdentity.repository.remotes }
        @{ Name = "lockfiles"; A = $StoredIdentity.lockfiles; B = $CurrentIdentity.lockfiles }
        @{ Name = "jdk.home"; A = $StoredIdentity.jdk.home; B = $CurrentIdentity.jdk.home }
        @{ Name = "jdk.version"; A = $StoredIdentity.jdk.version; B = $CurrentIdentity.jdk.version }
        @{ Name = "recipe"; A = $StoredIdentity.recipe; B = $CurrentIdentity.recipe }
        @{ Name = "artifact.relativePath"; A = $StoredIdentity.artifact.relativePath; B = $CurrentIdentity.artifact.relativePath }
        @{ Name = "artifact.sha256"; A = $StoredIdentity.artifact.sha256; B = $CurrentIdentity.artifact.sha256 }
        @{ Name = "artifact.packageName"; A = $StoredIdentity.artifact.packageName; B = $CurrentIdentity.artifact.packageName }
        @{ Name = "artifact.versionCode"; A = $StoredIdentity.artifact.versionCode; B = $CurrentIdentity.artifact.versionCode }
        @{ Name = "artifact.versionName"; A = $StoredIdentity.artifact.versionName; B = $CurrentIdentity.artifact.versionName }
        @{ Name = "artifact.nativeAbis"; A = $StoredIdentity.artifact.nativeAbis; B = $CurrentIdentity.artifact.nativeAbis }
        @{ Name = "artifact.requiredEntries"; A = $StoredIdentity.artifact.requiredEntries; B = $CurrentIdentity.artifact.requiredEntries }
    )
    foreach ($pair in $pairs) {
        $left = ConvertTo-CanonicalJson (ConvertTo-CanonicalObject $pair.A)
        $right = ConvertTo-CanonicalJson (ConvertTo-CanonicalObject $pair.B)
        if ($left -ne $right) {
            return $pair.Name
        }
    }
    return "identity"
}

function Test-ArtifactProvenanceMatch {
    param(
        [Parameter(Mandatory = $true)]$Stored,
        [Parameter(Mandatory = $true)]$Current
    )
    $storedIdentity = Get-ProvenanceIdentity $Stored
    $currentIdentity = Get-ProvenanceIdentity $Current
    $storedJson = ConvertTo-CanonicalJson $storedIdentity
    $currentJson = ConvertTo-CanonicalJson $currentIdentity
    if ($storedJson -eq $currentJson) {
        return [pscustomobject]@{
            Match    = $true
            Reason   = $null
            Expected = $storedJson
            Actual   = $currentJson
        }
    }
    return [pscustomobject]@{
        Match    = $false
        Reason   = (Find-ProvenanceMismatchReason $storedIdentity $currentIdentity)
        Expected = $storedJson
        Actual   = $currentJson
    }
}

function Get-SourceInputToolIdentity {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string]$JdkVersion
    )
    $resolvedRepo = Get-NormalizedFullPath $RepoPath
    return [ordered]@{
        schemaVersion = $ProvenanceSchemaVersion
        label         = $Label
        repository    = (Get-GitSourceBinding -RepoPath $resolvedRepo)
        lockfiles     = (Get-LockfileBinding -RepoPath $resolvedRepo -RequiredRelativePaths $RequiredLockfiles -OptionalRelativePaths $OptionalLockfiles)
        jdk           = [ordered]@{
            home    = Get-NormalizedFullPath $JdkHome
            version = (Get-JdkVersionToken -JdkHome $JdkHome -JdkVersion $JdkVersion)
        }
        recipe        = $Recipe
    }
}

function Get-SourceInputIdentity($Value) {
    $repo = $Value.repository
    $jdk = $Value.jdk
    $lockfiles = @()
    foreach ($row in (Get-ObjectArray $Value.lockfiles)) {
        $lockfiles += [ordered]@{
            path   = [string]$row.path
            sha256 = ([string]$row.sha256).ToLowerInvariant()
        }
    }
    $dirtyEntries = @()
    foreach ($row in (Get-ObjectArray $repo.dirtyEntries)) {
        $dirtyEntries += [ordered]@{
            status     = [string]$row.status
            path       = [string]$row.path
            objectName = [string]$row.objectName
        }
    }
    $recipe = [ordered]@{}
    if ($Value.recipe) {
        if ($Value.recipe -is [System.Collections.IDictionary]) {
            foreach ($key in @($Value.recipe.Keys | Sort-Object { "$_" })) {
                $recipe["$key"] = $Value.recipe[$key]
            }
        }
        else {
            foreach ($prop in @($Value.recipe.PSObject.Properties | Where-Object { $_.MemberType -eq "NoteProperty" } | Sort-Object Name)) {
                $recipe[$prop.Name] = $prop.Value
            }
        }
    }
    return [ordered]@{
        schemaVersion = [int64]$Value.schemaVersion
        label         = [string]$Value.label
        repository    = [ordered]@{
            kind         = [string]$repo.kind
            path         = [string]$repo.path
            toplevel     = [string]$repo.toplevel
            head         = [string]$repo.head
            remotes      = (ConvertTo-CredentialFreeRemotes $repo.remotes)
            dirty        = [bool]$repo.dirty
            dirtyEntries = @(Get-ObjectArray $dirtyEntries)
            dirtyDigest  = [string]$repo.dirtyDigest
            reason       = [string]$repo.reason
        }
        lockfiles     = @(Get-ObjectArray $lockfiles)
        jdk           = [ordered]@{
            home    = [string]$jdk.home
            version = [string]$jdk.version
        }
        recipe        = $recipe
    }
}

function Test-SourceInputIdentityMatch {
    param(
        [Parameter(Mandatory = $true)]$Before,
        [Parameter(Mandatory = $true)]$After
    )
    $left = ConvertTo-CanonicalJson (Get-SourceInputIdentity $Before)
    $right = ConvertTo-CanonicalJson (Get-SourceInputIdentity $After)
    if ($left -eq $right) {
        return [pscustomobject]@{
            Match  = $true
            Reason = $null
        }
    }
    return [pscustomobject]@{
        Match  = $false
        Reason = "source-input-tool-identity"
    }
}

function Confirm-UnchangedSourceIdentity {
    param(
        [Parameter(Mandatory = $true)]$Before,
        [Parameter(Mandatory = $true)]$After,
        [Parameter(Mandatory = $true)][string]$Label
    )
    $result = Test-SourceInputIdentityMatch -Before $Before -After $After
    if (-not $result.Match) {
        Write-Fail "$Label source/input/tool identity changed during the build. Sidecar was not written or updated. $(Get-RebuildHint $Label)"
    }
}

function New-ArtifactProvenance {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath,
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string[]]$RequiredEntries = @(),
        [string]$JdkVersion,
        $Package,
        [string]$BuildToolsDirectory,
        $SourceIdentity
    )
    if ($SourceIdentity) {
        $binding = $SourceIdentity.repository
        $lockfiles = $SourceIdentity.lockfiles
        $jdkHomeToken = [string]$SourceIdentity.jdk.home
        $jdkToken = [string]$SourceIdentity.jdk.version
        if ($SourceIdentity.recipe) {
            $Recipe = $SourceIdentity.recipe
        }
    }
    else {
        $resolvedRepo = Get-NormalizedFullPath $RepoPath
        $binding = Get-GitSourceBinding -RepoPath $resolvedRepo
        $lockfiles = Get-LockfileBinding -RepoPath $resolvedRepo -RequiredRelativePaths $RequiredLockfiles -OptionalRelativePaths $OptionalLockfiles
        $jdkHomeToken = Get-NormalizedFullPath $JdkHome
        $jdkToken = Get-JdkVersionToken -JdkHome $JdkHome -JdkVersion $JdkVersion
    }
    $validation = Get-ApkValidationRecord -ApkPath $ApkPath -RequiredEntries $RequiredEntries
    if ($null -eq $Package) {
        $toolsDir = $BuildToolsDirectory
        if (-not $toolsDir) {
            $tools = Find-SdkBuildTools -Optional
            if ($tools) {
                $toolsDir = $tools.Directory
            }
        }
        $Package = Get-ApkPackageIdentity -ApkPath $ApkPath -BuildToolsDirectory $toolsDir
    }
    Assert-ExpectedApkPackage -Package $Package -Label $Label
    $packageName = $null
    $versionCode = $null
    $versionName = $null
    if ($Package) {
        $packageName = $Package.packageName
        $versionCode = $Package.versionCode
        $versionName = $Package.versionName
    }
    $raw = [ordered]@{
        schemaVersion = $ProvenanceSchemaVersion
        label         = $Label
        repository    = $binding
        lockfiles     = $lockfiles
        jdk           = [ordered]@{
            home    = $jdkHomeToken
            version = $jdkToken
        }
        recipe        = $Recipe
        artifact      = [ordered]@{
            relativePath    = ($ArtifactRelativePath -replace "\\", "/")
            sha256          = Get-Sha256File $ApkPath
            packageName     = $packageName
            versionCode     = $versionCode
            versionName     = $versionName
            nativeAbis      = $validation.nativeAbis
            requiredEntries = $validation.requiredEntries
        }
    }
    $identity = Get-ProvenanceIdentity $raw
    $raw["fingerprint"] = Get-Sha256Text (ConvertTo-CanonicalJson $identity)
    return $raw
}

function Write-ArtifactProvenanceSidecar {
    param(
        [Parameter(Mandatory = $true)]$Provenance,
        [Parameter(Mandatory = $true)][string]$SidecarPath
    )
    $identity = Get-ProvenanceIdentity $Provenance
    $toWrite = [ordered]@{
        schemaVersion = $identity.schemaVersion
        fingerprint   = Get-Sha256Text (ConvertTo-CanonicalJson $identity)
        label         = $identity.label
        repository    = $identity.repository
        lockfiles     = $identity.lockfiles
        jdk           = $identity.jdk
        recipe        = $identity.recipe
        artifact      = $identity.artifact
    }
    $json = ConvertTo-CanonicalJson $toWrite
    $dir = Split-Path -Parent $SidecarPath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir | Out-Null
    }
    $tmp = Join-Path $dir (".{0}.provenance.tmp" -f [guid]::NewGuid().ToString("N"))
    try {
        $utf8 = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($tmp, ($json + "`n"), $utf8)
        Move-TrustedFileReplace -SourcePath $tmp -DestinationPath $SidecarPath
        Write-Ok "Wrote provenance sidecar $SidecarPath"
        return $SidecarPath
    }
    finally {
        if ([System.IO.File]::Exists($tmp)) {
            try { [System.IO.File]::Delete($tmp) } catch { }
        }
    }
}

function Read-ArtifactProvenanceSidecar([string]$SidecarPath) {
    $raw = [System.IO.File]::ReadAllText($SidecarPath)
    return ($raw | ConvertFrom-Json)
}

function New-ReusableEncodedApkResult {
    param(
        [Parameter(Mandatory = $true)][bool]$Reusable,
        [string]$Path,
        [string]$Reason,
        [string]$Message
    )
    return [pscustomobject]@{
        Reusable = $Reusable
        Path     = $Path
        Reason   = $Reason
        Message  = $Message
    }
}

function Test-ReusableEncodedApk {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string[]]$RequiredEntries = @(),
        [string]$JdkVersion,
        $Package,
        [string]$BuildToolsDirectory
    )
    $apk = Join-Path $RepoPath ($ArtifactRelativePath -replace "/", "\")
    if (-not (Test-Path -LiteralPath $apk -PathType Leaf)) {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "missing-artifact" -Message "$Label artifact missing at encoded path: $apk. $(Get-RebuildHint $Label)"
    }
    $apk = (Resolve-Path -LiteralPath $apk).Path
    $sidecar = Get-ProvenanceSidecarPath $apk
    if (-not (Test-Path -LiteralPath $sidecar -PathType Leaf)) {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "missing-sidecar" -Message "$Label provenance sidecar missing: $sidecar. $(Get-RebuildHint $Label)"
    }
    try {
        $stored = Read-ArtifactProvenanceSidecar $sidecar
    }
    catch {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "malformed-sidecar" -Message "$Label provenance sidecar is malformed: $sidecar. $($_.Exception.Message) $(Get-RebuildHint $Label)"
    }
    if ($null -eq $stored -or [int]$stored.schemaVersion -ne $ProvenanceSchemaVersion) {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "unsupported-schema" -Message "$Label provenance sidecar schema is unsupported or missing (expected $ProvenanceSchemaVersion): $sidecar. $(Get-RebuildHint $Label)"
    }
    if (-not $stored.repository -or [string]$stored.repository.kind -ne "git") {
        $reason = "git-binding-missing"
        if ($stored.repository.reason) {
            $reason = [string]$stored.repository.reason
        }
        return New-ReusableEncodedApkResult -Reusable $false -Reason "not-git-bound" -Message "$Label provenance is not git-bound ($reason): $sidecar. Reuse requires HEAD and a deterministic dirty tree. $(Get-RebuildHint $Label)"
    }
    try {
        Assert-X86OnlyApk -ApkPath $apk -Label $Label -RequiredEntries $RequiredEntries
        $current = New-ArtifactProvenance -Label $Label -RepoPath $RepoPath -ArtifactRelativePath $ArtifactRelativePath -ApkPath $apk -JdkHome $JdkHome -Recipe $Recipe -RequiredLockfiles $RequiredLockfiles -OptionalLockfiles $OptionalLockfiles -RequiredEntries $RequiredEntries -JdkVersion $JdkVersion -Package $Package -BuildToolsDirectory $BuildToolsDirectory
        Assert-ExpectedApkPackage -Package @{ packageName = $current.artifact.packageName } -Label $Label
    }
    catch {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "validation" -Message $_.Exception.Message
    }
    if ([string]$current.repository.kind -ne "git") {
        return New-ReusableEncodedApkResult -Reusable $false -Reason "current-not-git-bound" -Message "$Label current inputs are not git-bound ($($current.repository.reason)). Cannot reuse $apk. $(Get-RebuildHint $Label)"
    }
    $result = Test-ArtifactProvenanceMatch -Stored $stored -Current $current
    if (-not $result.Match) {
        $message = @"
$Label provenance mismatch ($($result.Reason)). Sidecar: $sidecar
Expected: $($result.Expected)
Actual: $($result.Actual)
$(Get-RebuildHint $Label)
"@
        return New-ReusableEncodedApkResult -Reusable $false -Reason $result.Reason -Message $message
    }
    return New-ReusableEncodedApkResult -Reusable $true -Path $apk
}

function Assert-ReusableEncodedApk {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string[]]$RequiredEntries = @(),
        [string]$JdkVersion,
        $Package,
        [string]$BuildToolsDirectory
    )
    $result = Test-ReusableEncodedApk -Label $Label -RepoPath $RepoPath -ArtifactRelativePath $ArtifactRelativePath -JdkHome $JdkHome -Recipe $Recipe -RequiredLockfiles $RequiredLockfiles -OptionalLockfiles $OptionalLockfiles -RequiredEntries $RequiredEntries -JdkVersion $JdkVersion -Package $Package -BuildToolsDirectory $BuildToolsDirectory
    if (-not $result.Reusable) {
        Write-Fail $result.Message
    }
    Write-Ok "$Label provenance matches; reusing $($result.Path)"
    return $result.Path
}

function Get-EnsuredEncodedApk {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [Parameter(Mandatory = $true)][scriptblock]$Build,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string[]]$RequiredEntries = @(),
        [string]$JdkVersion,
        $Package,
        [string]$BuildToolsDirectory
    )
    $result = Test-ReusableEncodedApk -Label $Label -RepoPath $RepoPath -ArtifactRelativePath $ArtifactRelativePath -JdkHome $JdkHome -Recipe $Recipe -RequiredLockfiles $RequiredLockfiles -OptionalLockfiles $OptionalLockfiles -RequiredEntries $RequiredEntries -JdkVersion $JdkVersion -Package $Package -BuildToolsDirectory $BuildToolsDirectory
    if ($result.Reusable) {
        Write-Ok "$Label provenance matches; reusing $($result.Path)"
        return $result.Path
    }
    switch ($result.Reason) {
        "missing-artifact" { Write-Step "$Label encoded APK is missing; building." }
        "missing-sidecar" { Write-Step "$Label provenance sidecar is missing; building." }
        default { Write-Step "$Label encoded APK is not reusable ($($result.Reason)); building." }
    }
    return & $Build
}

function Invoke-EnsureX86Apks {
    param(
        [string]$ZappJdkVersion,
        [string]$RnzappJdkVersion,
        $ZappPackage,
        $RnzappPackage
    )
    $needZapp = $Target -in @("Both", "Zapp")
    $needRnzapp = $Target -in @("Both", "Rnzapp")
    $zappApk = $null
    $rnzappApk = $null

    if ($needZapp) {
        $zappApk = Get-EnsuredEncodedApk -Label "zApp" -RepoPath $FrontendRepo -ArtifactRelativePath $ZappApkRel -JdkHome $Jdk11 -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -JdkVersion $ZappJdkVersion -Package $ZappPackage -Build {
            if ($script:BuildZappRunner) {
                return [string](& $script:BuildZappRunner)
            }
            return Build-Zapp
        }
    }
    if ($needRnzapp) {
        $rnTools = Find-SdkBuildTools -Optional
        $rnRecipe = Get-RnzappRecipe -RepoPath $RnzappRepo -BuildTools $rnTools
        $rnToolsDir = $null
        if ($rnTools) {
            $rnToolsDir = $rnTools.Directory
        }
        $rnzappApk = Get-EnsuredEncodedApk -Label "rnzapp" -RepoPath $RnzappRepo -ArtifactRelativePath $RnzappApkRel -JdkHome $Jdk17 -Recipe $rnRecipe -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -JdkVersion $RnzappJdkVersion -Package $RnzappPackage -BuildToolsDirectory $rnToolsDir -Build {
            if ($script:BuildRnzappRunner) {
                return [string](& $script:BuildRnzappRunner)
            }
            return Build-Rnzapp
        }
    }

    return [pscustomobject]@{
        zappApk   = $zappApk
        rnzappApk = $rnzappApk
    }
}

function Save-BuiltArtifactProvenance {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string]$ArtifactRelativePath,
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$JdkHome,
        [Parameter(Mandatory = $true)]$Recipe,
        [string[]]$RequiredLockfiles = @(),
        [string[]]$OptionalLockfiles = @(),
        [string[]]$RequiredEntries = @(),
        [string]$JdkVersion,
        $Package,
        [string]$BuildToolsDirectory,
        $PreSourceIdentity
    )
    $sidecar = Get-ProvenanceSidecarPath $ApkPath
    $post = Get-SourceInputToolIdentity -Label $Label -RepoPath $RepoPath -JdkHome $JdkHome -Recipe $Recipe -RequiredLockfiles $RequiredLockfiles -OptionalLockfiles $OptionalLockfiles -JdkVersion $JdkVersion
    if ($PreSourceIdentity) {
        Confirm-UnchangedSourceIdentity -Before $PreSourceIdentity -After $post -Label $Label
        $source = $PreSourceIdentity
    }
    else {
        $source = $post
    }
    if ($null -eq $Package) {
        $Package = Get-ApkPackageIdentity -ApkPath $ApkPath -BuildToolsDirectory $BuildToolsDirectory
    }
    Assert-ExpectedApkPackage -Package $Package -Label $Label
    $provenance = New-ArtifactProvenance -Label $Label -RepoPath $RepoPath -ArtifactRelativePath $ArtifactRelativePath -ApkPath $ApkPath -JdkHome $JdkHome -Recipe $Recipe -RequiredLockfiles $RequiredLockfiles -OptionalLockfiles $OptionalLockfiles -RequiredEntries $RequiredEntries -JdkVersion $JdkVersion -Package $Package -BuildToolsDirectory $BuildToolsDirectory -SourceIdentity $source
    if ([string]$provenance.repository.kind -ne "git") {
        Write-Step "$Label built without git-bound provenance ($($provenance.repository.reason)); -SkipBuild will refuse reuse."
    }
    Write-ArtifactProvenanceSidecar -Provenance $provenance -SidecarPath $sidecar | Out-Null
}

function Build-Zapp {
    if (-not (Test-Path (Join-Path $FrontendRepo "gradlew.bat"))) {
        Write-Fail "FrontendRepo missing gradlew.bat: $FrontendRepo"
    }
    Test-JdkMajor $Jdk11 11
    $recipe = Get-ZappRecipe
    $pre = Get-SourceInputToolIdentity -Label "zApp" -RepoPath $FrontendRepo -JdkHome $Jdk11 -Recipe $recipe -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles
    $gradlew = Join-Path $FrontendRepo "gradlew.bat"
    Invoke-WithJavaHome -JdkHome $Jdk11 -WorkingDirectory $FrontendRepo -FilePath $gradlew -ArgumentList @($ZappTask, "--no-daemon")
    $apk = Join-Path $FrontendRepo $ZappApkRel
    if (-not (Test-Path $apk)) {
        Write-Fail "zApp artifact missing after $ZappTask : $apk"
    }
    $resolved = (Resolve-Path $apk).Path
    Assert-ZappX86Native $resolved
    Save-BuiltArtifactProvenance -Label "zApp" -RepoPath $FrontendRepo -ArtifactRelativePath $ZappApkRel -ApkPath $resolved -JdkHome $Jdk11 -Recipe $recipe -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles -PreSourceIdentity $pre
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
    $tools = Find-SdkBuildTools
    $recipe = Get-RnzappRecipe -RepoPath $RnzappRepo -BuildTools $tools
    $pre = Get-SourceInputToolIdentity -Label "rnzapp" -RepoPath $RnzappRepo -JdkHome $Jdk17 -Recipe $recipe -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles
    $nodeModules = Join-Path $RnzappRepo "node_modules"
    if (-not $SkipNpmCi) {
        Invoke-RnzappNpmCi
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
    $resolved = Convert-ApkToX86Only -SourceApk (Resolve-Path $fat).Path -DestApk $x86 -Tools $tools
    Assert-RnzappX86Native $resolved
    $postTools = Find-SdkBuildTools -Refresh
    $postRecipe = Get-RnzappRecipe -RepoPath $RnzappRepo -BuildTools $postTools
    Save-BuiltArtifactProvenance -Label "rnzapp" -RepoPath $RnzappRepo -ArtifactRelativePath $RnzappApkRel -ApkPath $resolved -JdkHome $Jdk17 -Recipe $postRecipe -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -BuildToolsDirectory $postTools.Directory -PreSourceIdentity $pre
    Write-Ok "rnzapp x86 release (debug keystore): $resolved"
    return $resolved
}

function Get-X86ApkBuildLockPairs {
    $pairs = @()
    if ($Target -in @("Both", "Zapp")) {
        $pairs += [pscustomobject]@{ Repo = $FrontendRepo; Rel = $ZappApkRel; Label = "zApp" }
    }
    if ($Target -in @("Both", "Rnzapp")) {
        $pairs += [pscustomobject]@{ Repo = $RnzappRepo; Rel = $RnzappApkRel; Label = "rnzapp" }
    }
    return @(Get-ObjectArray $pairs)
}

function Invoke-BuildZioskX86ApksMain {
    $buildZapp = $Target -in @("Both", "Zapp")
    $buildRnzapp = $Target -in @("Both", "Rnzapp")
    $zappApk = $null
    $rnzappApk = $null
    $script:X86ApkBuildLocks = @()
    try {
        $script:X86ApkBuildLocks = Acquire-X86ApkBuildLocks -Pairs (Get-X86ApkBuildLockPairs)

        if ($EnsureApks) {
            $ensured = Invoke-EnsureX86Apks
            $zappApk = $ensured.zappApk
            $rnzappApk = $ensured.rnzappApk
        }
        elseif ($SkipBuild) {
            if ($buildZapp) {
                $zappApk = Assert-ReusableEncodedApk -Label "zApp" -RepoPath $FrontendRepo -ArtifactRelativePath $ZappApkRel -JdkHome $Jdk11 -Recipe (Get-ZappRecipe) -RequiredLockfiles $ZappRequiredLockfiles -OptionalLockfiles $ZappOptionalLockfiles
            }
            if ($buildRnzapp) {
                $rnTools = Find-SdkBuildTools -Optional
                $rnRecipe = Get-RnzappRecipe -RepoPath $RnzappRepo -BuildTools $rnTools
                $rnToolsDir = $null
                if ($rnTools) {
                    $rnToolsDir = $rnTools.Directory
                }
                $rnzappApk = Assert-ReusableEncodedApk -Label "rnzapp" -RepoPath $RnzappRepo -ArtifactRelativePath $RnzappApkRel -JdkHome $Jdk17 -Recipe $rnRecipe -RequiredLockfiles $RnzappRequiredLockfiles -OptionalLockfiles $RnzappOptionalLockfiles -RequiredEntries $RnzappRequiredEntries -BuildToolsDirectory $rnToolsDir
            }
        }
        else {
            if ($buildZapp) { $zappApk = Build-Zapp }
            if ($buildRnzapp) { $rnzappApk = Build-Rnzapp }
        }

        if ($zappApk) { Assert-ZappX86Native $zappApk }
        if ($rnzappApk) { Assert-RnzappX86Native $rnzappApk }

        if ($Install) {
            Invoke-BuildInstallPhase -ZappApk $zappApk -RnzappApk $rnzappApk
            Write-Host "REMINDER: Do not force-stop apps. Ask the user before restarting zapp so DUI re-enumerates com.ttm.rnzapp (static RNMapping)." -ForegroundColor Magenta
            Write-Host "REMINDER: After install, rnzapp needs an approved restart so it re-reads /sdcard/ziosk with storage granted." -ForegroundColor Magenta
        }

        if ($zappApk) { Write-Output "ZAPP_APK=$zappApk" }
        if ($rnzappApk) { Write-Output "RNZAPP_APK=$rnzappApk" }
        Write-Ok "Build complete (Target=$Target Install=$Install EnsureApks=$EnsureApks SkipBuild=$SkipBuild)."
    }
    finally {
        Release-X86ApkBuildLocks -Locks $script:X86ApkBuildLocks
        $script:X86ApkBuildLocks = @()
    }
}

if (-not $script:BuildZioskX86ApksSkipMain) {
    Invoke-BuildZioskX86ApksMain
}
