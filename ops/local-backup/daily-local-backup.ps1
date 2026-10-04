[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$backupRoot = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'MedicalCRM-Backups'
$configRoot = Join-Path $backupRoot 'config'
$secretPath = Join-Path $configRoot 'database-url.dpapi.txt'
$serverMajorPath = Join-Path $configRoot 'production-postgresql-major.txt'
$archiveRoot = Join-Path $backupRoot 'archives'
$manifestRoot = Join-Path $backupRoot 'manifests'
$logRoot = Join-Path $backupRoot 'logs'
$tempRoot = Join-Path $backupRoot 'tmp'
$logPath = Join-Path $logRoot 'backup.log.csv'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$archiveName = "MedicalCRM-$timestamp.dump"
$tempArchive = Join-Path $tempRoot "$archiveName.tmp"
$finalArchive = Join-Path $archiveRoot $archiveName
$tempManifest = Join-Path $tempRoot "$archiveName.manifest.tmp"
$finalManifest = Join-Path $manifestRoot "$archiveName.json"
$size = 0
$checksum = ''
$status = 'failure'
$logFilename = ''
$failureMessage = 'unknown failure'

function Write-SanitizedLog {
    param(
        [Parameter(Mandatory)][string]$Status,
        [string]$Filename = '',
        [long]$Size = 0,
        [string]$Checksum = ''
    )
    New-Item -ItemType Directory -Force -Path $logRoot | Out-Null
    if (-not (Test-Path -LiteralPath $logPath)) {
        [IO.File]::WriteAllText($logPath, "timestamp,status,filename,size_bytes,sha256`n", [Text.Encoding]::UTF8)
    }
    $line = '"{0}","{1}","{2}",{3},"{4}"' -f (Get-Date -Format 'o'), $Status, $Filename, $Size, $Checksum
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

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

function ConvertTo-PgConninfoLiteral {
    param([Parameter(Mandatory)][string]$Value)
    return "'" + $Value.Replace('\', '\\').Replace("'", "\\'") + "'"
}

function Set-CurrentUserOnlyFile {
    param([Parameter(Mandatory)][string]$Path)
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $acl = New-Object System.Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $identity,
        [Security.AccessControl.FileSystemRights]::FullControl,
        [Security.AccessControl.AccessControlType]::Allow
    )
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function ConvertFrom-DatabaseUrl {
    param([Parameter(Mandatory)][string]$PlainUrl, [Parameter(Mandatory)][string]$PassFile)
    $uri = [Uri]$PlainUrl
    if ($uri.Scheme -notin @('postgres', 'postgresql') -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        throw 'The saved DATABASE_URL is not a valid PostgreSQL URL.'
    }
    $parts = $uri.UserInfo.Split(':', 2)
    if ($parts.Count -ne 2) { throw 'The saved DATABASE_URL has no usable username/password.' }
    $user = [Uri]::UnescapeDataString($parts[0])
    $password = [Uri]::UnescapeDataString($parts[1])
    $database = [Uri]::UnescapeDataString($uri.AbsolutePath.TrimStart('/'))
    if ([string]::IsNullOrWhiteSpace($user) -or [string]::IsNullOrWhiteSpace($database)) { throw 'The saved DATABASE_URL is missing required connection fields.' }
    $port = if ($uri.IsDefaultPort) { '5432' } else { [string]$uri.Port }

    $escapePgpass = { param([string]$v) $v.Replace('\', '\\').Replace(':', '\:') }
    $pgpassLine = "{0}:{1}:{2}:{3}:{4}" -f (& $escapePgpass $uri.Host), $port, (& $escapePgpass $database), (& $escapePgpass $user), (& $escapePgpass $password)
    [IO.File]::WriteAllText($PassFile, "$pgpassLine`n", [Text.Encoding]::ASCII)
    Set-CurrentUserOnlyFile -Path $PassFile

    return "host=$(ConvertTo-PgConninfoLiteral $uri.Host) port=$(ConvertTo-PgConninfoLiteral $port) dbname=$(ConvertTo-PgConninfoLiteral $database) user=$(ConvertTo-PgConninfoLiteral $user) sslmode=require"
}

try {
    foreach ($directory in @($archiveRoot, $manifestRoot, $logRoot, $tempRoot)) { New-Item -ItemType Directory -Force -Path $directory | Out-Null }
    if (-not (Test-Path -LiteralPath $secretPath) -or -not (Test-Path -LiteralPath $serverMajorPath)) { throw 'Backup is not configured. Run setup-local-backup.ps1 first.' }

    $requiredMajor = [int](Get-Content -LiteralPath $serverMajorPath -Raw).Trim()
    if ($requiredMajor -lt 10 -or $requiredMajor -gt 99) { throw 'The configured production PostgreSQL major version is invalid.' }
    $pgDump = Get-Tool -Name 'pg_dump.exe' -RequiredMajor $requiredMajor
    $pgRestore = Get-Tool -Name 'pg_restore.exe' -RequiredMajor $requiredMajor
    $dumpMajor = Get-ToolMajor -ToolPath $pgDump
    $restoreMajor = Get-ToolMajor -ToolPath $pgRestore
    if ($dumpMajor -lt $requiredMajor -or $restoreMajor -lt $requiredMajor) {
        throw "PostgreSQL client tools are too old: production major is $requiredMajor; pg_dump is $dumpMajor and pg_restore is $restoreMajor."
    }

    $encrypted = Get-Content -LiteralPath $secretPath -Raw
    $secureUrl = ConvertTo-SecureString -String $encrypted
    $plainUrl = $null
    $urlBstr = [IntPtr]::Zero
    $passFile = Join-Path $tempRoot ([guid]::NewGuid().ToString('N') + '.pgpass')
    $previousPgpass = $env:PGPASSFILE
    try {
        $urlBstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureUrl)
        $plainUrl = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($urlBstr)
        $conninfo = ConvertFrom-DatabaseUrl -PlainUrl $plainUrl -PassFile $passFile
        $env:PGPASSFILE = $passFile
        & $pgDump '--format=custom' '--no-password' '--file' $tempArchive '--dbname' $conninfo *> $null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tempArchive)) { throw 'pg_dump failed.' }
        & $pgRestore '--list' $tempArchive *> $null
        if ($LASTEXITCODE -ne 0) { throw 'pg_restore archive verification failed.' }
    }
    finally {
        if ($null -ne $previousPgpass) { $env:PGPASSFILE = $previousPgpass } else { Remove-Item Env:PGPASSFILE -ErrorAction SilentlyContinue }
        if ($urlBstr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($urlBstr) }
        $plainUrl = $null
        $secureUrl = $null
        Remove-Item -LiteralPath $passFile -Force -ErrorAction SilentlyContinue
    }

    $hash = Get-FileHash -LiteralPath $tempArchive -Algorithm SHA256
    $size = (Get-Item -LiteralPath $tempArchive).Length
    $manifest = [ordered]@{ timestamp = (Get-Date -Format 'o'); filename = $archiveName; size_bytes = $size; sha256 = $hash.Hash.ToLowerInvariant() }
    [IO.File]::WriteAllText($tempManifest, ($manifest | ConvertTo-Json -Compress), [Text.Encoding]::UTF8)
    [IO.File]::Move($tempArchive, $finalArchive)
    [IO.File]::Move($tempManifest, $finalManifest)
    $status = 'success'
    $logFilename = $archiveName
    $checksum = $hash.Hash.ToLowerInvariant()

    $successful = Get-ChildItem -LiteralPath $archiveRoot -Filter 'MedicalCRM-*.dump' -File |
        Where-Object { Test-Path -LiteralPath (Join-Path $manifestRoot ($_.Name + '.json')) } |
        Sort-Object LastWriteTime -Descending
    foreach ($old in ($successful | Select-Object -Skip 30)) {
        Remove-Item -LiteralPath $old.FullName -Force
        Remove-Item -LiteralPath (Join-Path $manifestRoot ($old.Name + '.json')) -Force
    }
}
catch {
    $failureMessage = $_.Exception.Message
    Remove-Item -LiteralPath $tempArchive, $tempManifest -Force -ErrorAction SilentlyContinue
}
finally {
    Write-SanitizedLog -Status $status -Filename $logFilename -Size $size -Checksum $checksum
}

if ($status -ne 'success') { throw "Local production backup failed: $failureMessage See the sanitized local backup log." }
