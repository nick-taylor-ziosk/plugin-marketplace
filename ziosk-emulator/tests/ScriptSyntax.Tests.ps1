function Get-PackagedAndTestPowerShellFiles {
    $roots = @(
        (Get-PluginFile "scripts"),
        $script:TestsRoot
    )
    $files = @()
    foreach ($root in $roots) {
        $files += @(Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in @(".ps1", ".psm1") })
    }
    return @($files | Sort-Object FullName)
}

Add-EmulatorTest "packaged and test PowerShell files parse" {
    $files = Get-PackagedAndTestPowerShellFiles
    Assert-True ($files.Count -gt 0) "expected PowerShell files"
    foreach ($file in $files) {
        $parsed = Get-PowerShellFileAst -Path $file.FullName
        if ($parsed.Errors.Count -gt 0) {
            $details = ($parsed.Errors | ForEach-Object { $_.Message }) -join "; "
            throw "Parse error in $($file.FullName): $details"
        }
        Assert-True ($null -ne $parsed.Ast) "AST missing for $($file.FullName)"
    }
}
