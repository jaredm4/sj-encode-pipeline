# Encode-Batch.Common.ps1
# Helpers shared by Encode-Batch.ps1 (its orchestrator and worker jobs), Encode-Video.ps1 and
# Convert-DolbyVision.ps1: the log, the status file, running programs (and WSL), copying, and
# probing a video. Dot-source it; it isn't run on its own. Keep it next to those scripts.

$script:LogPath = $null
$script:EchoLog = $false
$script:StatusFile = $null
$script:LogPrefix = ''
$script:Utf8 = New-Object System.Text.UTF8Encoding $false

# Several processes (two variants of one title) can write the same log. Take the file
# exclusively for each write (readers like Get-Content -Wait are still allowed) and retry
# briefly if another writer has it.
function Add-LogText {
    param([string]$Path, [string]$Text)
    if (-not $Path) { return }
    $bytes = $script:Utf8.GetBytes($Text)
    for ($try = 0; $try -lt 400; $try++) {
        try {
            $fs = New-Object IO.FileStream($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            try { [void]$fs.Seek(0, [IO.SeekOrigin]::End); $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
            return
        } catch [IO.IOException] { Start-Sleep -Milliseconds 25 }
    }
}

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}{2}' -f (Get-Date), $script:LogPrefix, $Message
    Add-LogText $script:LogPath ($line + "`r`n")
    if ($script:EchoLog) { Write-Host $line -ForegroundColor $Color }
}

function Write-LogRaw {
    param([string]$Text)
    if ($script:LogPrefix -and $Text) { $Text = $Text -replace '^( {0,4})', ('$1' + $script:LogPrefix.Replace('$', '$$')) }
    Add-LogText $script:LogPath ($Text + "`r`n")
}

function Set-Status {
    param([hashtable]$Status)
    if (-not $script:StatusFile) { return }
    try {
        $tmp = $script:StatusFile + '.tmp'
        [IO.File]::WriteAllText($tmp, ($Status | ConvertTo-Json -Compress), $script:Utf8)
        Move-Item -LiteralPath $tmp -Destination $script:StatusFile -Force
    } catch { }
}

