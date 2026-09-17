$script:TerminationPattern = [regex]'(?i)\bam\s+(force-stop|kill)\s+com\.ttm\.(zapp|rnzapp)\b'
$script:BareAdbName = [regex]'(?i)^adb(\.exe)?$'
$script:AdbVariableName = [regex]'(?i)^((script|global|local):)?(AdbExe|adb(\.exe)?)$'
$script:DirectAdbAllowlist = @{
    "Start-ZioskTestEnv.ps1"  = @("Invoke-AdbExecutable")
    "Build-ZioskX86Apks.ps1"  = @("Invoke-BuildAdbExecutable")
}

function Get-ExecutableScriptFiles {
    return @(Get-ChildItem -LiteralPath (Get-PluginFile "scripts") -File | Where-Object {
            $_.Extension -in @(".ps1", ".psm1")
        })
}

function Get-StringValue {
    param($Node)
    if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        return [string]$Node.Value
    }
    return [string]$Node.Extent.Text
}

function Get-EnclosingFunctionAst {
    param($Node)
    $current = $Node
    while ($current) {
        if ($current -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
            return $current
        }
        $current = $current.Parent
    }
    return $null
}

function Test-AdbLiteralName {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }
    $trimmed = $Value.Trim().Trim('"').Trim("'")
    if ($script:BareAdbName.IsMatch($trimmed)) {
        return $true
    }
    try {
        $leaf = [System.IO.Path]::GetFileName($trimmed)
    }
    catch {
        return $false
    }
    return ($leaf -and $script:BareAdbName.IsMatch($leaf))
}

function Test-AdbVariableName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) {
        return $false
    }
    return $script:AdbVariableName.IsMatch($Name)
}

function Get-StartProcessFilePathNode {
    param($CommandAst)
    $elements = @($CommandAst.CommandElements)
    for ($i = 0; $i -lt $elements.Count; $i++) {
        $element = $elements[$i]
        if ($element -is [System.Management.Automation.Language.CommandParameterAst] -and $element.ParameterName -eq "FilePath") {
            if ($i + 1 -lt $elements.Count) {
                return $elements[$i + 1]
            }
        }
    }
    if ($elements.Count -ge 2 -and (
            $elements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $elements[1] -is [System.Management.Automation.Language.VariableExpressionAst]
        )) {
        return $elements[1]
    }
    return $null
}

function Get-AdbTargetFromAstNode {
    param($Node)
    if ($null -eq $Node) {
        return $null
    }
    if ($Node -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        if (Test-AdbLiteralName $Node.Value) {
            return [pscustomobject]@{ Kind = "Literal"; Name = [string]$Node.Value }
        }
        return $null
    }
    if ($Node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
        $text = [string]$Node.Value
        if (-not $text) {
            $text = [string]$Node.Extent.Text.Trim('"')
        }
        if (Test-AdbLiteralName $text) {
            return [pscustomobject]@{ Kind = "Literal"; Name = $text }
        }
        return $null
    }
    if ($Node -is [System.Management.Automation.Language.VariableExpressionAst]) {
        $name = [string]$Node.VariablePath.UserPath
        if (Test-AdbVariableName $name) {
            return [pscustomobject]@{ Kind = "Variable"; Name = $name }
        }
        return $null
    }
    return $null
}

function Get-DirectAdbInvocations {
    param($CommandAsts)
    $hits = @()
    foreach ($command in $CommandAsts) {
        $name = $command.GetCommandName()
        if ($name -and (Test-AdbLiteralName $name)) {
            $hits += [pscustomobject]@{
                Kind     = "Literal"
                Name     = $name
                Command  = $command
                Function = Get-EnclosingFunctionAst $command
            }
            continue
        }
        if ($name -eq "Start-Process") {
            $target = Get-AdbTargetFromAstNode (Get-StartProcessFilePathNode $command)
            if ($target) {
                $hits += [pscustomobject]@{
                    Kind     = $target.Kind
                    Name     = $target.Name
                    Command  = $command
                    Function = Get-EnclosingFunctionAst $command
                }
            }
            continue
        }
        if ($command.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and $command.CommandElements.Count -gt 0) {
            $target = Get-AdbTargetFromAstNode $command.CommandElements[0]
            if ($target) {
                $hits += [pscustomobject]@{
                    Kind     = $target.Kind
                    Name     = $target.Name
                    Command  = $command
                    Function = Get-EnclosingFunctionAst $command
                }
            }
        }
    }
    return $hits
}

