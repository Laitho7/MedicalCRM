[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$pythonPath = Join-Path $repoRoot 'backend\venv\Scripts\python.exe'
$script:DatabaseUrl = $null

function ConvertFrom-SecureStringValue {
    param([Security.SecureString] $SecureValue)
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) } }
}

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) { throw "Expected backend virtual-environment Python was not found: $pythonPath" }
$secureDatabaseUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$script:DatabaseUrl = ConvertFrom-SecureStringValue $secureDatabaseUrl
if ([string]::IsNullOrWhiteSpace($script:DatabaseUrl)) { throw 'Production DATABASE_URL was empty.' }
$confirmation = Read-Host "Type CREATE_REPORT_MONITOR_ACCOUNT to continue"
if ($confirmation -cne 'CREATE_REPORT_MONITOR_ACCOUNT') { throw 'Exact account-creation confirmation did not match; no database command was started.' }
try {
    $env:DATABASE_URL = $script:DatabaseUrl
    $env:DB_ENGINE = 'postgresql'
    $env:DEBUG = 'false'
    $env:PRODUCTION_ACCOUNT_OPERATION = '1'
    & $pythonPath (Join-Path $repoRoot 'backend\manage.py') create_report_monitor_account
    if ($LASTEXITCODE -ne 0) { throw "Account creation command failed with exit code $LASTEXITCODE." }
    & $pythonPath (Join-Path $repoRoot 'backend\manage.py') verify_report_monitor_account
    if ($LASTEXITCODE -ne 0) { throw "Account verification command failed with exit code $LASTEXITCODE." }
}
finally {
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    Remove-Item Env:DB_ENGINE -ErrorAction SilentlyContinue
    Remove-Item Env:DEBUG -ErrorAction SilentlyContinue
    Remove-Item Env:PRODUCTION_ACCOUNT_OPERATION -ErrorAction SilentlyContinue
    $script:DatabaseUrl = $null
}
