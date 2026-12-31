#requires -Version 5.1
$ErrorActionPreference = 'Stop'

$installer = Join-Path $PSScriptRoot 'kindle-overlay-install.ps1'
$temp = Join-Path $env:TEMP ('kindle-overlay-entrypoint-tests-' + [guid]::NewGuid().ToString('N'))
$absentMarker = 'kindle-overlay-entrypoint-' + [guid]::NewGuid().ToString('N') + '/marker.json'
$script:Passed = 0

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

function Assert-BytesFile {
    param([string]$Root, [string]$Relative, [byte[]]$Expected, [string]$Message)
    $path = Get-TestPath -Root $Root -Relative $Relative
    Assert-True (Test-Path -LiteralPath $path -PathType Leaf) "$Message : file exists"
    [byte[]]$actual = [System.IO.File]::ReadAllBytes($path)
    Assert-Equal ([Convert]::ToBase64String($Expected)) ([Convert]::ToBase64String($actual)) $Message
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

function Assert-Absent {
    param([string]$Root, [string]$Relative, [string]$Message)
    $path = Get-TestPath -Root $Root -Relative $Relative
    Assert-True (-not (Test-Path -LiteralPath $path)) $Message
}

function Get-Sha256Hex {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes) { $Bytes = [byte[]]@() }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-FileSha256Hex {
    param([string]$Path)
    return Get-Sha256Hex -Bytes ([System.IO.File]::ReadAllBytes($Path))
}

function Get-TreeSignature {
    param([string]$Root)
    if (-not (Test-Path -LiteralPath $Root -ErrorAction Stop)) { return 'ROOT_MISSING' }
    if (-not (Test-Path -LiteralPath $Root -PathType Container -ErrorAction Stop)) { return 'ROOT_NOT_CONTAINER' }
    $lines = @(
        Get-ChildItem -LiteralPath $Root -Recurse -Force | ForEach-Object {
            $relative = $_.FullName.Substring($Root.Length).TrimStart('\', '/') -replace '\\', '/'
            if ($_.PSIsContainer) {
                "D:$relative"
            }
            else {
                $hash = Get-FileSha256Hex -Path $_.FullName
                "F:$relative=$hash"
            }
        } | Sort-Object
    )
    if ($lines.Count -eq 0) { return 'ROOT_EMPTY' }
    return ('ROOT_CONTAINER' + "`n" + ($lines -join "`n"))
}

function Assert-BackupFile {
    param([string]$Root, [string]$DestinationRelative, [byte[]]$Expected, [string]$Message)
    $relative = $DestinationRelative + '.bak-' + (Get-Sha256Hex -Bytes $Expected)
    Assert-BytesFile -Root $Root -Relative $relative -Expected $Expected -Message $Message
}

function Invoke-Installer {
    param([string]$ScriptPath, [string[]]$InstallerArgs)
    $previousPreference = $ErrorActionPreference
    try {
        # Windows PowerShell turns redirected native stderr into a terminating
        # error under Stop. Expected child parameter errors must be capturable.
        $ErrorActionPreference = 'Continue'
        $output = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @InstallerArgs 2>&1)
        $rc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    $text = $output | Out-String
    return @{ ExitCode = $rc; Output = $text }
}

function New-DriveSource {
    param([string[]]$Roots, [switch]$Throw)
    if ($Throw) { return "{ throw 'simulated enumeration failure' }" }
    $lines = New-Object -TypeName 'System.Collections.Generic.List[string]'
    [void]$lines.Add('{')
    [void]$lines.Add('    @(')
    for ($i = 0; $i -lt $Roots.Count; $i++) {
        $escaped = $Roots[$i].Replace("'", "''")
        $line = "        [PSCustomObject]@{ Name = 'synthetic$i'; IsReady = `$true; DriveType = [System.IO.DriveType]::Fixed; RootDirectory = [PSCustomObject]@{ FullName = '$escaped' } }"
        [void]$lines.Add($line)
    }
    [void]$lines.Add('    )')
    [void]$lines.Add('}')
    return ($lines -join "`n")
}

function New-InstrumentedInstaller {
    param([string]$Destination, [string]$DriveSource)
    $source = [System.IO.File]::ReadAllText($installer)
    $scanNeedle = '        $scan = Get-DeployDrive -MarkerRelative $MarkerRelative'
    $scanReplacement = '        $scan = Get-DeployDrive -MarkerRelative $MarkerRelative -DriveSource $syntheticDriveSource'
    $first = $source.IndexOf($scanNeedle, [System.StringComparison]::Ordinal)
    Assert-True ($first -ge 0) 'real drive-scan call site exists'
    $second = $source.IndexOf($scanNeedle, $first + 1, [System.StringComparison]::Ordinal)
    Assert-Equal (-1) $second 'drive-scan call site is unique'
    $source = $source.Substring(0, $first) + $scanReplacement + $source.Substring($first + $scanNeedle.Length)

    $entryNeedle = '# --- entry point'
    $boundary = $source.IndexOf($entryNeedle, [System.StringComparison]::Ordinal)
    Assert-True ($boundary -gt 0) 'real entry-point boundary exists'
    $injection = '$syntheticDriveSource = ' + $DriveSource + "`n`n"
    $source = $source.Substring(0, $boundary) + $injection + $source.Substring($boundary)
    $encoding = New-Object -TypeName 'System.Text.UTF8Encoding' -ArgumentList @($false)
    [System.IO.File]::WriteAllText($Destination, $source, $encoding)
}

function New-ProbePublicSources {
    param([string]$Root)
    Write-TextFile -Root $Root -Relative 'tools/RUNME.sh' -Text "PROBE_RUNME`n" -CrLf
    Write-TextFile -Root $Root -Relative 'extensions/dashboard/probe-oepnv.sh' -Text "PROBE_SCRIPT`n"
    Write-TextFile -Root $Root -Relative 'tools/OEPNV-PROBE' -Text "PROBE_MARKER`n"
}

function New-StandardSources {
    param([string]$PublicRoot, [string]$OverlayRoot, [switch]$PrivateInputs)
    Write-TextFile -Root $PublicRoot -Relative 'extensions/dashboard/loop.sh' -Text "PUBLIC_LOOP`nsecond line`n" -Bom -CrLf
    Write-TextFile -Root $PublicRoot -Relative 'extensions/dashboard/render.awk' -Text "PUBLIC_RENDER`n"
    Write-TextFile -Root $PublicRoot -Relative 'extensions/dashboard/stop.sh' -Text "PUBLIC_STOP`n"
    Write-TextFile -Root $PublicRoot -Relative 'tools/RUNME.sh' -Text "PUBLIC_RUNME`n" -CrLf
    Write-TextFile -Root $PublicRoot -Relative 'extensions/dashboard/probe-oepnv.sh' -Text "PUBLIC_PROBE_SCRIPT`n"
    [byte[]]$icon = @(0, 1, 2, 255, 13, 10)
    Write-BytesFile -Root $PublicRoot -Relative 'extensions/dashboard/icons/a.png' -Bytes $icon
    Write-TextFile -Root $OverlayRoot -Relative 'tools/RUNME.sh' -Text "PRIVATE_RUNME`n" -CrLf
    Write-TextFile -Root $OverlayRoot -Relative 'extensions/dashboard/muell.ics' -Text "PRIVATE_MUELL`n"
    if ($PrivateInputs) {
        Write-TextFile -Root $OverlayRoot -Relative 'extensions/dashboard/config.local.sh' -Text "PRIVATE_CONFIG`n"
        Write-TextFile -Root $OverlayRoot -Relative 'extensions/dashboard/dates.txt' -Text "PRIVATE_DATES`n"
    }
}

[void](New-Item -ItemType Directory -Path $temp -Force)
try {
    # Signature self-canaries pin the oracle's root/type/entry/content cases.
    $signatureRoot = Join-Path $temp 'signature-canary'
    $missingSignature = Get-TreeSignature -Root $signatureRoot
    [void](New-Item -ItemType Directory -Path $signatureRoot -Force)
    $emptySignature = Get-TreeSignature -Root $signatureRoot
    Assert-True ($missingSignature -ne $emptySignature) 'signature distinguishes missing and empty roots'
    [void](New-Item -ItemType Directory -Path (Join-Path $signatureRoot 'empty-child') -Force)
    $directorySignature = Get-TreeSignature -Root $signatureRoot
    Assert-True ($emptySignature -ne $directorySignature) 'signature detects empty directory additions'
    Write-TextFile -Root $signatureRoot -Relative 'content.txt' -Text 'ONE'
    $contentOne = Get-TreeSignature -Root $signatureRoot
    Write-TextFile -Root $signatureRoot -Relative 'content.txt' -Text 'TWO'
    $contentTwo = Get-TreeSignature -Root $signatureRoot
    Assert-True ($contentOne -ne $contentTwo) 'signature detects file content changes'
    Remove-Item -LiteralPath $signatureRoot -Recurse -Force
    [System.IO.File]::WriteAllBytes($signatureRoot, [byte[]]@(1))
    $fileRootSignature = Get-TreeSignature -Root $signatureRoot
    Assert-True ($emptySignature -ne $fileRootSignature) 'signature distinguishes empty container and file root'

    # Unmodified processes use a random absent marker as a regression guard:
    # even a validation-order bug cannot select a real dashboard drive.
    # Parameter validation fails before any root or drive access.
    $earlyOverlay = Join-Path $temp 'early-overlay'
    $earlyPublic = Join-Path $temp 'early-public'
    New-ProbePublicSources -Root $earlyOverlay
    $result = Invoke-Installer -ScriptPath $installer -InstallerArgs @('-Minutes', '-1', '-Repo', $earlyOverlay, '-PublicRepo', $earlyPublic, '-MarkerRelative', $absentMarker)
    Assert-Equal 1 $result.ExitCode 'invalid Minutes returns process exit 1'
    Assert-True ($result.Output.Contains('Minutes')) 'parameter validation names Minutes'

    # Unmodified process: missing explicit roots return 2 before drive scanning.
    $result = Invoke-Installer -ScriptPath $installer -InstallerArgs @('-Minutes', '0', '-PublicRepo', $earlyOverlay, '-MarkerRelative', $absentMarker)
    Assert-Equal 2 $result.ExitCode 'missing Repo returns process exit 2'
    Assert-True ($result.Output.Contains('-Repo is required')) 'missing Repo diagnostic reaches process output'
    $result = Invoke-Installer -ScriptPath $installer -InstallerArgs @('-Minutes', '0', '-Repo', $earlyOverlay, '-MarkerRelative', $absentMarker)
    Assert-Equal 2 $result.ExitCode 'missing PublicRepo returns process exit 2'
    Assert-True ($result.Output.Contains('-PublicRepo is required')) 'missing PublicRepo diagnostic reaches process output'
    $result = Invoke-Installer -ScriptPath $installer -InstallerArgs @('-Minutes', '0', '-Repo', $earlyOverlay, '-PublicRepo', $earlyOverlay, '-MarkerRelative', $absentMarker)
    Assert-Equal 2 $result.ExitCode 'missing required Config returns process exit 2'
    Assert-True ($result.Output.Contains('-Config is required')) 'missing Config diagnostic reaches process output'

    # Unmodified process: source validation also finishes before drive scanning.
    $missingPublic = Join-Path $temp 'missing-source-public'
    $missingOverlay = Join-Path $temp 'missing-source-overlay'
    New-StandardSources -PublicRoot $missingPublic -OverlayRoot $missingOverlay -PrivateInputs
    Remove-Item -LiteralPath (Get-TestPath -Root $missingPublic -Relative 'extensions/dashboard/render.awk') -Force
    $result = Invoke-Installer -ScriptPath $installer -InstallerArgs @('-Minutes', '0', '-Repo', $missingOverlay, '-PublicRepo', $missingPublic, '-Config', '-MarkerRelative', $absentMarker)
    Assert-Equal 2 $result.ExitCode 'missing source returns process exit 2'
    Assert-True ($result.Output.Contains('Missing source')) 'missing source diagnostic reaches process output'

    # Probe success uses the public root and never resolves the private canary.
    $probePublic = Join-Path $temp 'probe-public'
    $probeDest = Join-Path $temp 'probe-dest'
    New-ProbePublicSources -Root $probePublic
    Write-TextFile -Root $probeDest -Relative 'extensions/dashboard/menu.json' -Text 'MENU_SENTINEL'
    $probeScript = Join-Path $temp 'probe-success.ps1'
    New-InstrumentedInstaller -Destination $probeScript -DriveSource (New-DriveSource -Roots @($probeDest))
    $forbiddenPrivate = Join-Path $temp 'private-must-not-be-resolved'
    $result = Invoke-Installer -ScriptPath $probeScript -InstallerArgs @('-Minutes', '0', '-OepnvProbe', '-Config', '-Dates', '-Repo', $forbiddenPrivate, '-PublicRepo', $probePublic)
    Assert-Equal 0 $result.ExitCode 'probe success returns process exit 0'
    Assert-True ($result.Output.Contains('private root not used')) 'probe diagnostic reaches process output'
    Assert-TextFile -Root $probeDest -Relative 'RUNME.sh' -Expected "PROBE_RUNME`n" -Message 'probe RUNME copied through process entry point'
    Assert-TextFile -Root $probeDest -Relative 'extensions/dashboard/probe-oepnv.sh' -Expected "PROBE_SCRIPT`n" -Message 'probe script copied through process entry point'
    Assert-TextFile -Root $probeDest -Relative 'OEPNV-PROBE' -Expected "PROBE_MARKER`n" -Message 'probe marker copied through process entry point'
    Assert-Absent -Root $probeDest -Relative 'extensions/dashboard/config.local.sh' 'probe ignores bound Config switch'
    Assert-Absent -Root $probeDest -Relative 'extensions/dashboard/dates.txt' 'probe ignores bound Dates switch'
    Assert-Equal 4 @(Get-ChildItem -LiteralPath $probeDest -Recurse -File).Count 'probe process writes marker plus exactly three files'
    Assert-True (-not (Test-Path -LiteralPath $forbiddenPrivate)) 'private canary remains absent after probe process'

    # Standard success exercises Config/Dates and a custom marker through the
    # real parameter binder, including normalized copies and raw-byte backups.
    $standardPublic = Join-Path $temp 'standard-public'
    $standardOverlay = Join-Path $temp 'standard-overlay'
    $standardDest = Join-Path $temp 'standard-dest'
    New-StandardSources -PublicRoot $standardPublic -OverlayRoot $standardOverlay -PrivateInputs
    Write-TextFile -Root $standardDest -Relative 'extensions/dashboard/loop.sh' -Text 'OLD_LOOP'
    [byte[]]$oldConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_CONFIG`r`n")
    [byte[]]$oldDates = [System.Text.Encoding]::UTF8.GetBytes("OLD_DATES`r`n")
    Write-BytesFile -Root $standardDest -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldConfig
    Write-BytesFile -Root $standardDest -Relative 'extensions/dashboard/dates.txt' -Bytes $oldDates
    $standardScript = Join-Path $temp 'standard-success.ps1'
    New-InstrumentedInstaller -Destination $standardScript -DriveSource (New-DriveSource -Roots @($standardDest))
    $result = Invoke-Installer -ScriptPath $standardScript -InstallerArgs @('-Minutes', '0', '-Repo', $standardOverlay, '-PublicRepo', $standardPublic, '-Config', '-Dates', '-MarkerRelative', 'extensions/dashboard/loop.sh')
    Assert-Equal 0 $result.ExitCode 'standard success returns process exit 0'
    Assert-True ($result.Output.Contains('Required overlay: config.local.sh')) 'bound Config switch reaches workflow'
    Assert-True ($result.Output.Contains('Opt-in overlay: dates.txt')) 'bound Dates switch reaches workflow'
    Assert-TextFile -Root $standardDest -Relative 'extensions/dashboard/loop.sh' -Expected "PUBLIC_LOOP`nsecond line`n" -Message 'standard process normalizes public loop'
    Assert-TextFile -Root $standardDest -Relative 'extensions/dashboard/render.awk' -Expected "PUBLIC_RENDER`n" -Message 'standard process copies render partner'
    Assert-TextFile -Root $standardDest -Relative 'RUNME.sh' -Expected "PUBLIC_RUNME`n" -Message 'standard process uses public RUNME'
    Assert-TextFile -Root $standardDest -Relative 'extensions/dashboard/muell.ics' -Expected "PRIVATE_MUELL`n" -Message 'standard process copies private muell overlay'
    Assert-TextFile -Root $standardDest -Relative 'extensions/dashboard/config.local.sh' -Expected "PRIVATE_CONFIG`n" -Message 'bound Config deploys synthetic config'
    Assert-TextFile -Root $standardDest -Relative 'extensions/dashboard/dates.txt' -Expected "PRIVATE_DATES`n" -Message 'bound Dates deploys synthetic dates'
    Assert-BackupFile -Root $standardDest -DestinationRelative 'extensions/dashboard/config.local.sh' -Expected $oldConfig -Message 'process Config backup preserves original bytes'
    Assert-BackupFile -Root $standardDest -DestinationRelative 'extensions/dashboard/dates.txt' -Expected $oldDates -Message 'process Dates backup preserves original bytes'

    # No matching root: real scan logic sees a ready synthetic drive without marker.
    $noneOverlay = Join-Path $temp 'none-overlay'
    $noneDest = Join-Path $temp 'none-dest'
    New-ProbePublicSources -Root $noneOverlay
    [void](New-Item -ItemType Directory -Path $noneDest -Force)
    $noneScript = Join-Path $temp 'no-root.ps1'
    New-InstrumentedInstaller -Destination $noneScript -DriveSource (New-DriveSource -Roots @($noneDest))
    $noneBefore = Get-TreeSignature -Root $noneDest
    $result = Invoke-Installer -ScriptPath $noneScript -InstallerArgs @('-Minutes', '0', '-OepnvProbe', '-PublicRepo', $noneOverlay)
    Assert-Equal 3 $result.ExitCode 'no matching drive returns process exit 3'
    Assert-True ($result.Output.Contains('No drive')) 'no-drive diagnostic reaches process output'
    Assert-Equal $noneBefore (Get-TreeSignature -Root $noneDest) 'no-drive process preserves root type, relative entries and file contents'

    # Multiple matching roots fail closed before any destination file or
    # directory write. Signatures do not claim to cover metadata.
    $multiOverlay = Join-Path $temp 'multi-overlay'
    $multiOne = Join-Path $temp 'multi-one'
    $multiTwo = Join-Path $temp 'multi-two'
    New-ProbePublicSources -Root $multiOverlay
    Write-TextFile -Root $multiOne -Relative 'extensions/dashboard/menu.json' -Text 'MENU_ONE'
    Write-TextFile -Root $multiTwo -Relative 'extensions/dashboard/menu.json' -Text 'MENU_TWO'
    $multiScript = Join-Path $temp 'multiple-roots.ps1'
    New-InstrumentedInstaller -Destination $multiScript -DriveSource (New-DriveSource -Roots @($multiOne, $multiTwo))
    $multiOneBefore = Get-TreeSignature -Root $multiOne
    $multiTwoBefore = Get-TreeSignature -Root $multiTwo
    $result = Invoke-Installer -ScriptPath $multiScript -InstallerArgs @('-Minutes', '0', '-OepnvProbe', '-PublicRepo', $multiOverlay)
    Assert-Equal 5 $result.ExitCode 'multiple drives return process exit 5'
    Assert-True ($result.Output.Contains('Multiple drives')) 'multiple-drive diagnostic reaches process output'
    Assert-Equal $multiOneBefore (Get-TreeSignature -Root $multiOne) 'multiple-drive process preserves first root type, relative entries and file contents'
    Assert-Equal $multiTwoBefore (Get-TreeSignature -Root $multiTwo) 'multiple-drive process preserves second root type, relative entries and file contents'

    # Enumeration errors propagate through the real scan and entry point as 5.
    $errorOverlay = Join-Path $temp 'error-overlay'
    New-ProbePublicSources -Root $errorOverlay
    $errorScript = Join-Path $temp 'scan-error.ps1'
    New-InstrumentedInstaller -Destination $errorScript -DriveSource (New-DriveSource -Throw)
    $result = Invoke-Installer -ScriptPath $errorScript -InstallerArgs @('-Minutes', '0', '-OepnvProbe', '-PublicRepo', $errorOverlay)
    Assert-Equal 5 $result.ExitCode 'drive enumeration error returns process exit 5'
    Assert-True ($result.Output.Contains('Drive scan reported error(s)')) 'scan-error diagnostic reaches process output'

    # A real content-addressed backup mismatch produces fatal copy exit 4.
    $failurePublic = Join-Path $temp 'failure-public'
    $failureOverlay = Join-Path $temp 'failure-overlay'
    $failureDest = Join-Path $temp 'failure-dest'
    New-StandardSources -PublicRoot $failurePublic -OverlayRoot $failureOverlay -PrivateInputs
    Write-TextFile -Root $failureDest -Relative 'extensions/dashboard/menu.json' -Text 'MENU_SENTINEL'
    [byte[]]$oldFailureConfig = [System.Text.Encoding]::UTF8.GetBytes("OLD_FAILURE`r`n")
    Write-BytesFile -Root $failureDest -Relative 'extensions/dashboard/config.local.sh' -Bytes $oldFailureConfig
    $failureConfigPath = Get-TestPath -Root $failureDest -Relative 'extensions/dashboard/config.local.sh'
    $failureBackupPath = $failureConfigPath + '.bak-' + (Get-FileSha256Hex -Path $failureConfigPath)
    [byte[]]$corruptBackup = [System.Text.Encoding]::UTF8.GetBytes('CORRUPT_BACKUP')
    [System.IO.File]::WriteAllBytes($failureBackupPath, $corruptBackup)
    $failureScript = Join-Path $temp 'backup-failure.ps1'
    New-InstrumentedInstaller -Destination $failureScript -DriveSource (New-DriveSource -Roots @($failureDest))
    $result = Invoke-Installer -ScriptPath $failureScript -InstallerArgs @('-Minutes', '0', '-Repo', $failureOverlay, '-PublicRepo', $failurePublic, '-Config', '-Dates')
    Assert-Equal 4 $result.ExitCode 'backup mismatch returns process exit 4'
    Assert-True ($result.Output.Contains('BACKUP FAILED')) 'backup-failure diagnostic reaches process output'
    Assert-BytesFile -Root $failureDest -Relative 'extensions/dashboard/config.local.sh' -Expected $oldFailureConfig -Message 'process backup failure preserves destination'
    $backupRelative = 'extensions/dashboard/config.local.sh.bak-' + (Get-Sha256Hex -Bytes $oldFailureConfig)
    Assert-BytesFile -Root $failureDest -Relative $backupRelative -Expected $corruptBackup -Message 'process backup failure preserves corrupt backup for forensics'
    Assert-Absent -Root $failureDest -Relative 'extensions/dashboard/dates.txt' 'process backup failure stops later Dates job'

    Write-Output "overlay entry-point tests ok: $script:Passed assertions"
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
