function Get-SkillScriptFileNames {
    param([string]$Text)
    $names = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::OrdinalIgnoreCase)
    foreach ($match in [regex]::Matches($Text, '(?i)\b([A-Za-z][\w.-]*\.(?:ps1|psm1))\b')) {
        [void]$names.Add($match.Groups[1].Value)
    }
    return @($names)
}

function Get-SkillBodies {
    $skills = @(
        (Get-PluginFile "skills\run-ziosk-emulator\SKILL.md"),
        (Get-PluginFile "skills\load-emulator-content\SKILL.md")
    )
    $bodies = @()
    foreach ($path in $skills) {
        $bodies += [pscustomobject]@{
            Path = $path
            Name = Split-Path -Parent $path | Split-Path -Leaf
            Text = Get-Content -LiteralPath $path -Raw -Encoding UTF8
        }
    }
    return $bodies
}

Add-EmulatorTest "skill script references resolve inside this plugin" {
    foreach ($skill in Get-SkillBodies) {
        $names = Get-SkillScriptFileNames $skill.Text
        Assert-True ($names.Count -gt 0) "$($skill.Name) must mention at least one script"
        foreach ($name in $names) {
            $resolved = Get-PluginFile (Join-Path "scripts" $name)
            Assert-True (Test-Path -LiteralPath $resolved) ("{0} references {1} which is not under scripts" -f $skill.Name, $name)
        }
    }
}

Add-EmulatorTest "skills do not execute cwd-relative .\scripts paths" {
    foreach ($skill in Get-SkillBodies) {
        Assert-False ($skill.Text.Contains(".\scripts\")) ("{0} still has a cwd-relative scripts path" -f $skill.Name)
        Assert-False ($skill.Text.Contains("./scripts/")) ("{0} still has a posix cwd-relative scripts path" -f $skill.Name)
    }
}

Add-EmulatorTest "skills encode fail-closed plugin-root resolution" {
    foreach ($skill in Get-SkillBodies) {
        $text = $skill.Text
        Assert-Match $text "SKILL.md" "$($skill.Name) must start from SKILL.md"
        Assert-True ($text -match '\.cursor-plugin[/\\]plugin\.json') "$($skill.Name) must name the manifest"
        Assert-Match $text "ziosk-emulator" "$($skill.Name) must require plugin name"
        Assert-Match $text "Test-ZioskEmulatorInstall.ps1" "$($skill.Name) must run the health check"
        Assert-Match $text "frontend-plugin-marketplace" "$($skill.Name) must give Marketplace reinstall guidance"
        Assert-Match $text "(?i)do not invent" "$($skill.Name) must forbid invented environment variables"
        $pluginRootScripts = '<plugin-root>\scripts\'
        Assert-Match $text ([regex]::Escape($pluginRootScripts)) "$($skill.Name) must invoke scripts from the resolved plugin root"
    }
}
