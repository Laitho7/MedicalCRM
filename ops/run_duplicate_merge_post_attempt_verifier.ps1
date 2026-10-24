[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $repoRoot 'backend'
$pythonPath = Join-Path $backendDirectory 'venv\Scripts\python.exe'
$outputDirectory = Join-Path $repoRoot 'reconciliation\duplicate-resolution'
$diagnosticDirectory = Join-Path $outputDirectory 'diagnostics'
$stagingDirectory = Join-Path $outputDirectory ('.post-attempt-staging-{0}' -f [guid]::NewGuid().ToString('N'))
$script:DatabaseUrl = $null

function ConvertFrom-SecureStringValue {
    param([Security.SecureString] $SecureValue)
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) } }
}

function Sanitize-DiagnosticText {
    param([AllowNull()][string] $Text)
    if ($null -eq $Text) { return '' }
    $sanitized = $Text
    if (-not [string]::IsNullOrWhiteSpace($script:DatabaseUrl)) { $sanitized = $sanitized.Replace($script:DatabaseUrl, '[REDACTED_DATABASE_URL]') }
    return ($sanitized -replace '(?i)(?:postgres(?:ql)?://)[^\s''"]+', '[REDACTED_DATABASE_URL]')
}

function Read-TextFileOrEmpty {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    return [string](Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

function Write-SanitizedDiagnostic {
    param([string] $ErrorMessage, [AllowNull()][string] $Stdout, [AllowNull()][string] $Stderr)
    New-Item -ItemType Directory -Path $diagnosticDirectory -Force | Out-Null
    $path = Join-Path $diagnosticDirectory ('duplicate-merge-post-attempt-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    @(
        'MedicalCRM duplicate-merge post-attempt verifier diagnostic'
        ('Started: {0}' -f (Get-Date -Format o))
        'Production writes: false'
        ('Error: {0}' -f (Sanitize-DiagnosticText $ErrorMessage))
        'Child stdout:'
        (Sanitize-DiagnosticText $Stdout).TrimEnd()
        'Child stderr:'
        (Sanitize-DiagnosticText $Stderr).TrimEnd()
    ) | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) { throw "Expected backend virtual-environment Python was not found: $pythonPath" }
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
New-Item -ItemType Directory -Path $stagingDirectory -Force | Out-Null
$secureDatabaseUrl = Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString
$script:DatabaseUrl = ConvertFrom-SecureStringValue $secureDatabaseUrl
if ([string]::IsNullOrWhiteSpace($script:DatabaseUrl)) { throw 'Production DATABASE_URL was empty.' }
$databaseUri = $null
if (-not [Uri]::TryCreate($script:DatabaseUrl, [UriKind]::Absolute, [ref]$databaseUri) -or $databaseUri.Scheme -notin @('postgres', 'postgresql') -or [string]::IsNullOrWhiteSpace($databaseUri.Host)) { throw 'DATABASE_URL must be a PostgreSQL URL with a host.' }

$previousLocation = Get-Location
$result = $null
$diagnosticPath = $null
try {
    Set-Location $repoRoot
    $outputPath = Join-Path $stagingDirectory 'post-attempt-verification.json'
    $stdoutPath = Join-Path $stagingDirectory 'verifier.stdout.log'
    $stderrPath = Join-Path $stagingDirectory 'verifier.stderr.log'
    try {
        $env:DATABASE_URL = $script:DatabaseUrl
        $process = Start-Process -FilePath $pythonPath `
            -ArgumentList @((Join-Path $backendDirectory 'manage.py'), 'verify_duplicate_merge_post_attempt', '--output', $outputPath) `
            -WorkingDirectory $repoRoot `
            -RedirectStandardOutput $stdoutPath `
            -RedirectStandardError $stderrPath `
            -NoNewWindow -Wait -PassThru
        $result = [pscustomobject]@{ ExitCode = $process.ExitCode; Stdout = Read-TextFileOrEmpty $stdoutPath; Stderr = Read-TextFileOrEmpty $stderrPath }
    }
    catch {
        $result = [pscustomobject]@{ ExitCode = -1; Stdout = ''; Stderr = $_.Exception.ToString() }
    }
    finally { Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue }

    if ($result.ExitCode -ne 0) {
        $diagnosticPath = Write-SanitizedDiagnostic -ErrorMessage "Read-only verifier exited with code $($result.ExitCode)." -Stdout $result.Stdout -Stderr $result.Stderr
        throw "Read-only post-attempt verifier failed. Sanitized diagnostic: $diagnosticPath"
    }
    foreach ($report in @('post-attempt-verification.json', 'post-attempt-verification.xlsx')) {
        Move-Item -LiteralPath (Join-Path $stagingDirectory $report) -Destination (Join-Path $outputDirectory $report) -Force
    }
    Write-Output "Read-only post-attempt verification JSON: $(Join-Path $outputDirectory 'post-attempt-verification.json')"
    Write-Output "Read-only post-attempt verification XLSX: $(Join-Path $outputDirectory 'post-attempt-verification.xlsx')"
}
finally {
    Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $stagingDirectory) { Remove-Item -LiteralPath $stagingDirectory -Recurse -Force -ErrorAction SilentlyContinue }
    Set-Location $previousLocation
    $script:DatabaseUrl = $null
}
