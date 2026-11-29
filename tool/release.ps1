<#
.SYNOPSIS
    一条命令完成 Venera Prime 发布的本地准备、推送与 bot 调度。

.DESCRIPTION
    默认只做只读校验并打印计划（dry-run），不会改动仓库。
    加 -Execute 才会提交版本文件、创建并推送 tag、调度 dispatch-release.yml。
    版本必须由调用方显式传入，脚本不会推断、升版或改写发布说明正文。

.PARAMETER Version
    目标版本，形如 2.9.0 或 m2.9.0（本 fork 发布标签用 m 前缀）。

.PARAMETER Execute
    真正执行 commit / tag / push / dispatch。

.PARAMETER SkipDispatch
    只推送到远端，不调度 dispatch-release.yml。

.PARAMETER SkipCommit
    发现版本文件有未提交改动时直接报错，要求先手工提交。

.PARAMETER Branch
    允许执行发布的分支，默认 master。

.PARAMETER CommitMessage
    自定义提交信息，默认 "Release Venera Prime <version> [skip ci]"。

.EXAMPLE
    .\tool\release.ps1 2.8.2
    只校验并打印将要执行的命令。

.EXAMPLE
    .\tool\release.ps1 2.8.2 -Execute
    校验通过后提交、打 tag、推送并触发六平台发布。

.NOTES
    需同时兼容 PowerShell 5.1 与 PowerShell 7。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Version,

    [switch]$Execute,
    [switch]$SkipDispatch,
    [switch]$SkipCommit,

    [string]$Branch = 'master',
    [string]$CommitMessage
)

$ErrorActionPreference = 'Continue'
$script:VersionFiles = @('pubspec.yaml', 'lib/foundation/app.dart')

function Write-Step {
    param([string]$Text)
    Write-Host ''
    Write-Host "==> $Text" -ForegroundColor Cyan
}

function Write-Plan {
    param([string]$Text)
    Write-Host "    [dry-run] $Text" -ForegroundColor DarkGray
}

function Format-Command {
    param(
        [string]$Exe,
        [string[]]$ArgumentList
    )
    $parts = @($Exe)
    foreach ($item in $ArgumentList) {
        if ($item -match ' ') {
            $parts += ('"' + $item + '"')
        }
        else {
            $parts += $item
        }
    }
    return ($parts -join ' ')
}

function Invoke-Native {
    param(
        [string]$Exe,
        [string[]]$ArgumentList,
        [switch]$ReadOnly
    )

    $cmdText = Format-Command -Exe $Exe -ArgumentList $ArgumentList

    # 非只读命令在 dry-run 下只打印，不执行。
    if (-not $ReadOnly -and -not $Execute) {
        Write-Plan $cmdText
        return ''
    }

    Write-Host "    run: $cmdText" -ForegroundColor DarkGray

    # 不重定向 stderr：5.1 下 2>&1 配合 Stop 会把原生命令 stderr 当异常抛出。
    $output = & $Exe @ArgumentList

    if ($LASTEXITCODE -ne 0) {
        throw ("命令失败 (exit {0}): {1}" -f $LASTEXITCODE, $cmdText)
    }

    return (($output | Out-String).Trim())
}

$normalized = $Version.Trim().TrimStart('m', 'M', 'v', 'V')
if ($normalized -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$') {
    throw ("版本号 '{0}' 不合法，需要 X.Y.Z（例如 2.8.2）" -f $Version)
}

$tagName = "m$normalized"
$versionDoc = "doc/release-$normalized.md"

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

