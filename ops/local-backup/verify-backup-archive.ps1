[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$ArchivePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$restore = Get-Command pg_restore.exe -CommandType Application -ErrorAction SilentlyContinue
if ($null -eq $restore) { throw 'pg_restore.exe was not found on PATH.' }

& $restore.Source '--list' (Resolve-Path -LiteralPath $ArchivePath).Path *> $null
if ($LASTEXITCODE -ne 0) { throw 'The local archive failed pg_restore --list verification.' }

$file = Get-Item -LiteralPath $ArchivePath
$hash = Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256
Write-Output ("Verified locally: {0}; size_bytes={1}; sha256={2}" -f $file.Name, $file.Length, $hash.Hash.ToLowerInvariant())
Write-Output 'No database connection was made.'
