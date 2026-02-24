<#
.SYNOPSIS
  Configure Azure Monitor Diagnostic settings for a storage account to send logs to Log Analytics.

.DESCRIPTION
  Creates or updates a Diagnostic setting on the storage account resource to send
  available log categories and metrics to the specified Log Analytics workspace.

.NOTES
  - Requires Az.Accounts and Az.Monitor modules.
  - Log categories vary by resource and region. Use Get-AzDiagnosticSettingCategory to verify.
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)]
  [string]$ResourceGroupName,

  [Parameter(Mandatory=$true)]
  [string]$StorageAccountName,

  [Parameter(Mandatory=$true)]
  [string]$LogAnalyticsWorkspaceResourceId,

  [Parameter(Mandatory=$false)]
  [string]$DiagnosticSettingName = "azure-files-demo-diag"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Section([string]$Text) {
  Write-Host ""
  Write-Host "==== $Text ====" -ForegroundColor Cyan
}

Write-Section "Connect to Azure"
try { $null = Get-AzContext } catch { Connect-AzAccount | Out-Null }

if (-not (Get-Module -ListAvailable -Name Az.Monitor)) {
  throw "Az.Monitor module not found. Install-Module Az.Monitor"
}

Write-Section "Resolve Storage Account ResourceId"
$st = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $StorageAccountName -ErrorAction Stop
$resourceId = $st.Id
Write-Host "Storage Account ResourceId: $resourceId"

Write-Section "Discover available Diagnostic categories"
$cats = Get-AzDiagnosticSettingCategory -ResourceId $resourceId
$logCats = $cats | Where-Object { $_.CategoryType -eq "Logs" } | Select-Object -ExpandProperty Name
$metCats = $cats | Where-Object { $_.CategoryType -eq "Metrics" } | Select-Object -ExpandProperty Name

Write-Host ("Log categories:    {0}" -f ($logCats -join ", "))
Write-Host ("Metric categories: {0}" -f ($metCats -join ", "))

Write-Section "Create/Update Diagnostic setting (send to Log Analytics workspace)"
# Build logs/metrics settings
$logs    = @()
$metrics = @()

foreach ($c in $logCats)    { $logs    += New-AzDiagnosticSettingLogSettingsObject    -Category $c -Enabled $true }
foreach ($c in $metCats)    { $metrics += New-AzDiagnosticSettingMetricSettingsObject -Category $c -Enabled $true }

# Create or update
New-AzDiagnosticSetting `
  -Name $DiagnosticSettingName `
  -ResourceId $resourceId `
  -WorkspaceId $LogAnalyticsWorkspaceResourceId `
  -Log $logs `
  -Metric $metrics `
  | Out-Null

Write-Section "Complete"
Write-Host "Diagnostic setting '$DiagnosticSettingName' configured to send available categories to Log Analytics."
Write-Host "Next: run the generator script and query logs in the workspace."