<#
.SYNOPSIS
    Lightweight PowerShell test runner for ziosk-emulator contracts.

.DESCRIPTION
    Discovers every sibling *.Tests.ps1 file (sorted by name) and aggregates
    results. Suites that register cases with Add-EmulatorTest run in-process.
    Standalone suites run in child PowerShell processes because they call exit.
    This script is never invoked recursively. No Pester or PSScriptAnalyzer.
    Does not call adb or stop com.ttm.zapp / com.ttm.rnzapp.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$script:TestsRoot = $PSScriptRoot
$script:PluginRoot = Split-Path -Parent $PSScriptRoot
$script:EmulatorTests = New-Object System.Collections.Generic.List[object]
$script:CurrentSuiteName = $null
$script:Passed = 0
$script:Failed = 0
$script:SuiteResults = New-Object System.Collections.Generic.List[object]

. (Join-Path $script:TestsRoot "Helpers.ps1")

function Add-SuiteResult {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)][bool]$Ok,
        [int]$Passed = 0,
        [int]$Failed = 0,
        [object]$ExitCode = $null,
        [string]$Detail = ""
    )
    $script:SuiteResults.Add([pscustomobject]@{
            Name     = $Name
            Kind     = $Kind
            Ok       = $Ok
            Passed   = $Passed
            Failed   = $Failed
            ExitCode = $ExitCode
            Detail   = $Detail
        }) | Out-Null
}

$testFiles = @(Get-ZioskEmulatorTestSuiteFiles -TestsRoot $script:TestsRoot)
if ($testFiles.Count -eq 0) {
    Write-Host "No *.Tests.ps1 files under $script:TestsRoot" -ForegroundColor Red
    exit 1
}

$registrationFiles = @()
$standaloneFiles = @()
foreach ($file in $testFiles) {
    if (Test-ZioskEmulatorRegistrationSuite -Path $file.FullName) {
        $registrationFiles += $file
    }
    else {
        $standaloneFiles += $file
    }
}

foreach ($file in $registrationFiles) {
    $script:CurrentSuiteName = $file.Name
    . $file.FullName
}
$script:CurrentSuiteName = $null

foreach ($file in $registrationFiles) {
    $suiteTests = @($script:EmulatorTests | Where-Object { $_.Suite -eq $file.Name })
    $suitePassed = 0
    $suiteFailed = 0
    Write-Host "SUITE $($file.Name) registration"
    if ($suiteTests.Count -eq 0) {
        $script:Failed++
        Write-Host "  FAIL no tests registered" -ForegroundColor Red
        Add-SuiteResult -Name $file.Name -Kind "registration" -Ok $false -Detail "no tests registered"
        continue
    }
    foreach ($test in $suiteTests) {
        Write-Host "TEST $($test.Name)"
        try {
            & $test.Body
            $suitePassed++
            $script:Passed++
            Write-Host "  PASS" -ForegroundColor Green
        }
        catch {
            $suiteFailed++
            $script:Failed++
            Write-Host "  FAIL $($_.Exception.Message)" -ForegroundColor Red
        }
    }
    $ok = ($suiteFailed -eq 0)
    $status = $(if ($ok) { "PASS" } else { "FAIL" })
    $color = $(if ($ok) { "Green" } else { "Red" })
    Write-Host "SUITE $($file.Name) $status Passed=$suitePassed Failed=$suiteFailed" -ForegroundColor $color
    Add-SuiteResult -Name $file.Name -Kind "registration" -Ok $ok -Passed $suitePassed -Failed $suiteFailed
}

foreach ($file in $standaloneFiles) {
    Write-Host "SUITE $($file.Name) standalone"
    $run = Invoke-ZioskEmulatorStandaloneSuite -Path $file.FullName
    if ($run.Output.Trim()) {
        Write-Host $run.Output.TrimEnd()
    }
    $ok = ($run.ExitCode -eq 0)
    if ($ok) {
        $script:Passed++
    }
    else {
        $script:Failed++
    }
    $status = $(if ($ok) { "PASS" } else { "FAIL" })
    $color = $(if ($ok) { "Green" } else { "Red" })
    Write-Host "SUITE $($file.Name) $status Exit=$($run.ExitCode)" -ForegroundColor $color
    Add-SuiteResult -Name $file.Name -Kind "standalone" -Ok $ok -ExitCode $run.ExitCode
}

$suitesFailed = @($script:SuiteResults | Where-Object { -not $_.Ok }).Count
$suitesPassed = @($script:SuiteResults | Where-Object { $_.Ok }).Count

Write-Host ""
Write-Host "SuitesPassed=$suitesPassed SuitesFailed=$suitesFailed SuitesTotal=$($script:SuiteResults.Count)"
Write-Host "CasesPassed=$script:Passed CasesFailed=$script:Failed"
if ($suitesFailed -gt 0 -or $script:Failed -gt 0) {
    exit 1
}
exit 0
