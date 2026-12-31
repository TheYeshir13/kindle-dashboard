#requires -Version 5.1
# kindle-install.ps1 - Generic Windows deploy watcher for the active Kindle dashboard code.
#
# Waits for a drive that contains the marker file
#     extensions/dashboard/loop.sh
# (menu.json is deliberately NOT used as marker: it is not part of the public
# export). As soon as such a drive appears, the public dashboard files are
# copied from the local repository onto that drive.
#
# Private/local files (config.local.sh, dates.txt, muell.ics, weather.csv, logs,
# FBInk, ...) are never required and never copied by default. Optional private
# overlays are explicit opt-ins only:
#   -Config <file>  -> extensions/dashboard/config.local.sh
#   -Dates/-Muell   -> extensions/dashboard/local/dates.txt / .../local/muell.ics
#                      (sources: repo-local files or -ConfigRepo; backups as
#                      '<target>.bak' next to the target)
#
# Usage:
#   powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 `
#       [-Minutes 30] [-Work 'C:\kindle-dashboard-work'] [-Repo '<path>'] `
#       [-Config '<file>' | -ConfigRepo '<path>'] [-Dates] [-Muell] [-OepnvProbe]
#
# Exit codes:
#   0  all files copied and byte-verified (identical overlays skipped)
#   1  usage/parameter error or unexpected error
#   2  one or more source files are missing (nothing deployed)
#   3  no drive with the marker file found within -Minutes and no scan
#      errors (files pending)
#   4  copy/verify errors or pending files after the deploy started
#   5  drive scan error(s) (enumeration/inspection) or multiple drives with
#      the marker found; aborted before any copy (fail closed)

param(
    [ValidateRange(0, 10080)]
    [int]$Minutes = 30,

    [string]$Work = 'C:\kindle-dashboard-work',

    [string]$Repo = '',

    [string]$Config = '',

    [string]$ConfigRepo = '',

    [switch]$Dates,

    [switch]$Muell,

    [switch]$OepnvProbe
)


function Write-Log {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Level = 'INFO'
    )
    $line = '[{0}] [{1,-5}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        default { Write-Host $line }
    }
}


function Get-Sha256Hex {
    # Returns the lowercase hex SHA-256 of the given bytes.
    param([byte[]]$Bytes)
    if ($null -eq $Bytes) { $Bytes = [byte[]]@() }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        $sb = New-Object -TypeName System.Text.StringBuilder
        foreach ($b in $hash) { [void]$sb.Append($b.ToString('x2')) }
        return $sb.ToString()
    }
    finally {
        $sha.Dispose()
    }
}


function Get-FileSha256Hex {
    # Returns the lowercase hex SHA-256 of a file.
    param([Parameter(Mandatory = $true)][string]$Path)
    return Get-Sha256Hex -Bytes ([System.IO.File]::ReadAllBytes($Path))
}


function ConvertTo-LfBytes {
    # Strips any BOM and converts CRLF/CR line endings to LF.
    # Returns the resulting bytes (UTF-8 without BOM for text input).
    param([byte[]]$Bytes)
    if ($null -eq $Bytes) { $Bytes = [byte[]]@() }

    # UTF-8 BOM (EF BB BF)
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        if ($Bytes.Length -eq 3) {
            $Bytes = [byte[]]::new(0)
        }
        else {
            $rest = [byte[]]::new($Bytes.Length - 3)
            [System.Array]::Copy($Bytes, 3, $rest, 0, $Bytes.Length - 3)
            $Bytes = $rest
        }
    }
    # UTF-16 LE with BOM: decode, normalize, re-encode as UTF-8 without BOM
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) {
        $text = [System.Text.Encoding]::Unicode.GetString($Bytes, 2, $Bytes.Length - 2)
        $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")
        return ,([System.Text.Encoding]::UTF8.GetBytes($text))
    }
    # UTF-16 BE with BOM: decode, normalize, re-encode as UTF-8 without BOM
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) {
        $text = [System.Text.Encoding]::BigEndianUnicode.GetString($Bytes, 2, $Bytes.Length - 2)
        $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")
        return ,([System.Text.Encoding]::UTF8.GetBytes($text))
    }

    # Byte-level CRLF -> LF and lone CR -> LF. Safe for ASCII/UTF-8 input because
    # 0x0D and 0x0A never occur inside multi-byte UTF-8 sequences.
    $out = New-Object -TypeName 'System.Collections.Generic.List[byte]'
    for ($i = 0; $i -lt $Bytes.Length; $i++) {
        $b = $Bytes[$i]
        if ($b -eq 0x0D) {
            if (($i + 1) -lt $Bytes.Length -and $Bytes[$i + 1] -eq 0x0A) {
                $i++ # swallow the LF of a CRLF pair
            }
            $out.Add([byte]0x0A)
        }
        else {
            $out.Add($b)
        }
    }
    return ,$out.ToArray()
}


