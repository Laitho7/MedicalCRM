[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BackupArchive,
    [Parameter(Mandatory)][string]$BackupManifest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$python = Join-Path $root 'backend\venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python -PathType Leaf)) { throw "Backend virtual-environment Python was not found: $python" }
$archive = Get-Item -LiteralPath (Resolve-Path -LiteralPath $BackupArchive -ErrorAction Stop).Path -ErrorAction Stop
$manifest = Get-Item -LiteralPath (Resolve-Path -LiteralPath $BackupManifest -ErrorAction Stop).Path -ErrorAction Stop
if ($archive.PSIsContainer -or $archive.Length -le 0) { throw 'The backup archive is missing, empty, or not a file.' }
if ($manifest.Name -cne ($archive.Name + '.json')) { throw 'The backup manifest must exactly match the archive filename.' }
try {
    $manifestText = [IO.File]::ReadAllText($manifest.FullName, [Text.UTF8Encoding]::new($false))
    if ($manifestText.Length -gt 0 -and $manifestText[0] -eq [char]0xFEFF) { $manifestText = $manifestText.Substring(1) }
    $json = $manifestText | ConvertFrom-Json
} catch { throw 'The backup manifest is not valid JSON.' }
foreach ($p in @('filename','size_bytes','sha256')) { if ($null -eq $json.PSObject.Properties[$p]) { throw "The backup manifest is missing '$p'." } }
if ([string]$json.filename -cne $archive.Name -or [Int64]$json.size_bytes -ne $archive.Length) { throw 'The backup manifest does not match the archive.' }
if ([string]$json.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'The backup manifest SHA-256 is invalid.' }
$actual = (Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash
if ($actual -cne ([string]$json.sha256).ToUpperInvariant()) { throw 'The backup archive SHA-256 does not match its manifest.' }
if (((Get-Date).ToUniversalTime() - $archive.LastWriteTimeUtc).TotalMinutes -gt 60) { throw 'The backup archive is not fresh enough.' }
$secureUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$confirmation = Read-Host 'Type MIGRATE_CRM_0019_REPORT_MONITOR_ONLY to continue'
if ($confirmation -cne 'MIGRATE_CRM_0019_REPORT_MONITOR_ONLY') { throw 'Exact migration confirmation did not match; no migration was started.' }
$ptr = [IntPtr]::Zero
try {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureUrl)
    $env:DATABASE_URL = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    $env:DB_ENGINE = 'postgresql'
    $env:CRM_MIGRATION_CONFIRMATION = $confirmation
    & $python (Join-Path $root 'backend\manage.py') migrate_report_monitor_0019_only --backup-archive $archive.FullName --backup-manifest $manifest.FullName
    if ($LASTEXITCODE -ne 0) { throw "Guarded migration failed with exit code $LASTEXITCODE." }
}
finally {
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    Remove-Item Env:DATABASE_URL,Env:DB_ENGINE,Env:CRM_MIGRATION_CONFIRMATION -ErrorAction SilentlyContinue
}
