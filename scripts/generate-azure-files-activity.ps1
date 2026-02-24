<#
.SYNOPSIS
  Generate Azure Files data-plane activity for Azure Monitor resource logs.

.DESCRIPTION
  Creates (or reuses) an Azure Files file share, builds a directory tree, then performs
  common file operations (create/write/read/copy/delete) to generate Azure Files resource logs.

.NOTES
  - Requires Az.Accounts and Az.Storage modules.
  - Intentionally avoids recursive ACL/permission changes at share root.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$ResourceGroupName,

  [Parameter(Mandatory = $true)]
  [string]$StorageAccountName,

  [Parameter(Mandatory = $false)]
  [string]$FileShareName = "auditdemo",

  [Parameter(Mandatory = $false)]
  [int]$ShareQuotaGiB = 50,

  [Parameter(Mandatory = $false)]
  [string]$RootFolder = "Demo",

  [Parameter(Mandatory = $false)]
  [ValidateRange(1,10)]
  [int]$FolderDepth = 3,

  [Parameter(Mandatory = $false)]
  [ValidateRange(1,20)]
  [int]$FoldersPerLevel = 3,

  [Parameter(Mandatory = $false)]
  [ValidateRange(1,50)]
  [int]$FilesPerFolder = 5,

  [Parameter(Mandatory = $false)]
  [ValidateRange(0,100)]
  [int]$PercentExtraDeletes = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Section([string]$Text) {
  Write-Host ""
  Write-Host "==== $Text ====" -ForegroundColor Cyan
}

