[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$backupRoot = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'MedicalCRM-Backups'
$configRoot = Join-Path $backupRoot 'config'
$secretPath = Join-Path $configRoot 'database-url.dpapi.txt'
$serverMajorPath = Join-Path $configRoot 'production-postgresql-major.txt'

New-Item -ItemType Directory -Force -Path $configRoot | Out-Null

function Protect-CurrentUserFile {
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

$databaseUrl = Read-Host 'External production DATABASE_URL (input is not displayed)' -AsSecureString
$databaseUrlPlain = $null
$bstr = [IntPtr]::Zero
try {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($databaseUrl)
    $databaseUrlPlain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    $uri = [Uri]$databaseUrlPlain
    if ($uri.Scheme -notin @('postgres', 'postgresql') -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        throw 'DATABASE_URL must be a postgres:// or postgresql:// URL with a host.'
    }
    if ([string]::IsNullOrWhiteSpace($uri.UserInfo) -or $uri.UserInfo.IndexOf(':') -lt 1) {
        throw 'DATABASE_URL must include a database username and password.'
    }

    $encrypted = ConvertFrom-SecureString -SecureString $databaseUrl
    [IO.File]::WriteAllText($secretPath, $encrypted, [Text.Encoding]::UTF8)
    Protect-CurrentUserFile -Path $secretPath
}
catch {
    if (Test-Path -LiteralPath $secretPath) { Remove-Item -LiteralPath $secretPath -Force }
    throw 'The DATABASE_URL was not saved. Check the URL format and try again.'
}
finally {
    if ($bstr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    $databaseUrlPlain = $null
}

$serverMajor = Read-Host 'Production PostgreSQL major version (for example, 16; do not enter a password)'
$parsedMajor = 0
if (-not [int]::TryParse($serverMajor, [ref]$parsedMajor) -or $parsedMajor -lt 10 -or $parsedMajor -gt 99) {
    Remove-Item -LiteralPath $secretPath -Force -ErrorAction SilentlyContinue
    throw 'Enter a PostgreSQL major version from 10 through 99.'
}
[IO.File]::WriteAllText($serverMajorPath, "$parsedMajor`n", [Text.Encoding]::ASCII)
Protect-CurrentUserFile -Path $serverMajorPath

foreach ($directory in @('archives', 'manifests', 'logs', 'tmp')) {
    New-Item -ItemType Directory -Force -Path (Join-Path $backupRoot $directory) | Out-Null
}

Write-Output "Local backup configuration prepared under $backupRoot."
Write-Output 'The encrypted credential is user-scoped and was not displayed or logged.'
Write-Output 'No database connection was made.'