function Copy-JobFile {
    # Copies one file to the destination drive:
    #   - text files: BOM stripped, CRLF/CR converted to LF
    #   - binary files (icons): bytes copied unchanged
    # The content is written to '<DestinationPath>.install-tmp' on the
    # destination drive first, then copied over the destination with Copy-Item
    # and byte-verified via SHA-256 (temp vs destination). The temp file is
    # removed again in finally.
    # Overlay files (-BackupBeforeOverwrite) get a '<file>.bak' backup before
    # they are overwritten; identical content is skipped (no .bak, no copy).
    # Returns an object with Status ('Copied'|'Skipped'|'Failed') and Error.
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [bool]$Binary = $false,
        [bool]$BackupBeforeOverwrite = $false
    )

    $result = [PSCustomObject]@{ Status = 'Failed'; Error = '' }
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        $result.Error = "source not found: $SourcePath"
        return $result
    }

    $temp = $null
    try {
        $srcBytes = [System.IO.File]::ReadAllBytes($SourcePath)
        [byte[]]$outBytes = $null
        if ($Binary) {
            $outBytes = $srcBytes
        }
        else {
            $outBytes = ConvertTo-LfBytes -Bytes $srcBytes
        }
        if ($null -eq $outBytes) { $outBytes = [byte[]]@() }

        $destDir = Split-Path -Parent $DestinationPath
        if (-not (Test-Path -LiteralPath $destDir -PathType Container)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }

        if ($BackupBeforeOverwrite -and (Test-Path -LiteralPath $DestinationPath -PathType Leaf)) {
            $destHash = Get-FileSha256Hex -Path $DestinationPath
            if ($destHash -eq (Get-Sha256Hex -Bytes $outBytes)) {
                $result.Status = 'Skipped' # identical content
                return $result
            }
            $backupPath = $DestinationPath + '.bak'
            Copy-Item -LiteralPath $DestinationPath -Destination $backupPath -Force -ErrorAction Stop
            if ((Get-FileSha256Hex -Path $backupPath) -ne $destHash) {
                $result.Error = "backup verify failed: $backupPath"
                return $result
            }
        }

        # Temp file next to the destination on the target drive (established
        # Kindle installer pattern), then copy it over the destination.
        $temp = $DestinationPath + '.install-tmp'
        [System.IO.File]::WriteAllBytes($temp, $outBytes)
        Copy-Item -LiteralPath $temp -Destination $DestinationPath -Force -ErrorAction Stop

        if ((Get-FileSha256Hex -Path $temp) -ne (Get-FileSha256Hex -Path $DestinationPath)) {
            $result.Error = "byte verify failed after copy: $DestinationPath"
            return $result
        }

        $result.Status = 'Copied'
        return $result
    }
    catch {
        $result.Status = 'Failed'
        $result.Error = $_.Exception.Message
        return $result
    }
    finally {
        if ($null -ne $temp -and (Test-Path -LiteralPath $temp -PathType Leaf)) {
            Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }
    }
}


