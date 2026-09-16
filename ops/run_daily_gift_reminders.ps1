[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $repositoryRoot "backend"
$pythonPath = Join-Path $backendDirectory "venv\Scripts\python.exe"
$logDirectory = Join-Path $env:TEMP "PHIPlusCRM\logs"
$logPath = Join-Path $logDirectory "daily-gift-reminders.log"

New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null

function Write-Log {
    param([string]$Message)
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss K")
    Add-Content -LiteralPath $logPath -Value "[$timestamp] $Message"
}

try {
    # Proxy bypass is deliberately limited to this PowerShell process and its child.
    $env:HTTP_PROXY = $null
    $env:HTTPS_PROXY = $null
    $env:http_proxy = $null
    $env:https_proxy = $null
    $env:ALL_PROXY = $null
    $env:all_proxy = $null

    if (-not (Test-Path -LiteralPath $pythonPath)) {
        throw "Project venv Python was not found."
    }

    $damascusHour = (& $pythonPath -c "from datetime import datetime; from zoneinfo import ZoneInfo; print(datetime.now(ZoneInfo('Asia/Damascus')).hour)").Trim()
    if (-not $Force -and $damascusHour -ne "10") {
        Write-Log "Skipped: Damascus hour is $damascusHour; expected 10."
        exit 0
    }

    $mode = if ($Force) { "forced validation" } else { "scheduled" }
    Write-Log "Started: mode=$mode, Damascus hour=$damascusHour."
    Push-Location $backendDirectory
    try {
        & $pythonPath manage.py generate_due_notifications *> $null
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    if ($exitCode -ne 0) {
        Write-Log "Failed: Django command exit_code=$exitCode."
        exit $exitCode
    }

    Write-Log "Completed successfully: Django command exit_code=0."
    exit 0
}
catch {
    Write-Log "Failed before completion: wrapper error; details intentionally omitted."
    exit 1
}
