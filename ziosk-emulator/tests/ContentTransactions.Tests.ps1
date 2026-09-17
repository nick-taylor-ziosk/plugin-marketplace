$ErrorActionPreference = "Stop"
$script:Failed = 0
$script:Passed = 0

$StartScript = Join-Path $PSScriptRoot "..\scripts\Start-ZioskTestEnv.ps1"
$StartScript = [System.IO.Path]::GetFullPath($StartScript)

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) {
        $script:Passed++
        Write-Host "OK  $Name" -ForegroundColor Green
    }
    else {
        $script:Failed++
        Write-Host "FAIL $Name" -ForegroundColor Red
    }
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Match, [string]$Name)
    $threw = $false
    $msg = ""
    try {
        & $Action
    }
    catch {
        $threw = $true
        $msg = [string]$_.Exception.Message
    }
    $ok = $threw -and ($msg -match $Match)
    if (-not $ok) {
        Write-Host "  threw=$threw message=$msg" -ForegroundColor Yellow
    }
    Assert-True -Condition $ok -Name $Name
}

function Assert-NoParseErrors {
    param([string]$Path, [string]$Name)
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    Assert-True -Condition (@($errors).Count -eq 0) -Name $Name
    foreach ($err in @($errors)) {
        Write-Host "  parse: $($err.ToString())" -ForegroundColor Yellow
    }
}

function Normalize-FakePath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return "/"
    }
    $p = $Path.Trim() -replace "\\", "/"
    $p = $p -replace "/+", "/"
    if ($p.Length -gt 1) {
        $p = $p.TrimEnd("/")
    }
    if ($p[0] -ne [char]"/") {
        $p = "/" + $p
    }
    return $p
}

function Reset-TransactionState {
    $script:PinnedSerial = $null
    $script:PinnedTransportId = $null
    $script:PinnedAvdName = $null
    $script:EmulatorSerial = ""
    $script:AdbRunner = $null
    $script:OwnedProcesses = @()
    $script:ZioskRunIdOverride = $null
    $script:FakeFs = @{}
    $script:FakeMounts = New-Object System.Collections.ArrayList
    $script:FakeInode = 100
    $script:FakeDfTotalKb = 10485760L
    $script:FakeDfAvailKb = 8000000L
    $script:AdbPlan = New-Object System.Collections.Generic.List[string]
    $script:FakeHook = $null
    $script:FakeMountInfoText = $null
    $script:FakeBindFailsLeft = 0
    $script:DepotEntry = $null
    $script:DepotRoot = "C:\system_depot"
    $script:PushDevSettings = $false
    $script:DemoMode = $false
    $script:PosAddress = ""
    if ($script:AvdLockHeld) {
        Release-AvdExecutionLock
    }
}

function New-FakeNode {
    param(
        [string]$Kind,
        [string]$Content = "",
        [byte[]]$Bytes = $null,
        [string]$Target = "",
        [int]$DeviceId = 1,
        [int]$Inode = 0
    )
    if ($Inode -le 0) {
        $script:FakeInode++
        $Inode = $script:FakeInode
    }
    if ($null -eq $Bytes) {
        $Bytes = [System.Text.Encoding]::UTF8.GetBytes($Content)
    }
    return @{
        Kind     = $Kind
        Content  = $Content
        Bytes    = $Bytes
        Target   = $Target
        DeviceId = $DeviceId
        Inode    = $Inode
    }
}

function Set-FakeNode {
    param([string]$Path, $Node)
    $script:FakeFs[(Normalize-FakePath $Path)] = $Node
}

function Ensure-FakeDir([string]$Path) {
    $p = Normalize-FakePath $Path
    if ($p -eq "/") {
        return
    }
    $parts = @($p.Trim("/").Split("/"))
    $cur = ""
    foreach ($part in $parts) {
        $cur = $cur + "/" + $part
        if (-not $script:FakeFs.ContainsKey($cur)) {
            Set-FakeNode $cur (New-FakeNode -Kind "dir")
        }
    }
}

function Resolve-FakePath {
    param(
        [string]$Path,
        [switch]$Follow
    )
    $p = Normalize-FakePath $Path
    if ($p -eq "/sdcard/ziosk" -or $p.StartsWith("/sdcard/ziosk/")) {
        $p = "/data/media/0/ziosk" + $p.Substring("/sdcard/ziosk".Length)
    }
    foreach ($m in @($script:FakeMounts.ToArray())) {
        $t = Normalize-FakePath $m.Target
        if ($p -eq $t -or $p.StartsWith("$t/")) {
            $p = (Normalize-FakePath ($m.Source + $p.Substring($t.Length)))
            break
        }
    }
    if ($Follow) {
        $parts = @($p.Trim("/").Split("/") | Where-Object { $_ })
        $acc = ""
        foreach ($part in $parts) {
            $acc = $acc + "/" + $part
            if ($script:FakeFs.ContainsKey($acc) -and $script:FakeFs[$acc].Kind -eq "symlink") {
                $target = $script:FakeFs[$acc].Target
                if ($target -and $target[0] -ne [char]"/") {
                    $target = "/" + $target
                }
                $rest = $p.Substring($acc.Length)
                return (Resolve-FakePath -Path ($target + $rest) -Follow)
            }
        }
    }
    return $p
}

function Get-FakeNode {
    param(
        [string]$Path,
        [switch]$Follow
    )
    $p = Resolve-FakePath -Path $Path -Follow:$Follow
    if ($script:FakeFs.ContainsKey($p)) {
        return $script:FakeFs[$p]
    }
    return $null
}

function Get-FakeChildren([string]$Prefix) {
    $root = Normalize-FakePath $Prefix
    return @($script:FakeFs.Keys | Where-Object { $_ -eq $root -or $_.StartsWith("$root/") })
}

function Move-FakeTree([string]$Source, [string]$Destination) {
    $src = Normalize-FakePath $Source
    $dst = Normalize-FakePath $Destination
    $keys = Get-FakeChildren $src
    $snapshot = @{}
    foreach ($k in $keys) {
        $snapshot[$k] = $script:FakeFs[$k]
    }
    foreach ($k in $keys) {
        $script:FakeFs.Remove($k)
    }
    foreach ($k in $snapshot.Keys) {
        $rel = $k.Substring($src.Length)
        $script:FakeFs[(Normalize-FakePath ($dst + $rel))] = $snapshot[$k]
    }
}

function Remove-FakeTree([string]$Path) {
    foreach ($k in (Get-FakeChildren $Path)) {
        $script:FakeFs.Remove($k)
    }
}

function Add-FakeFile {
    param([string]$Path, [string]$Content)
    $p = Normalize-FakePath $Path
    Ensure-FakeDir (Split-Path -Parent $p)
    Set-FakeNode $p (New-FakeNode -Kind "file" -Content $Content)
}

function Get-FakeFileText([string]$Path) {
    $node = Get-FakeNode -Path $Path -Follow
    if (-not $node -or $node.Kind -ne "file") {
        return $null
    }
    if ($node.Bytes) {
        return [System.Text.Encoding]::UTF8.GetString($node.Bytes)
    }
    return [string]$node.Content
}

