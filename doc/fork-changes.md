# Fork 改动与上游同步说明

本仓库是 `venera-app/venera-prime` 的独立 fork（`libai4hao/venera-prime`），在保留上游功能的基础上维护本地改动。同步上游统一使用 `tool/sync-upstream.ps1`，不要把本文件当成完整 diff；具体改动以 git 历史为准。

## 需要长期保留的 fork 不变量

- **发布身份**：发布工作流只接受 GitHub Actions bot 或显式个人触发 opt-in；发布提交作者/提交者需为匿名身份或 `github-actions[bot]`（`tool/check_release_identity.py`、`tool/test_release_identity.py`）。
- **版本与标签**：`pubspec.yaml`、`lib/foundation/app.dart`、`doc/release-<version>.md` 版本一致；fork 发布标签使用 `m` 前缀（`tool/check_version.py`）。
- **AltStore**：`alt_store.json` 由本 fork 的发布更新，bundle id 为 `com.github.wgh136.venera.prime`（`update_alt_store.py`、`tool/test_alt_store.py`）。
- **本地库存储路径**：
  - 空目录：复制、校验文件数/字节数后再切换并清理旧目录，失败回滚。
  - 非空目录：非 SAF 走原地接管并展示重复副本冲突页；SAF 目录提供复制到独立子目录的回退。
  - 拒绝新路径位于旧路径内或包含旧路径。
- **本地库元信息**：`language` / `page_count` 回填复用上游单遍扫描结果；统计章节页数时保持“排除 `cover.*`”口径。
- **下载与备份安全**：7z/zip 路径与大小边界、下载取消清理、WebDAV 自动上传防重复/冷却与远端较新保护、备份恢复期间拦截自动上传。
- **发布流水线**：CI Actions 使用 Node.js 24 运行时版本；push/PR 必须经过 `Quality` job（analyze、Windows Flutter 测试含 `PRIME_NATIVE_ZIP_TEST=1` 原生用例、工具脚本测试）后再进入构建；工作流顶层权限保持只读，发布与 AltStore 更新 job 单独按需授权。
- **静态检查与同步门禁**：`analysis_options.yaml` 保持 `use_build_context_synchronously: true`；`tool/check_fork_invariants.py` 固化关键 fork 文件（含 `tool/test.ps1`）、lint 设置和 `Quality` job 的必要步骤，`tool/sync-upstream.ps1 -Execute` 在推送前自动运行该脚本、`tool/check_translation.py` 和 `tool/check_version.py`（外部工具 stderr 在 PowerShell 5.1 下不再误判为终止错误）。

## 同步上游前检查

1. `pwsh -NoProfile -File tool/sync-upstream.ps1` 先 dry-run，记录预估冲突文件。
2. 冲突解决时优先对照本文件的不变量和最近一次合并提交。
3. 同步后至少本地执行：
   - `flutter analyze --no-pub`
   - Windows 全量 `tool/test.ps1 -Native`（等价于先 `flutter build windows --debug` 并把 `build/windows/x64/runner/Debug` 加入 `PATH`，再设 `PRIME_NATIVE_ZIP_TEST=1` 执行 `flutter test --no-pub`）
   - `python tool/check_fork_invariants.py`
   - `python tool/check_translation.py`
   - `python tool/check_version.py`
   - `python tool/test_release_identity.py`
   - `python tool/test_alt_store.py`
   - `pwsh -NoProfile -File tool/test_sync_upstream.ps1`
4. 推送后确认 GitHub Actions `Build ALL` 的 `Validate_Version` 和 `Quality` 均通过，且日志无 Node.js 20 弃用警告。

## 已知取舍

- 与上游同步使用 `merge --no-ff`，不重写 fork 历史；同步前 HEAD 会保存为 `backup/master-pre-sync-*` 分支。
- fork 对设置页、`lib/foundation/local.dart`、`lib/network/download.dart`、`lib/pages/comic_source_page.dart`、`lib/components/comic.dart`、`lib/pages/reader/reader.dart`、`lib/pages/settings/app.dart`、`lib/pages/home_page.dart`、`lib/pages/local_comics_page.dart`、`lib/pages/comic_details_page/comic_page.dart`、`lib/pages/favorites/local_favorites_page.dart`、`lib/foundation/comic_source/parser.dart` 等有较多改动；上述模块已按职责拆为同目录/同名子目录下的 part 或扩展模块（入口文件保留 imports 与 part 声明，或保留少量核心/共享代码；拆分不改行为），合并冲突时优先保留本文件列出的行为，再用测试兜底。
- 上游内部重构如果改变了本地库扫描/下载调度接口，优先适配上游结构，但保留上述外部可观察行为。
