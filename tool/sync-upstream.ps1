<#
.SYNOPSIS
    按 tag 同步上游：拉取官方仓库的最新发布，把本地提交 rebase 到它上面。

.DESCRIPTION
    默认只做只读检查并打印计划（dry-run），不改动仓库。
    加 -Execute 才会创建备份分支、执行 rebase、移动 upstream 分支、跑 analyze。
    加 -Push 才会在 rebase 成功后强推（使用 --force-with-lease，带上推送前记录的旧 SHA）。

    目标提交的选取规则：
    - 默认取最新 v* 标签；若标签之后还有提交，只有这些提交只触及 $FinalizeFiles
      （上游发布收尾文件，默认 alt_store.json，支持 * 通配）时才把 $Remote/$Branch
      作为目标，否则停在标签上并给出提示。
    - -Tag 可显式指定某个 tag。
    - -TrackBranch 直接以 $Remote/$Branch 为目标，完全不看标签。上游重写过历史、
      标签与 master 脱节时用这个。

    同步方式：
    - 默认 rebase（适合本地只有少量补丁提交）。
    - -Merge 改为 merge（--no-ff），本地提交多到 rebase 不现实时使用；此时推送不强制。

.PARAMETER Tag
    目标上游版本标签，例如 v2.8.2。省略时取最新的 v* 标签。

.PARAMETER Remote
    上游远程名，默认 up（指向 https://github.com/venera-app/venera-prime.git）。

.PARAMETER Branch
    需要同步的本地分支，默认 master。

.PARAMETER Execute
    真正执行 rebase / 备份分支 / upstream 引用更新 / analyze。

.PARAMETER Push
    在 -Execute 成功之后强推分支（--force-with-lease=<branch>:<old sha>）。

.PARAMETER SkipVerify
    -Execute 后不跑 flutter analyze。

.PARAMETER FinalizeFiles
    允许出现在标签与远端 master 之间的"发布收尾"文件清单（逗号分隔，支持 * 通配），
    默认 alt_store.json。

.PARAMETER TrackBranch
    直接以 $Remote/$Branch 为目标，跳过标签锚定与收尾文件检查。

.PARAMETER Merge
    用 merge --no-ff 代替 rebase；-Push 时改为普通推送，不再 --force-with-lease。

.EXAMPLE
    .\tool\sync-upstream.ps1
    只打印计划。

.EXAMPLE
    .\tool\sync-upstream.ps1 -Execute
    拉取最新 tag、rebase、移动 upstream、跑 analyze。

.EXAMPLE
    .\tool\sync-upstream.ps1 -Tag v2.8.2 -Execute -Push
    指定 tag 同步并强推。

.EXAMPLE
    .\tool\sync-upstream.ps1 -TrackBranch -Merge -Execute -Push
    上游历史被重写后，直接合入 up/master 并普通推送。

.NOTES
    需同时兼容 PowerShell 5.1 与 PowerShell 7。
#>
[CmdletBinding()]
param(
    [string]$Tag,
    [string]$Remote = 'up',
    [string]$Branch = 'master',
    [switch]$Execute,
    [switch]$Push,
    [switch]$SkipVerify,
    [switch]$TrackBranch,
    [switch]$Merge,
    [string]$FinalizeFiles = 'alt_store.json'
)

$ErrorActionPreference = 'Stop'