function Test-LiveUntouched([string]$Marker = "OLD-LIVE") {
    $text = Get-FakeFileText "/data/ziosk/content/old.txt"
    if (-not $text) {
        $text = Get-FakeFileText "/data/media/0/ziosk/content/old.txt"
    }
    return ($text -eq $Marker)
}

function Get-AdbPlanText {
    return ($script:AdbPlan -join "`n")
}

function Test-PlanMatches([string]$Pattern) {
    return [bool]((Get-AdbPlanText) -match $Pattern)
}

function Copy-HostTreeToFake {
    param([string]$Local, [string]$Remote)
    $local = $Local.TrimEnd(".", "\", "/")
    $remote = Normalize-FakePath $Remote
    if (-not (Test-Path -LiteralPath $local)) {
        throw "fake push source missing: $Local"
    }
    if (Test-Path -LiteralPath $local -PathType Leaf) {
        $bytes = [System.IO.File]::ReadAllBytes($local)
        Ensure-FakeDir (Split-Path -Parent $remote)
        Set-FakeNode $remote (New-FakeNode -Kind "file" -Bytes $bytes -Content ([System.Text.Encoding]::UTF8.GetString($bytes)))
        return
    }
    Ensure-FakeDir $remote
    $files = @(Get-ChildItem -LiteralPath $local -Recurse -File -Force)
    foreach ($file in $files) {
        $rel = $file.FullName.Substring((Get-Item -LiteralPath $local).FullName.Length).TrimStart("\", "/")
        $dest = Normalize-FakePath "$remote/$($rel -replace '\\', '/')"
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        Ensure-FakeDir (Split-Path -Parent $dest)
        Set-FakeNode $dest (New-FakeNode -Kind "file" -Bytes $bytes -Content ([System.Text.Encoding]::UTF8.GetString($bytes)))
    }
}

function New-TempDepot {
    param([switch]$OmitDevSettings)
    $tempRoot = Join-Path $env:LOCALAPPDATA "Temp"
    if (-not [System.IO.Directory]::Exists($tempRoot)) {
        New-Item -ItemType Directory -Path $tempRoot | Out-Null
    }
    $root = Join-Path $tempRoot ("ziosk-depot-" + [guid]::NewGuid().ToString("N"))
    $entry = Join-Path $root "Cheddars"
    New-Item -ItemType Directory -Force -Path (Join-Path $entry "content") | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $entry "settings") | Out-Null
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText((Join-Path $entry "content\home.txt"), "NEW-CONTENT", $utf8)
    [System.IO.File]::WriteAllText((Join-Path $entry "settings\app.xml"), "SET", $utf8)
    if (-not $OmitDevSettings) {
        $dev = @"
<?xml version="1.0"?>
<SettingPackage>
  <Header/>
  <Settings>
    <Setting>
      <Name>restaurant.custom</Name>
      <Value>from-depot</Value>
      <DataType>string</DataType>
      <Description>keep me</Description>
      <Attributes/>
    </Setting>
  </Settings>
</SettingPackage>
"@
        [System.IO.File]::WriteAllText((Join-Path $entry "Settings_Developer.xml"), $dev, $utf8)
    }
    return $root
}

function Remove-TempDepot([string]$Root) {
    try {
        if ($Root -and [System.IO.Directory]::Exists($Root)) {
            [System.IO.Directory]::Delete($Root, $true)
        }
    }
    catch { }
}

function Add-FakeUnmanagedRootState {
    param([string]$Root = "/data/ziosk")
    Add-FakeFile "$Root/databases/guest.db" "DB-BYTES"
    Add-FakeFile "$Root/logs/runtime.log" "LOG-BYTES"
    Add-FakeFile "$Root/localData/state.json" "LOCAL-BYTES"
    Add-FakeFile "$Root/mystery/keep.txt" "UNKNOWN-DIR"
    Add-FakeFile "$Root/stray.root" "UNKNOWN-FILE"
    Add-FakeFile "$Root/jetstream/meta.json" "JS-META"
    Add-FakeFile "$Root/zApp-x86-debug.apk" "APK-BYTES"
    Set-FakeNode "$Root/current.apk" (New-FakeNode -Kind "symlink" -Target "/data/app/com.ttm.zapp.apk")
}

function Seed-RealDirectoryLive {
    $script:FakeFs = @{}
    $script:FakeMounts = New-Object System.Collections.ArrayList
    Ensure-FakeDir "/data"
    $script:FakeFs["/data"].DeviceId = 1
    Ensure-FakeDir "/data/ziosk/content"
    Ensure-FakeDir "/data/ziosk/settings"
    Ensure-FakeDir "/data/media/0/ziosk"
    Add-FakeFile "/data/ziosk/content/old.txt" "OLD-LIVE"
    Add-FakeFile "/data/ziosk/settings/old.xml" "OLD-SETTINGS"
    Add-FakeFile "/data/ziosk/Settings_Developer.xml" "<SettingPackage><Header/><Settings><Setting><Name>old.dev</Name><Value>OLD-DEV</Value><DataType>string</DataType><Description/><Attributes/></Setting></Settings></SettingPackage>"
    Add-FakeUnmanagedRootState -Root "/data/ziosk"
    $script:FakeFs["/data/ziosk"].Inode = 10
    [void]$script:FakeMounts.Add([pscustomobject]@{ Source = "/data/ziosk"; Target = "/data/media/0/ziosk" })
    Ensure-FakeDir "/data/ziosk.bak.ffffffffffff"
    Add-FakeFile "/data/ziosk.bak.ffffffffffff/keep.txt" "OTHER-RUN"
}

function Seed-EmulatedSymlinkLive {
    $script:FakeFs = @{}
    $script:FakeMounts = New-Object System.Collections.ArrayList
    Ensure-FakeDir "/data"
    $script:FakeFs["/data"].DeviceId = 1
    Ensure-FakeDir "/data/media/0/ziosk/content"
    Ensure-FakeDir "/data/media/0/ziosk/settings"
    Add-FakeFile "/data/media/0/ziosk/content/old.txt" "OLD-LIVE"
    Add-FakeFile "/data/media/0/ziosk/settings/old.xml" "OLD-SETTINGS"
    Add-FakeFile "/data/media/0/ziosk/Settings_Developer.xml" "<SettingPackage><Header/><Settings><Setting><Name>old.dev</Name><Value>OLD-DEV</Value><DataType>string</DataType><Description/><Attributes/></Setting></Settings></SettingPackage>"
    Add-FakeUnmanagedRootState -Root "/data/media/0/ziosk"
    Set-FakeNode "/data/ziosk" (New-FakeNode -Kind "symlink" -Target "/sdcard/ziosk")
}

function Seed-MissingLive {
    $script:FakeFs = @{}
    $script:FakeMounts = New-Object System.Collections.ArrayList
    Ensure-FakeDir "/data"
    $script:FakeFs["/data"].DeviceId = 1
    Ensure-FakeDir "/data/media/0"
}

function Test-UnmanagedPreserved([string]$Root = "/data/ziosk") {
    return (
        ((Get-FakeFileText "$Root/databases/guest.db") -eq "DB-BYTES") -and
        ((Get-FakeFileText "$Root/logs/runtime.log") -eq "LOG-BYTES") -and
        ((Get-FakeFileText "$Root/localData/state.json") -eq "LOCAL-BYTES") -and
        ((Get-FakeFileText "$Root/mystery/keep.txt") -eq "UNKNOWN-DIR") -and
        ((Get-FakeFileText "$Root/stray.root") -eq "UNKNOWN-FILE") -and
        ((Get-FakeFileText "$Root/jetstream/meta.json") -eq "JS-META") -and
        ((Get-FakeFileText "$Root/zApp-x86-debug.apk") -eq "APK-BYTES") -and
        ($script:FakeFs.ContainsKey((Normalize-FakePath "$Root/current.apk")) -and $script:FakeFs[(Normalize-FakePath "$Root/current.apk")].Kind -eq "symlink")
    )
}

function Test-OldRestaurantRestored([string]$Root = "/data/ziosk") {
    $dev = Get-FakeFileText "$Root/Settings_Developer.xml"
    return (
        ((Get-FakeFileText "$Root/content/old.txt") -eq "OLD-LIVE") -and
        ((Get-FakeFileText "$Root/settings/old.xml") -eq "OLD-SETTINGS") -and
        ($dev -match "OLD-DEV")
    )
}

function Get-FakeImmediateNames([string]$Root) {
    $root = Normalize-FakePath $Root
    $prefix = "$root/"
    $names = New-Object System.Collections.Generic.HashSet[string]
    foreach ($k in @($script:FakeFs.Keys)) {
        if (-not $k.StartsWith($prefix)) { continue }
        $rest = $k.Substring($prefix.Length)
        if (-not $rest) { continue }
        $name = $rest.Split("/")[0]
        [void]$names.Add($name)
    }
    return @($names)
}

function Get-FakeDf {
    return @"
Filesystem     1K-blocks    Used Available Use% Mounted on
/dev/block/sda1 $($script:FakeDfTotalKb) 2485760 $($script:FakeDfAvailKb)  24% /data
"@
}

function Get-FakeMountCount([string]$Target) {
    $t = Normalize-FakePath $Target
    return @($script:FakeMounts | Where-Object { (Normalize-FakePath $_.Target) -eq $t }).Count
}

function ConvertTo-FakeMountInfoEscape([string]$Path) {
    $p = [string]$Path
    $p = $p.Replace("\", "\134")
    $p = $p.Replace(" ", "\040")
    $p = $p.Replace([string][char]9, "\011")
    $p = $p.Replace([string][char]10, "\012")
    return $p
}

function Get-FakeMountInfoText {
    if ($null -ne $script:FakeMountInfoText) {
        return [string]$script:FakeMountInfoText
    }
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add("16 1 8:1 / / rw shared:1 - ext4 /dev/root rw")
    [void]$lines.Add("23 16 8:1 /data /data rw shared:1 - ext4 /dev/sda1 rw")
    $id = 100
    foreach ($m in @($script:FakeMounts)) {
        $id++
        $target = ConvertTo-FakeMountInfoEscape (Normalize-FakePath $m.Target)
        $source = ConvertTo-FakeMountInfoEscape (Normalize-FakePath $m.Source)
        [void]$lines.Add("$id 23 8:1 / $target rw - ext4 $source rw")
    }
    return (($lines -join "`n") + "`n")
}

function Invoke-FakeShell {
    param([string[]]$ShellArgs)
    $joined = $ShellArgs -join " "
    if ($joined -eq "df" -or $ShellArgs[0] -eq "df") {
        return [pscustomobject]@{ ExitCode = 0; Output = (Get-FakeDf) }
    }
    if ($ShellArgs[0] -eq "readlink") {
        $node = $null
        $key = Normalize-FakePath $ShellArgs[1]
        if ($script:FakeFs.ContainsKey($key)) {
            $node = $script:FakeFs[$key]
        }
        if ($node -and $node.Kind -eq "symlink") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($node.Target)`n" }
        }
        return [pscustomobject]@{ ExitCode = 1; Output = "" }
    }
    if ($ShellArgs[0] -eq "stat") {
        $follow = $false
        $format = ""
        $path = ""
        for ($i = 1; $i -lt $ShellArgs.Count; $i++) {
            if ($ShellArgs[$i] -eq "-L") {
                $follow = $true
            }
            elseif ($ShellArgs[$i] -eq "-c") {
                $format = $ShellArgs[$i + 1]
                $path = $ShellArgs[$i + 2]
                break
            }
        }
        $node = Get-FakeNode -Path $path -Follow:$follow
        if (-not $node -and -not $follow) {
            $key = Normalize-FakePath $path
            if ($script:FakeFs.ContainsKey($key)) {
                $node = $script:FakeFs[$key]
            }
        }
        if (-not $node) {
            return [pscustomobject]@{ ExitCode = 1; Output = "stat: '$path': No such file or directory`n" }
        }
        if ($format -eq "%F") {
            $label = "directory"
            if ($node.Kind -eq "symlink") { $label = "symbolic link" }
            elseif ($node.Kind -eq "file") { $label = "regular file" }
            return [pscustomobject]@{ ExitCode = 0; Output = "$label`n" }
        }
        if ($format -eq "%d") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($node.DeviceId)`n" }
        }
        if ($format -eq "%i") {
            return [pscustomobject]@{ ExitCode = 0; Output = "$($node.Inode)`n" }
        }
        if ($format -eq "%s") {
            $len = 0
            if ($node.Bytes) { $len = $node.Bytes.Length }
            return [pscustomobject]@{ ExitCode = 0; Output = "$len`n" }
        }
        return [pscustomobject]@{ ExitCode = 1; Output = "stat: bad format`n" }
    }
    if ($joined -match "stat -L -c %i /data/ziosk") {
        $a = (Get-FakeNode -Path "/data/ziosk" -Follow).Inode
        $b = (Get-FakeNode -Path "/data/media/0/ziosk" -Follow).Inode
        $c = (Get-FakeNode -Path "/sdcard/ziosk" -Follow).Inode
        return [pscustomobject]@{ ExitCode = 0; Output = "$a`n$b`n$c`n" }
    }
    if ($joined -match "find -L /data/ziosk/content" -or $joined -match "SPOT:") {
        $files = @(Get-FakeChildren "/data/ziosk/content" | Where-Object { $script:FakeFs[$_].Kind -eq "file" })
        if ($files.Count -lt 1) {
            $resolved = Resolve-FakePath -Path "/data/ziosk/content" -Follow
            $files = @(Get-FakeChildren $resolved | Where-Object { $script:FakeFs.ContainsKey($_) -and $script:FakeFs[$_].Kind -eq "file" })
        }
        if ($files.Count -lt 1) {
            return [pscustomobject]@{ ExitCode = 0; Output = "FILE:`nSPOT:EMPTY`n" }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "FILE:content/home.txt`nSPOT:OK`n" }
    }
    if ($joined -eq "cat /proc/self/mountinfo" -or ($ShellArgs[0] -eq "cat" -and $ShellArgs.Count -ge 2 -and (Normalize-FakePath $ShellArgs[1]) -eq "/proc/self/mountinfo")) {
        return [pscustomobject]@{ ExitCode = 0; Output = (Get-FakeMountInfoText) }
    }
    if ($ShellArgs[0] -eq "mkdir") {
        $paths = @()
        $seenP = $false
        foreach ($a in $ShellArgs) {
            if ($a -eq "mkdir") { continue }
            if ($a -eq "-p") { $seenP = $true; continue }
            $paths += $a
        }
        foreach ($path in $paths) {
            Ensure-FakeDir $path
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "" }
    }
    if ($ShellArgs[0] -eq "rm") {
        $path = $ShellArgs[-1]
        Remove-FakeTree $path
        return [pscustomobject]@{ ExitCode = 0; Output = "" }
    }
    if ($ShellArgs[0] -eq "mv") {
        Move-FakeTree -Source $ShellArgs[-2] -Destination $ShellArgs[-1]
        return [pscustomobject]@{ ExitCode = 0; Output = "" }
    }
    if ($ShellArgs[0] -eq "umount") {
        $target = Normalize-FakePath $ShellArgs[-1]
        $idx = -1
        for ($i = $script:FakeMounts.Count - 1; $i -ge 0; $i--) {
            if ((Normalize-FakePath $script:FakeMounts[$i].Target) -eq $target) {
                $idx = $i
                break
            }
        }
        if ($idx -ge 0) {
            $script:FakeMounts.RemoveAt($idx)
            return [pscustomobject]@{ ExitCode = 0; Output = "" }
        }
        return [pscustomobject]@{ ExitCode = 32; Output = "umount: not mounted`n" }
    }
    if ($ShellArgs[0] -eq "mount") {
        $src = $ShellArgs[-2]
        $dst = $ShellArgs[-1]
        [void]$script:FakeMounts.Add([pscustomobject]@{ Source = (Normalize-FakePath $src); Target = (Normalize-FakePath $dst) })
        return [pscustomobject]@{ ExitCode = 0; Output = "" }
    }
    if ($ShellArgs[0] -eq "test") {
        $flag = $ShellArgs[1]
        $path = $ShellArgs[2]
        $node = $null
        $key = Resolve-FakePath -Path $path -Follow:($flag -ne "-h")
        if ($script:FakeFs.ContainsKey((Normalize-FakePath $path))) {
            $node = $script:FakeFs[(Normalize-FakePath $path)]
        }
        elseif ($script:FakeFs.ContainsKey($key)) {
            $node = $script:FakeFs[$key]
        }
        $ok = $false
        if ($flag -eq "-e") { $ok = [bool]$node }
        elseif ($flag -eq "-d") { $ok = ($node -and $node.Kind -eq "dir") }
        elseif ($flag -eq "-f") { $ok = ($node -and $node.Kind -eq "file") }
        elseif ($flag -eq "-r") { $ok = [bool]$node }
        return [pscustomobject]@{ ExitCode = $(if ($ok) { 0 } else { 1 }); Output = "" }
    }
    if ($ShellArgs[0] -eq "find") {
        $path = $ShellArgs[1]
        $root = Normalize-FakePath $path
        $mindepth = $null
        $maxdepth = $null
        $filesOnly = $false
        for ($i = 2; $i -lt $ShellArgs.Count; $i++) {
            if ($ShellArgs[$i] -eq "-mindepth" -and ($i + 1) -lt $ShellArgs.Count) {
                $mindepth = [int]$ShellArgs[$i + 1]
            }
            elseif ($ShellArgs[$i] -eq "-maxdepth" -and ($i + 1) -lt $ShellArgs.Count) {
                $maxdepth = [int]$ShellArgs[$i + 1]
            }
            elseif ($ShellArgs[$i] -eq "-type" -and ($i + 1) -lt $ShellArgs.Count -and $ShellArgs[$i + 1] -eq "f") {
                $filesOnly = $true
            }
        }
        $keys = @(Get-FakeChildren $root)
        $selected = @()
        foreach ($k in $keys) {
            if ($k -eq $root) { continue }
            $rel = $k.Substring($root.Length).TrimStart("/")
            $depth = @($rel.Split("/") | Where-Object { $_ }).Count
            if ($null -ne $mindepth -and $depth -lt $mindepth) { continue }
            if ($null -ne $maxdepth -and $depth -gt $maxdepth) { continue }
            if ($filesOnly -and $script:FakeFs[$k].Kind -ne "file") { continue }
            $selected += $k
        }
        $selected = @($selected | Sort-Object)
        if ($joined -match "-exec") {
            $files = @($selected | Where-Object { $script:FakeFs[$_].Kind -eq "file" })
            $sizes = @($files | ForEach-Object { [string]$script:FakeFs[$_].Bytes.Length })
            return [pscustomobject]@{ ExitCode = 0; Output = (($sizes -join "`n") + "`n") }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = (($selected -join "`n") + "`n") }
    }
    if ($ShellArgs[0] -eq "sh" -and $joined -match "MISSING") {
        $m = [regex]::Match($joined, "-e '([^']+)'")
        $path = $(if ($m.Success) { $m.Groups[1].Value } else { $DevSettingsDevicePath })
        $key = Normalize-FakePath $path
        $node = $null
        if ($script:FakeFs.ContainsKey($key)) {
            $node = $script:FakeFs[$key]
        }
        elseif ($script:FakeFs.ContainsKey((Resolve-FakePath -Path $path -Follow))) {
            $node = $script:FakeFs[(Resolve-FakePath -Path $path -Follow)]
        }
        if (-not $node) {
            return [pscustomobject]@{ ExitCode = 0; Output = "MISSING`n" }
        }
        if ($node.Kind -eq "file" -and $node.Content -eq "__UNREADABLE__") {
            return [pscustomobject]@{ ExitCode = 0; Output = "UNREADABLE`n" }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "EXISTS`n" }
    }
    if ($ShellArgs[0] -eq "cat") {
        $text = Get-FakeFileText $ShellArgs[1]
        if ($null -eq $text) {
            return [pscustomobject]@{ ExitCode = 1; Output = "" }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = $text }
    }
    return [pscustomobject]@{ ExitCode = 0; Output = "ok`n" }
}

