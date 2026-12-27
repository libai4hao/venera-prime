<#
.SYNOPSIS
    按 tag 同步上游：拉取官方仓库的最新发布，把本地提交 rebase 到它上面。

.DESCRIPTION
    默认只做只读检查并打印计划（dry-run），不改动仓库。
    dry-run 会用试合并（git merge-tree --write-tree，不改工作区与索引）预估与目标提交的冲突文件。
    加 -Execute 才会创建备份分支、执行 rebase / merge、移动 upstream 分支，并在推送前跑
    fork 不变量 / 翻译 / 版本校验与 analyze。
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
    - -Merge 改为 merge（--no-ff），本地提交多到 rebase 不现实时使用；此时推送不强制，
      并在推送前检查 origin 是否领先，避免白跑 analyze 后被远端拒绝。
    - 冲突时脚本打印冲突文件与放弃命令（git merge --abort / git rebase --abort），
      仓库保持原状，同步前的 HEAD 已备份到 backup/master-pre-sync-* 分支。
    - 备份分支重名时自动追加 -2、-3 后缀，同一天可以重复执行。

.PARAMETER Tag
    目标上游版本标签，例如 v2.8.2。省略时取最新的 v* 标签。

.PARAMETER Remote
    上游远程名，默认 up（指向 https://github.com/venera-app/venera-prime.git）。

.PARAMETER Branch
    需要同步的本地分支，默认 master。

.PARAMETER Execute
    真正执行 rebase / 备份分支 / upstream 引用更新 / analyze。

.PARAMETER Push
    -Execute 成功后推送分支。rebase 模式用 --force-with-lease=<branch>:<old sha>；
    merge 模式用普通推送，并先校验 origin 没有本地缺失的提交。

.PARAMETER SkipVerify
    -Execute 后不跑 fork 校验与 flutter analyze。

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
    # PowerShell 5.1 下 2>&1 会把 git 写到 stderr 的进度提示当成终止错误，函数内临时放宽
    $ErrorActionPreference = 'Continue'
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
    $ErrorActionPreference = 'Continue'
    & git @ArgumentList *> $null
    return ($LASTEXITCODE -eq 0)
}

# 执行可能产生冲突的同步动作，失败时打印冲突文件与放弃命令
function Invoke-GitSync {
    param([string[]]$ArgumentList, [string]$AbortCommand)
    $ErrorActionPreference = 'Continue'
    $output = & git @ArgumentList 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $conflicted = @(& git diff --name-only --diff-filter=U 2>$null)
        Write-Host '    同步未完成，仓库可能停在冲突状态。' -ForegroundColor Red
        if ($conflicted.Count -gt 0) {
            Write-Host ('    冲突文件：' + ($conflicted -join ', ')) -ForegroundColor Yellow
        }
        Write-Host ("    解决冲突后 git add -A 并继续，或放弃本次同步：{0}" -f $AbortCommand) -ForegroundColor Yellow
        throw ("git 失败 (exit {0}): git {1}`n{2}" -f $code, ($ArgumentList -join ' '), ($output | Out-String).Trim())
    }
    return $output
}

# 同一天重复执行时，给备份分支追加 -2、-3 后缀，避免重名中断
function Resolve-BackupName {
    param([string]$Base)
    $candidate = $Base
    $index = 2
    while (Test-Git @('show-ref','--verify','--quiet',"refs/heads/$candidate")) {
        $candidate = "$Base-$index"
        $index++
    }
    return $candidate
}