function Get-DeployJobs {
    # Builds the deploy job list (public positive list + explicit opt-in
    # overlays) and the list of missing source files.
    # Returns a hashtable: @{ Jobs = @(...); Missing = @(...) }
    param(
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [string]$ConfigSource = '',
        [string]$ConfigRepoRoot = '',
        [bool]$IncludeDates = $false,
        [bool]$IncludeMuell = $false,
        [bool]$OepnvProbe = $false
    )

    $jobs = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $missing = New-Object -TypeName 'System.Collections.Generic.List[string]'

    # Default public jobs: source (repo-relative) -> destination (drive-relative)
    if ($OepnvProbe) {
        $defaultJobs = @(
            @{ Src = 'tools/RUNME.sh';                       Dst = 'RUNME.sh';                             Bin = $false },
            @{ Src = 'extensions/dashboard/probe-oepnv.sh'; Dst = 'extensions/dashboard/probe-oepnv.sh'; Bin = $false },
            @{ Src = 'tools/OEPNV-PROBE';                   Dst = 'OEPNV-PROBE';                         Bin = $false }
        )
    }
    else {
        $defaultJobs = @(
            @{ Src = 'extensions/dashboard/loop.sh';           Dst = 'extensions/dashboard/loop.sh';           Bin = $false },
            @{ Src = 'extensions/dashboard/render.awk';        Dst = 'extensions/dashboard/render.awk';        Bin = $false },
            @{ Src = 'extensions/dashboard/stop.sh';           Dst = 'extensions/dashboard/stop.sh';           Bin = $false },
            @{ Src = 'extensions/dashboard/probe-oepnv.sh';    Dst = 'extensions/dashboard/probe-oepnv.sh';    Bin = $false },
            @{ Src = 'extensions/dashboard/config.example.sh'; Dst = 'extensions/dashboard/config.example.sh'; Bin = $false },
            @{ Src = 'extensions/dashboard/dates.example.txt'; Dst = 'extensions/dashboard/dates.example.txt'; Bin = $false },
            @{ Src = 'extensions/dashboard/muell.example.ics'; Dst = 'extensions/dashboard/muell.example.ics'; Bin = $false },
            @{ Src = 'tools/RUNME.sh';                         Dst = 'RUNME.sh';                               Bin = $false }
        )
    }

    foreach ($j in $defaultJobs) {
        $srcFull = Join-Path $RepoRoot ($j.Src -replace '/', '\')
        if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $srcFull
                DestinationRelative = $j.Dst
                Binary              = [bool]$j.Bin
                Overlay             = $false
            })
        }
        else {
            [void]$missing.Add($j.Src)
        }
    }

    if (-not $OepnvProbe) {
        $iconsDir = Join-Path $RepoRoot 'extensions\dashboard\icons'
        $iconFiles = @()
        if (Test-Path -LiteralPath $iconsDir -PathType Container) {
            $iconFiles = @(Get-ChildItem -LiteralPath $iconsDir -Filter '*.png' -File | Sort-Object -Property Name)
        }
        if ($iconFiles.Count -eq 0) {
            [void]$missing.Add('extensions/dashboard/icons/*.png')
        }
        else {
            foreach ($f in $iconFiles) {
                [void]$jobs.Add([PSCustomObject]@{
                    SourceFull          = $f.FullName
                    DestinationRelative = 'extensions/dashboard/icons/' + $f.Name
                    Binary              = $true
                    Overlay             = $false
                })
            }
        }
    }

    $overlayRoot = $RepoRoot
    if (-not [string]::IsNullOrWhiteSpace($ConfigRepoRoot)) {
        $overlayRoot = $ConfigRepoRoot
    }

    # Optional private overlays (explicit opt-in only, never by default)
    if (-not [string]::IsNullOrWhiteSpace($ConfigSource)) {
        if (Test-Path -LiteralPath $ConfigSource -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $ConfigSource
                DestinationRelative = 'extensions/dashboard/config.local.sh'
                Binary              = $false
                Overlay             = $true
            })
        }
        else {
            [void]$missing.Add("config overlay source not found: $ConfigSource")
        }
    }
    if ($IncludeDates) {
        # Source: overlay root; target: default DATES_FILE path on the drive
        $srcFull = Join-Path $overlayRoot 'extensions\dashboard\dates.txt'
        if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $srcFull
                DestinationRelative = 'extensions/dashboard/local/dates.txt'
                Binary              = $false
                Overlay             = $true
            })
        }
        else {
            [void]$missing.Add('extensions/dashboard/dates.txt (source needed for -Dates in repo or -ConfigRepo)')
        }
    }
    if ($IncludeMuell) {
        # Source: overlay root; target: default MUELL_FILE path on the drive
        $srcFull = Join-Path $overlayRoot 'extensions\dashboard\muell.ics'
        if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $srcFull
                DestinationRelative = 'extensions/dashboard/local/muell.ics'
                Binary              = $false
                Overlay             = $true
            })
        }
        else {
            [void]$missing.Add('extensions/dashboard/muell.ics (source needed for -Muell in repo or -ConfigRepo)')
        }
    }

    return @{
        Jobs    = @($jobs.ToArray())
        Missing = @($missing.ToArray())
    }
}