function Set-TransactionAdb {
    $Listing = @"
List of devices attached
emulator-5556          device product:sdk_gphone_x86 model:Android_SDK_built_for_x86 device:generic_x86 transport_id:4
"@
    $script:FakeDevicesText = $Listing
    $script:AdbRunner = {
        param($AllArgs)
        $joined = $AllArgs -join " "
        $script:AdbPlan.Add($joined) | Out-Null
        if ($script:FakeHook) {
            $hooked = & $script:FakeHook $joined $AllArgs
            if ($null -ne $hooked) {
                return $hooked
            }
        }
        if ($joined -eq "devices -l") {
            return [pscustomobject]@{ ExitCode = 0; Output = $script:FakeDevicesText }
        }
        $start = 0
        if ($AllArgs.Count -ge 2 -and $AllArgs[0] -eq "-s") {
            $start = 2
        }
        $cmd = @($AllArgs[$start..($AllArgs.Count - 1)])
        if ($cmd[0] -eq "shell") {
            return (Invoke-FakeShell -ShellArgs @($cmd[1..($cmd.Count - 1)]))
        }
        if ($cmd[0] -eq "push") {
            Copy-HostTreeToFake -Local $cmd[1] -Remote $cmd[2]
            return [pscustomobject]@{ ExitCode = 0; Output = "pushed`n" }
        }
        if ($cmd[0] -eq "pull") {
            $remote = $cmd[1]
            $local = $cmd[2]
            $node = Get-FakeNode -Path $remote -Follow
            if (-not $node -or $node.Kind -ne "file") {
                $key = Normalize-FakePath $remote
                if ($script:FakeFs.ContainsKey($key) -and $script:FakeFs[$key].Kind -eq "file") {
                    $node = $script:FakeFs[$key]
                }
            }
            if (-not $node -or $node.Kind -ne "file") {
                return [pscustomobject]@{ ExitCode = 1; Output = "adb: error: failed to stat remote object '$remote': No such file or directory`n" }
            }
            $dir = Split-Path -Parent $local
            if ($dir -and -not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Force -Path $dir | Out-Null
            }
            [System.IO.File]::WriteAllBytes($local, [byte[]]$node.Bytes)
            return [pscustomobject]@{ ExitCode = 0; Output = "pulled`n" }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = "ok`n" }
    }
}

