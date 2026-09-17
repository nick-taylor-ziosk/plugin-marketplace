$script:ExpectedPluginName = "ziosk-emulator"

$script:RequiredRelativePaths = @(
    ".cursor-plugin\plugin.json",
    "scripts\Start-ZioskTestEnv.ps1",
    "scripts\Build-ZioskX86Apks.ps1",
    "scripts\Test-ZioskEmulatorInstall.ps1",
    "scripts\ZioskEmulator.Install.psm1",
    "scripts\ZioskEmulator.Workflow.psm1",
    "skills\run-ziosk-emulator\SKILL.md",
    "skills\load-emulator-content\SKILL.md"
)

function Get-ZioskEmulatorExpectedPluginName {
    <#
    .SYNOPSIS
        Returns the required .cursor-plugin/plugin.json name.
    #>
    return $script:ExpectedPluginName
}

function Get-ZioskEmulatorRequiredRelativePaths {
    <#
    .SYNOPSIS
        Relative paths that a packaged ziosk-emulator install must contain.
    #>
    return @($script:RequiredRelativePaths)
}

function Get-ZioskEmulatorReinstallMessage {
    <#
    .SYNOPSIS
        Marketplace reinstall text for a skill-only or broken plugin install.
    #>
    return @"
ziosk-emulator is not installed as a complete Marketplace plugin (standalone skill copies contain only SKILL.md and have no scripts).
Do not run .\scripts from the current directory, and do not invent a plugin root or environment variable.
Reinstall ziosk-emulator from Customize -> Plugins -> frontend-plugin-marketplace (or Add Plugins from Folder on the cloned marketplace repo, then install ziosk-emulator).
After install, .cursor-plugin\plugin.json must have name ziosk-emulator and scripts\Start-ZioskTestEnv.ps1 must sit in that same plugin root. Reload the skill and retry.
"@
}

function Test-ZioskEmulatorIsAbsolutePath {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }
    $isPathFullyQualified = [System.IO.Path].GetMethod("IsPathFullyQualified", [type[]]@([string]))
    if ($isPathFullyQualified) {
        return [bool]$isPathFullyQualified.Invoke($null, @($Path))
    }
    if ($Path -match '^[\\/]{2}[^\\/]+[\\/][^\\/]+') {
        return $true
    }
    if ($Path -match '^[A-Za-z]:[\\/]') {
        return $true
    }
    if ($Path -match '^/' -and $Path -notmatch '^//') {
        return $true
    }
    return $false
}

function Get-ZioskEmulatorNormalizedPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $full = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($root -and $full.Length -gt $root.Length) {
        $full = $full.TrimEnd([char]'\', [char]'/')
    }
    return $full
}

function Get-ZioskEmulatorFullPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return Get-ZioskEmulatorNormalizedPath -Path $Path
}

function Get-ZioskEmulatorChildRelativePath {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$FullPath
    )
    $normRoot = Get-ZioskEmulatorNormalizedPath -Path $Root
    $normFull = Get-ZioskEmulatorNormalizedPath -Path $FullPath
    if (-not $normFull.StartsWith($normRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }
    if ($normFull.Length -eq $normRoot.Length) {
        return $null
    }
    $separator = $normFull[$normRoot.Length]
    if ($separator -ne [char]'\' -and $separator -ne [char]'/') {
        return $null
    }
    return $normFull.Substring($normRoot.Length).TrimStart([char]'\', [char]'/')
}

function Test-ZioskEmulatorFileExists {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.File]::Exists($Path)
}

function Test-ZioskEmulatorDirectoryExists {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.Directory]::Exists($Path)
}

function Get-ZioskEmulatorRequiredFilePath {
    param(
        [Parameter(Mandatory = $true)][string]$PluginRoot,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )
    $parts = $RelativePath -split '[\\/]' | Where-Object { $_ }
    $path = $PluginRoot
    foreach ($part in $parts) {
        if ($part -eq '.' -or $part -eq '..') {
            throw "RelativePath must not contain '.' or '..': $RelativePath"
        }
        $path = Join-Path $path $part
    }
    return $path
}

function Read-ZioskEmulatorManifest {
    param([Parameter(Mandatory = $true)][string]$ManifestPath)

    if (-not (Test-ZioskEmulatorFileExists -Path $ManifestPath)) {
        throw "plugin.json missing: $ManifestPath"
    }
    $raw = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8
    if (-not $raw -or -not $raw.Trim()) {
        throw "plugin.json is empty: $ManifestPath"
    }
    try {
        $json = $raw | ConvertFrom-Json
    }
    catch {
        throw "plugin.json is not valid JSON ($ManifestPath): $($_.Exception.Message)"
    }
    $name = [string]$json.name
    if (-not $name) {
        throw "plugin.json has no name: $ManifestPath"
    }
    return [pscustomobject]@{
        Path    = $ManifestPath
        Name    = $name.Trim()
        Version = $(if ($json.version) { [string]$json.version } else { "" })
    }
}

