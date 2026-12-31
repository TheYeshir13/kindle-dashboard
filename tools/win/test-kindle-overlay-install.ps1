#requires -Version 5.1
$ErrorActionPreference = 'Continue'

$installer = Join-Path $PSScriptRoot 'kindle-overlay-install.ps1'
$temp = Join-Path $env:TEMP ('kindle-overlay-tests-' + [guid]::NewGuid().ToString('N'))
$script:Passed = 0
$script:Logs = New-Object -TypeName 'System.Collections.Generic.List[string]'

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:Passed++
}

function Assert-Equal {
    param([object]$Expected, [object]$Actual, [string]$Message)
    if ($Expected -ne $Actual) {
        throw "Assertion failed: $Message (expected='$Expected', actual='$Actual')"
    }
    $script:Passed++
}

function Get-TestPath {
    param([string]$Root, [string]$Relative)
    return Join-Path $Root ($Relative -replace '/', '\')
}

function Write-BytesFile {
    param([string]$Root, [string]$Relative, [byte[]]$Bytes)
    $path = Get-TestPath -Root $Root -Relative $Relative
    $parent = Split-Path -Parent $path
    [void](New-Item -ItemType Directory -Path $parent -Force)
    [System.IO.File]::WriteAllBytes($path, $Bytes)
}

function Write-TextFile {
    param(
        [string]$Root,
        [string]$Relative,
        [string]$Text,
        [switch]$Bom,
        [switch]$CrLf
    )
    if ($CrLf) {
        $Text = $Text.Replace("`r`n", "`n").Replace("`n", "`r`n")
    }
    [byte[]]$bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    if ($Bom) {
        [byte[]]$bom = @(0xEF, 0xBB, 0xBF)
        $bytes = $bom + $bytes
    }
    Write-BytesFile -Root $Root -Relative $Relative -Bytes $bytes
}

function Assert-TextFile {
    param([string]$Root, [string]$Relative, [string]$Expected, [string]$Message)
    $path = Get-TestPath -Root $Root -Relative $Relative
    Assert-True (Test-Path -LiteralPath $path -PathType Leaf) "$Message : file exists"
    [byte[]]$bytes = [System.IO.File]::ReadAllBytes($path)
    Assert-True (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) "$Message : no BOM"
    Assert-True (-not ($bytes -contains 0x0D)) "$Message : LF only"
    $actual = [System.Text.Encoding]::UTF8.GetString($bytes)
    Assert-Equal $Expected $actual $Message
}

function Assert-BytesFile {
    param([string]$Root, [string]$Relative, [byte[]]$Expected, [string]$Message)
    $path = Get-TestPath -Root $Root -Relative $Relative
    Assert-True (Test-Path -LiteralPath $path -PathType Leaf) "$Message : file exists"
    [byte[]]$actual = [System.IO.File]::ReadAllBytes($path)
    Assert-Equal ([Convert]::ToBase64String($Expected)) ([Convert]::ToBase64String($actual)) $Message
}

function Get-BackupRelative {
    param([string]$DestinationRelative, [byte[]]$Expected)
    $hash = Get-Sha256Hex -Bytes $Expected
    return $DestinationRelative + '.bak-' + $hash
}

function Assert-BackupFile {
    param([string]$Root, [string]$DestinationRelative, [byte[]]$Expected, [string]$Message)
    $relative = Get-BackupRelative -DestinationRelative $DestinationRelative -Expected $Expected
    Assert-BytesFile -Root $Root -Relative $relative -Expected $Expected -Message $Message
}

function Assert-Absent {
    param([string]$Root, [string]$Relative, [string]$Message)
    $path = Get-TestPath -Root $Root -Relative $Relative
    Assert-True (-not (Test-Path -LiteralPath $path)) $Message
}

function Get-TreeSignature {
    param([string]$Root)
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return '' }
    $lines = @(
        Get-ChildItem -LiteralPath $Root -Recurse -File | ForEach-Object {
            $relative = $_.FullName.Substring($Root.Length).TrimStart('\', '/') -replace '\\', '/'
            $hash = Get-FileSha256Hex -Path $_.FullName
            "$relative=$hash"
        } | Sort-Object
    )
    return ($lines -join "`n")
}

[void](New-Item -ItemType Directory -Path $temp -Force)
try {
    $functionFile = Join-Path $temp 'overlay-functions.ps1'
    $source = [System.IO.File]::ReadAllText($installer)
    $marker = '# --- entry point'
    $boundary = $source.IndexOf($marker, [System.StringComparison]::Ordinal)
    Assert-True ($boundary -gt 0) 'entry-point boundary exists'
    $prefix = $source.Substring(0, $boundary)
    [System.IO.File]::WriteAllText($functionFile, $prefix, (New-Object -TypeName 'System.Text.UTF8Encoding' -ArgumentList @($false)))
    . $functionFile
    Assert-Equal 'Stop' $ErrorActionPreference 'installer forces terminating errors in production'

    function Write-Log {
        param([Parameter(Mandatory = $true)][string]$Message, [string]$Level = 'INFO')
        [void]$script:Logs.Add("[$Level] $Message")
    }

    $public = Join-Path $temp 'public'
    $overlay = Join-Path $temp 'overlay'
    $dest = Join-Path $temp 'dest'
    $destConfig = Join-Path $temp 'dest-config'
    $destProbe = Join-Path $temp 'dest-probe'
    $destMissing = Join-Path $temp 'dest-missing'
    $destOther = Join-Path $temp 'dest-other'
    $destMenu = Join-Path $temp 'dest-menu'
    $destRetry = Join-Path $temp 'dest-retry'
    $destPartial = Join-Path $temp 'dest-partial'
    $destNorm = Join-Path $temp 'dest-norm'
    $destCanary = Join-Path $temp 'dest-canary'
    $destDeadline = Join-Path $temp 'dest-deadline'
    $destDeadlineLate = Join-Path $temp 'dest-deadline-late'
    $destBackupMismatch = Join-Path $temp 'dest-backup-mismatch'
    $destBackupPostCopy = Join-Path $temp 'dest-backup-post-copy'
    $destRollbackHash = Join-Path $temp 'dest-rollback-hash'
    $destRollbackFailure = Join-Path $temp 'dest-rollback-failure'
    $destAbsentRollback = Join-Path $temp 'dest-absent-rollback'
    $destMarkerDeadline = Join-Path $temp 'dest-marker-deadline'
    foreach ($root in @($public, $overlay, $dest, $destConfig, $destProbe, $destMissing, $destOther, $destMenu, $destRetry, $destPartial, $destNorm, $destCanary, $destDeadline, $destDeadlineLate, $destBackupMismatch, $destBackupPostCopy, $destRollbackHash, $destRollbackFailure, $destAbsentRollback, $destMarkerDeadline)) {
        [void](New-Item -ItemType Directory -Path $root -Force)
    }

    # Synthetic public fixtures. loop.sh intentionally has BOM and CRLF.
    Write-TextFile -Root $public -Relative 'extensions/dashboard/loop.sh' -Text "PUBLIC_LOOP`nsecond line`n" -Bom -CrLf
    Write-TextFile -Root $public -Relative 'extensions/dashboard/render.awk' -Text "PUBLIC_RENDER`n"
    Write-TextFile -Root $public -Relative 'extensions/dashboard/stop.sh' -Text "PUBLIC_STOP`n"
    Write-TextFile -Root $public -Relative 'tools/RUNME.sh' -Text "PUBLIC_PROBE_RUNME`n"
Write-TextFile -Root $public -Relative 'extensions/dashboard/probe-oepnv.sh' -Text "PUBLIC_PROBE_SCRIPT`n"
Write-TextFile -Root $public -Relative 'tools/OEPNV-PROBE' -Text "PUBLIC_MARKER`n"
    [byte[]]$iconA = @(0, 1, 2, 255, 13, 10)
    [byte[]]$iconB = @(9, 8, 7, 0)
    Write-BytesFile -Root $public -Relative 'extensions/dashboard/icons/a.png' -Bytes $iconA
    Write-BytesFile -Root $public -Relative 'extensions/dashboard/icons/b.png' -Bytes $iconB

    # Synthetic private overlays; no real private input is ever read.
    Write-TextFile -Root $overlay -Relative 'tools/RUNME.sh' -Text "PRIVATE_PROBE_RUNME`n" -CrLf
    Write-TextFile -Root $overlay -Relative 'extensions/dashboard/muell.ics' -Text "PRIVATE_MUELL`n"
    Write-TextFile -Root $overlay -Relative 'extensions/dashboard/config.local.sh' -Text "PRIVATE_CONFIG`n"
    Write-TextFile -Root $overlay -Relative 'extensions/dashboard/dates.txt' -Text "PRIVATE_DATES`n"
    Write-TextFile -Root $overlay -Relative 'extensions/dashboard/probe-oepnv.sh' -Text "PRIVATE_PROBE_SCRIPT`n"
    Write-TextFile -Root $overlay -Relative 'tools/OEPNV-PROBE' -Text "PRIVATE_MARKER`n"

    # Existing destination markers and sentinels.
    Write-TextFile -Root $dest -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $dest -Relative 'RUNME.sh' -Text 'OLD_RUNME'
    Write-TextFile -Root $destConfig -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_CONFIG`r`n")
    [byte[]]$oldDates = [System.Text.Encoding]::UTF8.GetBytes("OLD_DATES`r`n")
    Write-BytesFile -Root $destConfig -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldConfig
    Write-BytesFile -Root $destConfig -Relative 'extensions/dashboard/dates.txt' -Bytes $oldDates
    [byte[]]$keepLoop = [System.Text.Encoding]::UTF8.GetBytes('KEEP_LOOP')
    Write-BytesFile -Root $destProbe -Relative 'extensions/dashboard/loop.sh' -Bytes $keepLoop
    Write-TextFile -Root $destMissing -Relative 'extensions/dashboard/loop.sh' -Text 'SENTINEL'
    Write-TextFile -Root $destOther -Relative 'extensions/dashboard/loop.sh' -Text 'OTHER_SENTINEL'
    [byte[]]$menuSentinel = [System.Text.Encoding]::UTF8.GetBytes('MENU_SENTINEL')
    Write-BytesFile -Root $destMenu -Relative 'extensions/dashboard/menu.json' -Bytes $menuSentinel
    Write-TextFile -Root $destRetry -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destRetry -Relative 'extensions/dashboard/render.awk' -Text 'OLD_RENDER'
    Write-TextFile -Root $destPartial -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldPartialConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_PARTIAL`r`n")
    Write-BytesFile -Root $destPartial -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldPartialConfig
    Write-TextFile -Root $destNorm -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destCanary -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destDeadline -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destDeadline -Relative 'extensions/dashboard/render.awk' -Text 'OLD_RENDER'
    Write-TextFile -Root $destDeadlineLate -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destBackupMismatch -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldMismatchConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_MISMATCH`r`n")
    Write-BytesFile -Root $destBackupMismatch -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldMismatchConfig
    Write-TextFile -Root $destBackupPostCopy -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldPostCopyConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_POST_COPY`r`n")
    Write-BytesFile -Root $destBackupPostCopy -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldPostCopyConfig
    Write-TextFile -Root $destRollbackHash -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldRollbackHashConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_ROLLBACK_HASH`r`n")
    Write-BytesFile -Root $destRollbackHash -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldRollbackHashConfig
    Write-TextFile -Root $destRollbackFailure -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldRollbackFailureConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_ROLLBACK_FAILURE`r`n")
    Write-BytesFile -Root $destRollbackFailure -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldRollbackFailureConfig
    Write-TextFile -Root $destAbsentRollback -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destMarkerDeadline -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    Write-TextFile -Root $destMarkerDeadline -Relative 'extensions/dashboard/render.awk' -Text 'OLD_RENDER'

    # Real Get-DeployDrive behavior with deterministic fake drive objects.
    $good = [PSCustomObject]@{
        Name = 'good'; IsReady = $true; DriveType = [System.IO.DriveType]::Fixed
        RootDirectory = [PSCustomObject]@{ FullName = $destMenu }
    }
    $bad = [PSCustomObject]@{
        Name = 'bad'; IsReady = $true; DriveType = [System.IO.DriveType]::Fixed
        RootDirectory = $null
    }
    $bad | Add-Member -Force -MemberType ScriptProperty -Name RootDirectory -Value { throw 'simulated inspection failure' }
    $scan = Get-DeployDrive -DriveSource { @($good, $bad) }
    Assert-Equal 1 $scan.Roots.Count 'valid root retained beside inspection error'
    Assert-Equal 1 $scan.Errors.Count 'inspection error reported'
    $scan = Get-DeployDrive -DriveSource { throw 'simulated enumeration failure' }
    Assert-Equal 0 $scan.Roots.Count 'enumeration error returns no roots'
    Assert-Equal 1 $scan.Errors.Count 'enumeration error reported'
    $notReady = [PSCustomObject]@{
        Name = 'not-ready'; IsReady = $false; DriveType = [System.IO.DriveType]::Fixed
        RootDirectory = $null
    }
    $notReady | Add-Member -Force -MemberType ScriptProperty -Name RootDirectory -Value { throw 'must not inspect not-ready drive' }
    $scan = Get-DeployDrive -DriveSource { @($notReady) }
    Assert-Equal 0 $scan.Roots.Count 'not-ready drive returns no root'
    Assert-Equal 0 $scan.Errors.Count 'not-ready drive is skipped without error'

    # Deterministic workflow scan override; all destinations remain temporary.
    $script:ScanRoots = @()
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:LastMarker = ''
    function Get-DeployDrive {
        param([string]$MarkerRelative = 'extensions/dashboard/menu.json', [scriptblock]$DriveSource = $null)
        $script:ScanCalls++
        $script:LastMarker = $MarkerRelative
        return @{ Roots = @($script:ScanRoots); Errors = @($script:ScanErrors) }
    }
    function Invoke-Overlay {
        param(
            [string]$PublicRoot,
            [string]$OverlayRoot,
            [bool]$IncludeConfig = $true,
            [bool]$IncludeDates = $false,
            [bool]$Probe = $false,
            [string]$Marker = 'extensions/dashboard/loop.sh',
            [int]$Minutes = 0,
            [int]$MaxAttempts = 0,
            [int]$PollSeconds = 3,
            [scriptblock]$Clock = $null
        )
        return Start-KindleOverlayInstall -Minutes $Minutes -PublicRepo $PublicRoot -Repo $OverlayRoot `
            -IncludeConfig $IncludeConfig -IncludeDates $IncludeDates -OepnvProbe $Probe `
            -MarkerRelative $Marker -MaxAttempts $MaxAttempts -PollSeconds $PollSeconds -Clock $Clock
    }

    # Standard deploy: public runtime/icons + required private config/muell.
    $script:ScanRoots = @($dest)
    $script:ScanErrors = @()
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
    Assert-Equal 0 $rc 'standard deploy succeeds'
    Assert-TextFile -Root $dest -Relative 'extensions/dashboard/loop.sh' -Expected "PUBLIC_LOOP`nsecond line`n" -Message 'public loop normalized'
    Assert-TextFile -Root $dest -Relative 'extensions/dashboard/render.awk' -Expected "PUBLIC_RENDER`n" -Message 'public render deployed'
    Assert-TextFile -Root $dest -Relative 'extensions/dashboard/stop.sh' -Expected "PUBLIC_STOP`n" -Message 'public stop deployed'
    Assert-TextFile -Root $dest -Relative 'RUNME.sh' -Expected "PUBLIC_PROBE_RUNME`n" -Message 'public probe RUNME wins'
    Assert-TextFile -Root $dest -Relative 'extensions/dashboard/muell.ics' -Expected "PRIVATE_MUELL`n" -Message 'private muell uses legacy target'
    Assert-BytesFile -Root $dest -Relative 'extensions/dashboard/icons/a.png' -Expected $iconA -Message 'icon A byte-identical'
    Assert-BytesFile -Root $dest -Relative 'extensions/dashboard/icons/b.png' -Expected $iconB -Message 'icon B byte-identical'
    Assert-TextFile -Root $dest -Relative 'extensions/dashboard/config.local.sh' -Expected "PRIVATE_CONFIG`n" -Message 'required config deployed'
    Assert-Absent -Root $dest -Relative 'extensions/dashboard/dates.txt' -Message 'dates not deployed by default'
    Assert-Absent -Root $dest -Relative 'extensions/dashboard/local/muell.ics' -Message 'public local muell target not used'
    Assert-Absent -Root $dest -Relative 'extensions/dashboard/local/dates.txt' -Message 'public local dates target not used'
    Assert-Equal 0 @(Get-ChildItem -LiteralPath $dest -Recurse -Filter '*.install-tmp').Count 'no temp files remain'

    # Explicit Config/Dates: legacy targets, backups, then identical-file skip.
    $script:ScanRoots = @($destConfig)
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -IncludeDates $true
    Assert-Equal 0 $rc 'config/dates deploy succeeds'
    Assert-TextFile -Root $destConfig -Relative 'extensions/dashboard/config.local.sh' -Expected "PRIVATE_CONFIG`n" -Message 'private config deployed'
    Assert-TextFile -Root $destConfig -Relative 'extensions/dashboard/dates.txt' -Expected "PRIVATE_DATES`n" -Message 'private dates deployed'
    Assert-BackupFile -Root $destConfig -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldConfig -Message 'config backup preserves old bytes'
    Assert-BackupFile -Root $destConfig -DestinationRelative 'extensions/dashboard/dates.txt' -Expected $oldDates -Message 'dates backup preserves old bytes'
    Assert-Absent -Root $destConfig -Relative 'extensions/dashboard/config.local.sh.bak' -Message 'traditional config .bak is not used'
    Assert-Absent -Root $destConfig -Relative 'extensions/dashboard/dates.txt.bak' -Message 'traditional dates .bak is not used'
    Assert-Absent -Root $destConfig -Relative 'extensions/dashboard/local/dates.txt' -Message 'dates does not move to local/'
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -IncludeDates $true
    Assert-Equal 0 $rc 'identical config/dates redeploy succeeds'
    Assert-BackupFile -Root $destConfig -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldConfig -Message 'identical config does not replace backup'
    Assert-BackupFile -Root $destConfig -DestinationRelative 'extensions/dashboard/dates.txt' -Expected $oldDates -Message 'identical dates does not replace backup'

    # Byte-identical CRLF/BOM input is intentionally normalized, not skipped.
    $configSourcePath = Get-TestPath -Root $overlay -Relative 'extensions/dashboard/config.local.sh'
    $originalConfigBytes = [System.IO.File]::ReadAllBytes($configSourcePath)
    try {
        Write-TextFile -Root $overlay -Relative 'extensions/dashboard/config.local.sh' -Text "PRIVATE_CONFIG`n" -Bom -CrLf
        [byte[]]$crlfConfigBytes = [System.IO.File]::ReadAllBytes($configSourcePath)
        Write-BytesFile -Root $destNorm -Relative 'extensions/dashboard/config.local.sh' -Bytes $crlfConfigBytes
        $script:ScanRoots = @($destNorm)
        $script:ScanErrors = @()
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true
        Assert-Equal 0 $rc 'CRLF/BOM config deploy succeeds'
        Assert-TextFile -Root $destNorm -Relative 'extensions/dashboard/config.local.sh' -Expected "PRIVATE_CONFIG`n" -Message 'CRLF/BOM config is normalized to LF'
        Assert-BackupFile -Root $destNorm -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $crlfConfigBytes -Message 'normalization backup preserves original CRLF/BOM bytes'
    }
    finally {
        [System.IO.File]::WriteAllBytes($configSourcePath, $originalConfigBytes)
    }

    # Probe mode uses the public root and leaves private inputs untouched.
    $script:ScanRoots = @($destProbe)
    $missingPublic = Join-Path $temp 'public-does-not-exist'
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Probe $true
    Assert-Equal 0 $rc 'probe succeeds with public root'
    Assert-TextFile -Root $destProbe -Relative 'RUNME.sh' -Expected "PUBLIC_PROBE_RUNME`n" -Message 'probe RUNME deployed'
    Assert-TextFile -Root $destProbe -Relative 'extensions/dashboard/probe-oepnv.sh' -Expected "PUBLIC_PROBE_SCRIPT`n" -Message 'probe script deployed'
    Assert-TextFile -Root $destProbe -Relative 'OEPNV-PROBE' -Expected "PUBLIC_MARKER`n" -Message 'probe marker deployed'
    Assert-BytesFile -Root $destProbe -Relative 'extensions/dashboard/loop.sh' -Expected $keepLoop -Message 'probe leaves loop untouched'
    Assert-Absent -Root $destProbe -Relative 'extensions/dashboard/render.awk' -Message 'probe does not deploy render'
    Assert-Absent -Root $destProbe -Relative 'extensions/dashboard/icons/a.png' -Message 'probe does not deploy icons'
    Assert-Absent -Root $destProbe -Relative 'extensions/dashboard/muell.ics' -Message 'probe does not deploy muell'
    Assert-Absent -Root $destProbe -Relative 'extensions/dashboard/config.local.sh' -Message 'probe does not deploy config'
    Assert-Absent -Root $destProbe -Relative 'extensions/dashboard/dates.txt' -Message 'probe does not deploy dates'
    Assert-Equal 4 @(Get-ChildItem -LiteralPath $destProbe -Recurse -File).Count 'probe destination has marker plus exactly three files'

    # Default marker remains menu.json, even when loop.sh is absent.
    $script:ScanRoots = @($destMenu)
    $script:ScanErrors = @()
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Probe $true -Marker ''
    Assert-Equal 0 $rc 'default menu.json marker finds legacy device'
    Assert-Equal 'extensions/dashboard/menu.json' $script:LastMarker 'default marker is menu.json'
    Assert-BytesFile -Root $destMenu -Relative 'extensions/dashboard/menu.json' -Expected $menuSentinel 'menu marker remains unchanged'
    Assert-Absent -Root $destMenu -Relative 'extensions/dashboard/loop.sh' -Message 'default-marker probe does not create loop.sh'
    Assert-TextFile -Root $destMenu -Relative 'RUNME.sh' -Expected "PUBLIC_PROBE_RUNME`n" -Message 'default-marker probe deploys public RUNME'

    # Missing public render partner aborts before any copy.
    $renderPath = Get-TestPath -Root $public -Relative 'extensions/dashboard/render.awk'
    $heldRender = $renderPath + '.held'
    Move-Item -LiteralPath $renderPath -Destination $heldRender
    try {
        $script:ScanRoots = @($destMissing)
        $script:ScanErrors = @()
        $before = Get-TreeSignature -Root $destMissing
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
        Assert-Equal 2 $rc 'missing render aborts with source error'
        Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'missing render copies nothing'
    }
    finally {
        Move-Item -LiteralPath $heldRender -Destination $renderPath
    }

    # Missing public probe source also aborts before any copy.
    $probePath = Get-TestPath -Root $public -Relative 'extensions/dashboard/probe-oepnv.sh'
    $heldProbe = $probePath + '.held'
    Move-Item -LiteralPath $probePath -Destination $heldProbe
    try {
        $script:ScanRoots = @($destMissing)
        $before = Get-TreeSignature -Root $destMissing
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Probe $true
        Assert-Equal 2 $rc 'missing probe script aborts with source error'
        Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'missing probe script copies nothing'
    }
    finally {
        Move-Item -LiteralPath $heldProbe -Destination $probePath
    }

    # Explicit roots are mandatory; missing roots fail before any drive scan.
    $script:ScanRoots = @($destMissing)
    $script:ScanErrors = @()
    $before = Get-TreeSignature -Root $destMissing
    $script:ScanCalls = 0
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot ''
    Assert-Equal 2 $rc 'missing private overlay root exits 2'
    Assert-Equal 0 $script:ScanCalls 'missing private root fails before drive scan'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'missing private root copies nothing'
    $script:ScanCalls = 0
    $rc = Invoke-Overlay -PublicRoot '' -OverlayRoot $overlay
    Assert-Equal 2 $rc 'missing public root exits 2 in standard mode'
    Assert-Equal 0 $script:ScanCalls 'missing public root fails before drive scan'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'missing public root copies nothing'

    # Missing public root is a standard-mode error, never a probe-mode error.
    $script:ScanRoots = @($destMissing)
    $before = Get-TreeSignature -Root $destMissing
    $rc = Invoke-Overlay -PublicRoot $missingPublic -OverlayRoot $overlay
    Assert-Equal 2 $rc 'missing public root aborts standard mode'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'missing public root copies nothing'

    # Scan error with a valid root, multiple roots, and no root all fail closed.
    $script:ScanRoots = @($destMissing)
    $script:ScanErrors = @('simulated scan error')
    $before = Get-TreeSignature -Root $destMissing
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
    Assert-Equal 5 $rc 'scan error with valid root exits 5'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'scan error copies nothing'

    $script:ScanRoots = @($destMissing, $destOther)
    $script:ScanErrors = @()
    $before = Get-TreeSignature -Root $destMissing
    $beforeOther = Get-TreeSignature -Root $destOther
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
    Assert-Equal 5 $rc 'multiple roots exit 5'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'multiple roots leave first root unchanged'
    Assert-Equal $beforeOther (Get-TreeSignature -Root $destOther) 'multiple roots leave second root unchanged'

    $script:ScanRoots = @()
    $before = Get-TreeSignature -Root $destMissing
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
    Assert-Equal 3 $rc 'no root exits 3'
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'no root copies nothing'

    # Marker inspection errors abort fail closed before any copy.
    $script:ScanRoots = @($destMissing)
    $script:ScanErrors = @()
    $before = Get-TreeSignature -Root $destMissing
    $script:ThrowMarker = Get-TestPath -Root $destMissing -Relative 'extensions/dashboard/loop.sh'
    function Test-Path {
        param([string]$Path, [string]$LiteralPath, [string]$PathType, [string]$ErrorAction)
        if ($LiteralPath -eq $script:ThrowMarker -or $Path -eq $script:ThrowMarker) {
            throw 'simulated marker inspection failure'
        }
        return Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay
        Assert-Equal 5 $rc 'marker inspection error exits 5'
    }
    finally {
        Remove-Item -Path Function:\Test-Path -ErrorAction SilentlyContinue
    }
    Assert-Equal $before (Get-TreeSignature -Root $destMissing) 'marker inspection error copies nothing'

    # Probe never resolves Repo, even with Config/Dates switches present.
    $script:ScanRoots = @($destCanary)
    $script:ScanErrors = @()
    $script:PrivateCanary = Join-Path $temp 'private-canary'
    $script:PrivateResolveCalls = 0
    function Resolve-Path {
        param([string]$Path, [string]$LiteralPath, [string]$ErrorAction)
        if ($LiteralPath -eq $script:PrivateCanary -or $Path -eq $script:PrivateCanary) {
            $script:PrivateResolveCalls++
            throw 'private canary must not be resolved in probe mode'
        }
        return Microsoft.PowerShell.Management\Resolve-Path @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $script:PrivateCanary -Probe $true -IncludeConfig $true -IncludeDates $true
        Assert-Equal 0 $rc 'probe with opt-in switches succeeds without private root'
        Assert-Equal 0 $script:PrivateResolveCalls 'probe never resolves Repo'
    }
    finally {
        Remove-Item -Path Function:\Resolve-Path -ErrorAction SilentlyContinue
    }
    Assert-Absent -Root $destCanary -Relative 'extensions/dashboard/config.local.sh' -Message 'probe ignores Config switch'
    Assert-Absent -Root $destCanary -Relative 'extensions/dashboard/dates.txt' -Message 'probe ignores Dates switch'
    Assert-Equal 4 @(Get-ChildItem -LiteralPath $destCanary -Recurse -File).Count 'canary probe has marker plus exactly three files'

    # Partial destination write: rollback restores old bytes and retry preserves
    # the original backup instead of replacing it with partial content.
    $script:ScanRoots = @($destPartial)
    $script:ScanErrors = @()
    $script:PartialDestination = Get-TestPath -Root $destPartial -Relative 'extensions/dashboard/config.local.sh'
    $script:PartialEnabled = $true
    function Copy-Item {
        param([string]$Path, [string]$LiteralPath, [string]$Destination, [switch]$Force, [string]$ErrorAction)
        if ($script:PartialEnabled -and
            $LiteralPath -eq ($script:PartialDestination + '.install-tmp') -and
            $Destination -eq $script:PartialDestination) {
            [System.IO.File]::WriteAllBytes($Destination, [System.Text.Encoding]::UTF8.GetBytes('PARTIAL'))
            throw 'simulated partial destination write'
        }
        return Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true
        Assert-Equal 4 $rc 'partial destination write returns copy failure'
        Assert-BytesFile -Root $destPartial -Relative 'extensions/dashboard/config.local.sh' -Expected $oldPartialConfig -Message 'partial write rolls back destination'
        Assert-BackupFile -Root $destPartial -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldPartialConfig -Message 'partial write preserves original backup'
        $script:PartialEnabled = $false
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true
        Assert-Equal 0 $rc 'retry after partial write succeeds'
        Assert-TextFile -Root $destPartial -Relative 'extensions/dashboard/config.local.sh' -Expected "PRIVATE_CONFIG`n" -Message 'retry installs normalized config'
        Assert-BackupFile -Root $destPartial -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldPartialConfig -Message 'retry never overwrites original backup'
    }
    finally {
        $script:PartialEnabled = $false
        Remove-Item -Path Function:\Copy-Item -ErrorAction SilentlyContinue
    }
    Assert-Equal 0 @(Get-ChildItem -LiteralPath $destPartial -Recurse -Filter '*.install-tmp').Count 'partial-copy test leaves no install temp files'
    Assert-Equal 0 @(Get-ChildItem -LiteralPath $destPartial -Recurse -Filter '*.rollback-tmp').Count 'partial-copy test leaves no rollback temp files'

    # A leftover backup whose bytes do not match its content-addressed name is
    # rejected before the configured destination is overwritten and is not retried.
    $script:ScanRoots = @($destBackupMismatch)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $mismatchBackupRelative = Get-BackupRelative -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldMismatchConfig
    [byte[]]$corruptBackup = [System.Text.Encoding]::UTF8.GetBytes('CORRUPT_BACKUP')
    Write-BytesFile -Root $destBackupMismatch -Relative $mismatchBackupRelative -Bytes $corruptBackup
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -Minutes 1 -MaxAttempts 3 -PollSeconds 0
    Assert-Equal 4 $rc 'backup hash mismatch is fatal'
    Assert-Equal 1 $script:ScanCalls 'backup hash mismatch is not retried'
    Assert-BytesFile -Root $destBackupMismatch -Relative 'extensions/dashboard/config.local.sh' -Expected $oldMismatchConfig -Message 'backup mismatch leaves destination untouched'
    Assert-BytesFile -Root $destBackupMismatch -Relative $mismatchBackupRelative -Expected $corruptBackup -Message 'invalid leftover backup remains for forensic inspection'

    # A backup inspection failure after the destination copy is fatal too:
    # rollback restores the destination, but no retry or later job may run.
    $script:ScanRoots = @($destBackupPostCopy)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:PostCopyDestination = Get-TestPath -Root $destBackupPostCopy -Relative 'extensions/dashboard/config.local.sh'
    $postCopyBackupRelative = Get-BackupRelative -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldPostCopyConfig
    $script:PostCopyBackupPath = Get-TestPath -Root $destBackupPostCopy -Relative $postCopyBackupRelative
    $script:PostCopyArmed = $false
    $script:OriginalHashFunction = (Get-Command Get-FileSha256Hex).ScriptBlock
    function Get-FileSha256Hex {
        param([Parameter(Mandatory = $true)][string]$Path)
        if ($script:PostCopyArmed -and $Path -eq $script:PostCopyBackupPath) {
            throw 'simulated post-copy backup inspection failure'
        }
        return & $script:OriginalHashFunction -Path $Path
    }
    function Copy-Item {
        param([string]$Path, [string]$LiteralPath, [string]$Destination, [switch]$Force, [string]$ErrorAction)
        if ($LiteralPath -eq ($script:PostCopyDestination + '.install-tmp') -and
            $Destination -eq $script:PostCopyDestination) {
            Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
            $script:PostCopyArmed = $true
            return
        }
        return Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
    }
    $logStart = $script:Logs.Count
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -IncludeDates $true -Minutes 1 -MaxAttempts 3 -PollSeconds 0
    }
    finally {
        $script:PostCopyArmed = $false
        Remove-Item -Path Function:\Copy-Item -ErrorAction SilentlyContinue
        Set-Item -Path Function:\Get-FileSha256Hex -Value $script:OriginalHashFunction
    }
    $newLogs = @($script:Logs | Select-Object -Skip $logStart)
    Assert-Equal 4 $rc 'post-copy backup inspection failure is fatal'
    Assert-Equal 1 $script:ScanCalls 'post-copy backup inspection failure is not retried'
    Assert-Equal 1 @($newLogs | Where-Object { $_ -like '*BACKUP FAILED*' }).Count 'post-copy backup failure uses fatal backup status'
    Assert-BytesFile -Root $destBackupPostCopy -Relative 'extensions/dashboard/config.local.sh' -Expected $oldPostCopyConfig -Message 'post-copy backup failure rolls back destination'
    Assert-BackupFile -Root $destBackupPostCopy -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldPostCopyConfig -Message 'post-copy backup failure preserves original backup'
    Assert-Absent -Root $destBackupPostCopy -Relative 'extensions/dashboard/dates.txt' 'post-copy backup failure stops later jobs'

    # Rollback temp verification failure is fatal before any rollback copy.
    $script:ScanRoots = @($destRollbackHash)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:RollbackDestination = Get-TestPath -Root $destRollbackHash -Relative 'extensions/dashboard/config.local.sh'
    $script:RollbackCopyAttempts = 0
    $script:OriginalHashFunction = (Get-Command Get-FileSha256Hex).ScriptBlock
    function Get-FileSha256Hex {
        param([Parameter(Mandatory = $true)][string]$Path)
        if ($Path -eq ($script:RollbackDestination + '.rollback-tmp')) { return '0' }
        return & $script:OriginalHashFunction -Path $Path
    }
    function Copy-Item {
        param([string]$Path, [string]$LiteralPath, [string]$Destination, [switch]$Force, [string]$ErrorAction)
        if ($LiteralPath -eq ($script:RollbackDestination + '.install-tmp') -and $Destination -eq $script:RollbackDestination) {
            [System.IO.File]::WriteAllBytes($Destination, [System.Text.Encoding]::UTF8.GetBytes('PARTIAL'))
            throw 'simulated partial destination write'
        }
        if ($LiteralPath -eq ($script:RollbackDestination + '.rollback-tmp')) {
            $script:RollbackCopyAttempts++
        }
        return Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -Minutes 1 -MaxAttempts 3 -PollSeconds 0
        Assert-Equal 4 $rc 'rollback temp hash mismatch is fatal'
        Assert-Equal 1 $script:ScanCalls 'rollback temp hash mismatch is not retried'
        Assert-Equal 0 $script:RollbackCopyAttempts 'rollback temp mismatch stops before rollback copy'
        Assert-BackupFile -Root $destRollbackHash -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldRollbackHashConfig -Message 'rollback hash failure preserves verified backup'
    }
    finally {
        Remove-Item -Path Function:\Copy-Item -ErrorAction SilentlyContinue
        Set-Item -Path Function:\Get-FileSha256Hex -Value $script:OriginalHashFunction
    }

    # Rollback copy failure is fatal and never followed by a retry success.
    $script:ScanRoots = @($destRollbackFailure)
    $script:ScanCalls = 0
    $script:RollbackDestination = Get-TestPath -Root $destRollbackFailure -Relative 'extensions/dashboard/config.local.sh'
    $script:RollbackCopyAttempts = 0
    function Copy-Item {
        param([string]$Path, [string]$LiteralPath, [string]$Destination, [switch]$Force, [string]$ErrorAction)
        if ($LiteralPath -eq ($script:RollbackDestination + '.install-tmp') -and $Destination -eq $script:RollbackDestination) {
            [System.IO.File]::WriteAllBytes($Destination, [System.Text.Encoding]::UTF8.GetBytes('PARTIAL'))
            throw 'simulated partial destination write'
        }
        if ($LiteralPath -eq ($script:RollbackDestination + '.rollback-tmp')) {
            $script:RollbackCopyAttempts++
            throw 'simulated rollback copy failure'
        }
        return Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -Minutes 1 -MaxAttempts 3 -PollSeconds 0
        Assert-Equal 4 $rc 'rollback copy failure is fatal'
        Assert-Equal 1 $script:ScanCalls 'rollback copy failure is not retried'
        Assert-Equal 1 $script:RollbackCopyAttempts 'rollback copy was attempted once'
        Assert-BackupFile -Root $destRollbackFailure -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldRollbackFailureConfig -Message 'rollback failure preserves verified backup'
    }
    finally {
        Remove-Item -Path Function:\Copy-Item -ErrorAction SilentlyContinue
    }

    # For an initially absent destination, rollback inspection errors must not
    # be suppressed. The partial file remains for forensics, but no automatic
    # retry may turn it into a backed-up "previous" version.
    $script:ScanRoots = @($destAbsentRollback)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:AbsentRollbackDestination = Get-TestPath -Root $destAbsentRollback -Relative 'extensions/dashboard/config.local.sh'
    $script:AbsentRollbackArmed = $false
    function Copy-Item {
        param([string]$Path, [string]$LiteralPath, [string]$Destination, [switch]$Force, [string]$ErrorAction)
        if ($LiteralPath -eq ($script:AbsentRollbackDestination + '.install-tmp') -and
            $Destination -eq $script:AbsentRollbackDestination) {
            [System.IO.File]::WriteAllBytes($Destination, [System.Text.Encoding]::UTF8.GetBytes('PARTIAL'))
            $script:AbsentRollbackArmed = $true
            throw 'simulated partial write for initially absent destination'
        }
        return Microsoft.PowerShell.Management\Copy-Item @PSBoundParameters
    }
    function Test-Path {
        param([string]$Path, [string]$LiteralPath, [string]$PathType, [string]$ErrorAction)
        if ($script:AbsentRollbackArmed -and
            ($LiteralPath -eq $script:AbsentRollbackDestination -or $Path -eq $script:AbsentRollbackDestination)) {
            Write-Error 'simulated absent-destination rollback inspection failure' -ErrorAction $ErrorAction
            # Model a one-time suppressed inspection error: the old code would
            # retry and could then treat the partial file as previous content.
            $script:AbsentRollbackArmed = $false
            return $false
        }
        return Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
    }
    $script:AbsentRollbackArmed = $true
    $suppressedProbe = Test-Path -LiteralPath $script:AbsentRollbackDestination -PathType Leaf -ErrorAction SilentlyContinue
    Assert-Equal $false $suppressedProbe 'rollback inspection canary models SilentlyContinue suppression'
    Assert-Equal $false $script:AbsentRollbackArmed 'rollback inspection canary is one-time'
    $logStart = $script:Logs.Count
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -IncludeConfig $true -IncludeDates $true -Minutes 1 -MaxAttempts 3 -PollSeconds 0
    }
    finally {
        $script:AbsentRollbackArmed = $false
        Remove-Item -Path Function:\Copy-Item -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Test-Path -ErrorAction SilentlyContinue
    }
    $newLogs = @($script:Logs | Select-Object -Skip $logStart)
    [byte[]]$partialAbsent = [System.Text.Encoding]::UTF8.GetBytes('PARTIAL')
    Assert-Equal 4 $rc 'absent-destination rollback inspection failure is fatal'
    Assert-Equal 1 $script:ScanCalls 'absent-destination rollback inspection failure is not retried'
    Assert-Equal 1 @($newLogs | Where-Object { $_ -like '*ROLLBACK FAILED*' }).Count 'absent-destination inspection error uses fatal rollback status'
    Assert-BytesFile -Root $destAbsentRollback -Relative 'extensions/dashboard/config.local.sh' -Expected $partialAbsent -Message 'failed absent-destination rollback leaves partial file for forensics'
    Assert-Equal 0 @(Get-ChildItem -LiteralPath $destAbsentRollback -Recurse -Filter 'config.local.sh.bak-*' -File).Count 'no retry backs up partial installer bytes'
    Assert-Absent -Root $destAbsentRollback -Relative 'extensions/dashboard/dates.txt' 'absent-destination rollback failure stops later jobs'

    # Deadline expiring during marker inspection prevents the first copy.
    $script:ScanRoots = @($destMarkerDeadline)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:Now = [datetime]'2026-01-01T00:00:00'
    $clock = { $script:Now }
    $before = Get-TreeSignature -Root $destMarkerDeadline
    $script:MarkerDeadlinePath = Get-TestPath -Root $destMarkerDeadline -Relative 'extensions/dashboard/loop.sh'
    $script:DeadlineCopyCalls = 0
    $script:DeadlineOriginalCopy = (Get-Command Copy-JobFile).ScriptBlock
    function Copy-JobFile {
        param(
            [Parameter(Mandatory = $true)][string]$SourcePath,
            [Parameter(Mandatory = $true)][string]$DestinationPath,
            [bool]$Binary = $false,
            [bool]$BackupBeforeOverwrite = $false
        )
        $script:DeadlineCopyCalls++
        return & $script:DeadlineOriginalCopy -SourcePath $SourcePath -DestinationPath $DestinationPath `
            -Binary $Binary -BackupBeforeOverwrite $BackupBeforeOverwrite
    }
    function Test-Path {
        param([string]$Path, [string]$LiteralPath, [string]$PathType, [string]$ErrorAction)
        if ($LiteralPath -eq $script:MarkerDeadlinePath -or $Path -eq $script:MarkerDeadlinePath) {
            $script:Now = [datetime]'2026-01-01T00:02:00'
            return $true
        }
        return Microsoft.PowerShell.Management\Test-Path @PSBoundParameters
    }
    try {
        $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Minutes 1 -MaxAttempts 3 -PollSeconds 0 -Clock $clock
        Assert-Equal 4 $rc 'deadline during marker inspection exits 4'
        Assert-Equal 0 $script:DeadlineCopyCalls 'deadline during marker inspection prevents copy'
        Assert-Equal 1 $script:ScanCalls 'marker deadline needs one drive pass'
    }
    finally {
        Remove-Item -Path Function:\Test-Path -ErrorAction SilentlyContinue
        Set-Item -Path Function:\Copy-JobFile -Value $script:DeadlineOriginalCopy
    }
    Assert-Equal $before (Get-TreeSignature -Root $destMarkerDeadline) 'marker deadline copies nothing'

    # A transient copy failure stays pending and succeeds on the next pass.
    $script:ScanRoots = @($destRetry)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $script:CopyFailuresRemaining = 1
    $script:OriginalCopyJobFile = (Get-Command Copy-JobFile).ScriptBlock
    function Copy-JobFile {
        param(
            [Parameter(Mandatory = $true)][string]$SourcePath,
            [Parameter(Mandatory = $true)][string]$DestinationPath,
            [bool]$Binary = $false,
            [bool]$BackupBeforeOverwrite = $false
        )
        if ($script:CopyFailuresRemaining -gt 0 -and $DestinationPath.EndsWith('render.awk')) {
            $script:CopyFailuresRemaining--
            return [PSCustomObject]@{ Status = 'Failed'; Error = 'simulated transient failure' }
        }
        return & $script:OriginalCopyJobFile -SourcePath $SourcePath -DestinationPath $DestinationPath `
            -Binary $Binary -BackupBeforeOverwrite $BackupBeforeOverwrite
    }
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Minutes 1 -MaxAttempts 2 -PollSeconds 0
    Assert-Equal 0 $rc 'transient copy failure succeeds on retry'
    Assert-Equal 2 $script:ScanCalls 'retry performs exactly two drive passes'
    Assert-Equal 0 $script:CopyFailuresRemaining 'transient failure was injected once'
    Assert-TextFile -Root $destRetry -Relative 'extensions/dashboard/render.awk' -Expected "PUBLIC_RENDER`n" -Message 'retry completes pending render'
    Set-Item -Path Function:\Copy-JobFile -Value $script:OriginalCopyJobFile

    # Expired clock before the first scan: no drive access and no copy.
    $script:ScanRoots = @($destDeadline)
    $script:ScanErrors = @()
    $script:ScanCalls = 0
    $before = Get-TreeSignature -Root $destDeadline
    $script:ClockCalls = 0
    $clock = {
        $script:ClockCalls++
        if ($script:ClockCalls -le 2) { return [datetime]'2026-01-01T00:00:00' }
        return [datetime]'2026-01-01T00:02:00'
    }
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Minutes 1 -Clock $clock
    Assert-Equal 3 $rc 'expired deadline before scan exits 3'
    Assert-Equal 0 $script:ScanCalls 'expired deadline prevents first drive scan'
    Assert-Equal $before (Get-TreeSignature -Root $destDeadline) 'expired deadline copies nothing'

    # A formally complete pass after the deadline must not return success.
    $script:ScanRoots = @($destDeadlineLate)
    $script:ScanCalls = 0
    $script:Now = [datetime]'2026-01-01T00:00:00'
    $clock = { $script:Now }
    $script:DeadlineOriginalCopy = (Get-Command Copy-JobFile).ScriptBlock
    function Copy-JobFile {
        param(
            [Parameter(Mandatory = $true)][string]$SourcePath,
            [Parameter(Mandatory = $true)][string]$DestinationPath,
            [bool]$Binary = $false,
            [bool]$BackupBeforeOverwrite = $false
        )
        $result = & $script:DeadlineOriginalCopy -SourcePath $SourcePath -DestinationPath $DestinationPath `
            -Binary $Binary -BackupBeforeOverwrite $BackupBeforeOverwrite
        if ($DestinationPath.EndsWith('muell.ics')) {
            $script:Now = [datetime]'2026-01-01T00:02:00'
        }
        return $result
    }
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Minutes 1 -Clock $clock
    Assert-Equal 4 $rc 'complete pass after deadline is not success'
    Assert-Equal 1 $script:ScanCalls 'late complete pass needs only one drive pass'
    Assert-TextFile -Root $destDeadlineLate -Relative 'extensions/dashboard/muell.ics' -Expected "PRIVATE_MUELL`n" -Message 'late pass copied final job before deadline check'
    Assert-True (($script:Logs -join "`n").Contains('kein Erfolg gemeldet')) 'late pass logs missing success confirmation'
    Set-Item -Path Function:\Copy-JobFile -Value $script:DeadlineOriginalCopy

    # Deadline during a pass stops before the next job.
    $script:ScanRoots = @($destDeadline)
    $script:ScanCalls = 0
    $script:Now = [datetime]'2026-01-01T00:00:00'
    $clock = { $script:Now }
    $script:DeadlineOriginalCopy = (Get-Command Copy-JobFile).ScriptBlock
    $script:AdvanceAfterFirstCopy = $true
    function Copy-JobFile {
        param(
            [Parameter(Mandatory = $true)][string]$SourcePath,
            [Parameter(Mandatory = $true)][string]$DestinationPath,
            [bool]$Binary = $false,
            [bool]$BackupBeforeOverwrite = $false
        )
        $result = & $script:DeadlineOriginalCopy -SourcePath $SourcePath -DestinationPath $DestinationPath `
            -Binary $Binary -BackupBeforeOverwrite $BackupBeforeOverwrite
        if ($script:AdvanceAfterFirstCopy) {
            $script:AdvanceAfterFirstCopy = $false
            $script:Now = [datetime]'2026-01-01T00:02:00'
        }
        return $result
    }
    $rc = Invoke-Overlay -PublicRoot $public -OverlayRoot $overlay -Minutes 1 -Clock $clock
    Assert-Equal 4 $rc 'deadline during pass exits 4'
    Assert-Equal 1 $script:ScanCalls 'mid-pass deadline needs one drive pass'
    Assert-TextFile -Root $destDeadline -Relative 'extensions/dashboard/render.awk' -Expected 'OLD_RENDER' -Message 'mid-pass deadline stops before next job'

    Write-Output "overlay installer tests ok: $script:Passed assertions"
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
