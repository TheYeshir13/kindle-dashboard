#requires -Version 5.1
# kindle-overlay-install.ps1 - Deploy aus oeffentlichem Code + privatem Overlay.
#
# Standard-Modus:
#   -PublicRepo und -Repo sind Pflicht, -Config ebenfalls.
#   Oeffentlich: Runtime, Icons, RUNME.sh und probe-oepnv.sh.
#   Privat:      config.local.sh und muell.ics, optional dates.txt mit -Dates.
#   Private Ziele bleiben direkt unter extensions/dashboard/; die private Config
#   zeigt DATES_FILE und MUELL_FILE auf diese Legacy-Pfade.
#
# -OepnvProbe:
#   Nur -PublicRepo wird gelesen. Es werden exakt drei oeffentliche Dateien
#   kopiert: tools/RUNME.sh, extensions/dashboard/probe-oepnv.sh und
#   tools/OEPNV-PROBE. Private Config, Inputs und icons bleiben unangetastet.
#   Auf dem Geraet vorhandene Config wird weiterhin verwendet; ohne Stop-ID
#   beendet der Probe sicher mit result=config_missing.
#
# Usage:
#   powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-overlay-install.ps1 `
#       -PublicRepo 'C:\pfad\kindle-dashboard' -Repo 'C:\pfad\private-config' `
#       -Config [-Minutes 30] [-Dates] [-MarkerRelative '<path>']
#
# Probe:
#   powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-overlay-install.ps1 `
#       -PublicRepo 'C:\pfad\kindle-dashboard' -OepnvProbe [-Minutes 30]
#
# Default marker: extensions/dashboard/menu.json. Alternativ kann
# '-MarkerRelative extensions/dashboard/loop.sh' gesetzt werden. Pending files
# werden bis zum Minutes-Deadline wiederholt; Minutes=0 ist one-shot.
# Backups heissen '.bak-<SHA256>' und werden vor und nach dem Schreiben
# verifiziert. Backup- und Rollback-Fehler brechen ohne Retry ab.
#
# Exit codes:
#   0  copied/byte-verified; normalized skip; content-addressed backup verified
#   1  usage/parameter error or unexpected error
#   2  root/source/config missing (nothing deployed)
#   3  no drive with the marker file found within -Minutes and no scan errors
#   4  copy/verify errors or pending files after the deploy started
#   5  drive scan error(s) or multiple drives; initial errors precede any copy

param(
    [ValidateRange(0, 10080)]
    [int]$Minutes = 30,

    [string]$PublicRepo = '',

    [string]$Repo = '',

    [switch]$Config,

    [switch]$Dates,

    [switch]$OepnvProbe,

    [string]$MarkerRelative = ''
)