# Windows command-line quoting (CommandLineToArgvW rules).
function Join-Args {
    param([string[]]$ArgList)
    ($ArgList | ForEach-Object {
        $s = [string]$_
        if ($s -eq '') { '""' }
        elseif ($s -notmatch '[\s"]') { $s }
        else { '"' + (($s -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"' }
    }) -join ' '
}

function ConvertTo-BashQuoted {
    param([string]$Text)
    "'" + ($Text -replace "'", "'\''") + "'"
}

function ConvertTo-WslPath {
    param([string]$Path, [string]$MountRoot = '/mnt')
    if ($Path.StartsWith('/')) { return $Path }   # already a Linux path
    if ($Path -match '^([A-Za-z]):\\?(.*)$') {
        return ($MountRoot.TrimEnd('/') + '/' + $Matches[1].ToLower() + '/' + ($Matches[2] -replace '\\', '/')).TrimEnd('/')
    }
    throw "Can't map '$Path' into WSL (only drive-letter paths are supported, not UNC)."
}

function Get-FreeGB {
    param([string]$Path)
    $root = [IO.Path]::GetPathRoot($Path)
    if (-not $root -or $root.StartsWith('\\')) { throw "Free-space check needs a drive-letter path: '$Path'." }
    [Math]::Round((New-Object IO.DriveInfo $root).AvailableFreeSpace / 1GB, 1)
}

# Copies a file via "<Dest>.partial" (renamed when complete), reporting progress to the status
# file. Large sequential reads: much faster from a network drive than the encoders' own small reads.
function Copy-FileWithProgress {
    param([string]$Src, [string]$Dst, [hashtable]$StatusBase = @{})
    $part = "$Dst.partial"
    $total = (New-Object IO.FileInfo $Src).Length
    $buf = New-Object byte[] (8MB)
    $in = New-Object IO.FileStream($Src, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 1MB, [IO.FileOptions]::SequentialScan)
    try {
        $out = New-Object IO.FileStream($part, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1MB)
        try {
            $done = 0L; $t0 = Get-Date; $last = [DateTime]::MinValue
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                $out.Write($buf, 0, $n); $done += $n
                if (((Get-Date) - $last).TotalSeconds -ge 2) {
                    $last = Get-Date
                    $secs = [Math]::Max([double]0.1, ((Get-Date) - $t0).TotalSeconds)
                    $st = @{} + $StatusBase
                    $st.Pct = [Math]::Round(100.0 * $done / [Math]::Max([double]1, [double]$total), 1)
                    $st.Detail = '{0:N1} of {1:N1} GB, {2:N0} MB/s' -f ($done / 1GB), ($total / 1GB), ($done / 1MB / $secs)
                    Set-Status $st
                }
            }
        } finally { $out.Dispose() }
    } finally { $in.Dispose() }
    if ((New-Object IO.FileInfo $part).Length -ne $total) { throw "copy of $Src is incomplete" }
    Move-Item -LiteralPath $part -Destination $Dst -Force -ErrorAction Stop
}

# Runs a program, streaming stdout+stderr into the log (minus progress lines, which go to the
# status file instead). Returns ExitCode and the logged Lines.
function Invoke-Logged {
    param(
        [Parameter(Mandatory)][string]$Exe,
        [Parameter(Mandatory)][string[]]$ArgList,
        [string]$TempDir = [IO.Path]::GetTempPath(),
        [hashtable]$StatusBase = @{},
        [string]$ProgressPattern = '^\[(\d+(?:\.\d+)?)%\]\s*(.*)$',
        # NVEncC reading a pipe doesn't know the length, so it prints "<n> frames: ..." with no
        # percent: given the total, those lines are progress too.
        [long]$ProgressFrames = 0,
        [switch]$Quiet
    )
    $argStr = Join-Args $ArgList
    if (-not $Quiet) { Write-Log "> $Exe $argStr" }
    $id = [guid]::NewGuid().ToString('N')
    # Start-Process reads these paths as wildcard patterns (in Windows PowerShell), so a folder
    # with [ ] in its name (e.g. a Dest of "...\Movie (2024) [tmdbid-1]") breaks it: then the
    # system temp folder is used for them instead.
    $runDir = $TempDir
    if ($runDir -match '[\[\]\*\?]') { $runDir = [IO.Path]::GetTempPath() }
    $outFile = Join-Path $runDir "$id.out"
    $errFile = Join-Path $runDir "$id.err"
    # Input is an empty file: a program that inherited this background job's input could wait
    # on it forever (seconv, under Convert-Subtitles, did).
    $inFile = Join-Path $runDir "$id.in"
    [IO.File]::WriteAllText($inFile, '')
    # Started in the temp folder: Start-Process otherwise uses PowerShell's current folder, and
    # fails with "The directory name is invalid" if that folder no longer exists.
    $p = Start-Process -FilePath $Exe -ArgumentList $argStr -NoNewWindow -PassThru -WorkingDirectory $runDir `
        -RedirectStandardOutput $outFile -RedirectStandardError $errFile -RedirectStandardInput $inFile
    $null = $p.Handle   # keeps ExitCode available after exit (Windows PowerShell quirk)
    $st = @{} + $StatusBase; $st.Pid = $p.Id; $st.Exe = [IO.Path]::GetFileNameWithoutExtension($Exe)
    Set-Status $st

    $lines = New-Object System.Collections.Generic.List[string]
    $streams = @()
    foreach ($f in $outFile, $errFile) {
        $streams += [pscustomobject]@{ File = $f; Reader = $null; Pending = '' }
    }
    $throttle = @{ Last = [DateTime]::MinValue }

    $drain = {
        param([bool]$Final)
        foreach ($s in $streams) {
            if (-not $s.Reader) {
                if (-not [IO.File]::Exists($s.File)) { continue }
                $fs = New-Object IO.FileStream($s.File, [IO.FileMode]::Open, [IO.FileAccess]::Read,
                    ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                $s.Reader = New-Object IO.StreamReader($fs, $script:Utf8)
            }
            $chunk = $s.Reader.ReadToEnd()
            if (-not $chunk -and -not $Final) { continue }
            $text = $s.Pending + $chunk
            $parts = [regex]::Split($text, '\r\n|\r|\n')
            if ($Final) { $s.Pending = '' }
            else {
                $s.Pending = $parts[-1]
                # (careful: 0..-1 in PowerShell is "first and last", not empty)
                if ($parts.Count -gt 1) { $parts = $parts[0..($parts.Count - 2)] } else { $parts = @() }
            }
            foreach ($line0 in $parts) {
                # Colour/cursor codes (e.g. dovi_convert prints "\e[1mAction:\e[0m ...") would break matching.
                $line = $line0 -replace '\x1b\[[0-9;?]*[ -/]*[@-~]', ''
                # Animated spinner frames (dovi_convert: "Extracting RPU...  <spinner> (0m 05s)").
                if ($line -match '[\u2800-\u28FF|/\\-] \(\d+m \d{2}s\)\s*$') { continue }
                if ($ProgressFrames -gt 0 -and $line -match '^\s*(\d+) frames:\s*(.*)$') {
                    if (((Get-Date) - $throttle.Last).TotalSeconds -ge 2) {
                        $st.Pct = [Math]::Min(100, [Math]::Round(100.0 * [double]$Matches[1] / $ProgressFrames, 1)); $st.Detail = "$($Matches[1]) of $ProgressFrames frames: $($Matches[2])"
                        Set-Status $st
                        $throttle.Last = Get-Date
                    }
                } elseif ($line -match $ProgressPattern) {
                    if (((Get-Date) - $throttle.Last).TotalSeconds -ge 2) {
                        $st.Pct = [double]$Matches[1]; $st.Detail = $Matches[2]
                        Set-Status $st
                        $throttle.Last = Get-Date
                    }
                } elseif ($line.Trim()) {
                    $lines.Add($line)
                    if (-not $Quiet) { Write-LogRaw "    $line" }
                }
            }
        }
    }

    while (-not $p.HasExited) {
        & $drain $false
        Start-Sleep -Milliseconds 500
    }
    $p.WaitForExit()
    & $drain $false
    & $drain $true
    foreach ($s in $streams) { if ($s.Reader) { $s.Reader.Dispose() } }
    Remove-Item -LiteralPath $outFile, $errFile, $inFile -Force -ErrorAction SilentlyContinue
    if (-not $Quiet) { Write-Log "  exit code $($p.ExitCode)" }
    [pscustomobject]@{ ExitCode = $p.ExitCode; Lines = $lines.ToArray() }
}

# Windows (cmd.exe for pipes) or not (bash: only for the tests).
function Test-IsWindows { $env:OS -eq 'Windows_NT' }

# One argument quoted for a line run by Invoke-ShellLines (cmd.exe on Windows, else bash).
function Format-ShellArg {
    param([string]$Text)
    if (Test-IsWindows) {
        # (in a .cmd file % is expanded even inside quotes)
        if ($Text -eq '' -or $Text -match '[\s"&|<>^()%!,;=]') { '"' + $Text.Replace('%', '%%') + '"' } else { $Text }
    } else { ConvertTo-BashQuoted $Text }
}

# Runs command lines (quoted with Format-ShellArg) from a .cmd file with cmd.exe on Windows, or
# with bash elsewhere: for programs piped into each other, since Windows PowerShell's own pipe
# would mangle a binary stream. -WorkingDir: cd there first. Output is logged like
# Invoke-Logged (which runs it); the exit code is the last line's (bash: any part of a pipe).
function Invoke-ShellLines {
    param(
        [Parameter(Mandatory)][string[]]$Lines,
        [string]$WorkingDir = '',
        [string]$TempDir = [IO.Path]::GetTempPath(),
        [hashtable]$StatusBase = @{},
        [long]$ProgressFrames = 0,
        [switch]$Quiet
    )
    $win = Test-IsWindows
    # (cmd.exe /c keeps the quotes around the file's path only if there are no special
    # characters in it)
    if ($TempDir -match '[\[\]\*\?&()^%!,;=@"]') { $TempDir = [IO.Path]::GetTempPath() }
    $file = Join-Path $TempDir ([guid]::NewGuid().ToString('N') + $(if ($win) { '.cmd' } else { '.sh' }))
    if ($win) {
        $text = "@echo off`r`nchcp 65001 >nul`r`n"
        if ($WorkingDir) { $text += "cd /d $(Format-ShellArg $WorkingDir)`r`n" }
        $text += ($Lines -join "`r`n") + "`r`nexit /b %ERRORLEVEL%`r`n"
    } else {
        $text = "set -o pipefail`n"
        if ($WorkingDir) { $text += "cd $(Format-ShellArg $WorkingDir) || exit 1`n" }
        $text += ($Lines -join "`n") + "`n"
    }
    [IO.File]::WriteAllText($file, $text, $script:Utf8)
    if (-not $Quiet) { foreach ($l in $Lines) { Write-Log "> $l" } }
    try {
        if ($win) { Invoke-Logged -Exe 'cmd.exe' -ArgList @('/d', '/c', $file) -TempDir $TempDir -StatusBase $StatusBase -ProgressFrames $ProgressFrames -Quiet:$Quiet }
        else { Invoke-Logged -Exe 'bash' -ArgList @($file) -TempDir $TempDir -StatusBase $StatusBase -ProgressFrames $ProgressFrames -Quiet:$Quiet }
    } finally {
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    }
}

# Mounts Windows drives in WSL again (drvfs) when a path on them isn't visible there: network
# drives' mounts in WSL drop from time to time. Run as root (wsl -u root, no password), one at a
# time (flock), and only for a drive whose path is still missing once it has the lock (another
# process may have just fixed it). A custom -RemountCmd is run instead, as the user.
# -Paths: WSL paths under the mount root (e.g. /mnt/x/Movies/...). Returns the output lines.
function Mount-WslDrives {
    param(
        [Parameter(Mandatory)][string[]]$Paths,
        [Parameter(Mandatory)]$Wsl,
        [string]$TempDir = [IO.Path]::GetTempPath(),
        [switch]$Quiet
    )
    $root = ([string]$Wsl.MountRoot).TrimEnd('/'); if (-not $root) { $root = '/mnt' }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('set -u')
    $lines.Add('exec 9>/tmp/encode-batch-mount.lock; flock -w 300 9 || true')
    if ($Wsl.RemountCmd) {
        $check = ($Paths | ForEach-Object { "[ -e $(ConvertTo-BashQuoted $_) ]" }) -join ' && '
        $lines.Add("if ! { $check; }; then echo `"[encode-batch] running $($Wsl.RemountCmd)`"; timeout 180 $($Wsl.RemountCmd) </dev/null; fi")
        $user = $null
    } else {
        $byDrive = [ordered]@{}
        foreach ($p in $Paths) {
            if ($p -match ('^' + [regex]::Escape($root) + '/([a-zA-Z])(/|$)')) { $byDrive[$Matches[1].ToLower()] = $p }
        }
        if (-not $byDrive.Count) { return @("[encode-batch] not on a Windows drive under ${root}: $($Paths -join ', ')") }
        foreach ($d in $byDrive.Keys) {
            $mp = ConvertTo-BashQuoted "$root/$d"; $p = ConvertTo-BashQuoted $byDrive[$d]
            $lines.Add("if [ ! -e $p ]; then")
            $lines.Add("  umount -l $mp 2>/dev/null; mkdir -p $mp")
            $lines.Add("  if mount -t drvfs $($d.ToUpper()): $mp; then echo `"[encode-batch] mounted $($d.ToUpper()): at $root/$d`"; else echo `"[encode-batch] mounting $($d.ToUpper()): at $root/$d failed`"; fi")
            $lines.Add('fi')
        }
        $user = 'root'
    }
    $shFile = Join-Path $TempDir ([guid]::NewGuid().ToString('N') + '.sh')
    [IO.File]::WriteAllText($shFile, ($lines -join "`n") + "`n", $script:Utf8)
    $a = @()
    if ($Wsl.Distro) { $a += @('-d', $Wsl.Distro) }
    if ($user) { $a += @('-u', $user) }
    $a += @('-e', 'bash', (ConvertTo-WslPath $shFile $Wsl.MountRoot))
    $env:WSL_UTF8 = '1'
    try {
        (Invoke-Logged -Exe 'wsl.exe' -ArgList $a -TempDir $TempDir -Quiet:$Quiet).Lines
    } finally {
        Remove-Item -LiteralPath $shFile -Force -ErrorAction SilentlyContinue
    }
}