function Pin-TestAvd {
    Set-PinnedAvdTarget -Target ([pscustomobject]@{
            Serial      = "emulator-5556"
            TransportId = "4"
            AvdName     = "zapp-regression-api29-x86"
        })
}

function New-ExistingSettingsXml([string]$ExtraName, [string]$ExtraValue) {
    $rows = [ordered]@{}
    $rows[$ExtraName] = @{
        Value       = $ExtraValue
        DataType    = "string"
        Description = 'desc <>&"'
        Attributes  = @('Shared&Mem')
    }
    $tmp = Join-Path $env:LOCALAPPDATA ("Temp\ziosk-seed-" + [guid]::NewGuid().ToString("N") + ".xml")
    Export-DeveloperSettingsXml -Rows $rows -Path $tmp
    $text = [System.IO.File]::ReadAllText($tmp)
    if ([System.IO.File]::Exists($tmp)) {
        [System.IO.File]::Delete($tmp)
    }
    return $text
}

Assert-NoParseErrors -Path $StartScript -Name "Start-ZioskTestEnv.ps1 parses"
Assert-NoParseErrors -Path $PSCommandPath -Name "ContentTransactions.Tests.ps1 parses"

. $StartScript

$Avd = "zapp-regression-api29-x86"
$RunId = "aaaabbbbcccc"