try {
    Write-Step "目标 $tagName，仓库 $repoRoot"

    if (-not (Test-Path -LiteralPath '.git')) {
        throw '当前目录不是 git 仓库根目录'
    }

    if ($Execute) {
        Write-Host '    模式：EXECUTE（将真实提交、推送并触发发布）' -ForegroundColor Yellow
    }
    else {
        Write-Host '    模式：DRY-RUN（不改动仓库，只打印计划）' -ForegroundColor DarkGray
    }

    $currentBranch = Invoke-Native -Exe 'git' -ArgumentList @('rev-parse', '--abbrev-ref', 'HEAD') -ReadOnly
    if ($currentBranch -ne $Branch) {
        throw ("当前分支是 '{0}'，发布要求 '{1}'。确认后在命令中显式加 -Branch '{0}'。" -f $currentBranch, $Branch)
    }

    Write-Step '校验版本一致性（pubspec / app.dart / 发布说明 / tag）'
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        throw '找不到 python，无法执行 tool/check_version.py'
    }

    $env:RELEASE_TAG = $tagName
    try {
        Invoke-Native -Exe 'python' -ArgumentList @('tool/check_version.py') -ReadOnly | Out-Null
    }
    finally {
        Remove-Item Env:RELEASE_TAG -ErrorAction SilentlyContinue
    }

    $existingTag = Invoke-Native -Exe 'git' -ArgumentList @('tag', '--list', $tagName) -ReadOnly
    if ($existingTag) {
        throw ("tag {0} 已存在。发布规范禁止移动或重建已有 tag，请换版本或先确认现状。" -f $tagName)
    }

    Write-Step '检查版本相关文件的工作区状态'
    $statusArgs = @('status', '--porcelain', '--') + $script:VersionFiles + @($versionDoc)
    $dirty = Invoke-Native -Exe 'git' -ArgumentList $statusArgs -ReadOnly

    if ($dirty) {
        if ($SkipCommit) {
            throw ("以下版本文件尚未提交，且已指定 -SkipCommit：`n{0}" -f $dirty)
        }

        $message = $CommitMessage
        if (-not $message) {
            $message = "Release Venera Prime $normalized [skip ci]"
        }

        Write-Step "提交版本改动：$message"
        $addArgs = @('add', '--') + $script:VersionFiles + @($versionDoc)
        Invoke-Native -Exe 'git' -ArgumentList $addArgs | Out-Null
        Invoke-Native -Exe 'git' -ArgumentList @('commit', '-m', $message) | Out-Null
    }
    else {
        Write-Step '版本文件无未提交改动，将直接使用当前 HEAD'
    }

    Write-Step "推送分支 $Branch"
    Invoke-Native -Exe 'git' -ArgumentList @('push', 'origin', "HEAD:refs/heads/$Branch") | Out-Null

    Write-Step "创建并推送 tag $tagName"
    Invoke-Native -Exe 'git' -ArgumentList @('tag', $tagName) | Out-Null
    Invoke-Native -Exe 'git' -ArgumentList @('push', 'origin', "refs/tags/$tagName") | Out-Null

    if ($SkipDispatch) {
        Write-Step '已指定 -SkipDispatch，跳过发布调度'
    }
    else {
        Write-Step '调度 dispatch-release.yml（由 bot 身份完成六平台构建与发布）'
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
            throw '找不到 gh CLI。请到 Actions 页面手动运行 Dispatch release as bot，并填入 release_tag。'
        }

        $repoSlug = Invoke-Native -Exe 'gh' -ArgumentList @('repo', 'view', '--json', 'nameWithOwner', '--jq', '.nameWithOwner') -ReadOnly
        if (-not $repoSlug) {
            throw '无法解析 GitHub 仓库（gh repo view 返回空）'
        }

        $ghArgs = @('workflow', 'run', 'dispatch-release.yml', '--repo', $repoSlug, '-f', "release_tag=$tagName")
        Invoke-Native -Exe 'gh' -ArgumentList $ghArgs | Out-Null

        Write-Host ''
        Write-Host '已提交调度，查看进度：' -ForegroundColor Green
        Write-Host '    gh run list --workflow=dispatch-release.yml --limit 1' -ForegroundColor Yellow
        Write-Host '    gh run list --workflow=main.yml --limit 1' -ForegroundColor Yellow
        Write-Host '    gh run watch' -ForegroundColor Yellow
    }
}
finally {
    Pop-Location
}

if (-not $Execute) {
    Write-Host ''
    Write-Host '以上为 dry-run。确认无误后加 -Execute 真正执行。' -ForegroundColor Yellow
}