function Test-ZioskEmulatorPowerShellSyntax {
    param([Parameter(Mandatory = $true)][string]$Path)

    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return @($errors)
}

function Resolve-ZioskEmulatorPluginRoot {
    <#
    .SYNOPSIS
        Resolves the ziosk-emulator plugin root from a skill, script, or explicit path.

    .DESCRIPTION
        Walks parent directories from -SkillPath or -FromPath until the first
        .cursor-plugin/plugin.json. That manifest name must be ziosk-emulator.
        A different first manifest is a hard failure (no parent-plugin fallback).
        -SkillPath and -FromPath must be rooted absolute paths; relative values
        are rejected even when they would resolve from the current directory.
        Locator paths are lexically normalized ('.' / '..' collapsed) before the
        walk so uncollapsed '..' cannot change the intended ancestry. Reparse
        points are not followed. -PluginRoot skips the walk, may be relative for
        CLI convenience, and is normalized the same way. Does not read or invent
        environment variables.
    #>
    [CmdletBinding()]
    param(
        [string]$SkillPath,
        [string]$FromPath,
        [string]$PluginRoot
    )

    $start = $null
    if ($PluginRoot) {
        $resolvedRoot = Get-ZioskEmulatorNormalizedPath -Path $PluginRoot
        if (-not (Test-ZioskEmulatorDirectoryExists -Path $resolvedRoot)) {
            throw "PluginRoot does not exist: $PluginRoot"
        }
        $manifestPath = Get-ZioskEmulatorRequiredFilePath -PluginRoot $resolvedRoot -RelativePath ".cursor-plugin\plugin.json"
        $manifest = Read-ZioskEmulatorManifest -ManifestPath $manifestPath
        if ($manifest.Name -ne $script:ExpectedPluginName) {
            throw "plugin.json name is '$($manifest.Name)', expected '$script:ExpectedPluginName' at $manifestPath."
        }
        return $resolvedRoot
    }

    if ($SkillPath) {
        if (-not (Test-ZioskEmulatorIsAbsolutePath -Path $SkillPath)) {
            throw "SkillPath must be a rooted absolute path (relative paths are rejected regardless of the current directory): $SkillPath"
        }
        $normalizedSkill = Get-ZioskEmulatorNormalizedPath -Path $SkillPath
        if (-not (Test-ZioskEmulatorFileExists -Path $normalizedSkill)) {
            throw "SKILL.md path does not exist: $SkillPath"
        }
        $start = [System.IO.Path]::GetDirectoryName($normalizedSkill)
    }
    elseif ($FromPath) {
        if (-not (Test-ZioskEmulatorIsAbsolutePath -Path $FromPath)) {
            throw "FromPath must be a rooted absolute path (relative paths are rejected regardless of the current directory): $FromPath"
        }
        $normalizedFrom = Get-ZioskEmulatorNormalizedPath -Path $FromPath
        $fromIsDir = Test-ZioskEmulatorDirectoryExists -Path $normalizedFrom
        $fromIsFile = Test-ZioskEmulatorFileExists -Path $normalizedFrom
        if (-not $fromIsDir -and -not $fromIsFile) {
            throw "FromPath does not exist: $FromPath"
        }
        if ($fromIsDir) {
            $start = $normalizedFrom
        }
        else {
            $start = [System.IO.Path]::GetDirectoryName($normalizedFrom)
        }
    }
    else {
        throw "Pass -SkillPath (absolute SKILL.md), -FromPath, or -PluginRoot. Do not invent an environment variable."
    }

    $dir = Get-ZioskEmulatorNormalizedPath -Path $start
    while ($dir) {
        $manifestPath = Get-ZioskEmulatorRequiredFilePath -PluginRoot $dir -RelativePath ".cursor-plugin\plugin.json"
        if (Test-ZioskEmulatorFileExists -Path $manifestPath) {
            $manifest = Read-ZioskEmulatorManifest -ManifestPath $manifestPath
            if ($manifest.Name -ne $script:ExpectedPluginName) {
                throw "First plugin.json above $start is name '$($manifest.Name)' at $manifestPath; expected '$script:ExpectedPluginName'. Do not walk into a parent marketplace or another plugin."
            }
            return $dir
        }
        $parent = [System.IO.Path]::GetDirectoryName($dir)
        if (-not $parent -or $parent -eq $dir) {
            break
        }
        $dir = Get-ZioskEmulatorNormalizedPath -Path $parent
    }

    throw "No .cursor-plugin\plugin.json named $script:ExpectedPluginName above $start. $(Get-ZioskEmulatorReinstallMessage)"
}

