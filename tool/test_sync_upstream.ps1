<#
.SYNOPSIS
    tool/sync-upstream.ps1 的回归检查：在临时 git 仓库中验证冲突预检与冲突诊断。

.DESCRIPTION
    全部操作在系统临时目录中的一次性仓库完成，结束后清理，不影响当前仓库。
    检出项：
    1. 本地与上游修改同一行时，dry-run 预检应列出冲突文件；
    2. 预检输出不应混入 Auto-merging / CONFLICT 等提示行；
    3. 同一场景下 -Execute 应报告冲突文件与 git merge --abort，并留下冲突状态；
    4. 双方修改不同文件时，预检应报告无冲突。

.NOTES
    需同时兼容 PowerShell 5.1 与 PowerShell 7；冲突预检依赖 git 2.38+ 的 merge-tree --write-tree。
#>
$ErrorActionPreference = 'Stop'

$syncScript = Join-Path $PSScriptRoot 'sync-upstream.ps1'
if (-not (Test-Path -LiteralPath $syncScript)) { throw "找不到 $syncScript" }

$psExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("sync-upstream-test-" + [guid]::NewGuid().ToString('N'))
$failures = New-Object 'System.Collections.Generic.List[string]'
$passed = 0

function Invoke-Git {
    param([string]$Dir, [string[]]$Args2)
    # git 会把提示/告警写到 stderr；在 PowerShell 5.1 下 2>&1 会被 $ErrorActionPreference=Stop 当成终止错误
    $ErrorActionPreference = 'Continue'
    $out = & git -C $Dir @Args2 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        throw ("git 失败 (exit {0}): git -C {1} {2}`n{3}" -f $code, $Dir, ($Args2 -join ' '), ($out | Out-String).Trim())
    }
}

function New-SyncFixture {
    param([string]$Name)
    $dir = Join-Path $tempRoot $Name
    $up = Join-Path $dir 'up.git'
    $local = Join-Path $dir 'repo'
    $other = Join-Path $dir 'other'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Invoke-Git $dir @('init', '-q', '--bare', '-b', 'master', $up)
    Invoke-Git $dir @('clone', '-q', $up, $local)
    Invoke-Git $dir @('clone', '-q', $up, $other)
    foreach ($r in @($local, $other)) {
        Invoke-Git $r @('config', 'user.name', 'test')
        Invoke-Git $r @('config', 'user.email', 'test@example.com')
        Invoke-Git $r @('config', 'commit.gpgsign', 'false')
        Invoke-Git $r @('config', 'core.autocrlf', 'false')
    }
    [System.IO.File]::WriteAllText((Join-Path $local 'a.txt'), "l1`nl2`nl3`n")
    Invoke-Git $local @('add', '-A')
    Invoke-Git $local @('commit', '-q', '-m', 'base')
    Invoke-Git $local @('push', '-q', 'origin', 'master')
    Invoke-Git $other @('pull', '-q', 'origin', 'master')
    New-Item -ItemType Directory -Path (Join-Path $local 'tool') -Force | Out-Null
    Copy-Item -LiteralPath $syncScript -Destination (Join-Path $local 'tool\sync-upstream.ps1')
    Invoke-Git $local @('remote', 'add', 'up', $up)
    return @{ Local = $local; Other = $other }
}

function Invoke-SyncScript {
    param([string]$Repo, [string[]]$Extra)
    $scriptPath = Join-Path $Repo 'tool\sync-upstream.ps1'
    $ErrorActionPreference = 'Continue'
    $output = & $psExe -NoProfile -ExecutionPolicy Bypass -File $scriptPath -TrackBranch -Merge @Extra 2>&1 | Out-String
    $code = $LASTEXITCODE
    return @{ Code = $code; Text = $output }
}