# 试合并预估把目标提交并入当前分支时的冲突（不改工作区与索引）；依赖 git merge-tree --write-tree（git 2.38+）
# 注意：会在对象库写入临时树对象；rebase 模式逐个重放本地提交，实际冲突可能多于该预检，结果仅供参考
function Get-MergePreview {
    param([string]$BranchName, [string]$Target)
    $ErrorActionPreference = 'Continue'
    $output = @(& git merge-tree --write-tree --name-only --no-messages $BranchName $Target 2>$null)
    $code = $LASTEXITCODE
    if ($code -eq 0) { return @{ Supported = $true; Clean = $true; Files = @() } }
    if ($code -ne 1) { return @{ Supported = $false; Clean = $false; Files = @() } }
    # 输出第一行是合并结果树 ID，其后每行一个冲突路径；过滤个别旧版本仍混入的提示行
    $files = @($output | Select-Object -Skip 1 | Where-Object { $_ -and $_.Trim() -and $_ -notmatch '^(Auto-merging|CONFLICT|warning:|hint:|error:)' })
    return @{ Supported = $true; Clean = $false; Files = $files }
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

    if ($Tag -and $TrackBranch) {
        throw '-Tag 与 -TrackBranch 互斥：-TrackBranch 完全忽略标签，不要同时给出'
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
                # -clike 保持大小写敏感，避免通配误放行大小写不同的路径
                -not ($allowed | Where-Object { $changedPath -clike $_ })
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
    $backupName = Resolve-BackupName "backup/master-pre-sync-$syncLabel-$stamp"
    $pendingLabel = if ($Merge) { '本地待合并' } else { '本地待重放' }

    Write-Step '同步计划'
    Write-Host ("    目标提交   : {0}" -f $target)
    Write-Host ("    {0} : {1} 个提交" -f $pendingLabel, $replayCount)
    Write-Host ("    推送前 HEAD: {0}" -f $oldHead)
    Write-Host ("    备份分支   : {0}" -f $backupName)

    $status = Invoke-Git @('status','--porcelain','--untracked-files=no')
    if ($status -and $status.Count -gt 0) { throw "工作区有未提交改动，先提交或 stash：`n$($status -join "`n")" }

    # 普通推送（merge 模式）要求本地不落后于 origin，否则推送必被拒
    if ($Push -and $Merge) {
        $originHead = Invoke-Git @('rev-parse','--verify',"refs/remotes/origin/$Branch") -AllowFail
        if ($originHead) {
            $behind = [int](@(Invoke-Git @('rev-list','--count',"HEAD..origin/$Branch"))[0])
            if ($behind -gt 0) {
                throw ("origin/{0} 有 {1} 个本地没有的提交，普通推送会被拒。先 git pull --rebase origin {0}，或改用 -Merge 之外的重写流程。" -f $Branch, $behind)
            }
        }
    }

    Write-Step '合并冲突预检（试合并，不改工作区）'
    $preview = Get-MergePreview -BranchName $Branch -Target $target
    if (-not $preview.Supported) {
        Write-Host '    冲突预检不可用（需要 git 2.38+ 的 merge-tree --write-tree，或试合并失败），跳过' -ForegroundColor DarkYellow
    }
    elseif ($preview.Clean) {
        Write-Host '    预计无冲突' -ForegroundColor Green
    }
    else {
        Write-Host ("    预计冲突 {0} 个文件：" -f $preview.Files.Count) -ForegroundColor Yellow
        foreach ($f in ($preview.Files | Select-Object -First 10)) { Write-Host ("      {0}" -f $f) -ForegroundColor Yellow }
        if ($preview.Files.Count -gt 10) { Write-Host ("      … 其余 {0} 个" -f ($preview.Files.Count - 10)) -ForegroundColor Yellow }
    }
    if (-not $Merge) {
        Write-Host '    注：rebase 模式逐个重放本地提交，实际冲突可能多于该预检' -ForegroundColor DarkGray
    }

    if (-not $Execute) {
        Write-Plan "git branch $backupName $oldHead"
        if ($Merge) { Write-Plan "git merge --no-ff --no-edit $target" }
        else { Write-Plan "git rebase $target" }
        Write-Plan "git branch -f upstream $target"
        Write-Plan 'python tool/check_fork_invariants.py'
        Write-Plan 'python tool/check_translation.py'
        Write-Plan 'python tool/check_version.py'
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

    try {
        if ($Merge) {
            Write-Step "merge $target（--no-ff）"
            Invoke-GitSync @('merge','--no-ff','--no-edit',$target) 'git merge --abort' | Out-Null
            $newHead = @(Invoke-Git @('rev-parse',$Branch))[0]
            if ($newHead -eq $oldHead) {
                Write-Host '    注意：merge 后 HEAD 未变化，目标可能已经包含在本地提交里' -ForegroundColor Yellow
            }
        }
        else {
            Write-Step "rebase 到 $target"
            Invoke-GitSync @('rebase',$target) 'git rebase --abort' | Out-Null
            $newHead = @(Invoke-Git @('rev-parse',$Branch))[0]
            if ($newHead -eq $oldHead -and $replayCount -gt 0) {
                Write-Host '    注意：rebase 后 HEAD 未变化，确认目标是否已经包含本地提交' -ForegroundColor Yellow
            }
        }
    }
    catch {
        Write-Host ("    同步前的 HEAD 已保存在 {0}（{1}）" -f $backupName, $oldHead.Substring(0,8)) -ForegroundColor Yellow
        throw
    }

    Write-Step "更新 upstream 引用到 $target"
    Invoke-Git @('branch','-f','upstream',$target) | Out-Null

    if (-not $SkipVerify) {
        # 外部工具可能向 stderr 输出提示；PowerShell 5.1 在 EAP=Stop 下会把它当成终止错误
        $previousEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            Write-Step 'fork 不变量、翻译与版本校验'
            $python = Get-Command python -ErrorAction SilentlyContinue
            if (-not $python) { $python = Get-Command python3 -ErrorAction SilentlyContinue }
            if (-not $python) { throw '找不到 python，无法执行 fork 校验' }
            foreach ($check in @('tool/check_fork_invariants.py','tool/check_translation.py','tool/check_version.py')) {
                if (-not (Test-Path -LiteralPath $check)) { throw "缺少 fork 校验脚本：$check" }
                & $python.Source $check
                if ($LASTEXITCODE -ne 0) { throw "fork 校验失败：$check，先修问题再推送" }
            }

            Write-Step 'flutter analyze --no-pub'
            $flutterVersion = @(& flutter --version 2>$null | Select-Object -First 1)
            if ($flutterVersion.Count -gt 0 -and $flutterVersion[0]) {
                Write-Host ("    {0}" -f $flutterVersion[0])
            }
            & flutter analyze --no-pub
            if ($LASTEXITCODE -ne 0) { throw 'flutter analyze 失败，先修问题再推送' }
        }
        finally {
            $ErrorActionPreference = $previousEap
        }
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