# Runs a bash snippet inside WSL as a login shell. Paths listed in -NeedPaths are checked
# first; if any are missing, the drives are mounted again (Mount-WslDrives) and the snippet
# is run once more. The settings file (ENCODE_SETTINGS) is passed on, for compare_encode.
function Invoke-Wsl {
    param(
        [Parameter(Mandatory)][string]$Body,
        [string[]]$NeedPaths = @(),
        [Parameter(Mandatory)]$Wsl,
        [string]$TempDir = [IO.Path]::GetTempPath(),
        [hashtable]$StatusBase = @{},
        [switch]$Quiet
    )
    $need = ($NeedPaths | ForEach-Object { ConvertTo-BashQuoted $_ }) -join ' '
    $prelude = @'
set -u
export NO_COLOR=1
exec </dev/null
if [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"; fi
eb_ensure_visible() {
  local p rc=0
  for p in "$@"; do [ -e "$p" ] || { echo "[encode-batch] not visible in WSL: $p"; rc=97; }; done
  return $rc
}
'@
    $script = $prelude + "`n"
    if ($env:ENCODE_SETTINGS -and [IO.File]::Exists($env:ENCODE_SETTINGS)) {
        try { $script += "export ENCODE_SETTINGS=$(ConvertTo-BashQuoted (ConvertTo-WslPath $env:ENCODE_SETTINGS $Wsl.MountRoot))`n" } catch { }
    }
    if ($need) { $script += "eb_ensure_visible $need || exit `$?`n" }
    $script += $Body + "`n"
    $shFile = Join-Path $TempDir ([guid]::NewGuid().ToString('N') + '.sh')
    [IO.File]::WriteAllText($shFile, ($script -replace "`r`n", "`n"), $script:Utf8)
    $a = @()
    if ($Wsl.Distro) { $a += @('-d', $Wsl.Distro) }
    $a += @('-e', 'bash', '-l', (ConvertTo-WslPath $shFile $Wsl.MountRoot))
    $env:WSL_UTF8 = '1'
    try {
        $r = Invoke-Logged -Exe 'wsl.exe' -ArgList $a -TempDir $TempDir -StatusBase $StatusBase -Quiet:$Quiet
        # 97: a needed path wasn't visible and nothing ran. Mount its drive again, then retry once.
        if ($r.ExitCode -eq 97 -and $NeedPaths.Count) {
            $gone = @($r.Lines | Where-Object { $_ -like '`[encode-batch`] not visible in WSL: *' } | ForEach-Object { $_.Substring(35) })
            if (-not $gone.Count) { $gone = $NeedPaths }
            $ml = @(Mount-WslDrives -Paths $gone -Wsl $Wsl -TempDir $TempDir -Quiet:$Quiet)
            $r2 = Invoke-Logged -Exe 'wsl.exe' -ArgList $a -TempDir $TempDir -StatusBase $StatusBase -Quiet:$Quiet
            $r = [pscustomobject]@{ ExitCode = $r2.ExitCode; Lines = @($r.Lines) + $ml + @($r2.Lines) }
        }
        $r
    } finally {
        Remove-Item -LiteralPath $shFile -Force -ErrorAction SilentlyContinue
    }
}

# The size of a file's (first) video stream, in GB of 10^9 bytes (the unit compare_encode
# reports in). A Dolby Vision 7 title is scored against a converted or baked 8.1 copy, whose
# size has nothing to do with the original's (a bake can be 3-4x bigger, a converted MEL
# smaller), so its "% of source" is measured against this instead. From mediainfo's StreamSize
# (read from the container's index, near-instant): Windows' mediainfo, else WSL's; else an
# ffmpeg stream copy in WSL (exact, but reads the whole file). Cached in -CacheFile while the
# file is unchanged. 0 if it can't be measured.
function Get-SourceVideoGB([string]$Path, [string]$CacheFile = '', $Wsl = $null, [string]$TempDir = [IO.Path]::GetTempPath()) {
    if (-not $Path -or -not [IO.File]::Exists($Path)) { return 0.0 }
    $len = (New-Object IO.FileInfo $Path).Length
    if ($CacheFile -and [IO.File]::Exists($CacheFile)) {
        try {
            $c = [IO.File]::ReadAllText($CacheFile) | ConvertFrom-Json
            if ([string]$c.Path -eq $Path -and [int64]$c.Length -eq $len -and [int64]$c.VideoBytes -gt 0) { return [double]$c.VideoBytes / 1e9 }
        } catch { }
    }
    $bytes = [int64]0; $how = ''
    if (Get-Command mediainfo -ErrorAction SilentlyContinue) {
        try {
            $o = @(& mediainfo '--Output=Video;%StreamSize%\n' $Path 2>$null) | Where-Object { "$_".Trim() } | Select-Object -First 1
            if ("$o" -match '^\s*(\d+)\s*$') { $bytes = [int64]$Matches[1]; $how = 'mediainfo' }
        } catch { }
    }
    if ($bytes -le 0 -and $Wsl) {
        $w = ConvertTo-WslPath $Path $Wsl.MountRoot
        $body = (@'
f=__F__
b=$(mediainfo --Output='Video;%StreamSize%\n' "$f" 2>/dev/null | head -1 | tr -dc 0-9)
how=mediainfo
if [ -z "$b" ]; then
  how='ffmpeg stream copy'
  k=$(ffmpeg -hide_banner -nostdin -i "$f" -map 0:v:0 -c copy -f null - 2>&1 | grep -oE 'video:[0-9]+ ?[kK]i?B' | tail -1 | grep -oE '[0-9]+')
  [ -n "$k" ] && b=$(( k * 1024 ))
fi
echo "EB_VIDEO_BYTES=${b:-0} ($how)"
'@).Replace('__F__', (ConvertTo-BashQuoted $w))
        try {
            $r = Invoke-Wsl -Wsl $Wsl -TempDir $TempDir -NeedPaths @($w) -Body $body -Quiet
            $m = @($r.Lines | Where-Object { $_ -match '^EB_VIDEO_BYTES=(\d+) \((.+)\)' }) | Select-Object -Last 1
            if ($m -and $m -match '^EB_VIDEO_BYTES=(\d+) \((.+)\)') { $bytes = [int64]$Matches[1]; $how = "$($Matches[2]) in WSL" }
        } catch { }
    }
    if ($bytes -le 0) { return 0.0 }
    if ($CacheFile) {
        try { [IO.File]::WriteAllText($CacheFile, ([ordered]@{ Path = $Path; Length = $len; VideoBytes = $bytes; How = $how; Time = (Get-Date).ToString('s') } | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false))) } catch { }
    }
    [double]$bytes / 1e9
}

# ffprobe (+ mediainfo when available) summary of the first video stream.
function Get-SourceInfo {
    param([string]$Path)
    $ErrorActionPreference = 'Continue'
    $raw = & ffprobe -v error -select_streams v:0 -show_streams -show_format -of json $Path 2>$null
    if (-not $raw) { throw "ffprobe could not read '$Path'." }
    $j = ($raw -join "`n") | ConvertFrom-Json
    $s = @($j.streams)[0]
    if (-not $s) { throw "No video stream in '$Path'." }

    $ffDv = $null
    if ($s.PSObject.Properties['side_data_list']) {
        foreach ($sd in @($s.side_data_list)) {
            if ($sd.side_data_type -eq 'DOVI configuration record') {
                $ffDv = [pscustomobject]@{ Profile = [int]$sd.dv_profile; Compat = [int]$sd.dv_bl_signal_compatibility_id }
            }
        }
    }
    $ffClass = 'None'
    if ($ffDv) {
        $ffClass = switch ($ffDv.Profile) {
            7 { 'P7' }
            8 { switch ($ffDv.Compat) { 1 { 'P8.1' } 2 { 'P8.2' } 4 { 'P8.4' } default { "P8 (compat $($ffDv.Compat))" } } }
            default { "P$($ffDv.Profile)" }
        }
    }

    $miClass = $null; $miText = ''
    if (Get-Command mediainfo -ErrorAction SilentlyContinue) {
        try {
            $miRaw = & mediainfo --Output=JSON $Path 2>$null
            $mj = ($miRaw -join "`n") | ConvertFrom-Json
            $vt = @($mj.media.track | Where-Object { $_.'@type' -eq 'Video' })[0]
            $miClass = 'None'
            if ($vt -and $vt.PSObject.Properties['HDR_Format']) { $miText = [string]$vt.HDR_Format }
            if ($vt -and $vt.PSObject.Properties['HDR_Format'] -and $vt.HDR_Format -match 'Dolby Vision') {
                $fmt = @($vt.HDR_Format -split ' / ')
                $idx = 0
                for ($k = 0; $k -lt $fmt.Count; $k++) { if ($fmt[$k] -match 'Dolby Vision') { $idx = $k; break } }
                $prof = ''; $comp = ''
                if ($vt.PSObject.Properties['HDR_Format_Profile']) {
                    $ps = @($vt.HDR_Format_Profile -split ' / ')
                    if ($idx -lt $ps.Count) { $prof = $ps[$idx] } else { $prof = $ps[0] }
                }
                if ($vt.PSObject.Properties['HDR_Format_Compatibility']) {
                    $cs = @($vt.HDR_Format_Compatibility -split ' / ')
                    if ($idx -lt $cs.Count) { $comp = $cs[$idx] }
                }
                $miText = "$($vt.HDR_Format) | $prof | $comp"
                if ($prof -match 'dv[a-z0-9]{2}\.(\d{2})') {
                    $pn = [int]$Matches[1]
                    $miClass = switch ($pn) {
                        7 { 'P7' }
                        8 { if ($comp -match 'HDR10') { 'P8.1' } elseif ($comp -match 'HLG') { 'P8.4' } elseif ($comp -match 'SDR') { 'P8.2' } else { "P8 ($comp)" } }
                        default { "P$pn" }
                    }
                } else { $miClass = 'DV (unknown profile)' }
            }
        } catch { $miClass = $null }
    }

    # Use both opinions: any disagreement about Dolby Vision is a reason to stop, not guess.
    $dv = $ffClass
    if ($null -ne $miClass -and $miClass -ne $ffClass) {
        if ($ffClass -eq 'None') { $dv = $miClass } elseif ($miClass -ne 'None') { $dv = "Mismatch (ffprobe $ffClass, mediainfo $miClass)" }
    }

    $dur = 0.0
    if ($j.format -and $j.format.PSObject.Properties['duration']) {
        [void][double]::TryParse([string]$j.format.duration, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$dur)
    }
    $trc = ''; if ($s.PSObject.Properties['color_transfer']) { $trc = [string]$s.color_transfer }
    $fps = '24000/1001'; if ($s.PSObject.Properties['r_frame_rate'] -and $s.r_frame_rate -match '^\d+/\d+$') { $fps = $s.r_frame_rate }
    $hdr = ($trc -eq 'smpte2084' -or $trc -eq 'arib-std-b67')
    # Pixel shape (sample aspect ratio), when the pixels aren't square: a DVD's 720x480 is shown
    # at 4:3 or 16:9. ffprobe takes it from the container (an MKV's display size) before the
    # stream, which for some sources (field-coded H.264) is the only place it's written; passed
    # to NVEncC as --sar, since the encode won't carry it otherwise. '' = square.
    $sar = ''
    if ($s.PSObject.Properties['sample_aspect_ratio'] -and [string]$s.sample_aspect_ratio -match '^(\d+):(\d+)$' -and [int]$Matches[1] -gt 0 -and [int]$Matches[2] -gt 0 -and $Matches[1] -ne $Matches[2]) {
        $sar = '{0}:{1}' -f [int]$Matches[1], [int]$Matches[2]
    }

    # HDR only: read the static metadata and whether HDR10+ is present, the way FastFlix does,
    # so NVEncC gets explicit values instead of relying on "auto"/"copy".
    $colorArgs = @(); $masterDisplay = ''; $maxCll = ''; $hdr10Plus = $false
    if ($hdr) {
        $okMatrix = 'bt709', 'bt2020nc', 'bt2020c', 'smpte170m', 'bt470bg'
        $okPrim = 'bt709', 'bt2020', 'smpte170m', 'bt470bg', 'smpte432'
        if ($s.PSObject.Properties['color_space'] -and $okMatrix -contains $s.color_space) { $colorArgs += @('--colormatrix', [string]$s.color_space) }
        $colorArgs += @('--transfer', $trc)
        if ($s.PSObject.Properties['color_primaries'] -and $okPrim -contains $s.color_primaries) { $colorArgs += @('--colorprim', [string]$s.color_primaries) }

        $side = @()
        if ($s.PSObject.Properties['side_data_list']) { $side += @($s.side_data_list) }
        $fr = & ffprobe -v error -select_streams v:0 -read_intervals '%+#6' -show_frames -show_entries 'frame=side_data_list' -of json $Path 2>$null
        if ($fr) {
            try { foreach ($f in @((($fr -join "`n") | ConvertFrom-Json).frames)) { if ($f.PSObject.Properties['side_data_list']) { $side += @($f.side_data_list) } } } catch { }
        }
        $num = {
            param($v)
            $t = [string]$v
            if ($t -match '^(-?[\d.]+)/([\d.]+)$') { [double]$Matches[1] / [double]$Matches[2] } else { [double]$t }
        }
        $md = $side | Where-Object { $_.side_data_type -eq 'Mastering display metadata' -and $_.PSObject.Properties['red_x'] } | Select-Object -First 1
        if ($md) {
            $c = { param($v) [int][Math]::Round((& $num $v) * 50000) }
            $l = { param($v) [long][Math]::Round((& $num $v) * 10000) }
            $masterDisplay = 'G({0},{1})B({2},{3})R({4},{5})WP({6},{7})L({8},{9})' -f `
                (& $c $md.green_x), (& $c $md.green_y), (& $c $md.blue_x), (& $c $md.blue_y),
                (& $c $md.red_x), (& $c $md.red_y), (& $c $md.white_point_x), (& $c $md.white_point_y),
                (& $l $md.max_luminance), (& $l $md.min_luminance)
        }
        $cl = $side | Where-Object { $_.side_data_type -eq 'Content light level metadata' } | Select-Object -First 1
        if ($cl -and ([int]$cl.max_content -gt 0 -or [int]$cl.max_average -gt 0)) { $maxCll = '{0},{1}' -f [int]$cl.max_content, [int]$cl.max_average }
        $hdr10Plus = [bool]($side | Where-Object { $_.side_data_type -match '2094-40|HDR10\+' } | Select-Object -First 1)
        if (-not $hdr10Plus -and $miText -match '2094') { $hdr10Plus = $true }
    }

    [pscustomobject]@{
        Codec     = [string]$s.codec_name
        Width     = [int]$s.width
        Height    = [int]$s.height
        Fps       = $fps
        Sar       = $sar
        Duration  = $dur
        Transfer  = $trc
        Hdr       = $hdr
        Hdr10Plus = $hdr10Plus
        ColorArgs = $colorArgs
        MasterDisplay = $masterDisplay
        MaxCll    = $maxCll
        Dv        = $dv
        DvDetail  = "ffprobe=$ffClass mediainfo=$(if ($null -eq $miClass) { 'n/a' } else { $miClass }) $miText".Trim()
    }
}

# Whether a video is progressive, telecined (film frames spread over interlaced fields, 3:2),
# pulled down (progressive film frames with every 5th frame repeated whole, e.g. CG or animation
# made at 23.976 and put on a 29.97 disc) or interlaced (every field its own moment), from ffmpeg's
# idet and signalstats filters at -Samples points across it (-Frames frames each). Each run of
# 30 frames (6 cycles of 5) counts as:
#   telecine     a field shown twice (idet's repeated fields) at the same 2 of every 5 frames, in
#                frames idet mostly sees as interlaced: 3:2 pulldown
#   pulldown     frames mostly progressive, and in the cycles with movement, the same 1 of every
#                5 frames (nearly) unchanged from the one before (signalstats YDIF at most half
#                the cycle's median), in all but one of them (and at least 4)
#   interlaced   most frames interlaced and (almost) no repeated fields
#   progressive  most frames progressive
#   (neither: too still or too dark to tell; not counted)
# Progressive unless the telecine, pulldown and interlaced runs are at least 3 and a quarter of
# those counted; then whichever of the three has the most. Between a tenth and a quarter it's
# still Progressive, but Close is set (logged as a warning: check it by eye). The field order is
# the one idet sees more of (the picture, not the stream's flag, which DVDs often get wrong). A
# source whose decoder already outputs whole frames (a soft-pulldown DVD, flagged to repeat fields
# rather than storing them) reads as progressive.
function Get-ScanType {
    param([Parameter(Mandatory)][string]$Path, [double]$Duration = 0, [int]$Samples = 8, [int]$Frames = 300)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $starts = @()
    if ($Duration -gt 60 -and $Samples -gt 1) {
        for ($i = 0; $i -lt $Samples; $i++) { $starts += ($Duration * (0.1 + 0.8 * $i / ($Samples - 1))).ToString('0.###', $inv) }
    } else { $starts = @('0') }
    $tele = 0; $pull = 0; $video = 0; $prog = 0; $tff = 0; $bff = 0
    $vf = 'idet,signalstats,metadata=mode=print:key=lavfi.idet.single.current_frame,metadata=mode=print:key=lavfi.idet.repeated.current_frame,metadata=mode=print:key=lavfi.signalstats.YDIF'
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    foreach ($ss in $starts) {
        $ffArgs = @('-hide_banner', '-nostats', '-nostdin', '-loglevel', 'info', '-ss', $ss, '-i', $Path, '-map', '0:v:0', '-frames:v', "$Frames",
                    '-vf', $vf, '-an', '-sn', '-f', 'null', '-')
        $lines = & ffmpeg @ffArgs 2>&1 | ForEach-Object { "$_" }
        $lab = New-Object System.Collections.Generic.List[string]
        $rep = New-Object System.Collections.Generic.List[string]
        $ydif = New-Object System.Collections.Generic.List[double]
        foreach ($l in $lines) {
            if ($l -match 'lavfi\.idet\.(single|repeated)\.current_frame=(\w+)') {
                if ($Matches[1] -eq 'single') { $lab.Add($Matches[2]) } else { $rep.Add($Matches[2]) }
            } elseif ($l -match 'lavfi\.signalstats\.YDIF=([-+\d.eE]+)') {
                $v = 0.0; [void][double]::TryParse($Matches[1], [Globalization.NumberStyles]::Float, $inv, [ref]$v); $ydif.Add($v)
            }
        }
        $n = [Math]::Min($lab.Count, [Math]::Min($rep.Count, $ydif.Count))
        for ($k = 0; $k -lt $n; $k++) { if ($lab[$k] -eq 'tff') { $tff++ } elseif ($lab[$k] -eq 'bff') { $bff++ } }
        for ($c = 0; $c + 30 -le $n; $c += 30) {
            $il = 0; $pr = 0; $ph = @(0, 0, 0, 0, 0); $low = @(0, 0, 0, 0, 0); $moving = 0
            for ($k = 0; $k -lt 30; $k++) {
                $x = $lab[$c + $k]
                if ($x -eq 'tff' -or $x -eq 'bff') { $il++ } elseif ($x -eq 'progressive') { $pr++ }
                if ($rep[$c + $k] -eq 'top' -or $rep[$c + $k] -eq 'bottom') { $ph[$k % 5]++ }
            }
            for ($q = 0; $q -lt 30; $q += 5) {
                $cyc = @(0..4 | ForEach-Object { $ydif[$c + $q + $_] })
                $sorted = @($cyc | Sort-Object)
                if ($sorted[4] -lt 0.1) { continue }   # (nearly) no movement: says nothing
                $moving++
                for ($k = 0; $k -lt 5; $k++) { if ($cyc[$k] -le 0.5 * $sorted[2]) { $low[$k]++ } }
            }
            $r = ($ph | Measure-Object -Sum).Sum
            $top2 = (@($ph | Sort-Object -Descending) | Select-Object -First 2 | Measure-Object -Sum).Sum
            $bestLow = ($low | Measure-Object -Maximum).Maximum
            if ($il -ge 9 -and $r -ge 4 -and $top2 -ge 0.8 * $r) { $tele++ }
            elseif ($il -lt 9 -and $moving -ge 4 -and $bestLow -ge 4 -and $bestLow -ge $moving - 1) { $pull++ }
            elseif ($il -ge 15 -and $r -le 2) { $video++ }
            elseif ($pr -ge 15) { $prog++ }
        }
    }
    $ErrorActionPreference = $eap
    $counted = $tele + $pull + $video + $prog
    $other = $tele + $pull + $video
    $type = 'Progressive'; $close = $false
    if ($other -ge 3 -and $other -ge 0.25 * $counted) {
        if ($pull -ge $tele -and $pull -ge $video) { $type = 'Pulldown' } elseif ($video -gt $tele) { $type = 'Interlaced' } else { $type = 'Telecine' }
    } elseif ($other -ge 3 -and $other -ge 0.1 * $counted) { $close = $true }
    [pscustomobject][ordered]@{
        Type       = $type
        FieldOrder = $(if ($bff -gt $tff) { 'bff' } else { 'tff' })
        Close      = $close
        Detail     = ('idet + signalstats, {0} samples: {1} telecine, {2} pulldown, {3} interlaced, {4} progressive runs of 30 frames; fields {5} tff / {6} bff' -f $starts.Count, $tele, $pull, $video, $prog, $tff, $bff)
    }
}
