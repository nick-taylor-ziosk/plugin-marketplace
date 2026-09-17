Add-EmulatorTest "real plugin.json name is ziosk-emulator" {
    $manifestPath = Get-PluginFile ".cursor-plugin\plugin.json"
    $json = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal "ziosk-emulator" $json.name "plugin.json name"
}

Add-EmulatorTest "packaged install health check passes on this plugin" {
    $result = Test-ZioskEmulatorPackaging -PluginRoot $script:PluginRoot
    Assert-True $result.Ok ("Packaging errors: $($result.Errors -join '; ')")
    Assert-Equal "ziosk-emulator" $result.PluginName "resolved plugin name"
    Assert-SamePath $script:PluginRoot $result.PluginRoot "resolved plugin root"
}

Add-EmulatorTest "resolve walks from run-ziosk-emulator SKILL.md" {
    $skill = Get-PluginFile "skills\run-ziosk-emulator\SKILL.md"
    $root = Resolve-ZioskEmulatorPluginRoot -SkillPath $skill
    Assert-SamePath $script:PluginRoot $root "walk from run-ziosk-emulator SKILL.md"
}

Add-EmulatorTest "resolve walks from load-emulator-content SKILL.md" {
    $skill = Get-PluginFile "skills\load-emulator-content\SKILL.md"
    $root = Resolve-ZioskEmulatorPluginRoot -SkillPath $skill
    Assert-SamePath $script:PluginRoot $root "walk from load-emulator-content SKILL.md"
}

Add-EmulatorTest "resolve from scripts directory finds plugin root" {
    $scripts = Get-PluginFile "scripts"
    $root = Resolve-ZioskEmulatorPluginRoot -FromPath $scripts
    Assert-SamePath $script:PluginRoot $root "walk from scripts directory"
}

Add-EmulatorTest "required runtime files exist and are non-empty" {
    foreach ($relative in Get-ZioskEmulatorRequiredRelativePaths) {
        $path = Get-PluginFile $relative
        Assert-True (Test-Path -LiteralPath $path) "missing $relative"
        Assert-True ((Get-Item -LiteralPath $path).Length -gt 0) "empty $relative"
    }
}