$ErrorActionPreference = 'Stop'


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
    # Text is BOM-stripped and CRLF/CR-normalized to LF; binary files are
    # copied unchanged. 'Skipped' means identical NORMALIZED OUTPUT bytes.
    # Backups are content-addressed as '<destination>.bak-<previous-sha256>'.
    # The hash in the name is part of the trust check: a leftover whose bytes
    # do not match that hash is rejected before the destination is touched.
    # Traditional '.bak' files are left untouched and are not trust anchors.
    # Rollback temp files are verified before use. BackupFailure and
    # RollbackFailure are fatal and are never retried by the watcher.
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [bool]$Binary = $false,
        [bool]$BackupBeforeOverwrite = $false
    )

    $result = [PSCustomObject]@{ Status = 'Failed'; Error = '' }
    $temp = $null
    $backupTemp = $null
    $rollbackTemp = $null
    $backupPath = $null
    $backupAttempted = $false
    $backupMoveCompleted = $false
    $backupVerified = $false
    $backupIntegrityFailed = $false
    $preservedBackupHash = ''
    $destinationExisted = $false
    $destinationWriteAttempted = $false
    [byte[]]$previousBytes = $null
    $previousHash = ''

    try {
        if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf -ErrorAction Stop)) {
            $result.Error = "source not found: $SourcePath"
            return $result
        }
        $srcBytes = [System.IO.File]::ReadAllBytes($SourcePath)
        [byte[]]$outBytes = $null
        if ($Binary) {
            $outBytes = $srcBytes
        }
        else {
            $outBytes = ConvertTo-LfBytes -Bytes $srcBytes
        }
        if ($null -eq $outBytes) { $outBytes = [byte[]]@() }
        $outHash = Get-Sha256Hex -Bytes $outBytes

        $destinationExisted = Test-Path -LiteralPath $DestinationPath -PathType Leaf -ErrorAction Stop
        if ($destinationExisted) {
            $previousBytes = [System.IO.File]::ReadAllBytes($DestinationPath)
            $previousHash = Get-Sha256Hex -Bytes $previousBytes
            if ($previousHash -eq $outHash) {
                $result.Status = 'Skipped'
                return $result
            }
        }

        $destDir = Split-Path -Parent $DestinationPath
        if (-not (Test-Path -LiteralPath $destDir -PathType Container -ErrorAction Stop)) {
            New-Item -ItemType Directory -Path $destDir -Force -ErrorAction Stop | Out-Null
        }

        if ($BackupBeforeOverwrite -and $destinationExisted) {
            $backupAttempted = $true
            $backupPath = $DestinationPath + '.bak-' + $previousHash
            $backupExisted = Test-Path -LiteralPath $backupPath -PathType Leaf -ErrorAction Stop
            if ($backupExisted) {
                $preservedBackupHash = Get-FileSha256Hex -Path $backupPath
                if ($preservedBackupHash -ne $previousHash) {
                    $result.Status = 'BackupFailed'
                    $result.Error = "backup hash mismatch: $backupPath"
                    return $result
                }
                $backupVerified = $true
            }
            else {
                $backupTemp = $backupPath + '.install-tmp'
                [System.IO.File]::WriteAllBytes($backupTemp, $previousBytes)
                if ((Get-FileSha256Hex -Path $backupTemp) -ne $previousHash) {
                    throw "backup temp verify failed: $backupTemp"
                }
                [System.IO.File]::Move($backupTemp, $backupPath)
                $backupMoveCompleted = $true
                $backupTemp = $null
                if ((Get-FileSha256Hex -Path $backupPath) -ne $previousHash) {
                    throw "backup verify failed: $backupPath"
                }
                $backupVerified = $true
                $preservedBackupHash = $previousHash
            }
        }

        $temp = $DestinationPath + '.install-tmp'
        [System.IO.File]::WriteAllBytes($temp, $outBytes)
        if ((Get-FileSha256Hex -Path $temp) -ne $outHash) {
            throw "destination temp verify failed: $temp"
        }
        $destinationWriteAttempted = $true
        Copy-Item -LiteralPath $temp -Destination $DestinationPath -Force -ErrorAction Stop
        if ((Get-FileSha256Hex -Path $DestinationPath) -ne $outHash) {
            throw "byte verify failed after copy: $DestinationPath"
        }
        if ($backupVerified) {
            # Any inspection error or mismatch in this post-copy check is a
            # fatal backup-integrity failure, even though the backup was
            # verified before the destination write.
            $backupIntegrityFailed = $true
            if ((Get-FileSha256Hex -Path $backupPath) -ne $preservedBackupHash) {
                throw "backup changed unexpectedly: $backupPath"
            }
            $backupIntegrityFailed = $false
        }

        $result.Status = 'Copied'
        return $result
    }
    catch {
        $originalError = $_.Exception.Message
        $rollbackError = ''
        if ($destinationWriteAttempted) {
            try {
                if ($destinationExisted) {
                    $rollbackTemp = $DestinationPath + '.rollback-tmp'
                    [System.IO.File]::WriteAllBytes($rollbackTemp, $previousBytes)
                    if ((Get-FileSha256Hex -Path $rollbackTemp) -ne $previousHash) {
                        throw "rollback temp verify failed: $rollbackTemp"
                    }
                    Copy-Item -LiteralPath $rollbackTemp -Destination $DestinationPath -Force -ErrorAction Stop
                    if ((Get-FileSha256Hex -Path $DestinationPath) -ne $previousHash) {
                        throw "rollback verify failed: $DestinationPath"
                    }
                }
                elseif (Test-Path -LiteralPath $DestinationPath -PathType Leaf -ErrorAction Stop) {
                    Remove-Item -LiteralPath $DestinationPath -Force -ErrorAction Stop
                }
            }
            catch {
                $rollbackError = $_.Exception.Message
            }
        }
        if ($backupAttempted -and -not $backupVerified -and $backupMoveCompleted -and
            $null -ne $backupPath -and (Test-Path -LiteralPath $backupPath -PathType Leaf -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
        }
        if ($rollbackError) {
            $result.Status = 'RollbackFailed'
        }
        elseif ($backupIntegrityFailed -or ($backupAttempted -and -not $backupVerified)) {
            $result.Status = 'BackupFailed'
        }
        else {
            $result.Status = 'Failed'
        }
        $result.Error = $originalError
        if ($rollbackError) {
            $result.Error += "; rollback failed: $rollbackError"
        }
        elseif ($destinationWriteAttempted) {
            $result.Error += '; destination rolled back'
        }
        return $result
    }
    finally {
        foreach ($path in @($temp, $backupTemp, $rollbackTemp)) {
            if ($null -ne $path -and (Test-Path -LiteralPath $path -PathType Leaf -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            }
        }
    }
}


function Get-OverlayDeployJobs {
    param(
        [string]$PublicRepoRoot = '',
        [string]$OverlayRepoRoot = '',
        [bool]$IncludeConfig = $false,
        [bool]$IncludeDates = $false,
        [bool]$OepnvProbe = $false
    )

    $jobs = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $missing = New-Object -TypeName 'System.Collections.Generic.List[string]'

    if ($OepnvProbe) {
        $probeJobs = @(
            @{ Src = 'tools/RUNME.sh';                       Dst = 'RUNME.sh' },
            @{ Src = 'extensions/dashboard/probe-oepnv.sh'; Dst = 'extensions/dashboard/probe-oepnv.sh' },
            @{ Src = 'tools/OEPNV-PROBE';                   Dst = 'OEPNV-PROBE' }
        )
        foreach ($j in $probeJobs) {
            $srcFull = Join-Path $PublicRepoRoot ($j.Src -replace '/', '\')
            if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
                [void]$jobs.Add([PSCustomObject]@{
                    SourceFull          = $srcFull
                    DestinationRelative = $j.Dst
                    Binary              = $false
                    Overlay             = $false
                })
            }
            else {
                [void]$missing.Add("public:$($j.Src)")
            }
        }
        return @{
            Jobs    = @($jobs.ToArray())
            Missing = @($missing.ToArray())
        }
    }

    if ([string]::IsNullOrWhiteSpace($PublicRepoRoot)) {
        [void]$missing.Add('public root required for standard deploy')
    }
    if ([string]::IsNullOrWhiteSpace($OverlayRepoRoot)) {
        [void]$missing.Add('private overlay root required for standard deploy')
    }
    if ($missing.Count -gt 0) {
        return @{
            Jobs    = @($jobs.ToArray())
            Missing = @($missing.ToArray())
        }
    }

    $publicJobs = @(
        @{ Src = 'extensions/dashboard/loop.sh';         Dst = 'extensions/dashboard/loop.sh' },
        @{ Src = 'extensions/dashboard/render.awk';      Dst = 'extensions/dashboard/render.awk' },
        @{ Src = 'extensions/dashboard/stop.sh';         Dst = 'extensions/dashboard/stop.sh' },
        @{ Src = 'extensions/dashboard/probe-oepnv.sh'; Dst = 'extensions/dashboard/probe-oepnv.sh' },
        @{ Src = 'tools/RUNME.sh';                       Dst = 'RUNME.sh' }
    )
    foreach ($j in $publicJobs) {
        $srcFull = Join-Path $PublicRepoRoot ($j.Src -replace '/', '\')
        if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $srcFull
                DestinationRelative = $j.Dst
                Binary              = $false
                Overlay             = $false
            })
        }
        else {
            [void]$missing.Add("public:$($j.Src)")
        }
    }

    $iconsDir = Join-Path $PublicRepoRoot 'extensions\dashboard\icons'
    $iconFiles = @()
    if (Test-Path -LiteralPath $iconsDir -PathType Container) {
        $iconFiles = @(Get-ChildItem -LiteralPath $iconsDir -Filter '*.png' -File -ErrorAction Stop | Sort-Object -Property Name)
    }
    if ($iconFiles.Count -eq 0) {
        [void]$missing.Add('public:extensions/dashboard/icons/*.png')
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

    $overlayJobs = @()
    if ($IncludeConfig) {
        $overlayJobs += @{ Src = 'extensions/dashboard/config.local.sh'; Dst = 'extensions/dashboard/config.local.sh'; Backup = $true }
    }
    $overlayJobs += @{ Src = 'extensions/dashboard/muell.ics'; Dst = 'extensions/dashboard/muell.ics'; Backup = $false }
    if ($IncludeDates) {
        $overlayJobs += @{ Src = 'extensions/dashboard/dates.txt'; Dst = 'extensions/dashboard/dates.txt'; Backup = $true }
    }
    foreach ($j in $overlayJobs) {
        $srcFull = Join-Path $OverlayRepoRoot ($j.Src -replace '/', '\')
        if (Test-Path -LiteralPath $srcFull -PathType Leaf) {
            [void]$jobs.Add([PSCustomObject]@{
                SourceFull          = $srcFull
                DestinationRelative = $j.Dst
                Binary              = $false
                Overlay             = [bool]$j.Backup
            })
        }
        else {
            [void]$missing.Add("overlay:$($j.Src)")
        }
    }

    return @{
        Jobs    = @($jobs.ToArray())
        Missing = @($missing.ToArray())
    }
}

function Get-DeployDrive {
    # Scans drives for the marker file (default: extensions/dashboard/menu.json).
    # Returns a hashtable: @{ Roots = @(...); Errors = @(...) }.
    #   Roots:  root paths (e.g. 'E:\') of ready drives containing the marker.
    #   Errors: one entry per drive enumeration or per-drive inspection failure.
    # Callers must fail closed: any entry in Errors means abort before copying,
    # even if Roots is non-empty. Not-ready drives are skipped silently
    # (normal, e.g. empty optical drives) and are NOT errors.
    param(
        [string]$MarkerRelative = 'extensions/dashboard/menu.json',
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


function Get-OverlayNow {
    param([scriptblock]$Clock = $null)
    if ($null -ne $Clock) { return & $Clock }
    return Get-Date
}


function Start-KindleOverlayInstall {
    # Main workflow. Returns the process exit code (see script header).
    param(
        [int]$Minutes = 30,
        [string]$PublicRepo = '',
        [string]$Repo = '',
        [bool]$IncludeConfig = $false,
        [bool]$IncludeDates = $false,
        [bool]$OepnvProbe = $false,
        [string]$MarkerRelative = '',
        [int]$PollSeconds = 3,
        [int]$MaxAttempts = 0,
        [scriptblock]$Clock = $null
    )

    if ([string]::IsNullOrWhiteSpace($MarkerRelative)) {
        $MarkerRelative = 'extensions/dashboard/menu.json'
    }

    $PublicRepoRoot = ''
    $OverlayRepoRoot = ''
    if ([string]::IsNullOrWhiteSpace($PublicRepo)) {
        Write-Log '-PublicRepo is required.' 'ERROR'
        return 2
    }
    try {
        $PublicRepoRoot = (Resolve-Path -LiteralPath $PublicRepo -ErrorAction Stop).Path
    }
    catch {
        Write-Log "Public code root not found: $PublicRepo" 'ERROR'
        return 2
    }
    if (-not (Test-Path -LiteralPath $PublicRepoRoot -PathType Container -ErrorAction Stop)) {
        Write-Log "Public code root is not a directory: $PublicRepoRoot" 'ERROR'
        return 2
    }

    if (-not $OepnvProbe) {
        if ([string]::IsNullOrWhiteSpace($Repo)) {
            Write-Log '-Repo is required for a standard deploy and must name the private overlay checkout.' 'ERROR'
            return 2
        }
        try {
            $OverlayRepoRoot = (Resolve-Path -LiteralPath $Repo -ErrorAction Stop).Path
        }
        catch {
            Write-Log "Private overlay root not found: $Repo" 'ERROR'
            return 2
        }
        if (-not (Test-Path -LiteralPath $OverlayRepoRoot -PathType Container -ErrorAction Stop)) {
            Write-Log "Private overlay root is not a directory: $OverlayRepoRoot" 'ERROR'
            return 2
        }
        if (-not $IncludeConfig) {
            Write-Log '-Config is required for a standard deploy so the private input paths are installed.' 'ERROR'
            return 2
        }
    }

    # Build and validate every source before looking for a drive or copying.
    $build = Get-OverlayDeployJobs -PublicRepoRoot $PublicRepoRoot `
        -OverlayRepoRoot $OverlayRepoRoot -IncludeConfig $IncludeConfig `
        -IncludeDates $IncludeDates -OepnvProbe $OepnvProbe
    if ($build.Missing.Count -gt 0) {
        foreach ($m in $build.Missing) {
            Write-Log "Missing source: $m" 'ERROR'
        }
        Write-Log ("{0} source file(s) missing; nothing deployed." -f $build.Missing.Count) 'ERROR'
        return 2
    }
    $jobs = @($build.Jobs)

    if ($OepnvProbe) {
        if ($jobs.Count -ne 3) {
            Write-Log "Probe mode must contain exactly three public files, got $($jobs.Count)." 'ERROR'
            return 2
        }
        Write-Log "Public code: $PublicRepoRoot"
        Write-Log 'OEPNV probe mode: exactly three public files; private root not used.'
    }
    else {
        Write-Log "Public code: $PublicRepoRoot"
        Write-Log "Private overlay: $OverlayRepoRoot"
        Write-Log ("{0} file(s) to deploy." -f $jobs.Count)
        Write-Log 'Public: tools/RUNME.sh -> RUNME.sh and probe-oepnv.sh'
        Write-Log 'Private overlay: extensions/dashboard/muell.ics -> extensions/dashboard/muell.ics'
        Write-Log 'Required overlay: config.local.sh -> extensions/dashboard/config.local.sh (backup)'
        if ($IncludeDates) { Write-Log 'Opt-in overlay: dates.txt -> extensions/dashboard/dates.txt (backup)' }
    }

    # --- wait for the drive and retry pending files until the deadline -------
    if ($Minutes -le 0) {
        Write-Log "One-shot mode (Minutes=0): checking once for a drive with '$MarkerRelative'."
    }
    else {
        Write-Log ("Waiting up to {0} minute(s) for a drive with '{1}' ..." -f $Minutes, $MarkerRelative)
    }
    $deadline = (Get-OverlayNow -Clock $Clock).AddMinutes($Minutes)
    $lastWaitLog = Get-OverlayNow -Clock $Clock
    $roots = @()
    $scanErrors = @()
    $pendingJobs = New-Object -TypeName 'System.Collections.Generic.List[object]'
    foreach ($job in $jobs) { [void]$pendingJobs.Add($job) }
    $copyStarted = $false
    $attempts = 0
    $copied = 0
    $skipped = 0
    $failed = 0

    while ($true) {
        if ($Minutes -gt 0 -and (Get-OverlayNow -Clock $Clock) -ge $deadline) { break }
        $attempts++
        # Positive MaxAttempts is a deterministic host-test bound; zero means
        # that only Minutes/deadline limits the watcher.
        if ($MaxAttempts -gt 0 -and $attempts -gt $MaxAttempts) { break }

        $scan = Get-DeployDrive -MarkerRelative $MarkerRelative
        $roots = @($scan.Roots)
        $scanErrors = @($scan.Errors)
        if ($scanErrors.Count -gt 0) {
            Write-Log 'Drive scan reported error(s); aborting (fail closed).' 'ERROR'
            foreach ($e in $scanErrors) { Write-Log ("  scan error: {0}" -f $e) 'ERROR' }
            Write-Log ("{0} file(s) pending; resolve the scan error(s) and re-run." -f $pendingJobs.Count) 'ERROR'
            return 5
        }
        if ($roots.Count -gt 1) {
            Write-Log 'Multiple drives with the marker file found; aborting.' 'ERROR'
            foreach ($r in $roots) { Write-Log ("  matching drive: {0}" -f $r) 'ERROR' }
            Write-Log ("{0} file(s) pending; unplug all but one matching drive and re-run." -f $pendingJobs.Count) 'ERROR'
            return 5
        }

        if ($roots.Count -eq 0) {
            if (-not $copyStarted -and $Minutes -le 0) {
                Write-Log ("No drive with '{0}' found; {1} file(s) pending." -f $MarkerRelative, $pendingJobs.Count) 'ERROR'
                return 3
            }
            if ((Get-OverlayNow -Clock $Clock) -ge $deadline -or ($MaxAttempts -gt 0 -and $attempts -ge $MaxAttempts)) { break }
            if (((Get-OverlayNow -Clock $Clock) - $lastWaitLog).TotalSeconds -ge 30) {
                Write-Log "Still waiting for a drive with '$MarkerRelative' ..."
                $lastWaitLog = Get-OverlayNow -Clock $Clock
            }
            Start-Sleep -Seconds $PollSeconds
            continue
        }

        $destRoot = $roots[0]
        $markerPath = Join-Path $destRoot ($MarkerRelative -replace '/', '\')
        $copyStarted = $true
        Write-Log ("Drive found: {0} - deploying {1} pending file(s)." -f $destRoot, $pendingJobs.Count)
        $nextPending = New-Object -TypeName 'System.Collections.Generic.List[object]'

        for ($i = 0; $i -lt $pendingJobs.Count; $i++) {
            $job = $pendingJobs[$i]
            if ($Minutes -gt 0 -and (Get-OverlayNow -Clock $Clock) -ge $deadline) {
                for ($j = $i; $j -lt $pendingJobs.Count; $j++) {
                    [void]$nextPending.Add($pendingJobs[$j])
                }
                break
            }
            try {
                $markerExists = Test-Path -LiteralPath $markerPath -PathType Leaf -ErrorAction Stop
            }
            catch {
                Write-Log ("Marker inspection failed for {0}: {1}; aborting fail closed." -f $markerPath, $_.Exception.Message) 'ERROR'
                return 5
            }
            $driveGone = -not $markerExists
            if ($driveGone) {
                Write-Log ("Drive {0} is no longer available; remaining file(s) stay pending." -f $destRoot) 'ERROR'
                for ($j = $i; $j -lt $pendingJobs.Count; $j++) {
                    [void]$nextPending.Add($pendingJobs[$j])
                }
                break
            }

            # Marker inspection may block; check the clock again immediately
            # before any destination write.
            if ($Minutes -gt 0 -and (Get-OverlayNow -Clock $Clock) -ge $deadline) {
                for ($j = $i; $j -lt $pendingJobs.Count; $j++) {
                    [void]$nextPending.Add($pendingJobs[$j])
                }
                break
            }

            $dest = Join-Path $destRoot ($job.DestinationRelative -replace '/', '\')
            $res = Copy-JobFile -SourcePath $job.SourceFull -DestinationPath $dest `
                -Binary $job.Binary -BackupBeforeOverwrite $job.Overlay
            switch ($res.Status) {
                'Copied'  { $copied++; Write-Log ("COPIED  {0}" -f $job.DestinationRelative) }
                'Skipped' { $skipped++; Write-Log ("SKIPPED (identical)  {0}" -f $job.DestinationRelative) }
                'BackupFailed' {
                    $failed++
                    Write-Log ("BACKUP FAILED {0}: {1}; aborting without retry." -f $job.DestinationRelative, $res.Error) 'ERROR'
                    return 4
                }
                'RollbackFailed' {
                    $failed++
                    Write-Log ("ROLLBACK FAILED {0}: {1}; aborting without retry." -f $job.DestinationRelative, $res.Error) 'ERROR'
                    return 4
                }
                default {
                    $failed++
                    [void]$nextPending.Add($job)
                    Write-Log ("FAILED  {0}: {1}" -f $job.DestinationRelative, $res.Error) 'ERROR'
                }
            }
        }
        $pendingJobs = $nextPending

        # A pass that finishes after the deadline is never reported as success,
        # even if it happens to have no pending jobs left.
        if ($Minutes -gt 0 -and (Get-OverlayNow -Clock $Clock) -ge $deadline) { break }
        if ($pendingJobs.Count -eq 0) {
            Write-Log ("Deploy complete: {0} copied, {1} skipped (identical), 0 pending." -f $copied, $skipped)
            Write-Log 'Safe-eject the drive now (no automatic eject).'
            return 0
        }
        if ($Minutes -le 0) { break }
        if ($MaxAttempts -gt 0 -and $attempts -ge $MaxAttempts) { break }
        Write-Log ("Retrying {0} pending file(s)." -f $pendingJobs.Count)
        Start-Sleep -Seconds $PollSeconds
    }

    if ($copyStarted) {
        if ($pendingJobs.Count -eq 0) {
            Write-Log 'Deadline oder Attempt-Limit nach dem Kopierdurchlauf erreicht; kein Erfolg gemeldet.' 'ERROR'
        }
        Write-Log ("Deploy incomplete: {0} copied, {1} skipped (identical), {2} failed, {3} pending." -f $copied, $skipped, $failed, $pendingJobs.Count) 'ERROR'
        return 4
    }
    Write-Log ("No drive with '{0}' found within {1} minute(s); {2} file(s) pending." -f $MarkerRelative, $Minutes, $pendingJobs.Count) 'ERROR'
    return 3
}


# --- entry point -------------------------------------------------------------
try {
    $exitCode = Start-KindleOverlayInstall -Minutes $Minutes `
        -PublicRepo $PublicRepo -Repo $Repo -IncludeConfig $Config.IsPresent `
        -IncludeDates $Dates.IsPresent -OepnvProbe $OepnvProbe.IsPresent `
        -MarkerRelative $MarkerRelative
}
catch {
    Write-Log ("Unexpected error: {0}" -f $_.Exception.Message) 'ERROR'
    $exitCode = 1
}
if ($null -eq $exitCode) { $exitCode = 1 }
exit $exitCode
