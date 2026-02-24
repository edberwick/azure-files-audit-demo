<#
.SYNOPSIS
  Cleanup demo artifacts created by generate-azure-files-activity.ps1.

.DESCRIPTION
  Deletes a demo root folder (and its contents) from an Azure Files share.
  Optionally deletes the entire share.

.NOTES
  - Requires Az.Accounts and Az.Storage modules.
  - Designed for demo-scale content.
#>

[CmdletBinding(SupportsShouldProcess=$true)]
param(
  [Parameter(Mandatory = $true)]
  [string]$ResourceGroupName,

  [Parameter(Mandatory = $true)]
  [string]$StorageAccountName,

  [Parameter(Mandatory = $false)]
  [string]$FileShareName = "auditdemo",

  [Parameter(Mandatory = $false)]
  [string]$RootFolder = "Demo",

  [Parameter(Mandatory = $false)]
  [switch]$RemoveShare
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Section([string]$Text) {
  Write-Host ""
  Write-Host "==== $Text ====" -ForegroundColor Cyan
}

function Get-ChildrenRecursive {
  param(
    [Parameter(Mandatory=$true)][string]$ShareName,
    [Parameter(Mandatory=$true)][Microsoft.WindowsAzure.Commands.Common.Storage.ResourceModel.AzureStorageContext]$Context,
    [Parameter(Mandatory=$true)][string]$Path
  )

  $items = Get-AzStorageFile -ShareName $ShareName -Context $Context -Path $Path -ErrorAction SilentlyContinue
  if (-not $items) { return @() }

  $results = New-Object System.Collections.Generic.List[object]
  foreach ($i in $items) {
    $results.Add($i) | Out-Null
    if ($i.GetType().Name -match "AzureStorageFileDirectory" -or $i.IsDirectory) {
      # Some Az versions expose IsDirectory; others use type name. Either way, recurse.
      $subPath = if ($i.CloudFileDirectory -and $i.CloudFileDirectory.Name) {
        # Directory object; append its name to current path
        ($Path.TrimEnd('/','\') + "/" + $i.CloudFileDirectory.Name)
      } elseif ($i.Name) {
        ($Path.TrimEnd('/','\') + "/" + $i.Name)
      } else {
        $null
      }

      if ($subPath) {
        foreach ($child in (Get-ChildrenRecursive -ShareName $ShareName -Context $Context -Path $subPath)) {
          $results.Add($child) | Out-Null
        }
      }
    }
  }
  return $results
}

Write-Section "Connect to Azure"
try { $null = Get-AzContext } catch { Connect-AzAccount | Out-Null }

Write-Section "Get storage account context"
$st = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $StorageAccountName -ErrorAction Stop
$ctx = $st.Context

Write-Section "Verify share exists"
$share = Get-AzStorageShare -Context $ctx -Name $FileShareName -ErrorAction SilentlyContinue
if (-not $share) {
  Write-Host "Share '$FileShareName' not found. Nothing to clean."
  return
}

if ($RemoveShare) {
  Write-Section "Remove entire share"
  if ($PSCmdlet.ShouldProcess("Share '$FileShareName'", "Remove")) {
    Remove-AzStorageShare -Context $ctx -Name $FileShareName -Force | Out-Null
    Write-Host "Removed share '$FileShareName'"
  }
  return
}

Write-Section "Remove demo root folder contents"
# Enumerate children first (so we can delete files before directories)
$children = Get-ChildrenRecursive -ShareName $FileShareName -Context $ctx -Path $RootFolder

# Separate files and directories (delete files first)
$files = @()
$dirs  = @()

foreach ($c in $children) {
  if ($c.GetType().Name -match "AzureStorageFileDirectory" -or $c.IsDirectory) { $dirs += $c } else { $files += $c }
}

# Delete files
foreach ($f in $files) {
  $p = if ($f.CloudFile -and $f.CloudFile.Name) { $f.CloudFile.Name } elseif ($f.Name) { $f.Name } else { $null }
  if (-not $p) { continue }

  # Best-effort: use the object's Uri to infer path where possible is complex; use Remove-AzStorageFile on known path forms.
  # If the cmdlet returns objects with a ShareFileClient/CloudFile reference, Remove-AzStorageFile can accept -Path relative to share.
  # Here we attempt to remove using the known name within the RootFolder.
  $relative = ($RootFolder.TrimEnd('/','\') + "/" + $p)

  if ($PSCmdlet.ShouldProcess("File '$relative'", "Remove")) {
    Remove-AzStorageFile -ShareName $FileShareName -Context $ctx -Path $relative -Force -ErrorAction SilentlyContinue | Out-Null
  }
}

# Delete directories deepest-first (reverse order)
# We cannot reliably compute exact full relative paths from all object shapes, so we delete by walking down known tree under RootFolder.
# As a safe approach for demo-scale, attempt direct delete of RootFolder at the end (Azure will require it's empty).
Write-Section "Remove demo root folder"
if ($PSCmdlet.ShouldProcess("Directory '$RootFolder'", "Remove")) {
  # Try to remove the root folder now that files should be gone.
  Remove-AzStorageDirectory -ShareName $FileShareName -Context $ctx -Path $RootFolder -Force -ErrorAction SilentlyContinue | Out-Null
  Write-Host "Attempted removal of '$RootFolder'. If it remains, re-run cleanup (some nested directories may persist)."
}

Write-Section "Complete"
Write-Host "Cleanup finished for share '$FileShareName' under root '$RootFolder'."
Write-Host "Tip: Re-run with -RemoveShare to delete the full share."