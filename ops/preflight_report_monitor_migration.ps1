[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BackupArchive,
    [Parameter(Mandatory)][string]$BackupManifest,
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$python = Join-Path $root 'backend\venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python -PathType Leaf)) { throw "Backend virtual-environment Python was not found: $python" }

function Test-BackupPair {
    param([string]$Archive, [string]$Manifest)
    $a = Get-Item -LiteralPath (Resolve-Path -LiteralPath $Archive -ErrorAction Stop).Path -ErrorAction Stop
    $m = Get-Item -LiteralPath (Resolve-Path -LiteralPath $Manifest -ErrorAction Stop).Path -ErrorAction Stop
    if ($a.PSIsContainer -or $a.Length -le 0) { throw 'The backup archive is missing, empty, or not a file.' }
    if ($m.Name -cne ($a.Name + '.json')) { throw 'The backup manifest must exactly match the archive filename.' }
    try {
        $manifestText = [IO.File]::ReadAllText($m.FullName, [Text.UTF8Encoding]::new($false))
        if ($manifestText.Length -gt 0 -and $manifestText[0] -eq [char]0xFEFF) { $manifestText = $manifestText.Substring(1) }
        $json = $manifestText | ConvertFrom-Json
    } catch { throw 'The backup manifest is not valid JSON.' }
    foreach ($p in @('filename','size_bytes','sha256')) { if ($null -eq $json.PSObject.Properties[$p]) { throw "The backup manifest is missing '$p'." } }
    if ([string]$json.filename -cne $a.Name -or [Int64]$json.size_bytes -ne $a.Length) { throw 'The backup manifest does not match the archive.' }
    if ([string]$json.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'The backup manifest SHA-256 is invalid.' }
    $actual = (Get-FileHash -LiteralPath $a.FullName -Algorithm SHA256).Hash
    if ($actual -cne ([string]$json.sha256).ToUpperInvariant()) { throw 'The backup archive SHA-256 does not match its manifest.' }
    if (((Get-Date).ToUniversalTime() - $a.LastWriteTimeUtc).TotalMinutes -gt 60) { throw 'The backup archive is not fresh enough.' }
    return @($a.FullName, $m.FullName)
}

$pair = Test-BackupPair -Archive $BackupArchive -Manifest $BackupManifest
$out = if ($OutputPath) { [IO.Path]::GetFullPath($OutputPath) } else { Join-Path $root 'reconciliation\report-monitor-migration\preflight.json' }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
$temp = "$out.$([guid]::NewGuid().ToString('N')).tmp"
$secureUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$ptr = [IntPtr]::Zero
try {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureUrl)
    $env:DATABASE_URL = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    $env:DB_ENGINE = 'postgresql'
    $result = & $python (Join-Path $root 'backend\manage.py') preflight_report_monitor_migration --backup-archive $pair[0] --backup-manifest $pair[1]
    if ($LASTEXITCODE -ne 0) { throw "Read-only migration preflight failed with exit code $LASTEXITCODE." }
    [IO.File]::WriteAllText($temp, (($result -join "`n") + "`n"), [Text.Encoding]::UTF8)
    Move-Item -LiteralPath $temp -Destination $out -Force
    Write-Output "Preflight report: $out"
}
finally {
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    Remove-Item Env:DATABASE_URL,Env:DB_ENGINE -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
}