function Get-DeployDrive {
    # Scans drives for the marker file (default: extensions/dashboard/loop.sh).
    # Returns a hashtable: @{ Roots = @(...); Errors = @(...) }.
    #   Roots:  root paths (e.g. 'E:\') of ready drives containing the marker.
    #   Errors: one entry per drive enumeration or per-drive inspection failure.
    # Callers must fail closed: any entry in Errors means abort before copying,
    # even if Roots is non-empty. Not-ready drives are skipped silently
    # (normal, e.g. empty optical drives) and are NOT errors.
    param(
        [string]$MarkerRelative = 'extensions/dashboard/loop.sh',
        [scriptblock]$DriveSource = $null # test hook: supplies the drive list; $null = real DriveInfo enumeration
    )

    $roots = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $errors = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $markerRel = $MarkerRelative -replace '/', '\'

    $drives = @()
    try {
        if ($null -eq $DriveSource) {
            $drives = @([System.IO.DriveInfo]::GetDrives())
        }
        else {
            $drives = @(& $DriveSource)
        }
    }
    catch {
        [void]$errors.Add("drive enumeration failed: $($_.Exception.Message)")
        return @{ Roots = @(); Errors = @($errors.ToArray()) }
    }

    foreach ($di in $drives) {
        $root = $null
        try {
            if ($di.IsReady -and $di.DriveType -ne [System.IO.DriveType]::NoRootDirectory) {
                $candidate = $di.RootDirectory.FullName
                $marker = Join-Path $candidate $markerRel
                if (Test-Path -LiteralPath $marker -PathType Leaf -ErrorAction Stop) {
                    $root = $candidate
                }
            }
        }
        catch {
            $name = '?'
            try { $name = [string]$di.Name } catch { # ignore
            }
            if ([string]::IsNullOrEmpty($name)) { $name = '?' }
            [void]$errors.Add("drive inspection failed for drive '$name': $($_.Exception.Message)")
        }
        if ($null -ne $root) { [void]$roots.Add($root) }
    }
    return @{
        Roots  = @($roots.ToArray())
        Errors = @($errors.ToArray())
    }
}


