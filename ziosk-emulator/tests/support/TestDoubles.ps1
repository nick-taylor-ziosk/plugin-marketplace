function New-EmulatorTestDoubles {
    [CmdletBinding()]
    param()

    [pscustomobject]@{
        Adb        = $null
        Process    = $null
        FileSystem = $null
    }
}