function Test-ZioskEmulatorPackaging {
    <#
    .SYNOPSIS
        Validates the packaged ziosk-emulator install contract.

    .DESCRIPTION
        Resolves the plugin root, requires plugin.json name ziosk-emulator,
        requires the runtime file set, and parser-checks every packaged
        .ps1/.psm1 under scripts (not only the required set).
        Returns a result object; does not throw for contract failures.
    #>
    [CmdletBinding()]
    param(
        [string]$SkillPath,
        [string]$FromPath,
        [string]$PluginRoot
    )

    $errors = New-Object System.Collections.Generic.List[string]
    $missing = New-Object System.Collections.Generic.List[string]
    $checked = New-Object System.Collections.Generic.List[string]
    $root = $null
    $manifest = $null

    try {
        $root = Resolve-ZioskEmulatorPluginRoot -SkillPath $SkillPath -FromPath $FromPath -PluginRoot $PluginRoot
        $manifestPath = Get-ZioskEmulatorRequiredFilePath -PluginRoot $root -RelativePath ".cursor-plugin\plugin.json"
        $manifest = Read-ZioskEmulatorManifest -ManifestPath $manifestPath
    }
    catch {
        $errors.Add($_.Exception.Message) | Out-Null
        return [pscustomobject]@{
            Ok            = $false
            PluginRoot    = $root
            PluginName    = $(if ($manifest) { $manifest.Name } else { $null })
            PluginVersion = $(if ($manifest) { $manifest.Version } else { $null })
            CheckedFiles  = @()
            MissingFiles  = @()
            Errors        = @($errors)
            Guidance      = Get-ZioskEmulatorReinstallMessage
        }
    }

    foreach ($relative in Get-ZioskEmulatorRequiredRelativePaths) {
        $full = Get-ZioskEmulatorRequiredFilePath -PluginRoot $root -RelativePath $relative
        $checked.Add($relative) | Out-Null
        if (-not (Test-ZioskEmulatorFileExists -Path $full)) {
            $missing.Add($relative) | Out-Null
            $errors.Add("Missing required file: $relative") | Out-Null
            continue
        }
        $length = [System.IO.FileInfo]::new($full).Length
        if ($length -le 0) {
            $missing.Add($relative) | Out-Null
            $errors.Add("Required file is empty: $relative") | Out-Null
            continue
        }
    }

    $scriptsRoot = Get-ZioskEmulatorRequiredFilePath -PluginRoot $root -RelativePath "scripts"
    if (Test-ZioskEmulatorDirectoryExists -Path $scriptsRoot) {
        $packaged = @(Get-ChildItem -LiteralPath $scriptsRoot -Recurse -File | Where-Object {
                $_.Extension -in @(".ps1", ".psm1")
            } | Sort-Object FullName)
        $parsed = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::OrdinalIgnoreCase)
        foreach ($file in $packaged) {
            $underScripts = Get-ZioskEmulatorChildRelativePath -Root $scriptsRoot -FullPath $file.FullName
            if (-not $underScripts) {
                continue
            }
            $relative = Join-Path "scripts" $underScripts
            if ($checked -notcontains $relative) {
                $checked.Add($relative) | Out-Null
            }
            if ($missing -contains $relative) {
                continue
            }
            if (-not $parsed.Add($relative)) {
                continue
            }
            $parseErrors = Test-ZioskEmulatorPowerShellSyntax -Path $file.FullName
            foreach ($parseError in $parseErrors) {
                $errors.Add("PowerShell parse error in ${relative}: $($parseError.Message)") | Out-Null
            }
        }
    }

    $ok = ($errors.Count -eq 0 -and $missing.Count -eq 0)
    $guidance = $null
    if (-not $ok) {
        $guidance = Get-ZioskEmulatorReinstallMessage
    }

    return [pscustomobject]@{
        Ok            = $ok
        PluginRoot    = $root
        PluginName    = $manifest.Name
        PluginVersion = $manifest.Version
        CheckedFiles  = @($checked)
        MissingFiles  = @($missing)
        Errors        = @($errors)
        Guidance      = $guidance
    }
}

Export-ModuleMember -Function @(
    "Get-ZioskEmulatorExpectedPluginName",
    "Get-ZioskEmulatorRequiredRelativePaths",
    "Get-ZioskEmulatorReinstallMessage",
    "Resolve-ZioskEmulatorPluginRoot",
    "Test-ZioskEmulatorPackaging"
)
