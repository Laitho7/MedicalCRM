param(
    [Parameter(Mandatory = $true)]
    [string]$BackupArchive,
    [Parameter(Mandatory = $true)]
    [string]$BackupManifest,
    [string]$DiagnosticsDir = ''
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$backendDir = Join-Path $repoRoot 'backend'
$python = Join-Path $backendDir 'venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }

$checksumTemp = $null
$secureDatabaseUrl = $null
$databaseUrl = $null
$bstr = [IntPtr]::Zero
$locationPushed = $false
try {
    $archivePath = (Resolve-Path -LiteralPath $BackupArchive -ErrorAction Stop).Path
    $manifestPath = (Resolve-Path -LiteralPath $BackupManifest -ErrorAction Stop).Path
    $archiveItem = Get-Item -LiteralPath $archivePath -ErrorAction Stop
    if (-not $archiveItem.PSIsContainer -and $archiveItem.Length -gt 0) {
        # Continue with manifest validation.
    } else {
        throw 'The local PostgreSQL backup archive is missing, empty, or not a file.'
    }

    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    } catch {
        throw 'The local backup manifest is not valid JSON.'
    }
    if ($null -eq $manifest -or $manifest -is [Array]) {
        throw 'The local backup manifest must contain one JSON object.'
    }
    foreach ($property in @('filename', 'size_bytes', 'sha256')) {
        if ($null -eq $manifest.PSObject.Properties[$property]) {
            throw "The local backup manifest is missing '$property'."
        }
    }
    if ([string]$manifest.filename -cne $archiveItem.Name) {
        throw 'The backup manifest filename does not exactly match the supplied archive filename.'
    }

    [Int64]$manifestSize = 0
    if (-not [Int64]::TryParse([string]$manifest.size_bytes, [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$manifestSize) -or $manifestSize -le 0) {
        throw 'The local backup manifest size_bytes value is invalid.'
    }
    if ($manifestSize -ne $archiveItem.Length) {
        throw 'The local backup archive size does not match its manifest.'
    }
    $manifestHash = ([string]$manifest.sha256).Trim()
    if ($manifestHash -notmatch '^[0-9a-fA-F]{64}$') {
        throw 'The local backup manifest sha256 value is invalid.'
    }
    $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    if ($actualHash -cne $manifestHash.ToLowerInvariant()) {
        throw 'The local backup archive SHA-256 does not match its manifest.'
    }

    # The Django command currently accepts a checksum file. Keep this adapter local and ephemeral.
    $checksumTemp = [IO.Path]::GetTempFileName()
    [IO.File]::WriteAllText($checksumTemp, "$actualHash`n", [Text.Encoding]::ASCII)

    $secureDatabaseUrl = Read-Host 'DATABASE_URL (hidden)' -AsSecureString
    $confirmation = Read-Host 'Type APPLY_EXACTLY_7_APPROVED_CUSTOMER_STATUSES to continue'
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureDatabaseUrl)
    $databaseUrl = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    $env:DATABASE_URL = $databaseUrl
    $env:APPROVED_STATUS_CONFIRMATION = $confirmation
    Push-Location $backendDir
    $locationPushed = $true
    $arguments = @(
        'manage.py', 'apply_approved_customer_statuses',
        '--backup-archive', $archivePath,
        '--backup-sha256', $checksumTemp
    )
    if ($DiagnosticsDir -ne '') {
        $arguments += @('--diagnostics-dir', (Resolve-Path -LiteralPath $DiagnosticsDir).Path)
    }
    & $python @arguments
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally {
    if ($locationPushed) { Pop-Location }
    if ($bstr -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    Remove-Item Env:APPROVED_STATUS_CONFIRMATION -ErrorAction SilentlyContinue
    if ($null -ne $checksumTemp) {
        Remove-Item -LiteralPath $checksumTemp -Force -ErrorAction SilentlyContinue
    }
}