$inventorySrc = ${function:Get-HostTreeInventory}.ToString()
Assert-True -Condition ($inventorySrc -match "ErrorAction Stop" -and $inventorySrc -notmatch "SilentlyContinue") -Name "source inventory fails closed on traversal errors"

$pushSrc = ${function:Push-DepotEntryIfRequested}.ToString()
Assert-True -Condition ($pushSrc -notmatch "wipe leftover" -and $pushSrc -match "ziosk\.stage") -Name "restaurant deploy stages instead of wiping live"
Assert-True -Condition ($pushSrc -notmatch "rm -rf /data/ziosk/content") -Name "restaurant deploy does not rm live content"

$activateSrc = ${function:Invoke-ZioskRestaurantActivate}.ToString()
Assert-True -Condition ($activateSrc -notmatch "Dismount-ZioskMediaBind") -Name "restaurant activation does not tear down the root bind"
Assert-True -Condition ($activateSrc -match "Invoke-ZioskManagedSwap") -Name "restaurant activation swaps managed paths individually"

$settingsSrc = ${function:Push-DevSettingsIfRequested}.ToString()
$exportSrc = ${function:Export-DeveloperSettingsXml}.ToString()
Assert-True -Condition ($exportSrc -match "XmlWriter" -and $settingsSrc -match "ziosk-devsettings-" -and $settingsSrc -match "finally") -Name "settings use XmlWriter, run-unique temps, and finally cleanup"

$mountCountSrc = ${function:Get-DeviceMountCount}.ToString()
Assert-True -Condition ($mountCountSrc -notmatch "awk" -and $mountCountSrc -match 'cat", "/proc/self/mountinfo"') -Name "mount count cats mountinfo instead of remote awk"
Assert-True -Condition (${function:Get-LinuxMountInfoTargetCount}.ToString() -match "Could not parse mountinfo") -Name "mountinfo parser fails closed when no valid rows"