function Get-DirectAdbPolicyViolations {
    param(
        $FileAst,
        [Parameter(Mandatory = $true)][string]$FileName
    )
    $allowed = @()
    if ($script:DirectAdbAllowlist.ContainsKey($FileName)) {
        $allowed = @($script:DirectAdbAllowlist[$FileName])
    }
    $violations = @()
    foreach ($hit in Get-DirectAdbInvocations (Get-ScriptCommandAsts $FileAst)) {
        $fnName = $(if ($hit.Function) { $hit.Function.Name } else { "<script>" })
        $line = $hit.Command.Extent.StartLineNumber
        if ($hit.Kind -eq "Literal") {
            $violations += "literal bare adb '$($hit.Name)' in $fnName at $line"
            continue
        }
        if ($allowed -contains $fnName) {
            continue
        }
        $violations += "variable adb call `$($hit.Name) in $fnName at $line"
    }
    return $violations
}

function Get-DirectAdbPolicyViolationsFromText {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptText,
        [Parameter(Mandatory = $true)][string]$FileName
    )
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($ScriptText, [ref]$tokens, [ref]$errors)
    Assert-Equal 0 @($errors).Count "fixture parse $FileName"
    return @(Get-DirectAdbPolicyViolations -FileAst $ast -FileName $FileName)
}

Add-EmulatorTest "executable scripts do not invoke bare adb" {
    foreach ($file in Get-ExecutableScriptFiles) {
        $parsed = Get-PowerShellFileAst -Path $file.FullName
        Assert-Equal 0 $parsed.Errors.Count "syntax $($file.Name)"
        $hits = @(Get-DirectAdbInvocations (Get-ScriptCommandAsts $parsed.Ast) | Where-Object { $_.Kind -eq "Literal" })
        Assert-Equal 0 $hits.Count "$($file.Name) has literal bare adb"
    }
}

Add-EmulatorTest "direct adb execution stays inside the low-level allowlist" {
    foreach ($file in Get-ExecutableScriptFiles) {
        $parsed = Get-PowerShellFileAst -Path $file.FullName
        Assert-Equal 0 $parsed.Errors.Count "syntax $($file.Name)"
        $violations = @(Get-DirectAdbPolicyViolations -FileAst $parsed.Ast -FileName $file.Name)
        Assert-Equal 0 $violations.Count "$($file.Name) adb policy: $($violations -join '; ')"
    }
}