Add-EmulatorTest "missing required scripts fail packaging with reinstall guidance" {
    $fixture = New-TempPluginFixture -Files @(
        "skills\run-ziosk-emulator\SKILL.md",
        "skills\load-emulator-content\SKILL.md"
    )
    try {
        $result = Test-ZioskEmulatorPackaging -PluginRoot $fixture
        Assert-False $result.Ok "missing-script fixture must fail"
        Assert-True ($result.MissingFiles -contains "scripts\Start-ZioskTestEnv.ps1") "Start-ZioskTestEnv.ps1 must be reported missing"
        Assert-True ($result.MissingFiles -contains "scripts\Build-ZioskX86Apks.ps1") "Build-ZioskX86Apks.ps1 must be reported missing"
        Assert-Match $result.Guidance "frontend-plugin-marketplace" "reinstall guidance"
        Assert-Match $result.Guidance "Do not run" "must forbid cwd-relative scripts"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "plugin.json name mismatch fails closed" {
    $fixture = New-TempPluginFixture -Name "checkpoint" -Files @(
        "skills\run-ziosk-emulator\SKILL.md"
    )
    try {
        $skill = Join-Path (Join-Path (Join-Path $fixture "skills") "run-ziosk-emulator") "SKILL.md"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -SkillPath $skill
        } -Pattern "checkpoint" -Message "first mismatched manifest must fail"
        $result = Test-ZioskEmulatorPackaging -PluginRoot $fixture
        Assert-False $result.Ok "wrong-name PluginRoot must fail"
        Assert-Match ($result.Errors -join "; ") "checkpoint" "name mismatch error"
        Assert-Match $result.Guidance "Reinstall" "reinstall guidance on name mismatch"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "skill-only tree with no plugin.json fails closed" {
    $fixture = New-TempPluginFixture -OmitManifest -Files @(
        "skills\run-ziosk-emulator\SKILL.md"
    )
    try {
        $skill = Join-Path (Join-Path (Join-Path $fixture "skills") "run-ziosk-emulator") "SKILL.md"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -SkillPath $skill
        } -Pattern "plugin\.json" -Message "skill-only copy must fail"
        $result = Test-ZioskEmulatorPackaging -SkillPath $skill
        Assert-False $result.Ok "skill-only packaging must fail"
        Assert-Match $result.Guidance "SKILL.md" "skill-only guidance"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "health-check CLI exits 0 on this plugin" {
    $run = Invoke-InstallHealthCheck -PluginRoot $script:PluginRoot
    Assert-Equal 0 $run.ExitCode "CLI exit code. Output: $($run.Output)"
    Assert-Match $run.Output "packaged install contract passed" "CLI success text"
}

Add-EmulatorTest "health-check CLI exits 1 on a broken fixture" {
    $fixture = New-TempPluginFixture -Name "not-ziosk-emulator"
    try {
        $run = Invoke-InstallHealthCheck -PluginRoot $fixture
        Assert-False ($run.ExitCode -eq 0) "CLI must fail on wrong plugin name. Output: $($run.Output)"
        Assert-Match $run.Output "frontend-plugin-marketplace" "CLI reinstall guidance"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "test doubles expose later-packet extension points" {
    $doubles = New-EmulatorTestDoubles
    Assert-True ($null -ne $doubles.PSObject.Properties["Adb"]) "Adb slot"
    Assert-True ($null -ne $doubles.PSObject.Properties["Process"]) "Process slot"
    Assert-True ($null -ne $doubles.PSObject.Properties["FileSystem"]) "FileSystem slot"
}

Add-EmulatorTest "relative SkillPath is rejected regardless of CWD" {
    $rel = "skills\run-ziosk-emulator\SKILL.md"
    $previous = Get-Location
    Set-Location -LiteralPath $script:PluginRoot
    try {
        Assert-True (Test-Path -Path $rel) "relative SKILL.md exists from plugin root CWD"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -SkillPath $rel
        } -Pattern "rooted absolute path" -Message "relative SkillPath must be rejected"
    }
    finally {
        Set-Location -LiteralPath $previous.Path
    }
}

Add-EmulatorTest "relative FromPath is rejected regardless of CWD" {
    $rel = "scripts"
    $previous = Get-Location
    Set-Location -LiteralPath $script:PluginRoot
    try {
        Assert-True (Test-Path -Path $rel) "relative scripts dir exists from plugin root CWD"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -FromPath $rel
        } -Pattern "rooted absolute path" -Message "relative FromPath must be rejected"
    }
    finally {
        Set-Location -LiteralPath $previous.Path
    }
}

Add-EmulatorTest "drive-relative SkillPath is rejected" {
    Assert-Throws {
        Resolve-ZioskEmulatorPluginRoot -SkillPath "C:skills\run-ziosk-emulator\SKILL.md"
    } -Pattern "rooted absolute path" -Message "drive-relative SkillPath must be rejected"
}

Add-EmulatorTest "PluginRoot may be relative for CLI convenience" {
    $required = @(Get-ZioskEmulatorRequiredRelativePaths)
    $fixture = New-TempPluginFixture -Files $required
    $parent = Split-Path -Parent $fixture
    $leaf = Split-Path -Leaf $fixture
    $previous = Get-Location
    $previousCwd = [Environment]::CurrentDirectory
    try {
        Set-Location -LiteralPath $parent
        [Environment]::CurrentDirectory = $parent
        $root = Resolve-ZioskEmulatorPluginRoot -PluginRoot $leaf
        Assert-SamePath $fixture $root "relative PluginRoot normalizes to the fixture"
    }
    finally {
        Set-Location -LiteralPath $previous.Path
        [Environment]::CurrentDirectory = $previousCwd
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "locator .. segments cannot keep ancestry in the starting tree" {
    $required = @(Get-ZioskEmulatorRequiredRelativePaths)
    $good = New-TempPluginFixture -Files $required
    $orphan = New-TempPluginFixture -OmitManifest -Files @(
        "skills\run-ziosk-emulator\SKILL.md"
    )
    try {
        Assert-SamePath (Split-Path -Parent $good) (Split-Path -Parent $orphan) "fixtures must be siblings"
        $goodSkillDir = Join-Path (Join-Path $good "skills") "run-ziosk-emulator"
        $orphanLeaf = Split-Path -Leaf $orphan
        $sneaky = "$goodSkillDir\..\..\..\$orphanLeaf\skills\run-ziosk-emulator\SKILL.md"
        $orphanSkill = Join-Path (Join-Path (Join-Path $orphan "skills") "run-ziosk-emulator") "SKILL.md"
        Assert-True ([System.IO.File]::Exists($sneaky)) "sneaky path must exist"
        Assert-SamePath $orphanSkill ([System.IO.Path]::GetFullPath($sneaky)) "sneaky path must collapse to the orphan SKILL.md"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -SkillPath $sneaky
        } -Pattern "plugin\.json" -Message "normalized walk must start at the orphan tree, not the good plugin"
        $fromSneaky = "$goodSkillDir\..\..\..\$orphanLeaf"
        Assert-Throws {
            Resolve-ZioskEmulatorPluginRoot -FromPath $fromSneaky
        } -Pattern "plugin\.json" -Message "normalized FromPath walk must not inherit the good plugin"
    }
    finally {
        Remove-TempPluginFixture $good
        Remove-TempPluginFixture $orphan
    }
}

Add-EmulatorTest "PluginRoot .. segments normalize before validation" {
    $required = @(Get-ZioskEmulatorRequiredRelativePaths)
    $fixture = New-TempPluginFixture -Files $required
    try {
        $viaDotDot = Join-Path (Join-Path $fixture "skills") (Join-Path "run-ziosk-emulator" (Join-Path ".." ".."))
        $root = Resolve-ZioskEmulatorPluginRoot -PluginRoot $viaDotDot
        Assert-SamePath $fixture $root "PluginRoot with .. normalizes to the fixture"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "health check parser-validates extra packaged scripts" {
    $required = @(Get-ZioskEmulatorRequiredRelativePaths)
    $fixture = New-TempPluginFixture -Files $required
    try {
        $extra = Join-Path (Join-Path $fixture "scripts") "ExtraHelper.ps1"
        Set-Content -LiteralPath $extra -Value "Write-Output 'extra'`n" -Encoding ASCII
        $result = Test-ZioskEmulatorPackaging -PluginRoot $fixture
        Assert-True $result.Ok ("valid extra script should pass: $($result.Errors -join '; ')")
        Assert-True ($result.CheckedFiles -contains "scripts\ExtraHelper.ps1") "extra script must be checked"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "malformed extra packaged script fails health check" {
    $required = @(Get-ZioskEmulatorRequiredRelativePaths)
    $fixture = New-TempPluginFixture -Files $required
    try {
        $extra = Join-Path (Join-Path $fixture "scripts") "BrokenExtra.ps1"
        Set-Content -LiteralPath $extra -Value "function {`n" -Encoding ASCII
        $result = Test-ZioskEmulatorPackaging -PluginRoot $fixture
        Assert-False $result.Ok "malformed extra script must fail packaging"
        Assert-True ($result.CheckedFiles -contains "scripts\BrokenExtra.ps1") "malformed extra script must be checked"
        Assert-Match ($result.Errors -join "; ") "BrokenExtra" "parse error must name the extra script"
        Assert-Match ($result.Errors -join "; ") "parse error" "parse error must be reported"
    }
    finally {
        Remove-TempPluginFixture $fixture
    }
}

Add-EmulatorTest "runner discovers every Tests.ps1 without hardcoding standalone names" {
    $files = @(Get-ZioskEmulatorTestSuiteFiles -TestsRoot $script:TestsRoot)
    $onDisk = @(Get-ChildItem -LiteralPath $script:TestsRoot -File -Filter "*.Tests.ps1" | Sort-Object Name)
    Assert-Equal $onDisk.Count $files.Count "discovery must include every sibling *.Tests.ps1"
    $names = @($files | ForEach-Object { $_.Name })
    Assert-False ($names -contains "Run-ZioskEmulatorTests.ps1") "runner must not discover itself"
    $registration = @($files | Where-Object { Test-ZioskEmulatorRegistrationSuite -Path $_.FullName })
    $standalone = @($files | Where-Object { -not (Test-ZioskEmulatorRegistrationSuite -Path $_.FullName) })
    Assert-True ($registration.Count -gt 0) "expected at least one registration suite"
    Assert-True ($standalone.Count -gt 0) "expected at least one standalone suite"
}

Add-EmulatorTest "failing standalone suite fails aggregation" {
    $tempRoot = Join-Path $env:LOCALAPPDATA "Temp"
    if (-not [System.IO.Directory]::Exists($tempRoot)) {
        New-Item -ItemType Directory -Path $tempRoot | Out-Null
    }
    $root = Join-Path $tempRoot ("ziosk-emulator-suite-fixture-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $root | Out-Null
    try {
        Set-Content -LiteralPath (Join-Path $root "Alpha.Tests.ps1") -Value "Write-Host 'pass'`nexit 0`n" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $root "Zed.Tests.ps1") -Value "Write-Host 'intentional fail'`nexit 1`n" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $root "Run-ZioskEmulatorTests.ps1") -Value "exit 0`n" -Encoding ASCII
        $files = @(Get-ZioskEmulatorTestSuiteFiles -TestsRoot $root)
        Assert-Equal 2 $files.Count "runner-named script must be excluded from discovery"
        Assert-Throws {
            Invoke-ZioskEmulatorStandaloneSuite -Path (Join-Path $root "Run-ZioskEmulatorTests.ps1")
        } -Pattern "recursively" -Message "must refuse to invoke the runner"
        $failedNames = New-Object System.Collections.Generic.List[string]
        foreach ($file in $files) {
            $run = Invoke-ZioskEmulatorStandaloneSuite -Path $file.FullName
            if ($run.ExitCode -ne 0) {
                $failedNames.Add($file.Name) | Out-Null
            }
        }
        Assert-True ($failedNames.Count -gt 0) "aggregation must see a standalone failure"
        Assert-True ($failedNames -contains "Zed.Tests.ps1") "failing child suite must fail aggregation"
        Assert-False ($failedNames -contains "Alpha.Tests.ps1") "passing child suite must not be marked failed"
    }
    finally {
        if (Test-Path -LiteralPath $root) {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