$mountBaseline = @"
16 1 8:1 / / rw shared:1 - ext4 /dev/root rw
23 16 8:1 /data /data rw shared:1 - ext4 /dev/sda1 rw
"@
$mountOne = @"
$mountBaseline
80 23 0:32 / /data/media/0/ziosk rw shared:1 - sdcardfs /data/ziosk rw
"@
$mountStacked = @"
$mountOne
81 23 0:32 / /data/media/0/ziosk rw shared:1 - sdcardfs /data/ziosk rw
"@
$mountPrefix = @"
$mountOne
90 23 8:1 / /data/media/0/ziosk/content rw - ext4 /dev/sda1 rw
91 23 8:1 / /data/media/0/ziosk-extra rw - ext4 /dev/sda1 rw
"@
$mountEscaped = @"
$mountBaseline
92 23 8:1 / /mnt/zio\040sk rw - ext4 /dev/sda1 rw
93 23 8:1 / /mnt/zio\011sk rw - ext4 /dev/sda1 rw
94 23 8:1 / /mnt/zio\012sk rw - ext4 /dev/sda1 rw
95 23 8:1 / /mnt/zio\134sk rw - ext4 /dev/sda1 rw
96 23 8:1 / /data/media/0/ziosk\040extra rw - ext4 /dev/sda1 rw
"@
$mountMalformed = @"
not a mount line
COUNT:0
36 35
`$5=="/data/media/0/ziosk"{c++} END{print "COUNT:" (c+0)}
"@
$mountMixed = @"
garbage
$mountOne
too few fields
"@

Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountBaseline -Target "/data/media/0/ziosk") -eq 0) -Name "valid mountinfo with no target rows reports 0"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountOne -Target "/data/media/0/ziosk") -eq 1) -Name "one exact target mount reports 1"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountOne -Target "/data/media/0/Ziosk") -eq 0) -Name "case-differing Ziosk target does not match ziosk mountpoint"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountStacked -Target "/data/media/0/ziosk") -eq 2) -Name "stacked exact target mounts report 2"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountPrefix -Target "/data/media/0/ziosk") -eq 1) -Name "prefix and sibling paths do not count as the target"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountEscaped -Target "/mnt/zio sk") -eq 1) -Name "octal space escape decodes for exact match"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountEscaped -Target ("/mnt/zio" + [string][char]9 + "sk")) -eq 1) -Name "octal tab escape decodes for exact match"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountEscaped -Target ("/mnt/zio" + [string][char]10 + "sk")) -eq 1) -Name "octal newline escape decodes for exact match"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountEscaped -Target "/mnt/zio\sk") -eq 1) -Name "octal backslash escape decodes for exact match"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountEscaped -Target "/data/media/0/ziosk") -eq 0) -Name "escaped sibling mountpoint does not match the unescaped target"
Assert-True -Condition ((Get-LinuxMountInfoTargetCount -Text $mountMixed -Target "/data/media/0/ziosk") -eq 1) -Name "malformed unrelated lines are ignored when valid rows exist"
Assert-Throws -Action { Get-LinuxMountInfoTargetCount -Text $mountMalformed -Target "/data/media/0/ziosk" | Out-Null } -Match "Could not parse mountinfo" -Name "malformed-only mountinfo fails closed"
Assert-Throws -Action { Get-LinuxMountInfoTargetCount -Text "" -Target "/data/media/0/ziosk" | Out-Null } -Match "Could not parse mountinfo" -Name "empty mountinfo fails closed"
Assert-Throws -Action { Get-LinuxMountInfoTargetCount -Text "   `n`n" -Target "/data/media/0/ziosk" | Out-Null } -Match "Could not parse mountinfo" -Name "whitespace-only mountinfo fails closed"

Reset-TransactionState
Set-TransactionAdb
Seed-MissingLive
Pin-TestAvd
Assert-True -Condition ((Get-DeviceMountCount -Target "/data/media/0/ziosk") -eq 0) -Name "device mount count is 0 when bind is absent"
Assert-True -Condition (Test-PlanMatches "-s emulator-5556 shell cat /proc/self/mountinfo") -Name "device mount count uses pinned serial cat of mountinfo"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
Assert-True -Condition ((Get-DeviceMountCount -Target "/data/media/0/ziosk") -eq 1) -Name "device mount count is 1 for a single bind"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
[void]$script:FakeMounts.Add([pscustomobject]@{ Source = "/data/ziosk"; Target = "/data/media/0/ziosk" })
Assert-True -Condition ((Get-DeviceMountCount -Target "/data/media/0/ziosk") -eq 2) -Name "device mount count is 2 for stacked binds"

Reset-TransactionState
Set-TransactionAdb
Seed-MissingLive
Pin-TestAvd
[void]$script:FakeMounts.Add([pscustomobject]@{ Source = "/data/ziosk"; Target = "/data/media/0/ziosk/content" })
[void]$script:FakeMounts.Add([pscustomobject]@{ Source = "/data/ziosk"; Target = "/data/media/0/ziosk-extra" })
Assert-True -Condition ((Get-DeviceMountCount -Target "/data/media/0/ziosk") -eq 0) -Name "device mount count ignores prefix and sibling bind targets"

Reset-TransactionState
Set-TransactionAdb
Pin-TestAvd
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "cat /proc/self/mountinfo") {
        return [pscustomobject]@{ ExitCode = 1; Output = "cat: /proc/self/mountinfo: No such file or directory`n" }
    }
    return $null
}
Assert-Throws -Action { Get-DeviceMountCount -Target "/data/media/0/ziosk" | Out-Null } -Match "failed with exit 1" -Name "device mount count fails closed when cat mountinfo fails"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$script:FakeDfAvailKb = 0L
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "Not enough free /data" -Name "capacity failure throws before mutation"
    Assert-True -Condition (Test-LiveUntouched) -Name "capacity failure leaves live content"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "capacity failure preserves unmanaged roots"
    Assert-True -Condition (-not (Test-PlanMatches "push ")) -Name "capacity failure issues no push"
    Assert-True -Condition (-not (Test-PlanMatches "\bmv\b")) -Name "capacity failure issues no rename"
    Assert-True -Condition (-not (Test-PlanMatches "rm -rf /data/ziosk(\s|$)")) -Name "capacity failure does not delete live"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "push .*ziosk\.stage\.$RunId/content") {
        return [pscustomobject]@{ ExitCode = 1; Output = "adb: error: failed to copy content`n" }
    }
    return $null
}
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "failed to copy content|failed with exit 1" -Name "content push failure throws"
    Assert-True -Condition (Test-LiveUntouched) -Name "content push failure leaves live content"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "content push failure preserves unmanaged roots"
    Assert-True -Condition (-not (Test-PlanMatches "\bmv /data/ziosk /data/ziosk\.bak")) -Name "content push failure does not rename live"
    Assert-True -Condition (-not (Get-FakeNode -Path "/data/ziosk.stage.$RunId")) -Name "content push failure cleans this run staging"
    Assert-True -Condition ($null -ne (Get-FakeNode -Path "/data/ziosk.bak.ffffffffffff/keep.txt")) -Name "content push failure does not delete other-run backup"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "find /data/ziosk\.stage\.$RunId " -and $joined -notmatch "-exec") {
        return [pscustomobject]@{ ExitCode = 0; Output = "`n" }
    }
    return $null
}
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "Staged file count|Staged content tree is empty|Live tree untouched" -Name "stage validation failure throws"
    Assert-True -Condition (Test-LiveUntouched) -Name "stage validation failure leaves live content"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "stage validation failure preserves unmanaged roots"
    Assert-True -Condition (-not (Test-PlanMatches "\bmv /data/ziosk /data/ziosk\.bak")) -Name "stage validation failure does not activate"
    Assert-True -Condition (-not (Get-FakeNode -Path "/data/ziosk.stage.$RunId")) -Name "stage validation failure cleans this run staging"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "\bmv\b" -and $joined -match "ziosk\.stage\.$RunId/settings") {
        return [pscustomobject]@{ ExitCode = 1; Output = "mv: settings rename failed`n" }
    }
    return $null
}
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "(?s)Restaurant activation failed.*Rollback:" -Name "second managed swap failure reports original failure and rollback"
    Assert-True -Condition (Test-OldRestaurantRestored) -Name "second managed swap failure restores old content/settings/dev settings"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "second managed swap failure preserves unmanaged roots"
    Assert-True -Condition ($script:FakeFs["/data/ziosk"].Inode -eq 10) -Name "second managed swap failure keeps the live root"
    Assert-True -Condition ($null -eq (Get-FakeNode -Path "/data/ziosk.stage.$RunId")) -Name "second managed swap failure cleans this run staging"
    Assert-True -Condition ($null -eq (Get-FakeNode -Path "/data/ziosk.bak.$RunId")) -Name "second managed swap failure cleans this run backup"
    Assert-True -Condition ($null -ne (Get-FakeNode -Path "/data/ziosk.bak.ffffffffffff/keep.txt")) -Name "second managed swap failure does not delete other-run backup"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "\bmv\b" -and $joined -match "ziosk\.stage\.$RunId/Settings_Developer\.xml") {
        return [pscustomobject]@{ ExitCode = 1; Output = "mv: Settings_Developer.xml rename failed`n" }
    }
    return $null
}
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "(?s)Restaurant activation failed.*Rollback:" -Name "third managed swap failure reports original failure and rollback"
    Assert-True -Condition (Test-OldRestaurantRestored) -Name "third managed swap failure restores old content/settings/dev settings"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "third managed swap failure preserves unmanaged roots"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/content/home.txt") -ne "NEW-CONTENT") -Name "third managed swap failure rolls back earlier content swap"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/settings/app.xml") -ne "SET") -Name "third managed swap failure rolls back earlier settings swap"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    $rootInode = $script:FakeFs["/data/ziosk"].Inode
    $bindsBefore = @($script:AdbPlan | Where-Object { $_ -match "mount --bind" }).Count
    Push-DepotEntryIfRequested
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/content/home.txt") -eq "NEW-CONTENT") -Name "successful activation exposes staged restaurant"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/content/old.txt") -ne "OLD-LIVE") -Name "successful activation replaces previous live files"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/settings/app.xml") -eq "SET") -Name "successful activation swaps settings"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/Settings_Developer.xml") -match "restaurant.custom") -Name "restaurant Settings_Developer.xml remains for merge"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "successful activation preserves databases/logs/localData/unknown/JetStream/APK-like roots"
    Assert-True -Condition ($script:FakeFs["/data/ziosk"].Inode -eq $rootInode) -Name "successful activation keeps the live root inode"
    Assert-True -Condition (-not (Test-PlanMatches "\bmv /data/ziosk /data/ziosk\.bak")) -Name "successful activation does not rename the live root"
    Assert-True -Condition (-not (Test-PlanMatches "umount /data/media/0/ziosk")) -Name "successful subtree activation does not tear down a healthy bind"
    $bindsAfter = @($script:AdbPlan | Where-Object { $_ -match "mount --bind" }).Count
    Assert-True -Condition ($bindsAfter -eq $bindsBefore) -Name "successful subtree activation does not remount a healthy bind"
    Assert-True -Condition ((Get-FakeMountCount "/data/media/0/ziosk") -eq 1) -Name "successful activation keeps a single bind"
    Assert-True -Condition ($null -eq (Get-FakeNode -Path "/data/ziosk.bak.$RunId")) -Name "successful activation removes this run backup"
    Assert-True -Condition ($null -eq (Get-FakeNode -Path "/data/ziosk.stage.$RunId")) -Name "successful activation removes this run staging"
    Assert-True -Condition ($null -ne (Get-FakeNode -Path "/data/ziosk.bak.ffffffffffff/keep.txt")) -Name "successful activation does not delete other-run backup"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
