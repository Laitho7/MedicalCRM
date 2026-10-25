param([string]$BackupArchive,[string]$BackupManifest)
$ErrorActionPreference='Stop'
if(-not $BackupArchive -or -not $BackupManifest){ throw 'Backup archive and manifest are required.' }
$sec=Read-Host 'DATABASE_URL (hidden)' -AsSecureString
$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
try { $env:DATABASE_URL=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
$env:UNRATED_BACKUP_ARCHIVE=(Resolve-Path -LiteralPath $BackupArchive).Path
$env:UNRATED_BACKUP_MANIFEST=(Resolve-Path -LiteralPath $BackupManifest).Path
$env:UNRATED_MIGRATION_CONFIRMATION='MIGRATE_ONLY_0020_UNRATED_APPROVED'
python ops/migrate_unrated_guarded.py
