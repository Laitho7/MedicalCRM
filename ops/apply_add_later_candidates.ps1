[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$BackupArchive,
    [Parameter(Mandatory=$true)][string]$BackupManifest
)
Set-StrictMode -Version Latest; $ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path; $preflight=Join-Path $root 'reconciliation\add-later-preflight\add-later-preflight.json'; $python=Join-Path $root 'backend\venv\Scripts\python.exe'; if(-not(Test-Path $python)){ $python='python' }
function Assert-Backup([string]$Archive,[string]$Manifest){
 $a=Get-Item -LiteralPath (Resolve-Path -LiteralPath $Archive).Path
 $manifestText=[IO.File]::ReadAllText((Resolve-Path -LiteralPath $Manifest).Path,[Text.Encoding]::UTF8)
 if($manifestText.Length -gt 0 -and $manifestText[0] -eq [char]0xFEFF){$manifestText=$manifestText.Substring(1)}
 $m=$manifestText | ConvertFrom-Json
 if($a.PSIsContainer -or $a.Length -le 0){throw 'Backup archive is missing, empty, or not a file.'}
 if([string]$m.filename -cne $a.Name){throw 'Backup filename does not match manifest.'}
 if([Int64]$m.size_bytes -ne $a.Length){throw 'Backup size does not match manifest.'}
 if(([string]$m.sha256) -notmatch '^[0-9a-fA-F]{64}$'){throw 'Manifest SHA-256 is invalid.'}
 if((Get-FileHash -LiteralPath $a.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -cne ([string]$m.sha256).ToLowerInvariant()){throw 'Backup SHA-256 does not match manifest.'}
 if($a.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddHours(-24)){throw 'Backup is older than 24 hours.'}
 return $a.FullName
}
if(-not(Test-Path -LiteralPath $preflight -PathType Leaf)){throw 'Approved preflight JSON not found.'}
$d=Get-Content -LiteralPath $preflight -Raw -Encoding UTF8 | ConvertFrom-Json
if([int]$d.counts.source_add_later -ne 64){throw 'Refused: source ADD_LATER count is not 64.'}
$eligibleCount=[int]$d.counts.eligible; $doctorCount=[int]$d.counts.eligible_doctors; $pharmacyCount=[int]$d.counts.eligible_pharmacies
if($eligibleCount -ne (@($d.eligible_new_doctors).Count + @($d.eligible_new_pharmacies).Count) -or $doctorCount -ne @($d.eligible_new_doctors).Count -or $pharmacyCount -ne @($d.eligible_new_pharmacies).Count){throw 'Refused: eligible row lists do not match the preflight counts.'}
$excludedCount=[int]$d.counts.excluded_possible_existing + [int]$d.counts.excluded_missing_required_fields + [int]$d.counts.excluded_non_unique_reference
if($eligibleCount + $excludedCount -ne 64 -or [int]$d.counts.duplicate_groups -ne @($d.duplicate_source_candidates).Count){throw 'Refused: preflight scope/exclusion invariants failed.'}
$archive=Assert-Backup $BackupArchive $BackupManifest
$preflightHash=(Get-FileHash -LiteralPath $preflight -Algorithm SHA256).Hash.ToLowerInvariant()
$typedHash=Read-Host "Type exact preflight SHA-256 ($preflightHash)"; if($typedHash.Trim().ToLowerInvariant() -cne $preflightHash){throw 'Refused: preflight hash confirmation mismatch.'}
$expectedPhrase="CREATE_EXACTLY_${eligibleCount}_APPROVED_NEW_CUSTOMERS"; $phrase=Read-Host "Type $expectedPhrase"; if($phrase -cne $expectedPhrase){throw 'Refused: exact confirmation phrase mismatch.'}
$secure=Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString; $b=[IntPtr]::Zero; $url=$null
try{
 $b=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure); $url=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($b); $uri=[Uri]$url; if($uri.Scheme -notin @('postgres','postgresql') -or [string]::IsNullOrWhiteSpace($uri.Host)){throw 'DATABASE_URL must be PostgreSQL.'}
 $env:ADD_LATER_DATABASE_URL=$url; $env:ADD_LATER_PREFLIGHT_SHA256=$preflightHash; $env:ADD_LATER_CONFIRMATION=$phrase; $env:ADD_LATER_BACKUP_ARCHIVE=$archive; $env:ADD_LATER_BACKUP_MANIFEST=(Resolve-Path -LiteralPath $BackupManifest).Path
 & $python (Join-Path $root 'ops\apply_add_later_candidates_guarded_strict.py'); if($LASTEXITCODE -ne 0){throw "Guarded apply failed with exit code $LASTEXITCODE."}
} finally { Remove-Item Env:ADD_LATER_DATABASE_URL,Env:ADD_LATER_PREFLIGHT_SHA256,Env:ADD_LATER_CONFIRMATION,Env:ADD_LATER_BACKUP_ARCHIVE,Env:ADD_LATER_BACKUP_MANIFEST -ErrorAction SilentlyContinue; if($b -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b)}; $url=$null; $secure=$null }