$script:FakeMounts.Clear()
Pin-TestAvd
Ensure-ContentBindMount
$firstBinds = @($script:AdbPlan | Where-Object { $_ -match "mount --bind" }).Count
Ensure-ContentBindMount
$secondBinds = @($script:AdbPlan | Where-Object { $_ -match "mount --bind" }).Count
Assert-True -Condition ($firstBinds -eq 1) -Name "first unify issues one bind"
Assert-True -Condition ($secondBinds -eq 1) -Name "rerun does not stack bind mounts"
Assert-True -Condition ((Get-FakeMountCount "/data/media/0/ziosk") -eq 1) -Name "rerun mount COUNT stays 1"

Reset-TransactionState
Set-TransactionAdb
Seed-EmulatedSymlinkLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    $linkInode = $script:FakeFs["/data/ziosk"].Inode
    Push-DepotEntryIfRequested
    Assert-True -Condition ((Get-FakeFileText "/data/media/0/ziosk/content/home.txt") -eq "NEW-CONTENT") -Name "symlink topology activates the emulated live tree"
    Assert-True -Condition (Test-UnmanagedPreserved -Root "/data/media/0/ziosk") -Name "symlink topology preserves unmanaged roots in the resolved target"
    Assert-True -Condition ((Get-FakeMountCount "/data/media/0/ziosk") -eq 0) -Name "symlink topology does not bind-mount the live tree"
    Assert-True -Condition ($script:FakeFs["/data/ziosk"].Kind -eq "symlink") -Name "symlink topology leaves /data/ziosk as a symlink"
    Assert-True -Condition ($script:FakeFs["/data/ziosk"].Target -eq "/sdcard/ziosk") -Name "symlink topology keeps the original symlink target"
    Assert-True -Condition ($script:FakeFs["/data/ziosk"].Inode -eq $linkInode) -Name "symlink topology keeps /data/ziosk identity"
    Assert-True -Condition ((Get-FakeFileText "/data/media/0/ziosk/Settings_Developer.xml") -match "restaurant.custom") -Name "symlink topology swaps depot Settings_Developer.xml inside the target"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Set-FakeNode "/data/ziosk" (New-FakeNode -Kind "symlink" -Target "/opt/elsewhere/ziosk")
Pin-TestAvd
$depot = New-TempDepot
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "Unsafe restaurant topology" -Name "unsupported topology fails before mutation"
    Assert-True -Condition ($script:FakeFs.ContainsKey("/data/ziosk/content/old.txt")) -Name "unsupported topology leaves previous live files"
    Assert-True -Condition (
        $script:FakeFs.ContainsKey("/data/ziosk/databases/guest.db") -and
        $script:FakeFs.ContainsKey("/data/ziosk/logs/runtime.log") -and
        $script:FakeFs.ContainsKey("/data/ziosk/localData/state.json") -and
        $script:FakeFs.ContainsKey("/data/ziosk/mystery/keep.txt") -and
        $script:FakeFs.ContainsKey("/data/ziosk/stray.root") -and
        $script:FakeFs.ContainsKey("/data/ziosk/jetstream/meta.json") -and
        $script:FakeFs.ContainsKey("/data/ziosk/zApp-x86-debug.apk")
    ) -Name "unsupported topology preserves unmanaged roots"
    Assert-True -Condition (-not (Test-PlanMatches "push ")) -Name "unsupported topology issues no push"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
$script:FakeFs["/data/ziosk/content"].DeviceId = 2
Pin-TestAvd
$depot = New-TempDepot
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    Assert-Throws -Action { Push-DepotEntryIfRequested } -Match "same filesystem|Cannot rename" -Name "cross-device managed path fails before staging"
    Assert-True -Condition (Test-OldRestaurantRestored) -Name "cross-device failure leaves previous restaurant"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "cross-device failure preserves unmanaged roots"
    Assert-True -Condition (-not (Test-PlanMatches "push ")) -Name "cross-device failure issues no push"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot -OmitDevSettings
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    Push-DepotEntryIfRequested
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/content/home.txt") -eq "NEW-CONTENT") -Name "source without Settings_Developer still swaps content"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/Settings_Developer.xml") -match "OLD-DEV") -Name "source without Settings_Developer preserves the device file"
    Assert-True -Condition (Test-UnmanagedPreserved) -Name "source without Settings_Developer preserves unmanaged roots"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-MissingLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