Add-EmulatorTest "variable adb call outside allowlist is caught" {
    $text = @"
function Invoke-SomethingElse {
    & `$AdbExe shell echo hi
}
"@
    $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Start-ZioskTestEnv.ps1")
    Assert-True ($hits.Count -gt 0) "must catch & `$AdbExe shell outside Invoke-AdbExecutable"
    Assert-Match ($hits -join "; ") "Invoke-SomethingElse" "violation must name the off-allowlist function"
}

Add-EmulatorTest "variable adb call inside Start allowlist is allowed" {
    $text = @"
function Invoke-AdbExecutable {
    `$output = & `$AdbExe @AllArgs 2>&1
}
"@
    $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Start-ZioskTestEnv.ps1")
    Assert-Equal 0 $hits.Count "Invoke-AdbExecutable may call & `$AdbExe: $($hits -join '; ')"
}

Add-EmulatorTest "literal bare adb is forbidden even inside the allowlist" {
    $text = @"
function Invoke-AdbExecutable {
    adb shell echo hi
}
"@
    $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Start-ZioskTestEnv.ps1")
    Assert-True ($hits.Count -gt 0) "literal adb must fail even inside Invoke-AdbExecutable"
    Assert-Match ($hits -join "; ") "literal bare adb" "must classify literal adb"
}

Add-EmulatorTest "variable adb call inside Build allowlist is allowed" {
    $text = @"
function Invoke-BuildAdbExecutable {
    `$output = & `$AdbExe @AllArgs 2>&1
}
"@
    $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Build-ZioskX86Apks.ps1")
    Assert-Equal 0 $hits.Count "Invoke-BuildAdbExecutable may call & `$AdbExe: $($hits -join '; ')"
}

Add-EmulatorTest "Build allowlist rejects variable adb outside listed functions" {
    $text = @"
function Write-Step {
    & `$AdbExe devices -l
}
"@
    $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Build-ZioskX86Apks.ps1")
    Assert-True ($hits.Count -gt 0) "Build Write-Step must not call & `$AdbExe"
}

Add-EmulatorTest "Build allowlist rejects Get-EmulatorInstallSerial Install-Apk and main" {
    foreach ($fn in @("Get-EmulatorInstallSerial", "Install-Apk", "Invoke-BuildZioskX86ApksMain")) {
        $text = @"
function $fn {
    & `$AdbExe devices -l
}
"@
        $hits = @(Get-DirectAdbPolicyViolationsFromText -ScriptText $text -FileName "Build-ZioskX86Apks.ps1")
        Assert-True ($hits.Count -gt 0) "Build $fn must not call & `$AdbExe"
        Assert-Match ($hits -join "; ") $fn "violation must name $fn"
    }
}

Add-EmulatorTest "zapp force-stop is only inside Restart-ZappIfRequested" {
    $allowedFile = Get-PluginFile "scripts\Start-ZioskTestEnv.ps1"
    $allowedSeen = $false

    foreach ($file in Get-ExecutableScriptFiles) {
        $parsed = Get-PowerShellFileAst -Path $file.FullName
        $functions = @($parsed.Ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
                }, $true))
        $restartFn = $functions | Where-Object { $_.Name -eq "Restart-ZappIfRequested" } | Select-Object -First 1

        foreach ($node in Get-ScriptStringAsts $parsed.Ast) {
            $value = Get-StringValue $node
            $match = $script:TerminationPattern.Match($value)
            if (-not $match.Success) {
                continue
            }
            $verb = $match.Groups[1].Value.ToLowerInvariant()
            $pkg = $match.Groups[2].Value.ToLowerInvariant()
            $location = "$($file.Name):$($node.Extent.StartLineNumber)"

            if ($pkg -eq "rnzapp") {
                throw "Forbidden rnzapp termination at ${location}: $value"
            }
            if ($verb -ne "force-stop") {
                throw "Forbidden $verb of com.ttm.zapp at ${location}: $value"
            }
            if ($file.FullName -ne $allowedFile) {
                throw "com.ttm.zapp force-stop must stay in Start-ZioskTestEnv.ps1, found at $location"
            }
            if (-not (Test-AstInsideFunction -Node $node -FunctionAst $restartFn)) {
                throw "com.ttm.zapp force-stop must stay inside Restart-ZappIfRequested, found at $location"
            }
            $allowedSeen = $true
        }
    }

    Assert-True $allowedSeen "Restart-ZappIfRequested must contain am force-stop com.ttm.zapp"
}

Add-EmulatorTest "health-check scripts never terminate zapp or rnzapp" {
    $files = @(
        (Get-PluginFile "scripts\Test-ZioskEmulatorInstall.ps1"),
        (Get-PluginFile "scripts\ZioskEmulator.Install.psm1")
    )
    foreach ($path in $files) {
        $text = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        Assert-False ($script:TerminationPattern.IsMatch($text)) "$path must not terminate zapp/rnzapp"
    }
}
