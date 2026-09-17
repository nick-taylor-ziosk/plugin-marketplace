$script:InstallModulePath = Join-Path $script:PluginRoot "scripts\ZioskEmulator.Install.psm1"
Import-Module -Name $script:InstallModulePath -Force

. (Join-Path $script:TestsRoot "support\TestDoubles.ps1")

function Add-EmulatorTest {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Body
    )
    $suite = $script:CurrentSuiteName
    if (-not $suite -and $MyInvocation.ScriptName) {
        $suite = Split-Path -Leaf $MyInvocation.ScriptName
    }
    $script:EmulatorTests.Add([pscustomobject]@{
            Name  = $Name
            Body  = $Body
            Suite = $suite
        }) | Out-Null
}

function Assert-True {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if (-not $Condition) {
        throw $Message
    }
}

function Assert-False {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if ($Condition) {
        throw $Message
    }
}

function Assert-Equal {
    param(
        $Expected,
        $Actual,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if (-not [object]::Equals($Expected, $Actual)) {
        throw "$Message Expected='$Expected' Actual='$Actual'"
    }
}

function Assert-SamePath {
    param(
        [string]$Expected,
        [string]$Actual,
        [Parameter(Mandatory = $true)][string]$Message
    )
    $left = [System.IO.Path]::GetFullPath($Expected).TrimEnd('\')
    $right = [System.IO.Path]::GetFullPath($Actual).TrimEnd('\')
    if (-not [string]::Equals($left, $right, [StringComparison]::OrdinalIgnoreCase)) {
        throw "$Message Expected='$left' Actual='$right'"
    }
}

function Assert-Match {
    param(
        [string]$Text,
        [string]$Pattern,
        [Parameter(Mandatory = $true)][string]$Message
    )
    if ($Text -notmatch $Pattern) {
        throw "$Message Pattern='$Pattern'"
    }
}

function Assert-Throws {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Body,
        [string]$Pattern,
        [Parameter(Mandatory = $true)][string]$Message
    )
    $threw = $false
    $errorText = ""
    try {
        & $Body
    }
    catch {
        $threw = $true
        $errorText = $_.Exception.Message
    }
    if (-not $threw) {
        throw $Message
    }
    if ($Pattern -and $errorText -notmatch $Pattern) {
        throw "$Message Thrown='$errorText' Pattern='$Pattern'"
    }
}

function Get-PluginFile {
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    $parts = $RelativePath -split '[\\/]' | Where-Object { $_ }
    $path = $script:PluginRoot
    foreach ($part in $parts) {
        $path = Join-Path $path $part
    }
    return $path
}

function Get-PowerShellFileAst {
    param([Parameter(Mandatory = $true)][string]$Path)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return [pscustomobject]@{
        Path   = $Path
        Ast    = $ast
        Tokens = $tokens
        Errors = @($errors)
    }
}

function Get-ScriptStringAsts {
    param($FileAst)
    return @($FileAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
            }, $true))
}

function Get-ScriptCommandAsts {
    param($FileAst)
    return @($FileAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst]
            }, $true))
}

function Test-AstInsideFunction {
    param(
        $Node,
        $FunctionAst
    )
    if (-not $FunctionAst -or -not $FunctionAst.Body) {
        return $false
    }
    return (
        $Node.Extent.StartOffset -ge $FunctionAst.Body.Extent.StartOffset -and
        $Node.Extent.EndOffset -le $FunctionAst.Body.Extent.EndOffset
    )
}

function New-TempPluginFixture {
    param(
        [string]$Name = "ziosk-emulator",
        [string[]]$Files = @(),
        [switch]$OmitManifest,
        [string]$SkillText = "# fixture skill"
    )

    $tempRoot = Join-Path $env:LOCALAPPDATA "Temp"
    if (-not [System.IO.Directory]::Exists($tempRoot)) {
        New-Item -ItemType Directory -Path $tempRoot | Out-Null
    }
    $root = Join-Path $tempRoot ("ziosk-emulator-fixture-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $root | Out-Null

    if (-not $OmitManifest) {
        $manifestDir = Join-Path $root ".cursor-plugin"
        New-Item -ItemType Directory -Path $manifestDir | Out-Null
        $json = "{`"name`":`"$Name`",`"version`":`"0.0.0`"}"
        Set-Content -LiteralPath (Join-Path $manifestDir "plugin.json") -Value $json -Encoding ASCII
    }

    foreach ($relative in $Files) {
        $full = $root
        foreach ($part in ($relative -split '[\\/]' | Where-Object { $_ })) {
            $full = Join-Path $full $part
        }
        $parent = Split-Path -Parent $full
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent | Out-Null
        }
        $content = $SkillText
        if ($relative -match '\.ps1$') {
            $content = "Write-Output 'fixture'`n"
        }
        elseif ($relative -match '\.psm1$') {
            $content = "function Get-Fixture { 'ok' }`nExport-ModuleMember -Function Get-Fixture`n"
        }
        elseif ($relative -match 'plugin\.json$') {
            continue
        }
        Set-Content -LiteralPath $full -Value $content -Encoding ASCII
    }

    return $root
}

function Remove-TempPluginFixture {
    param([string]$Root)
    if ($Root -and (Test-Path -LiteralPath $Root)) {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-ZioskEmulatorHostPowerShell {
    $powershell = Join-Path $PSHOME "powershell.exe"
    if ([System.IO.File]::Exists($powershell)) {
        return $powershell
    }
    $pwsh = Join-Path $PSHOME "pwsh.exe"
    if ([System.IO.File]::Exists($pwsh)) {
        return $pwsh
    }
    return "powershell.exe"
}

function Get-ZioskEmulatorTestSuiteFiles {
    param([Parameter(Mandatory = $true)][string]$TestsRoot)

    return @(Get-ChildItem -LiteralPath $TestsRoot -File -Filter "*.Tests.ps1" | Where-Object {
            $_.Name -ne "Run-ZioskEmulatorTests.ps1"
        } | Sort-Object Name)
}

function Test-ZioskEmulatorRegistrationSuite {
    param([Parameter(Mandatory = $true)][string]$Path)
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    return [bool]($raw -match 'Add-EmulatorTest')
}

function Invoke-ZioskEmulatorStandaloneSuite {
    param([Parameter(Mandatory = $true)][string]$Path)

    $leaf = Split-Path -Leaf $Path
    if ($leaf -eq "Run-ZioskEmulatorTests.ps1") {
        throw "Refusing to invoke the test runner recursively: $Path"
    }
    $shell = Get-ZioskEmulatorHostPowerShell
    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $shell -NoProfile -File $Path 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEap
    }
    return [pscustomobject]@{
        Path     = $Path
        Name     = $leaf
        ExitCode = $code
        Output   = ($output | Out-String)
    }
}

function Invoke-InstallHealthCheck {
    param(
        [string]$PluginRoot,
        [string]$SkillPath
    )
    $cli = Get-PluginFile "scripts\Test-ZioskEmulatorInstall.ps1"
    $shell = Get-ZioskEmulatorHostPowerShell
    $args = @("-NoProfile", "-File", $cli)
    if ($PluginRoot) {
        $args += @("-PluginRoot", $PluginRoot)
    }
    if ($SkillPath) {
        $args += @("-SkillPath", $SkillPath)
    }
    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $shell @args 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEap
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = ($output | Out-String)
    }
}
