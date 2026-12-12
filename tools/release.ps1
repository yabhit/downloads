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

# ---- 版本清单（自动更新的数据源）----
#
# 🔴 为什么必须在这一步做：FileGrid 这类桌面程序靠 `<product>/version.json`
#    判断"有没有新版本"。只发 Release 不更新清单，所有已安装用户的自动更新
#    会永远停在原地，而且**没有任何报错**（它们只是每次都比对出一个旧版本）。
#
# ⚠️ sha256 算的是**解压出来的 exe**，不是 zip：
#    更新器下载 zip 后把 exe 抠出来校验，清单里写 zip 的哈希会让每次更新都校验失败。
if ($Path -like "*.zip") {
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("fg-rel-" + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  try {
    Expand-Archive -LiteralPath $Path -DestinationPath $tmp -Force
    $exe = Get-ChildItem -LiteralPath $tmp -Recurse -Filter "*.exe" |
      Sort-Object Length -Descending | Select-Object -First 1
    if (-not $exe) { throw "zip 里没有 exe，无法生成版本清单" }
    $exeHash = (Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLower()
    Write-Host "exe sha256: $exeHash  ($($exe.Name), $([math]::Round($exe.Length/1MB,1)) MB)"

    $manifestDir = Join-Path (Split-Path -Parent $PSScriptRoot) $Product
    New-Item -ItemType Directory -Force -Path $manifestDir | Out-Null
    $manifestPath = Join-Path $manifestDir "version.json"
    $plainNotes = ($Notes -replace '`', '' -replace 'SHA256: .*', '').Trim()
    $manifest = [ordered]@{
      "_note"  = "由 tools/release.ps1 在每次发布时自动重写。手改无效 —— 下次发版会覆盖。"
      version  = $Version
      url      = $url
      sha256   = $exeHash
      notes    = $plainNotes
      minOs    = "10.0.17763"
    }
    $json = $manifest | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($manifestPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "manifest  : $manifestPath"

    Push-Location (Split-Path -Parent $PSScriptRoot)
    try {
      git add -- $manifestPath
      git commit -m "release: $Product $Version version.json" | Out-Null
      git push
      Write-Host "manifest pushed to main"
    } finally {
      Pop-Location
    }

    # ---- 清 jsDelivr 缓存（否则自动更新会"看不见"这一版）----
    #
    # 🔴 客户端拉清单是 **jsDelivr 优先、raw 回退**，而 jsDelivr 对 @main 有约 12 小时缓存。
    #    不在这里清，刚发的版本对已安装用户**完全不可见**，且没有任何报错 ——
    #    它们只是从 CDN 拿到旧清单、比对出"已是最新"，然后什么都不做。
    #    实测 2026-12-12 发 1.4.1 时 CDN 还在吐 1.4.0。
    #
    # ⚠️ 顺序有讲究：**先等 raw 真的更新，再清缓存**。清早了 jsDelivr 会去源站把**旧文件**
    #    重新缓存一遍，等于白清（2026-12-12 发 1.4.2 时第一次就这么翻车的：purge 返回
    #    finished，CDN 仍然是 1.4.1）。清完还要回读 CDN 校验，不一致就再清。
    $rawUrl = "https://raw.githubusercontent.com/yabhit/downloads/main/$Product/version.json"
    $cdnUrl = "https://cdn.jsdelivr.net/gh/yabhit/downloads@main/$Product/version.json"
    $purgeUrl = "https://purge.jsdelivr.net/gh/yabhit/downloads@main/$Product/version.json"

    $rawOk = $false
    for ($i = 0; $i -lt 10; $i++) {
      try {
        $j = (Invoke-WebRequest -UseBasicParsing -Uri $rawUrl -TimeoutSec 10).Content | ConvertFrom-Json
        if ($j.version -eq $Version) { $rawOk = $true; break }
      } catch { }
      Start-Sleep -Seconds 2
    }
    if (-not $rawOk) { Write-Warning "raw 上还是旧清单，后面清缓存可能不生效" }

    $cdnOk = $false
    for ($i = 0; $i -lt 3; $i++) {
      try { Invoke-WebRequest -UseBasicParsing -Uri $purgeUrl -TimeoutSec 30 | Out-Null } catch { }
      Start-Sleep -Seconds 2
      try {
        $c = (Invoke-WebRequest -UseBasicParsing -Uri $cdnUrl -TimeoutSec 10).Content | ConvertFrom-Json
        if ($c.version -eq $Version) { $cdnOk = $true; break }
      } catch { }
    }
    if ($cdnOk) {
      Write-Host "jsdelivr purge: ok ($Version)"
    } else {
      # 清缓存失败不该让发布失败（Release 和清单都已经上去了），但要吼一声
      Write-Warning "jsdelivr 仍是旧清单，自动更新最多延迟 12 小时（可手动再清一次）"
    }
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}
