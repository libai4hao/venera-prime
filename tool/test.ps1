<#
.SYNOPSIS
    运行 Flutter 测试：Windows 上自动构建 debug 原生库并注入 PATH。

.DESCRIPTION
    默认先执行 flutter build windows --debug --no-pub，再把
    build\windows\x64\runner\Debug 加到 PATH 前面，最后运行 flutter test。
    加 -NoBuild 可复用已有构建产物；加 -Native 会设置 PRIME_NATIVE_ZIP_TEST=1。
    其余参数原样透传给 flutter test。

.EXAMPLE
    .\tool\test.ps1 -Native
    全量测试并启用原生 zip/rhttp 用例。

.EXAMPLE
    .\tool\test.ps1 -NoBuild test/favorites_table_names_test.dart
    跳过构建，只跑指定的测试文件。

.NOTES
    需同时兼容 PowerShell 5.1 与 PowerShell 7。
#>
[CmdletBinding()]
param(
    [switch]$Native,
    [switch]$NoBuild,
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$FlutterTestArgs
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    $flutter = Get-Command flutter -ErrorAction SilentlyContinue
    if (-not $flutter) {
        throw '找不到 flutter，请先把 Flutter SDK 的 bin 目录加入 PATH'
    }

    $isWindowsHost = ([System.Environment]::OSVersion.Platform -eq 'Win32NT')
    if ($isWindowsHost) {
        if (-not $NoBuild) {
            & $flutter.Source build windows --debug --no-pub
            if ($LASTEXITCODE -ne 0) {
                throw ("flutter build windows --debug 失败（exit {0}）" -f $LASTEXITCODE)
            }
        }
        $debugDir = Join-Path $repoRoot 'build\windows\x64\runner\Debug'
        if (-not (Test-Path -LiteralPath $debugDir)) {
            throw "找不到 $debugDir，请先去掉 -NoBuild 执行一次构建"
        }
        $env:PATH = $debugDir + [System.IO.Path]::PathSeparator + $env:PATH
    }

    if ($Native) {
        $env:PRIME_NATIVE_ZIP_TEST = '1'
    }

    $testArgs = @('test', '--no-pub', '--reporter', 'compact')
    if ($FlutterTestArgs) {
        $testArgs += $FlutterTestArgs
    }
    & $flutter.Source @testArgs
    if ($LASTEXITCODE -ne 0) {
        throw ("flutter test 失败（exit {0}）" -f $LASTEXITCODE)
    }
}
finally {
    Pop-Location
}