function Start-KindleInstall {
    # Main workflow. Returns the process exit code (see script header).
    param(
        [int]$Minutes = 30,
        [string]$Work = 'C:\kindle-dashboard-work',
        [string]$Repo = '',
        [string]$Config = '',
        [string]$ConfigRepo = '',
        [bool]$IncludeDates = $false,
        [bool]$IncludeMuell = $false,
        [bool]$OepnvProbe = $false,
        [string]$MarkerRelative = 'extensions/dashboard/loop.sh',
        [int]$PollSeconds = 3
    )

    # --- resolve repository root -------------------------------------------
    if ([string]::IsNullOrWhiteSpace($Repo)) {
        $Repo = Join-Path $Work 'kindle-dashboard'
    }
    try {
        $RepoRoot = (Resolve-Path -LiteralPath $Repo -ErrorAction Stop).Path
    }
    catch {
        Write-Log "Repository root not found: $Repo" 'ERROR'
        Write-Log 'Set -Repo (or -Work) to the local active code repository.' 'ERROR'
        return 2
    }
    if (-not (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
        Write-Log "Repository root is not a directory: $RepoRoot" 'ERROR'
        return 2
    }

    # --- resolve optional private config sources -----------------------------
    $configRepoRoot = ''
    if (-not [string]::IsNullOrWhiteSpace($ConfigRepo)) {
        try {
            $configRepoRoot = (Resolve-Path -LiteralPath $ConfigRepo -ErrorAction Stop).Path
        }
        catch {
            Write-Log "Config repository root not found: $ConfigRepo" 'ERROR'
            return 2
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($configRepoRoot) -and
        -not (Test-Path -LiteralPath $configRepoRoot -PathType Container)) {
        Write-Log "Config repository root is not a directory: $configRepoRoot" 'ERROR'
        return 2
    }

    $configSource = ''
    if (-not [string]::IsNullOrWhiteSpace($Config)) {
        try {
            $configSource = (Resolve-Path -LiteralPath $Config -ErrorAction Stop).Path
        }
        catch {
            $configSource = $Config
        }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($configRepoRoot)) {
        $configSource = Join-Path $configRepoRoot 'extensions\dashboard\config.local.sh'
    }

    # --- build job list and validate sources --------------------------------
    $build = Get-DeployJobs -RepoRoot $RepoRoot -ConfigSource $configSource `
        -ConfigRepoRoot $configRepoRoot -IncludeDates $IncludeDates `
        -IncludeMuell $IncludeMuell -OepnvProbe $OepnvProbe
    if ($build.Missing.Count -gt 0) {
        foreach ($m in $build.Missing) {
            Write-Log "Missing source: $m" 'ERROR'
        }
        Write-Log ("{0} source file(s) missing; nothing deployed." -f $build.Missing.Count) 'ERROR'
        return 2
    }
    $jobs = @($build.Jobs)

    Write-Log "Repository: $RepoRoot"
    if ($OepnvProbe) { Write-Log 'Mode: one-shot OEPNV connectivity probe' }
    if ($configRepoRoot) { Write-Log "Config repository: $configRepoRoot" }
    Write-Log ("{0} file(s) to deploy." -f $jobs.Count)
    if ($IncludeDates) { Write-Log 'Opt-in overlay: extensions/dashboard/dates.txt -> extensions/dashboard/local/dates.txt' }
    if ($IncludeMuell) { Write-Log 'Opt-in overlay: extensions/dashboard/muell.ics -> extensions/dashboard/local/muell.ics' }
    if ($configSource) { Write-Log "Opt-in overlay: $configSource -> extensions/dashboard/config.local.sh" }

    # --- wait for the drive --------------------------------------------------
    if ($Minutes -le 0) {
        Write-Log "One-shot mode (Minutes=0): checking once for a drive with '$MarkerRelative'."
    }
    else {
        Write-Log ("Waiting up to {0} minute(s) for a drive with '{1}' ..." -f $Minutes, $MarkerRelative)
    }
    $deadline = (Get-Date).AddMinutes($Minutes)
    $lastWaitLog = Get-Date
    $roots = @()
    $scanErrors = @()
    while ($true) {
        $scan = Get-DeployDrive -MarkerRelative $MarkerRelative
        $roots = @($scan.Roots)
        $scanErrors = @($scan.Errors)
        if ($scanErrors.Count -gt 0) { break } # fail closed immediately
        if ($roots.Count -gt 0) { break }
        if ($Minutes -le 0) { break }
        if ((Get-Date) -ge $deadline) { break }
        if (((Get-Date) - $lastWaitLog).TotalSeconds -ge 30) {
            Write-Log "Still waiting for a drive with '$MarkerRelative' ..."
            $lastWaitLog = Get-Date
        }
        Start-Sleep -Seconds $PollSeconds
    }

    if ($scanErrors.Count -gt 0) {
        Write-Log 'Drive scan reported error(s); aborting before any copy (fail closed).' 'ERROR'
        foreach ($e in $scanErrors) {
            Write-Log ("  scan error: {0}" -f $e) 'ERROR'
        }
        Write-Log ("{0} file(s) pending; resolve the scan error(s) and re-run." -f $jobs.Count) 'ERROR'
        return 5
    }
    if ($roots.Count -eq 0) {
        Write-Log ("No drive with '{0}' found within {1} minute(s); {2} file(s) pending." -f $MarkerRelative, $Minutes, $jobs.Count) 'ERROR'
        return 3
    }
    if ($roots.Count -gt 1) {
        Write-Log 'Multiple drives with the marker file found; aborting before any copy.' 'ERROR'
        foreach ($r in $roots) {
            Write-Log ("  matching drive: {0}" -f $r) 'ERROR'
        }
        Write-Log ("{0} file(s) pending; unplug all but one matching drive and re-run." -f $jobs.Count) 'ERROR'
        return 5
    }
    $destRoot = $roots[0]
    $markerPath = Join-Path $destRoot ($MarkerRelative -replace '/', '\')
    Write-Log ("Drive found: {0} - deploying {1} file(s)." -f $destRoot, $jobs.Count)

    # --- deploy --------------------------------------------------------------
    $copied = 0
    $skipped = 0
    $failed = 0
    $pending = New-Object -TypeName 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $jobs.Count; $i++) {
        $job = $jobs[$i]

        # drive still present?
        $driveGone = $true
        try {
            $driveGone = -not (Test-Path -LiteralPath $markerPath -PathType Leaf -ErrorAction Stop)
        }
        catch {
            $driveGone = $true
        }
        if ($driveGone) {
            Write-Log ("Drive {0} is no longer available; remaining file(s) pending." -f $destRoot) 'ERROR'
            for ($j = $i; $j -lt $jobs.Count; $j++) {
                [void]$pending.Add($jobs[$j].DestinationRelative)
            }
            break
        }

        $dest = Join-Path $destRoot ($job.DestinationRelative -replace '/', '\')
        $res = Copy-JobFile -SourcePath $job.SourceFull -DestinationPath $dest `
            -Binary $job.Binary -BackupBeforeOverwrite $job.Overlay
        switch ($res.Status) {
            'Copied'  { $copied++;  Write-Log ("COPIED  {0}" -f $job.DestinationRelative) }
            'Skipped' { $skipped++; Write-Log ("SKIPPED (identical)  {0}" -f $job.DestinationRelative) }
            default {
                $failed++
                [void]$pending.Add($job.DestinationRelative)
                Write-Log ("FAILED  {0}: {1}" -f $job.DestinationRelative, $res.Error) 'ERROR'
            }
        }
    }

    if ($failed -gt 0 -or $pending.Count -gt 0) {
        Write-Log ("Deploy incomplete: {0} copied, {1} skipped (identical), {2} failed, {3} pending." -f $copied, $skipped, $failed, $pending.Count) 'ERROR'
        return 4
    }
    Write-Log ("Deploy complete: {0} copied, {1} skipped (identical), 0 failed." -f $copied, $skipped)
    Write-Log 'Safe-eject the drive now (no automatic eject).'
    return 0
}


# --- entry point -------------------------------------------------------------
try {
    $exitCode = Start-KindleInstall -Minutes $Minutes -Work $Work -Repo $Repo `
        -Config $Config -ConfigRepo $ConfigRepo -IncludeDates $Dates.IsPresent `
        -IncludeMuell $Muell.IsPresent -OepnvProbe $OepnvProbe.IsPresent
}
catch {
    Write-Log ("Unexpected error: {0}" -f $_.Exception.Message) 'ERROR'
    $exitCode = 1
}
if ($null -eq $exitCode) { $exitCode = 1 }
exit $exitCode
