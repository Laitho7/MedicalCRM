param(
    [Parameter(Mandatory = $true)]
    [string]$BackupArchive,
    [Parameter(Mandatory = $true)]
    [string]$BackupSha256,
    [string]$DiagnosticsDir = ''
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$backendDir = Join-Path $repoRoot 'backend'
$python = Join-Path $backendDir 'venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python)) { $python = 'python' }

$secureDatabaseUrl = Read-Host 'DATABASE_URL (hidden)' -AsSecureString
$confirmation = Read-Host 'Type MIGRATE_CRM_0018_ONLY to continue'
$databaseUrl = $null
$bstr = [IntPtr]::Zero
$locationPushed = $false
try {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureDatabaseUrl)
    $databaseUrl = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    $env:DATABASE_URL = $databaseUrl
    $env:CRM_MIGRATION_CONFIRMATION = $confirmation
    Push-Location $backendDir
    $locationPushed = $true
    $arguments = @(
        'manage.py', 'migrate_crm_0018_only',
        '--backup-archive', (Resolve-Path -LiteralPath $BackupArchive).Path,
        '--backup-sha256', (Resolve-Path -LiteralPath $BackupSha256).Path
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
    Remove-Item Env:CRM_MIGRATION_CONFIRMATION -ErrorAction SilentlyContinue
}
