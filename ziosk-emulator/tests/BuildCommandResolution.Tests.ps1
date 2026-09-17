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

function Remove-LiteralDirectory([string]$Path) {
    if ([System.IO.Directory]::Exists($Path)) {
        [System.IO.Directory]::Delete($Path, $true)
    }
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

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
