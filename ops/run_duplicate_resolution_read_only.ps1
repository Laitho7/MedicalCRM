[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $repoRoot 'backend'
$pythonPath = Join-Path $backendDirectory 'venv\Scripts\python.exe'
$outputDirectory = Join-Path $repoRoot 'reconciliation\duplicate-resolution'
$diagnosticDirectory = Join-Path $outputDirectory 'diagnostics'

function ConvertFrom-SecureStringValue {
    param([Security.SecureString] $SecureValue)

    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    }
    finally {
        if ($pointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        }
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
        [string] $Phase,
        [int] $ExitCode,
        [AllowNull()][object[]] $Output
    )

    New-Item -ItemType Directory -Path $diagnosticDirectory -Force | Out-Null
    $path = Join-Path $diagnosticDirectory ('duplicate-resolution-{0}-{1}.log' -f $Phase, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $lines = @(
        'MedicalCRM duplicate-resolution read-only diagnostic'
        ('Started: {0}' -f (Get-Date -Format o))
        ('Phase: {0}' -f $Phase)
        ('ExitCode: {0}' -f $ExitCode)
        'Production writes: false'
        'Production apply command invoked: false'
        'Output:'
        (Sanitize-DiagnosticText (($Output | Out-String).TrimEnd()))
    )
    Set-Content -LiteralPath $path -Value ($lines -join "`r`n") -Encoding UTF8
    return $path
}

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
    throw "Expected backend virtual-environment Python was not found: $pythonPath"
}

New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
$script:DatabaseUrl = $null
$secureDatabaseUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$script:DatabaseUrl = ConvertFrom-SecureStringValue $secureDatabaseUrl
if ([string]::IsNullOrWhiteSpace($script:DatabaseUrl)) {
    throw 'Production DATABASE_URL was empty.'
}

$databaseUri = $null
if (-not [Uri]::TryCreate($script:DatabaseUrl, [UriKind]::Absolute, [ref] $databaseUri) -or
    $databaseUri.Scheme -notin @('postgres', 'postgresql') -or
    [string]::IsNullOrWhiteSpace($databaseUri.Host)) {
    throw 'DATABASE_URL must be a PostgreSQL URL with a host.'
}

$previousLocation = Get-Location
try {
    Set-Location $repoRoot
    $phases = @(
        @{ Name = 'preflight'; Arguments = @(
            (Join-Path $backendDirectory 'manage.py'), 'preflight_duplicate_resolution',
            '--output', (Join-Path $outputDirectory 'preflight.json')
        ) },
        @{ Name = 'dry-run'; Arguments = @(
            (Join-Path $backendDirectory 'manage.py'), 'dry_run_duplicate_resolution',
            '--preflight', (Join-Path $outputDirectory 'preflight.json'),
            '--output', (Join-Path $outputDirectory 'dry-run.json')
        ) }
    )

    foreach ($phase in $phases) {
        $captured = @()
        $exitCode = 1
        try {
            # The variable is inherited only by this child invocation and is
            # removed in the finally block before the next phase or exit.
            $env:DATABASE_URL = $script:DatabaseUrl
            $captured = @(& $pythonPath @($phase.Arguments) 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally {
            Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
        }

        $captured | ForEach-Object { Write-Output $_ }
        if ($exitCode -ne 0) {
            $diagnosticPath = Write-SanitizedDiagnostic -Phase $phase.Name -ExitCode $exitCode -Output $captured
            throw "Read-only $($phase.Name) failed with exit code $exitCode. Sanitized diagnostic: $diagnosticPath"
        }
    }
}
finally {
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    Set-Location $previousLocation
    $script:DatabaseUrl = $null
}

Write-Output "Read-only preflight and dry run completed. Reports: $outputDirectory"