function Write-Step { param([string]$Text) Write-Host ''; Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Plan { param([string]$Text) Write-Host "    [dry-run] $Text" -ForegroundColor DarkGray }

function Invoke-Git {
    param([string[]]$ArgumentList, [switch]$AllowFail)
    $output = & git @ArgumentList 2>&1
    if ($LASTEXITCODE -ne 0) {
        if ($AllowFail) { return $null }
        throw ("git 失败 (exit {0}): git {1}`n{2}" -f $LASTEXITCODE, ($ArgumentList -join ' '), ($output | Out-String).Trim())
    }
    return $output
}

# 只关心退出码的 git 调用（例如 merge-base --is-ancestor，成功时不输出内容）
function Test-Git {
    param([string[]]$ArgumentList)
    & git @ArgumentList *> $null
    return ($LASTEXITCODE -eq 0)
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot

try {
    if (-not (Test-Path -LiteralPath '.git')) {
        throw '当前目录不是 git 仓库根目录（脚本应放在 <repo>/tool 下）'
    }

    $currentBranch = @(Invoke-Git @('rev-parse','--abbrev-ref','HEAD'))[0]
    if ($currentBranch -ne $Branch) {
        throw ("当前分支是 '{0}'，同步要求 '{1}'。请先切换分支。" -f $currentBranch, $Branch)
    }

    Write-Step "拉取上游 $Remote（含标签）"
    if ($Execute) {
        Invoke-Git @('fetch', $Remote, '--tags', '--prune') | Out-Null
    }
    else { Write-Plan "git fetch $Remote --tags --prune" }

    $remoteHead = Invoke-Git @('rev-parse',"--verify","refs/remotes/$Remote/$Branch") -AllowFail
    if (-not $remoteHead) { throw ("找不到 refs/remotes/{0}/{1}" -f $Remote, $Branch) }
    $remoteHead = @($remoteHead)[0]

    # 解析目标提交
    if ($TrackBranch) {
        $tagName = $Branch
        $tagSha = $remoteHead
        Write-Step ("按分支同步 {0}/{1} = {2}（跳过标签锚定）" -f $Remote, $Branch, $tagSha.Substring(0,8))
    }
    elseif ($Tag) {
        $tagName = $Tag
        $tagRef = "refs/tags/$Tag"
        $tagSha = Invoke-Git @('rev-parse','--verify',$tagRef) -AllowFail
        if (-not $tagSha) { throw ("找不到标签 {0}，先执行 git fetch {1} --tags" -f $Tag, $Remote) }
        $tagSha = @($tagSha)[0]
    }
    else {
        $tags = Invoke-Git @('tag','--list','v*','--sort=-v:refname')
        if (-not $tags -or $tags.Count -eq 0) { throw '本地没有任何 v* 标签，请检查 fetch 是否成功' }
        $tagName = @($tags)[0].Trim()
        $tagSha = @(Invoke-Git @('rev-list','-n','1',$tagName))[0]
    }

    if (-not $TrackBranch) {
        Write-Step ("上游标签 {0} = {1}" -f $tagName, $tagSha.Substring(0,8))
    }

    $target = $tagSha
    $finalizeCommits = @()
    if ($remoteHead -ne $tagSha) {
        if (-not (Test-Git @('merge-base','--is-ancestor',$tagSha,$remoteHead))) {
            Write-Host "    警告：$Remote/$Branch 不是 $tagName 的后代，停在标签上" -ForegroundColor Yellow
        }
        else {
            $changed = @(Invoke-Git @('log','--format=','--name-only',"$tagSha..$remoteHead") | Where-Object { $_ -and $_.Trim() })
            $allowed = @($FinalizeFiles.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $unexpected = @($changed | Where-Object {
                $changedPath = $_
                -not ($allowed | Where-Object { $changedPath -like $_ })
            })
            if ($unexpected.Count -eq 0) {
                $target = $remoteHead
                $finalizeCommits = @(Invoke-Git @('log','--oneline',"$tagSha..$remoteHead"))
                Write-Host ("    标签之后有 {0} 个发布收尾提交，目标取 {1}" -f $finalizeCommits.Count, $Remote + '/' + $Branch) -ForegroundColor Green
            }
            else {
                Write-Host ("    警告：标签之后出现了收尾文件之外的改动（{0}），停在标签上，请人工确认" -f (($unexpected | Select-Object -First 3) -join ', ')) -ForegroundColor Yellow
            }
        }
    }

    $replayCount = [int](@(Invoke-Git @('rev-list','--count',"$target..$Branch"))[0])
    $oldHead = @(Invoke-Git @('rev-parse',$Branch))[0]
    $stamp = (Get-Date -Format 'yyyy-MM-dd')
    $syncLabel = if ($TrackBranch) { "$Remote-$Branch" } else { $tagName }
    $backupName = "backup/master-pre-sync-$syncLabel-$stamp"

    Write-Step '同步计划'
    Write-Host ("    目标提交   : {0}" -f $target)
    Write-Host ("    本地待重放 : {0} 个提交" -f $replayCount)
    Write-Host ("    推送前 HEAD: {0}" -f $oldHead)
    Write-Host ("    备份分支   : {0}" -f $backupName)

    $status = Invoke-Git @('status','--porcelain','--untracked-files=no')
    if ($status -and $status.Count -gt 0) { throw "工作区有未提交改动，先提交或 stash：`n$($status -join "`n")" }

    if (-not $Execute) {
        Write-Plan "git branch $backupName $oldHead"
        if ($Merge) { Write-Plan "git merge --no-ff --no-edit $target" }
        else { Write-Plan "git rebase $target" }
        Write-Plan "git branch -f upstream $target"
        Write-Plan 'flutter analyze --no-pub'
        if ($Push) {
            if ($Merge) { Write-Plan ("git push origin {0}" -f $Branch) }
            else { Write-Plan ("git push --force-with-lease={0}:{1} origin {0}" -f $Branch, $oldHead) }
        }
        Write-Host ''
        Write-Host '以上为 dry-run。确认无误后加 -Execute 真正执行。' -ForegroundColor Yellow
        return
    }

    Write-Step "创建备份分支 $backupName"
    Invoke-Git @('branch',$backupName,$oldHead) | Out-Null

    if ($Merge) {
        Write-Step "merge $target（--no-ff）"
        Invoke-Git @('merge','--no-ff','--no-edit',$target) | Out-Null
        $newHead = @(Invoke-Git @('rev-parse',$Branch))[0]
        if ($newHead -eq $oldHead) {
            Write-Host '    注意：merge 后 HEAD 未变化，目标可能已经包含在本地提交里' -ForegroundColor Yellow
        }
    }
    else {
        Write-Step "rebase 到 $target"
        Invoke-Git @('rebase',$target) | Out-Null
        $newHead = @(Invoke-Git @('rev-parse',$Branch))[0]
        if ($newHead -eq $oldHead -and $replayCount -gt 0) {
            Write-Host '    注意：rebase 后 HEAD 未变化，确认目标是否已经包含本地提交' -ForegroundColor Yellow
        }
    }

    Write-Step "更新 upstream 引用到 $target"
    Invoke-Git @('branch','-f','upstream',$target) | Out-Null

    if (-not $SkipVerify) {
        Write-Step 'flutter analyze --no-pub'
        & flutter analyze --no-pub
        if ($LASTEXITCODE -ne 0) { throw 'flutter analyze 失败，先修问题再推送' }
    }

    if ($Push) {
        if ($Merge) {
            Write-Step "推送 $Branch（普通推送）"
            Invoke-Git @('push','origin',("refs/heads/{0}:refs/heads/{0}" -f $Branch)) | Out-Null
        }
        else {
            Write-Step "强推 $Branch（--force-with-lease）"
            Invoke-Git @('push',("--force-with-lease={0}:{1}" -f $Branch, $oldHead),'origin',("refs/heads/{0}:refs/heads/{0}" -f $Branch)) | Out-Null
        }
    }
    else {
        Write-Host ''
        Write-Host '未推送。确认后手动执行：' -ForegroundColor Yellow
        if ($Merge) {
            Write-Host ("    git push origin {0}" -f $Branch) -ForegroundColor Yellow
        }
        else {
            Write-Host ("    git push --force-with-lease={0}:{1} origin {0}" -f $Branch, $oldHead) -ForegroundColor Yellow
        }
    }

    Write-Step '完成'
    Write-Host ("    HEAD {0} -> {1}" -f $oldHead.Substring(0,8), $newHead.Substring(0,8))
    Write-Host '    下一步：更新 doc/release-<版本>.md 的基线与本次更新，再走发布流程。'
}
finally {
    Pop-Location
}