function Join-AzFilePath {
  param(
    [Parameter(Mandatory=$true)][string]$Left,
    [Parameter(Mandatory=$true)][string]$Right
  )
  $l = $Left.TrimEnd('/','\')
  $r = $Right.TrimStart('/','\')
  return "$l/$r"
}

function New-LocalTextFile {
  param(
    [Parameter(Mandatory=$true)][string]$Path,
    [Parameter(Mandatory=$false)][ValidateRange(1,256)][int]$SizeKiB = 4
  )
  $chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_ "
  $len = $SizeKiB * 1024
  $sb = New-Object System.Text.StringBuilder
  1..$len | ForEach-Object {
    $null = $sb.Append($chars[(Get-Random -Minimum 0 -Maximum $chars.Length)])
  }
  [System.IO.File]::WriteAllText($Path, $sb.ToString())
}

function Ensure-Directory {
  param(
    [Parameter(Mandatory=$true)][string]$ShareName,
    [Parameter(Mandatory=$true)][Microsoft.WindowsAzure.Commands.Common.Storage.ResourceModel.AzureStorageContext]$Context,
    [Parameter(Mandatory=$true)][string]$DirPath
  )

  # If it exists, no-op; otherwise create.
  $existing = Get-AzStorageFile -ShareName $ShareName -Context $Context -Path $DirPath -ErrorAction SilentlyContinue
  if (-not $existing) {
    New-AzStorageDirectory -ShareName $ShareName -Context $Context -Path $DirPath | Out-Null
  }
}

Write-Section "Connect to Azure"
if (-not (Get-Module -ListAvailable -Name Az.Accounts)) { throw "Az.Accounts module not found. Install-Module Az.Accounts" }
if (-not (Get-Module -ListAvailable -Name Az.Storage))   { throw "Az.Storage module not found. Install-Module Az.Storage" }

# Use interactive login if no context exists
try {
  $null = Get-AzContext
} catch {
  Connect-AzAccount | Out-Null
}

Write-Section "Get storage account context"
$st = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $StorageAccountName -ErrorAction Stop
$ctx = $st.Context

Write-Section "Ensure file share exists"
$share = Get-AzStorageShare -Context $ctx -Name $FileShareName -ErrorAction SilentlyContinue
if (-not $share) {
  $share = New-AzStorageShare -Context $ctx -Name $FileShareName -QuotaGiB $ShareQuotaGiB
  Write-Host "Created share '$FileShareName' (Quota: $ShareQuotaGiB GiB)"
} else {
  Write-Host "Using existing share '$FileShareName'"
}

Write-Section "Create directory structure"
# Root folder
Ensure-Directory -ShareName $FileShareName -Context $ctx -DirPath $RootFolder

# Build tree
$levelPaths = New-Object System.Collections.Generic.List[string]
$levelPaths.Add($RootFolder)

for ($d = 1; $d -le $FolderDepth; $d++) {
  $next = New-Object System.Collections.Generic.List[string]
  foreach ($p in $levelPaths) {
    for ($i = 1; $i -le $FoldersPerLevel; $i++) {
      $child = Join-AzFilePath $p ("L{0}-F{1}" -f $d, $i)
      Ensure-Directory -ShareName $FileShareName -Context $ctx -DirPath $child
      $next.Add($child) | Out-Null
    }
  }
  $levelPaths = $next
}

Write-Host ("Created/verified {0} leaf directories under '{1}'" -f $levelPaths.Count, $RootFolder)

Write-Section "Generate files and operations (write/read/copy/delete)"
$tempRoot = Join-Path $env:TEMP ("AzureFilesAuditDemo_{0}" -f ([Guid]::NewGuid().ToString("N")))
New-Item -ItemType Directory -Path $tempRoot | Out-Null
Write-Host "Local temp workspace: $tempRoot"

$opsCount = 0
foreach ($folder in $levelPaths) {
  for ($f = 1; $f -le $FilesPerFolder; $f++) {

    $fileName = ("sample_{0:00}.txt" -f $f)
    $remotePath = Join-AzFilePath $folder $fileName

    $localFile = Join-Path $tempRoot ("{0}_{1}" -f ($folder -replace '[\\\/:]','_'), $fileName)
    New-LocalTextFile -Path $localFile -SizeKiB (Get-Random -Minimum 1 -Maximum 16)

    # Write: upload (create)
    Set-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Source $localFile -Path $remotePath -Force | Out-Null
    $opsCount++

    # Read: download
    $downloadPath = Join-Path $tempRoot ("DL_{0}.txt" -f ([Guid]::NewGuid().ToString("N")))
    Get-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Path $remotePath -Destination $downloadPath -Force | Out-Null
    $opsCount++

    # Write: overwrite (modify)
    Add-Content -Path $localFile -Value ("`nUPDATED: {0}" -f (Get-Date -Format o))
    Set-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Source $localFile -Path $remotePath -Force | Out-Null
    $opsCount++

    # "Rename": implemented as copy (download+upload) + delete old
    $renamedName = ("renamed_{0:00}.txt" -f $f)
    $renamedRemotePath = Join-AzFilePath $folder $renamedName

    $copyLocal = Join-Path $tempRoot ("COPY_{0}.txt" -f ([Guid]::NewGuid().ToString("N")))
    Get-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Path $remotePath -Destination $copyLocal -Force | Out-Null
    $opsCount++

    Set-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Source $copyLocal -Path $renamedRemotePath -Force | Out-Null
    $opsCount++

    Remove-AzStorageFile -ShareName $FileShareName -Context $ctx -Path $remotePath -Force | Out-Null
    $opsCount++

    # Read new name
    Get-AzStorageFileContent -ShareName $FileShareName -Context $ctx -Path $renamedRemotePath -Destination $downloadPath -Force | Out-Null
    $opsCount++

    # Optional: extra deletes to create additional delete activity
    if ((Get-Random -Minimum 0 -Maximum 100) -lt $PercentExtraDeletes) {
      Remove-AzStorageFile -ShareName $FileShareName -Context $ctx -Path $renamedRemotePath -Force | Out-Null
      $opsCount++
    }
  }
}

Write-Section "Complete"
Write-Host "Share:       $FileShareName"
Write-Host "Root folder: $RootFolder"
Write-Host "Leaf dirs:   $($levelPaths.Count)"
Write-Host "Files/dir:   $FilesPerFolder"
Write-Host "Ops count:   $opsCount"
Write-Host "Temp dir:    $tempRoot"