try {
    Push-DepotEntryIfRequested
    Assert-True -Condition ($script:FakeFs.ContainsKey("/data/ziosk") -and $script:FakeFs["/data/ziosk"].Kind -eq "dir") -Name "first-create keeps a stable directory root"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/content/home.txt") -eq "NEW-CONTENT") -Name "first-create writes managed content"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/settings/app.xml") -eq "SET") -Name "first-create writes managed settings"
    Assert-True -Condition ((Get-FakeFileText "/data/ziosk/Settings_Developer.xml") -match "restaurant.custom") -Name "first-create writes depot Settings_Developer.xml"
    $names = @(Get-FakeImmediateNames "/data/ziosk")
    $unexpected = @($names | Where-Object { $_ -notin @("content", "settings", "Settings_Developer.xml") })
    Assert-True -Condition ($unexpected.Count -eq 0) -Name "first-create creates only managed paths under a stable root"
    Assert-True -Condition ((Get-FakeMountCount "/data/media/0/ziosk") -eq 1) -Name "first-create establishes a single missing bind"
}
finally {
    Remove-TempDepot $depot
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
$DemoMode = $false
Remove-FakeTree $DevSettingsDevicePath
Push-DevSettingsIfRequested
$created = Get-FakeFileText $DevSettingsDevicePath
Assert-True -Condition ($created -match "global\.RN\.orderentry\.enabled" -and $created -match "<Value>true</Value>") -Name "settings missing creates defaults"
Assert-True -Condition ($created -match "Global\.DemoMode" -and $created -match "<Value>false</Value>") -Name "created defaults include DemoMode false"
Assert-True -Condition (-not [System.IO.Directory]::Exists((Join-Path $env:LOCALAPPDATA "Temp\ziosk-devsettings-$RunId"))) -Name "settings temps are removed in finally"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
Add-FakeFile $DevSettingsDevicePath "<SettingPackage><Settings/></SettingPackage>"
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "pull /data/ziosk/Settings_Developer.xml " -and $joined -match "pull\.xml") {
        return [pscustomobject]@{ ExitCode = 1; Output = "error: closed`n" }
    }
    return $null
}
Assert-Throws -Action { Push-DevSettingsIfRequested } -Match "transport|Device file preserved" -Name "settings pull failure fails closed"
Assert-True -Condition ((Get-FakeFileText $DevSettingsDevicePath) -eq "<SettingPackage><Settings/></SettingPackage>") -Name "settings pull failure preserves device file"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
Add-FakeFile $DevSettingsDevicePath "<not-valid-xml"
Assert-Throws -Action { Push-DevSettingsIfRequested } -Match "parse failed" -Name "settings parse failure fails closed"
Assert-True -Condition ((Get-FakeFileText $DevSettingsDevicePath) -eq "<not-valid-xml") -Name "settings parse failure preserves device file"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
$specialXml = New-ExistingSettingsXml -ExtraName "amp&name" -ExtraValue '<>&"''value'
Add-FakeFile $DevSettingsDevicePath $specialXml
Push-DevSettingsIfRequested
$round = Get-FakeFileText $DevSettingsDevicePath
Assert-True -Condition ($round -match "amp&amp;name" -or $round -match "amp&name") -Name "XML special characters survive in generated names"
$tmpRound = Join-Path $env:LOCALAPPDATA ("Temp\ziosk-round-" + [guid]::NewGuid().ToString("N") + ".xml")
[System.IO.File]::WriteAllText($tmpRound, $round)
try {
    $parsed = Import-DeveloperSettingsRows -XmlPath $tmpRound
    Assert-True -Condition ($parsed.Contains("amp&name") -and $parsed["amp&name"].Value -eq '<>&"''value') -Name "XML special characters round-trip through parse"
    Assert-True -Condition ($parsed["amp&name"].Attributes -contains 'Shared&Mem') -Name "XML special characters in attributes round-trip"
}
finally {
    if ([System.IO.File]::Exists($tmpRound)) {
        [System.IO.File]::Delete($tmpRound)
    }
}

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
Add-FakeFile $DevSettingsDevicePath "<SettingPackage><Header/><Settings/></SettingPackage>"
$script:FakeHook = {
    param($joined, $hookArgs)
    if ($joined -match "Settings_Developer\.xml\.stage\.$RunId" -and $joined -match "\bpull\b") {
        $local = [string](@($hookArgs) | Select-Object -Last 1)
        if (-not $local) {
            return [pscustomobject]@{ ExitCode = 1; Output = "hook missing local path`n" }
        }
        $dir = Split-Path -Parent $local
        if ($dir -and -not [System.IO.Directory]::Exists($dir)) {
            [void][System.IO.Directory]::CreateDirectory($dir)
        }
        [System.IO.File]::WriteAllText($local, "<SettingPackage><Header/><Settings/></SettingPackage>")
        return [pscustomobject]@{ ExitCode = 0; Output = "pulled mismatch`n" }
    }
    return $null
}
Assert-Throws -Action { Push-DevSettingsIfRequested } -Match "readback mismatch|mismatched forced value" -Name "staged readback mismatch fails closed"
Assert-True -Condition ((Get-FakeFileText $DevSettingsDevicePath) -eq "<SettingPackage><Header/><Settings/></SettingPackage>") -Name "staged readback mismatch preserves live settings"
Assert-True -Condition ($null -eq (Get-FakeNode -Path "/data/ziosk/Settings_Developer.xml.stage.$RunId")) -Name "staged readback mismatch cleans this run settings staging"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$script:ZioskRunIdOverride = $RunId
$PushDevSettings = $true
$originalLive = "<SettingPackage><Header/><Settings><Setting><Name>keep.me</Name><Value>yes</Value><DataType>string</DataType><Description/><Attributes/></Setting></Settings></SettingPackage>"
Add-FakeFile $DevSettingsDevicePath $originalLive
$script:FakeHook = {
    param($joined, $args)
    if ($joined -match "pull /data/ziosk/Settings_Developer.xml " -and $joined -match "verify\.xml") {
        return [pscustomobject]@{ ExitCode = 1; Output = "verify pull failed`n" }
    }
    return $null
}
Assert-Throws -Action { Push-DevSettingsIfRequested } -Match "replace failed|post-replace" -Name "post-replace failure reports rollback"
Assert-True -Condition ((Get-FakeFileText $DevSettingsDevicePath) -eq $originalLive) -Name "post-replace failure restores previous settings file"

Reset-TransactionState
Set-TransactionAdb
Seed-RealDirectoryLive
Pin-TestAvd
$depot = New-TempDepot
$script:ZioskRunIdOverride = $RunId
$DepotEntry = "Cheddars"
$DepotRoot = $depot
$PushDevSettings = $true
try {
    Push-DepotEntryIfRequested
    Assert-True -Condition ((Get-FakeFileText $DevSettingsDevicePath) -match "restaurant.custom") -Name "staged restaurant settings still present before merge"
    Push-DevSettingsIfRequested
    $merged = Get-FakeFileText $DevSettingsDevicePath
    Assert-True -Condition ($merged -match "restaurant.custom" -and $merged -match "from-depot") -Name "merge preserves restaurant-unknown settings"
    Assert-True -Condition ($merged -match "global\.RN\.orderentry\.enabled") -Name "merge writes forced RN flags"
}
finally {
    Remove-TempDepot $depot
}

$restartSrc = ${function:Restart-ZappIfRequested}.ToString()
Assert-True -Condition ($restartSrc -match "force-stop com\.ttm\.zapp") -Name "app restart behavior is unchanged"

Write-Host ""
Write-Host "Passed: $script:Passed  Failed: $script:Failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
