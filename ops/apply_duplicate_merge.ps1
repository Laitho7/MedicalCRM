[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$BackupArchive,

    [Parameter(Mandatory, Position = 1)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$BackupManifest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $repoRoot 'backend'
$pythonPath = Join-Path $backendDirectory 'venv\Scripts\python.exe'
$outputDirectory = Join-Path $repoRoot 'reconciliation\duplicate-resolution'
$diagnosticDirectory = Join-Path $outputDirectory 'diagnostics'
$preflightPath = Join-Path $outputDirectory 'preflight.json'
$dryRunPath = Join-Path $outputDirectory 'dry-run.json'
$verificationPath = Join-Path $outputDirectory 'post-apply-verification.json'
$diagnosticPath = Join-Path $diagnosticDirectory ('duplicate-merge-apply-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$confirmationPhrase = 'APPLY_APPROVED_DUPLICATE_MERGES'
$script:DatabaseUrl = $null

function ConvertFrom-SecureStringValue {
    param([Security.SecureString] $SecureValue)

    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally {
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
    }
}

function Sanitize-DiagnosticText {
    param([AllowNull()][string] $Text)

    if ($null -eq $Text) { return '' }
    $sanitized = $Text
    if (-not [string]::IsNullOrWhiteSpace($script:DatabaseUrl)) {
        $sanitized = $sanitized.Replace($script:DatabaseUrl, '[REDACTED_DATABASE_URL]')
    }
    return ($sanitized -replace '(?i)(?:postgres(?:ql)?://)[^\s''"]+', '[REDACTED_DATABASE_URL]')
}

function Write-SanitizedDiagnostic {
    param(
        [AllowNull()][string] $Stdout,
        [AllowNull()][string] $Stderr,
        [string] $ErrorMessage
    )

    New-Item -ItemType Directory -Path $diagnosticDirectory -Force | Out-Null
    $lines = @(
        'MedicalCRM duplicate-merge apply diagnostic'
        ('Started: {0}' -f (Get-Date -Format o))
        'Production apply attempted: true'
        'Transaction rollback is enforced by the guarded Django command.'
        'If the command failed after commit, transaction outcome is unknown until read-only post-attempt verification.'
        ('Error: {0}' -f (Sanitize-DiagnosticText $ErrorMessage))
        'Child stdout:'
        (Sanitize-DiagnosticText $Stdout).TrimEnd()
        'Child stderr:'
        (Sanitize-DiagnosticText $Stderr).TrimEnd()
    )
    Set-Content -LiteralPath $diagnosticPath -Value ($lines -join "`r`n") -Encoding UTF8
}

function Read-TextFileOrEmpty {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    return [string](Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function Invoke-ApplyProcess {
    param([object[]] $Arguments)

    New-Item -ItemType Directory -Path $diagnosticDirectory -Force | Out-Null
    $stdoutPath = Join-Path $diagnosticDirectory 'duplicate-merge-apply.stdout.log'
    $stderrPath = Join-Path $diagnosticDirectory 'duplicate-merge-apply.stderr.log'
    $argumentList = @($Arguments | ForEach-Object { [string]$_ })
    try {
        $process = Start-Process -FilePath $pythonPath `
            -ArgumentList $argumentList `
            -WorkingDirectory $repoRoot `
            -RedirectStandardOutput $stdoutPath `
            -RedirectStandardError $stderrPath `
            -NoNewWindow -Wait -PassThru
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Stdout = Read-TextFileOrEmpty -Path $stdoutPath
            Stderr = Read-TextFileOrEmpty -Path $stderrPath
        }
    }
    catch {
        return [pscustomobject]@{ ExitCode = -1; Stdout = ''; Stderr = $_.Exception.ToString() }
    }
}

function Assert-BackupManifest {
    param([string]$ArchivePath, [string]$ManifestPath)

    $archive = Get-Item -LiteralPath (Resolve-Path -LiteralPath $ArchivePath).Path
    $manifestItem = Get-Item -LiteralPath (Resolve-Path -LiteralPath $ManifestPath).Path
    if ($manifestItem.Name -cne ($archive.Name + '.json')) { throw 'The backup manifest must be the exact matching .dump.json file.' }
    if ($archive.Length -le 0) { throw 'The backup archive is missing or empty.' }
    if ($archive.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddMinutes(-60)) { throw 'The backup archive is older than 60 minutes.' }
    try { $manifest = Get-Content -LiteralPath $manifestItem.FullName -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw 'The backup manifest is not valid JSON.' }
    foreach ($property in @('filename', 'size_bytes', 'sha256')) {
        if ($null -eq $manifest.PSObject.Properties[$property]) { throw "The backup manifest is missing '$property'." }
    }
    if ([string]$manifest.filename -cne $archive.Name) { throw 'The backup manifest filename does not match the archive.' }
    [Int64]$manifestSize = 0
    if (-not [Int64]::TryParse([string]$manifest.size_bytes, [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$manifestSize) -or $manifestSize -ne $archive.Length) { throw 'The backup archive size does not match its manifest.' }
    $expectedHash = ([string]$manifest.sha256).Trim().ToLowerInvariant()
    if ($expectedHash -notmatch '^[0-9a-f]{64}$') { throw 'The backup manifest SHA-256 is invalid.' }
    $actualHash = (Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -cne $expectedHash) { throw 'The backup archive SHA-256 does not match its manifest.' }
    return @{ Archive = $archive.FullName; Manifest = $manifestItem.FullName }
}

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) { throw "Expected backend virtual-environment Python was not found: $pythonPath" }
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
$backup = Assert-BackupManifest -ArchivePath $BackupArchive -ManifestPath $BackupManifest
$typedConfirmation = Read-Host "Type exact confirmation phrase '$confirmationPhrase'"
if ($typedConfirmation -cne $confirmationPhrase) { throw 'Exact confirmation phrase did not match; no database command was started.' }
$secureDatabaseUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$script:DatabaseUrl = ConvertFrom-SecureStringValue $secureDatabaseUrl
if ([string]::IsNullOrWhiteSpace($script:DatabaseUrl)) { throw 'Production DATABASE_URL was empty.' }
$databaseUri = $null
if (-not [Uri]::TryCreate($script:DatabaseUrl, [UriKind]::Absolute, [ref]$databaseUri) -or $databaseUri.Scheme -notin @('postgres', 'postgresql') -or [string]::IsNullOrWhiteSpace($databaseUri.Host)) { throw 'DATABASE_URL must be a PostgreSQL URL with a host.' }

$result = $null
$previousLocation = Get-Location
try {
    Set-Location $repoRoot
    try {
        $env:DATABASE_URL = $script:DatabaseUrl
        $env:DUPLICATE_MERGE_CONFIRMATION = $confirmationPhrase
        $result = Invoke-ApplyProcess -Arguments @(
            (Join-Path $backendDirectory 'manage.py'), 'apply_duplicate_merge',
            '--preflight', $preflightPath,
            '--dry-run', $dryRunPath,
            '--backup-archive', $backup.Archive,
            '--backup-manifest', $backup.Manifest,
            '--diagnostics', $diagnosticPath,
            '--verification', $verificationPath
        )
    }
    finally {
        Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
        Remove-Item Env:DUPLICATE_MERGE_CONFIRMATION -ErrorAction SilentlyContinue
    }
    if ($result.ExitCode -ne 0) {
        Write-SanitizedDiagnostic -Stdout $result.Stdout -Stderr $result.Stderr -ErrorMessage "Guarded apply command exited with code $($result.ExitCode)."
        throw "Duplicate merge apply failed with exit code $($result.ExitCode). Sanitized diagnostic: $diagnosticPath. Outcome is unknown; run the read-only post-attempt verifier."
    }
    Write-Output "Post-apply verification JSON: $verificationPath"
    Write-Output "Post-apply verification XLSX: $([IO.Path]::ChangeExtension($verificationPath, '.xlsx'))"
}
catch {
    if (-not (Test-Path -LiteralPath $diagnosticPath -PathType Leaf)) {
        Write-SanitizedDiagnostic `
            -Stdout $(if ($null -ne $result) { $result.Stdout } else { '' }) `
            -Stderr $(if ($null -ne $result) { $result.Stderr } else { $_.Exception.ToString() }) `
            -ErrorMessage $_.Exception.Message
    }
    throw
}
finally {
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    Remove-Item Env:DUPLICATE_MERGE_CONFIRMATION -ErrorAction SilentlyContinue
    Set-Location $previousLocation
    $script:DatabaseUrl = $null
}
