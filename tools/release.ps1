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
  # 面向已安装用户的精简纯文本更新摘要（写进 version.json 与 changelog.json，最多 5 条人话变化；
  # 与面向 GitHub Release 访客的 $Notes 分开，不含 Markdown 和下载/安装说明）
  [string]$UpdateNotes = "",
  # 英文精简纯文本更新摘要（供英文界面与官网英文版展示）
  [string]$UpdateNotesEn = "",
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
    if ($UpdateNotes) {
      $plainNotes = $UpdateNotes.Trim()
    } else {
      # 未单独传 -UpdateNotes 时，从 Release 说明中自动剥离「下载/安装」段、SHA256 与 Markdown 符号，最多留 5 条
      $rawLines = ($Notes -replace "`r`n", "`n") -split "`n"
      $picked = New-Object System.Collections.Generic.List[string]
      foreach ($ln in $rawLines) {
        $t = $ln.Trim()
        if (-not $t) { continue }
        if ($t -match '^##\s*(下载|安装|Download|Install)') { break }
        if ($t -match '^SHA256\s*:') { break }
        if ($t -match '^#{1,6}\s+') { continue }
        if ($t -match "^$Product\s+v?\d+\.\d+") { continue }
        $clean = ($t -replace '^[-*•·]\s*', '' -replace '\*\*(.+?)\*\*', '$1' -replace '`([^`]+)`', '$1').Trim()
        if ($clean) {
          $picked.Add($clean)
          if ($picked.Count -ge 5) { break }
        }
      }
      $plainNotes = ($picked -join "`n").Trim()
    }
    $plainNotesEn = $UpdateNotesEn.Trim()
    $releasePage = "https://github.com/$repo/releases/tag/$tag"
    $manifest = [ordered]@{
      "_note"     = "由 tools/release.ps1 在每次发布时自动重写。手改无效 —— 下次发版会覆盖。"
      version     = $Version
      url         = $url
      releasePage = $releasePage
      sha256      = $exeHash
      notes       = $plainNotes
      minOs       = "10.0.17763"
    }
    if ($plainNotesEn) {
      $manifest.notesEn = $plainNotesEn
    }
    $json = $manifest | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($manifestPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "manifest  : $manifestPath"

    # ---- 更新历史清单（官网更新日志的数据源）----
    $changelogPath = Join-Path $manifestDir "changelog.json"
    $entries = New-Object System.Collections.Generic.List[object]
    # ⚠️ 条目一律用 [pscustomobject]：pwsh 7.7 的 ConvertTo-Json 遇到嵌套的
    #    OrderedDictionary / List[object] 会抛 "Argument types do not match"（2026-12-27 实测）。
    $newEntry = [pscustomobject][ordered]@{
      version     = $Version
      date        = (Get-Date).ToString("yyyy-MM-dd")
      notes       = $plainNotes
      notesEn     = $plainNotesEn
      releasePage = $releasePage
    }
    $entries.Add($newEntry)
    if (Test-Path -LiteralPath $changelogPath) {
      try {
        $oldRaw = [System.IO.File]::ReadAllText($changelogPath, (New-Object System.Text.UTF8Encoding($false)))
        $oldObj = $oldRaw | ConvertFrom-Json
        $oldList = if ($oldObj.releases) { $oldObj.releases } elseif ($oldObj -is [System.Array]) { $oldObj } else { @() }
        foreach ($item in $oldList) {
          if ($item -and $item.version -and ($item.version -ne $Version)) {
            $entries.Add([pscustomobject][ordered]@{
              version     = [string]$item.version
              date        = [string]$item.date
              notes       = [string]$item.notes
              notesEn     = [string]$item.notesEn
              releasePage = [string]$item.releasePage
            })
            if ($entries.Count -ge 50) { break }
          }
        }
      } catch {
        Write-Warning "读取旧 changelog.json 失败，将仅写入当前版本：$($_.Exception.Message)"
      }
    }
    $changelogObj = [pscustomobject][ordered]@{
      "_note"  = "由 tools/release.ps1 自动维护，官网更新日志直接读取本文件。"
      releases = @($entries)
    }
    $changelogJson = $changelogObj | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($changelogPath, $changelogJson, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "changelog : $changelogPath"

    Push-Location (Split-Path -Parent $PSScriptRoot)
    try {
      git add -- $manifestPath $changelogPath
      git commit -m "release: $Product $Version version.json" | Out-Null
      git push
      Write-Host "manifest & changelog pushed to main"
    } finally {
      Pop-Location
    }

    # ---- 尽力清一次 jsDelivr 缓存 ----
    #
    # 🔴 客户端拉清单是 **jsDelivr 优先、raw 回退**，jsDelivr 对 @main 有 12 小时缓存（s-maxage）。
    #    不清的话，刚发的版本对**还没升级的老客户端**（只看第一个源）不可见，且不报错。
    #    实测 2026-12-12 发 1.4.1 时 CDN 还在吐 1.4.0。
    #
    # ⚠️ **只清一次，别重试**：jsDelivr 对 purge 有频率限制，连清几次就把自己限流约 40 分钟
    #    （返回 `throttled: true` + `throttlingReset`），比不清还糟 —— 2026-12-12 实测踩到。
    # ⚠️ 清不掉也不影响新客户端：v1.4.2 起 `updater.Check` 会把所有源问完取最高版本，
    #    raw 是实时的，照样能发现新版。这里清只是为了老客户端尽快跟上。
    foreach ($relFile in @("version.json", "changelog.json")) {
      $purgeUrl = "https://purge.jsdelivr.net/gh/yabhit/downloads@main/$Product/$relFile"
      try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri $purgeUrl -TimeoutSec 30
        $j = $r.Content | ConvertFrom-Json
        $p = $j.paths.PSObject.Properties.Value
        if ($p -and $p.throttled) {
          Write-Warning "jsdelivr purge ($relFile) 被限流（$($p.throttlingReset) 秒后恢复）"
        } else {
          Write-Host "jsdelivr purge ($relFile): $($j.status)"
        }
      } catch {
        # 清缓存失败不该让发布失败（Release 和清单都已经上去了），但要吼一声
        Write-Warning "jsdelivr purge ($relFile) 失败：$($_.Exception.Message)"
      }
    }
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}
