<#
.SYNOPSIS
    Packaged-install health check for the ziosk-emulator Marketplace plugin.

.DESCRIPTION
    Resolves the plugin root, verifies .cursor-plugin/plugin.json names
    ziosk-emulator, verifies required skills/scripts, and parser-checks
    every packaged .ps1/.psm1 under scripts. Default start path is this
    script, so a copied scripts folder without the plugin manifest fails
    closed. -SkillPath and -FromPath must be rooted absolute paths.

    Does not call adb, start the emulator, or stop com.ttm.zapp / com.ttm.rnzapp.

.PARAMETER SkillPath
    Rooted absolute SKILL.md path Cursor provided when loading a skill.
    Relative values are rejected. Walks parents after lexical normalization.

.PARAMETER PluginRoot
    Explicit plugin root to validate. Skips the ancestor walk. May be relative
    for CLI convenience and is lexically normalized.

.PARAMETER FromPath
    Rooted absolute file or directory to walk from. Relative values are
    rejected. Defaults to this script when no other locator is passed.
#>
[CmdletBinding()]
param(
    [string]$SkillPath,
    [string]$PluginRoot,
    [string]$FromPath
)

$ErrorActionPreference = "Stop"

$fallbackGuidance = @"
ziosk-emulator is not installed as a complete Marketplace plugin (standalone skill copies contain only SKILL.md and have no scripts).
Do not run .\scripts from the current directory, and do not invent a plugin root or environment variable.
Reinstall ziosk-emulator from Customize -> Plugins -> frontend-plugin-marketplace (or Add Plugins from Folder on the cloned marketplace repo, then install ziosk-emulator).
After install, .cursor-plugin\plugin.json must have name ziosk-emulator and scripts\Start-ZioskTestEnv.ps1 must sit in that same plugin root. Reload the skill and retry.
"@

$modulePath = Join-Path $PSScriptRoot "ZioskEmulator.Install.psm1"
if (-not (Test-Path -LiteralPath $modulePath)) {
    Write-Host "[Test-ZioskEmulatorInstall] FAIL: missing $modulePath" -ForegroundColor Red
    Write-Host $fallbackGuidance
    exit 1
}

Import-Module -Name $modulePath -Force

if (-not $SkillPath -and -not $PluginRoot -and -not $FromPath) {
    $FromPath = $PSScriptRoot
}

$result = Test-ZioskEmulatorPackaging -SkillPath $SkillPath -FromPath $FromPath -PluginRoot $PluginRoot

if ($result.PluginRoot) {
    Write-Host "[Test-ZioskEmulatorInstall] plugin root: $($result.PluginRoot)"
}
if ($result.PluginName) {
    Write-Host "[Test-ZioskEmulatorInstall] plugin.json name=$($result.PluginName) version=$($result.PluginVersion)"
}

foreach ($relative in $result.CheckedFiles) {
    if ($result.MissingFiles -contains $relative) {
        Write-Host "[Test-ZioskEmulatorInstall] MISSING $relative" -ForegroundColor Red
    }
    else {
        Write-Host "[Test-ZioskEmulatorInstall] OK $relative" -ForegroundColor Green
    }
}

foreach ($item in $result.Errors) {
    Write-Host "[Test-ZioskEmulatorInstall] FAIL: $item" -ForegroundColor Red
}

if ($result.Ok) {
    Write-Host "[Test-ZioskEmulatorInstall] OK: packaged install contract passed." -ForegroundColor Green
    exit 0
}

if ($result.Guidance) {
    Write-Host $result.Guidance
}
else {
    Write-Host $fallbackGuidance
}
exit 1