function Assert-Check {
    param([string]$Name, [bool]$Condition, [string]$Detail)
    if ($Condition) {
        $script:passed++
        Write-Host ("  [PASS] {0}" -f $Name)
    }
    else {
        $script:failures.Add(("{0}: {1}" -f $Name, $Detail))
        Write-Host ("  [FAIL] {0} - {1}" -f $Name, $Detail) -ForegroundColor Red
    }
}

try {
    New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

    Write-Host '== 场景 1：同一行冲突'
    $f = New-SyncFixture 'conflict'
    [System.IO.File]::WriteAllText((Join-Path $f.Other 'a.txt'), "l1`nUPSTREAM`nl3`n")
    Invoke-Git $f.Other @('commit', '-q', '-a', '-m', 'upstream')
    Invoke-Git $f.Other @('push', '-q', 'origin', 'master')
    [System.IO.File]::WriteAllText((Join-Path $f.Local 'a.txt'), "l1`nFORK`nl3`n")
    Invoke-Git $f.Local @('commit', '-q', '-a', '-m', 'fork')
    Invoke-Git $f.Local @('fetch', '-q', 'up')

    $dry = Invoke-SyncScript $f.Local @()
    Assert-Check 'dry-run 退出码为 0' ($dry.Code -eq 0) ("exit=" + $dry.Code + "`n" + $dry.Text)
    Assert-Check 'dry-run 报告 1 个冲突文件' ($dry.Text -match '预计冲突 1 个文件') $dry.Text
    Assert-Check 'dry-run 列出 a.txt' ($dry.Text -match '(?m)^\s+a\.txt\s*$') $dry.Text
    Assert-Check 'dry-run 未混入 Auto-merging/CONFLICT 提示行' (-not ($dry.Text -match 'Auto-merging|CONFLICT \(')) $dry.Text

    $exec = Invoke-SyncScript $f.Local @('-Execute', '-SkipVerify')
    Assert-Check '-Execute 冲突时返回非 0' ($exec.Code -ne 0) ("exit=" + $exec.Code)
    Assert-Check '-Execute 打印冲突文件' ($exec.Text -match '冲突文件：a\.txt') $exec.Text
    Assert-Check '-Execute 给出放弃命令' ($exec.Text -match 'git merge --abort') $exec.Text
    $unmerged = (& git -C $f.Local diff --name-only --diff-filter=U 2>$null | Out-String).Trim()
    Assert-Check '-Execute 后仓库停在冲突状态' ($unmerged -eq 'a.txt') $unmerged
    Invoke-Git $f.Local @('merge', '--abort')

    Write-Host '== 场景 2：双方修改不同文件'
    $f2 = New-SyncFixture 'clean'
    [System.IO.File]::WriteAllText((Join-Path $f2.Local 'a.txt'), "l1`nFORK`nl3`n")
    Invoke-Git $f2.Local @('commit', '-q', '-a', '-m', 'fork')
    [System.IO.File]::WriteAllText((Join-Path $f2.Other 'b.txt'), "upstream`n")
    Invoke-Git $f2.Other @('add', '-A')
    Invoke-Git $f2.Other @('commit', '-q', '-m', 'upstream')
    Invoke-Git $f2.Other @('push', '-q', 'origin', 'master')
    Invoke-Git $f2.Local @('fetch', '-q', 'up')

    $dry2 = Invoke-SyncScript $f2.Local @()
    Assert-Check 'clean dry-run 退出码为 0' ($dry2.Code -eq 0) ("exit=" + $dry2.Code + "`n" + $dry2.Text)
    Assert-Check 'clean dry-run 报告无冲突' ($dry2.Text -match '预计无冲突') $dry2.Text
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
if ($failures.Count -gt 0) {
    Write-Host ("{0} 项通过，{1} 项失败：" -f $passed, $failures.Count) -ForegroundColor Red
    foreach ($item in $failures) { Write-Host ("  - " + $item) -ForegroundColor Red }
    exit 1
}
Write-Host ("全部 {0} 项通过" -f $passed) -ForegroundColor Green