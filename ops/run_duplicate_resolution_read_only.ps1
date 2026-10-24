[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $repoRoot 'backend'
$pythonPath = Join-Path $backendDirectory 'venv\Scripts\python.exe'
$outputDirectory = Join-Path $repoRoot 'reconciliation\duplicate-resolution'
$diagnosticDirectory = Join-Path $outputDirectory 'diagnostics'
$stagingDirectory = Join-Path $outputDirectory ('.staging-{0}' -f [guid]::NewGuid().ToString('N'))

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
        [AllowNull()][string] $Stdout,
        [AllowNull()][string] $Stderr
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
        'Stdout:'
        (Sanitize-DiagnosticText $Stdout).TrimEnd()
        'Stderr:'
        (Sanitize-DiagnosticText $Stderr).TrimEnd()
    )
    Set-Content -LiteralPath $path -Value ($lines -join "`r`n") -Encoding UTF8
    return $path
}

function Read-TextFileOrEmpty {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    return [string](Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function Invoke-ReadOnlyPhase {
    param(
        [string] $PhaseName,
        [object[]] $Arguments
    )

    $stdoutPath = Join-Path $stagingDirectory ("{0}.stdout.log" -f $PhaseName)
    $stderrPath = Join-Path $stagingDirectory ("{0}.stderr.log" -f $PhaseName)
    $argumentList = @($Arguments | ForEach-Object { [string]$_ })
    $process = Start-Process -FilePath $pythonPath `
        -ArgumentList $argumentList `
        -WorkingDirectory $repoRoot `
        -RedirectStandardOutput $stdoutPath `
        -RedirectStandardError $stderrPath `
        -NoNewWindow -Wait -PassThru

    [pscustomobject]@{
        ExitCode = $process.ExitCode
        Stdout = Read-TextFileOrEmpty -Path $stdoutPath
        Stderr = Read-TextFileOrEmpty -Path $stderrPath
    }
}

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
    throw "Expected backend virtual-environment Python was not found: $pythonPath"
}

New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
New-Item -ItemType Directory -Path $diagnosticDirectory -Force | Out-Null
foreach ($staleReport in @('preflight.json', 'preflight.xlsx', 'dry-run.json', 'dry-run.xlsx')) {
    $stalePath = Join-Path $outputDirectory $staleReport
    if (Test-Path -LiteralPath $stalePath -PathType Leaf) {
        Move-Item -LiteralPath $stalePath -Destination (Join-Path $diagnosticDirectory ('stale-{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $staleReport)) -Force
    }
}
New-Item -ItemType Directory -Path $stagingDirectory -Force | Out-Null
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
            (Join-Path $backendDirectory 'manage.py'), 'preflight_duplicate_merge',
            '--output', (Join-Path $stagingDirectory 'preflight.json')
        ) },
        @{ Name = 'dry-run'; Arguments = @(
            (Join-Path $backendDirectory 'manage.py'), 'dry_run_duplicate_merge',
            '--preflight', (Join-Path $stagingDirectory 'preflight.json'),
            '--preflight-source-label', (Join-Path $outputDirectory 'preflight.json'),
            '--output', (Join-Path $stagingDirectory 'dry-run.json')
        ) }
    )

    foreach ($phase in $phases) {
        $result = $null
        try {
            # The variable is inherited only by this child invocation and is
            # removed in the finally block before the next phase or exit.
            $env:DATABASE_URL = $script:DatabaseUrl
            $result = Invoke-ReadOnlyPhase -PhaseName $phase.Name -Arguments $phase.Arguments
        }
        catch {
            # Treat process-start and stream-read failures as phase failures too,
            # so they receive the same sanitized diagnostic as a nonzero Django exit.
            $result = [pscustomobject]@{
                ExitCode = -1
                Stdout = ''
                Stderr = $_.Exception.ToString()
            }
        }
        finally {
            Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
        }

        if ($result.ExitCode -ne 0) {
            $diagnosticPath = Write-SanitizedDiagnostic `
                -Phase $phase.Name `
                -ExitCode $result.ExitCode `
                -Stdout $result.Stdout `
                -Stderr $result.Stderr
            throw "Read-only phase '$($phase.Name)' failed with exit code $($result.ExitCode). Sanitized diagnostic: $diagnosticPath"
        }
    }
    foreach ($report in @('preflight.json', 'preflight.xlsx', 'dry-run.json', 'dry-run.xlsx')) {
        Move-Item -LiteralPath (Join-Path $stagingDirectory $report) -Destination (Join-Path $outputDirectory $report) -Force
    }
}
finally {
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $stagingDirectory) { Remove-Item -LiteralPath $stagingDirectory -Recurse -Force -ErrorAction SilentlyContinue }
    Set-Location $previousLocation
    $script:DatabaseUrl = $null
}

Write-Output "Read-only preflight and dry run completed. Reports: $outputDirectory"
