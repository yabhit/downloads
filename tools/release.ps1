#Requires -Version 5.1
<#
.SYNOPSIS
  Publish a binary release to yabhit/downloads.

.EXAMPLE
  pwsh -File tools/release.ps1 -Product filegrid -Version 1.2.2 `
    -Path "E:\CodexElse\FileGrid\dist\filegrid-v1.2.2-windows-amd64.zip"

.EXAMPLE
  pwsh -File tools/release.ps1 -Product filegrid -Version 1.2.2 `
    -Path "E:\CodexElse\FileGrid\dist\filegrid-v1.2.2-windows-amd64.zip" -Force
#>
param(
  [Parameter(Mandatory = $true)][string]$Product,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$Notes = "",
  [switch]$Force
)

$ErrorActionPreference = "Stop"
$repo = "yabhit/downloads"
$tag = "$Product-v$Version"

if (-not (Test-Path -LiteralPath $Path)) {
  throw "asset not found: $Path"
}

$asset = Split-Path -Leaf $Path
$sizeMb = [math]::Round((Get-Item -LiteralPath $Path).Length / 1MB, 1)

Write-Host "product : $Product"
Write-Host "version : $Version"
Write-Host "tag     : $tag"
Write-Host "asset   : $asset ($sizeMb MB)"

$existing = $null
try {
  $existing = gh release view $tag --repo $repo --json tagName 2>$null
} catch {
  $existing = $null
}

if ($existing) {
  if (-not $Force) {
    throw "release $tag already exists. Re-run with -Force to replace it."
  }
  Write-Host "replacing existing release $tag"
  gh release delete $tag --repo $repo --yes --cleanup-tag
}

$hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
if (-not $Notes) {
  $Notes = "$Product $Version`n`nSHA256: ``$hash``"
} else {
  $Notes = "$Notes`n`nSHA256: ``$hash``"
}

gh release create $tag $Path `
  --repo $repo `
  --title "$Product v$Version" `
  --notes $Notes

$url = "https://github.com/$repo/releases/download/$tag/$asset"
Write-Host ""
Write-Host "published: $url"
Write-Host "sha256   : $hash"
