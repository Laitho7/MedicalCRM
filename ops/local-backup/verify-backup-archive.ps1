[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$ArchivePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$backupRoot = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'MedicalCRM-Backups'
$serverMajorPath = Join-Path (Join-Path $backupRoot 'config') 'production-postgresql-major.txt'
if (-not (Test-Path -LiteralPath $serverMajorPath -PathType Leaf)) { throw 'The configured production PostgreSQL major version was not found. Run setup-local-backup.ps1 first.' }
$requiredMajor = [int](Get-Content -LiteralPath $serverMajorPath -Raw).Trim()
if ($requiredMajor -lt 10 -or $requiredMajor -gt 99) { throw 'The configured production PostgreSQL major version is invalid.' }

function Get-Tool {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][int]$RequiredMajor
    )
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue
    if ($null -ne $command -and (Test-Path -LiteralPath $command.Source -PathType Leaf)) {
        return $command.Source
    }

    $programFiles = if ([string]::IsNullOrWhiteSpace($env:ProgramFiles)) { 'C:\Program Files' } else { $env:ProgramFiles }
    $defaultPath = Join-Path $programFiles "PostgreSQL\$RequiredMajor\bin\$Name"
    if (Test-Path -LiteralPath $defaultPath -PathType Leaf) { return $defaultPath }

    throw "$Name was not found on PATH or at $([IO.Path]::GetDirectoryName($defaultPath)). Install a PostgreSQL client compatible with production major $RequiredMajor."
}

function Get-ToolMajor {
    param([Parameter(Mandatory)][string]$ToolPath)
    $output = (& $ToolPath '--version' 2>$null | Select-Object -First 1)
    if ($LASTEXITCODE -ne 0 -or $output -notmatch '(?<!\d)(\d+)(?:\.\d+)?') {
        throw "Could not determine the PostgreSQL client version for $([IO.Path]::GetFileName($ToolPath))."
    }
    return [int]$Matches[1]
}

$restore = Get-Tool -Name 'pg_restore.exe' -RequiredMajor $requiredMajor
$restoreMajor = Get-ToolMajor -ToolPath $restore
if ($restoreMajor -lt $requiredMajor) {
    throw "PostgreSQL client tool is too old: production major is $requiredMajor; pg_restore is $restoreMajor."
}

& $restore '--list' (Resolve-Path -LiteralPath $ArchivePath).Path *> $null
if ($LASTEXITCODE -ne 0) { throw 'The local archive failed pg_restore --list verification.' }

$file = Get-Item -LiteralPath $ArchivePath
$hash = Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256
Write-Output ("Verified locally: {0}; size_bytes={1}; sha256={2}" -f $file.Name, $file.Length, $hash.Hash.ToLowerInvariant())
Write-Output 'No database connection was made.'
