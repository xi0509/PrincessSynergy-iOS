#requires -Version 5.1
<#
.SYNOPSIS
    把本工程推到 GitHub，并（可选）把 game.zip 传成 Release 附件供 CI 内嵌。

.DESCRIPTION
    只做三件事：建/连远端、push、可选地上传游戏数据包。不碰本地源码。

.EXAMPLE
    pwsh -File scripts\push-to-github.ps1 -Owner yourname

.EXAMPLE
    pwsh -File scripts\push-to-github.ps1 -Owner yourname -WithGameData -Visibility private
#>
param(
    [string]$Owner,
    [string]$Repo = 'PrincessSynergy-iOS',
    [ValidateSet('public', 'private')][string]$Visibility = 'public',
    [switch]$WithGameData,
    [switch]$DryRun,
    [string]$GameZip = 'build\game.zip'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

function Info($m) { Write-Host "[*] $m" -ForegroundColor Cyan }
function Ok($m) { Write-Host "[+] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }

if (-not $Owner) {
    if ($DryRun) { $Owner = 'YOUR-NAME' }
    else { $Owner = (Read-Host '你的 GitHub 用户名').Trim() }
    if (-not $Owner) { throw '必须给一个 GitHub 用户名（-Owner 或交互输入）' }
}

if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw '找不到 git，先装 Git for Windows' }
if (-not (Test-Path (Join-Path $root '.git'))) { throw "这里不是 git 仓库：$root" }

if ($DryRun) {
    Info "DryRun：不改任何东西，只列出将要执行的动作"
    Write-Host "  git remote add origin https://github.com/$Owner/$Repo.git"
    Write-Host "  git push -u origin main"
    if ($WithGameData) { Write-Host "  gh release create gamedata $GameZip" }
    Write-Host "  然后打开 https://github.com/$Owner/$Repo/actions → Build unsigned IPA → Run workflow"
    exit 0
}

# 1. 远端
$remoteUrl = "https://github.com/$Owner/$Repo.git"
$hasOrigin = (git remote 2>$null) -contains 'origin'
if ($hasOrigin) {
    $current = git remote get-url origin
    Info "已有 origin: $current"
    if ($current -ne $remoteUrl) {
        git remote set-url origin $remoteUrl
        Ok "已把 origin 改成 $remoteUrl"
    }
} else {
    git remote add origin $remoteUrl
    Ok "已设置 origin = $remoteUrl"
}

# 2. 远端仓库不存在就用 gh 建；否则直接 push
$gh = Get-Command gh -ErrorAction SilentlyContinue
if ($gh) {
    $authed = $false
    try { gh auth status 2>&1 | Out-Null; $authed = ($LASTEXITCODE -eq 0) } catch { $authed = $false }
    if ($authed) {
        $exists = $false
        try { gh repo view "$Owner/$Repo" 2>&1 | Out-Null; $exists = ($LASTEXITCODE -eq 0) } catch { $exists = $false }
        if (-not $exists) {
            Info "远端仓库不存在，用 gh 创建…"
            gh repo create "$Owner/$Repo" "--$Visibility" --source . --remote origin --push
            if ($LASTEXITCODE -ne 0) { throw 'gh repo create 失败' }
            Ok "已创建并推送"
            $pushed = $true
        }
    } else {
        Warn 'gh 已安装但未登录：先跑 gh auth login（或手动在网页建仓库）'
    }
}

if (-not $pushed) {
    Info "push 到 origin/main …"
    git push -u origin main
    if ($LASTEXITCODE -ne 0) {
        throw @'
push 失败。两个办法：
  1) 先在 https://github.com/new 建一个空仓库（不要勾 README/.gitignore），再重跑本脚本；
  2) 装 gh 后 gh auth login，再重跑本脚本（会自动建仓库）。
'@
    }
    Ok '已推送'
}

# 3. 可选的游戏数据包
$gameZipPath = if ([IO.Path]::IsPathRooted($GameZip)) { $GameZip } else { Join-Path $root $GameZip }
$downloadUrl = "https://github.com/$Owner/$Repo/releases/download/gamedata/game.zip"
if ($WithGameData) {
    if (-not (Test-Path $gameZipPath)) { throw "找不到数据包：$gameZipPath（先跑 python scripts\make_zip.py）" }
    $gb = [math]::Round((Get-Item $gameZipPath).Length / 1GB, 2)
    if ($gb -ge 2) { throw "数据包 $gb GB，超过 GitHub 单个 Release 附件 2 GB 上限，需要分卷" }
    if (-not $gh) { Warn '没装 gh，无法自动上传；到 Releases 页面手动传 game.zip 到 tag 为 gamedata 的 Release' }
    else {
        Info "上传 game.zip（$gb GB，按你的上行带宽可能要几十分钟）…"
        gh release create gamedata $gameZipPath --title 'game data' --notes '预处理后的 www + SaveSeed，供 Actions 内嵌' 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            gh release upload gamedata $gameZipPath --clobber
        }
        Ok "已上传：$downloadUrl"
    }
}

Write-Host ''
Ok '下一步：'
Write-Host "  1) 打开 https://github.com/$Owner/$Repo/actions" -ForegroundColor Gray
Write-Host '  2) 左侧选 Build unsigned IPA → Run workflow' -ForegroundColor Gray
if ($WithGameData) {
    Write-Host "  3) game_zip_url 填：$downloadUrl" -ForegroundColor Gray
} else {
    Write-Host '  3) game_zip_url 留空（出瘦 ipa，装机后导入 game.zip）' -ForegroundColor Gray
}
Write-Host '  4) 跑完在页面底部 Artifacts 下载 PrincessSynergy-unsigned-ipa.zip' -ForegroundColor Gray
