# Venera Prime — 上下文快照

> 更新时间：2026-12-28 · 基于仓库 master 现状（Venera Prime 2.9.1+291，上游基线 `v2.8.7` / `7abb4ae`；已通过 merge 合入 `up/master` `6f95150` 的 5 个 `[2.8.8]`/AltStore 提交）
> 前一版快照：2026-12-20（2.9.1 / 上游 v2.8.5 时代）。本版随上游 v2.8.7 与后续 `[2.8.8]` 提交并入、CI `Quality` 门禁、lint 开启、favorites 模块化与 doc 归档更新。

## 技术栈表

| 类别 | 技术 | 关键证据 |
|---|---|---|
| 语言 / SDK | Dart `>=3.8.0 <4.0.0`，Flutter `3.41.4`（FVM 固定），版本 `2.9.1+291` | `pubspec.yaml`、`.fvmrc` |
| 应用形态 | 跨平台漫画客户端：Android / iOS / Windows / macOS / Linux / Debian | `android/`、`ios/`、`windows/`、`macos/`、`linux/`、`debian/` |
| UI | Flutter Material；`dynamic_color`、`flex_seed_scheme`、自建组件库 | `lib/main.dart`、`lib/components/` |
| 状态管理 | 无第三方状态库；全局单例 + `ChangeNotifier` + `ListenableBuilder` | `lib/foundation/app.dart`、`appdata.dart` |
| 脚本引擎 | `flutter_qjs`（QuickJS 分支，固定提交 `8feae95`），启动注入 `assets/init.js` | `lib/foundation/js_engine.dart` |
| HTTP | `dio ^5.9.2` 为主，本地 vendored `rhttp` 作为原生客户端适配器（含连接/发送/接收空闲超时与取消处理）；`webdav_client`（带超时） | `lib/network/app_dio.dart`、`packages/rhttp/` |
| 本地存储 | `sqlite3` 多库分离 + JSON 文件（`appdata.json`、`implicitData.json`）；搜索历史新版条目含来源/筛选/页码 | `lib/foundation/*.dart`、`search_history.dart` |
| Android SAF | 自研 `flutter_saf` 子包（path 依赖）：Kotlin 插件 + C++ `pathwrapper.cpp` + Dart `AndroidFile/AndroidDirectory`，descriptor 经 `SAFTaskWorker` 串行化、`Finalizer` 释放 | `packages/flutter_saf/` |
| 压缩 / 文档 | `archive`、`zip_flutter`、本地 vendored `flutter_7zip`（固定上游提交 `b333447` 并加边界校验）；CBZ / EPUB / PDF 解析；解压有 canonicalize 目标、符号链接拒绝、大小/条目上限、流式 CRC 与原生写出边界防护；导出备份可选包含应用管理的下载漫画 | `lib/utils/cbz.dart`、`epub.dart`、`archive_security.dart`、`download_backup.dart`、`packages/flutter_7zip/` |
| 图片 | `photo_view`、自定义 `ImageProvider` 链；AVIF 由 `avif_native` FFI 解码，超长图解码有尺寸上限 | `lib/foundation/image_provider/`、`packages/avif_native/` |
| 安全 / 平台 | `crypto`、`pointycastle`、`local_auth`、`flutter_saf`；iOS/macOS 接管目录保存 security-scoped bookmark | `pubspec.yaml`、`macos/Runner/AppDelegate.swift` |
| 测试 | `flutter_test` 单元/组件测试 `test/` 143 个 Dart 文件（含 `test/support/` 12 个）+ `test/native/saf_file_io_test.cpp`；设备集成测试 `integration_test/` 22 个文件 | `test/`、`integration_test/` |
| CI / 发布 | GitHub Actions 六平台矩阵、版本校验、Release、AltStore 更新；手动触发的 `dispatch-release.yml`；actions 统一为 Node.js 24 运行时版本（`checkout@v7`、`upload-artifact@v7`、`download-artifact@v8`、`setup-python@v7`、`setup-java@v6`、`action-gh-release@v3`；`subosito/flutter-action@v2` 为 composite action） | `.github/workflows/main.yml`、`dispatch-release.yml`、`tool/` |

## 架构描述（3 句）

1. 这是一个本地优先的 Flutter 漫画客户端：`MaterialApp` 只挂载 `MainPage`，通过 `App` 持有的 root/main 双 Navigator 和 `context.to()` 扩展做栈式导航，`pages/` 负责界面、`components/` 提供通用控件、`foundation/` 承载领域逻辑与持久化。
2. 核心是「JS 漫画源运行时」：`ComicSourceParser` 把用户提供的 JS 源解析为 `ComicSource` 与 Dart 闭包，闭包经 `JsEngine.runCode` 调用 QuickJS 中的 `ComicSource.sources.<key>`，JS 再用 `sendMessage` 回调 Dart 实现的 `_http` / `html` / `cookie` / `convert` 等原生能力，结果映射为 `Comic`、`ComicDetails` 模型；漫画源管理支持批量勾选检测（`source_check.dart`）。
3. 所有外部操作统一返回 `Res<T>` 并写 `Log`；设置与搜索历史落 JSON（新版历史含来源/筛选/页码，可与旧版关键词模式切换），历史、收藏、本地库（含虚拟分类 `local_library.dart`）、稍后再读、阅读统计各自独立 SQLite；本地库支持接管旧目录、空目录复制迁移与重复副本处理；网络默认走 Dio（可切换 rhttp / dart:io，带分阶段超时），失败时回退并以用户可读文案呈现；Android 上 SAF 路径经 `IOOverrides` 映射为 `flutter_saf` 的 `AndroidFile`。

## 关键文件地图

| 路径 | 用途 |
|---|---|
| `pubspec.yaml` | Flutter 依赖、资源清单、Linux/Debian 打包元数据；`flutter_saf`、`rhttp`、`flutter_7zip` 为本地 path 依赖 |
| `lib/main.dart` | 进程入口：`--headless` 分流、初始化、`MaterialApp`、主题、鉴权、启动期项目提示与后台任务 Overlay |
| `lib/init.dart` | 启动编排：核心存储、CookieJar、数据库组件、JS 运行时、漫画源、更新检查 |
| `lib/headless.dart` | 无界面模式入口（后台任务/同步场景） |
| `lib/foundation/app.dart` | 全局单例 `App`：数据路径、双 Navigator Key、各 Manager 实例、运行时版本号 |
| `lib/foundation/appdata.dart` | `settings`/`searchHistory` 的 JSON 持久化、sanitize、同步字段过滤、搜索进度 flush |
| `lib/foundation/search_history.dart` | 搜索历史条目模型：关键词/源/筛选/页码/schema，新版与旧版关键词模式并存 |
| `lib/foundation/context.dart` | `context.to()` / `pop()` / `toReplacement()` 导航扩展 |
| `lib/foundation/res.dart` | `Res<T>` 统一结果类型（`error` / `data` / `subData`） |
| `lib/foundation/comic_source/comic_source.dart` | `ComicSourceManager`：源装载、排序、更新状态与通知 |
| `lib/foundation/comic_source/parser.dart` | 解析 JS 源，生成 search / loadInfo / favorites 等 Dart 闭包；拆为 `parser_metadata.dart`（账号/探索/分类/搜索）、`parser_favorites.dart`（漫画加载与收藏夹）、`parser_callbacks.dart`（评论/设置/归档等回调）三个扩展 part |
| `lib/foundation/comic_source/models.dart` | `Comic`、`ComicDetails`、`Comment` 等模型与 JSON 映射 |
| `lib/foundation/js_engine.dart` | QuickJS 单例与 JS↔Dart 消息桥（http / html / cookie / crypto / UI） |
| `lib/network/app_dio.dart` | `AppDio`（Dio + rhttp 适配）、连接/发送/接收空闲超时、敏感信息脱敏日志、HTTP 错误文案 |
| `lib/foundation/history.dart` | 历史 SQLite（`history.db`）建表、迁移、查询与写入 |
| `lib/foundation/favorites.dart` | 本地收藏 SQLite 入口库（`local_favorite.db`，按文件夹动态建表）；拆分为 `lib/foundation/favorites/` 下 6 个 part 模块（模型、管理器核心、收藏夹、漫画操作、更新追踪、导入导出） |
| `lib/pages/favorites/` | 收藏页：`FavoritesPage` 与 overview、side_bar、local/network 页面及 `favorite_actions.dart` 为独立 library，共享 `favorites_shared.dart`（`FavoritesPageController` 接口与 `FavoritesPageScope` 解耦） |
| `lib/foundation/local.dart` | 本地漫画与下载管理入口库（本地库 SQLite）、存储路径迁移/原地接管、重复副本模型、metadata 回填；拆分为 `lib/foundation/local/` 下 7 个 part（模型、核心管理器、存储位置、数据库、扫描、下载队列、删除） |
| `lib/network/download.dart` | 下载任务入口库；拆分为 `lib/network/download/` 下 11 个 part（failure、task、images task 主体与 staging/planning/lifecycle/resume 辅助、archive、wrapper、retry、传输速率） |
| `lib/foundation/local_library.dart` | 本地库虚拟分类（`local_folders` / `local_placement` 表）：分类不移动实际文件 |
| `lib/foundation/chapter_trim.dart` | 按漫画（source + comic key）记录首尾跳过页数，`apply()` 计算可见页与偏移，供阅读器使用 |
| `lib/foundation/read_later.dart` / `reading_statistics.dart` | 稍后再读 / 阅读统计 SQLite |
| `lib/utils/data_sync.dart` | WebDAV 与备份导入导出、跨设备同步（按修订号选备份、超时与批处理触发） |
| `lib/utils/download_backup.dart` | 导出备份时打包应用管理的下载漫画（`downloads/` 单独计数、解压后释放条目） |
| `lib/pages/main_page.dart` | 主界面：Home / Favorites / Explore / Categories 四页与侧栏动作 |
| `lib/pages/home_page.dart` | 首页入口库；拆为 `lib/pages/home/` 下 5 个 part（首页与随机动作/搜索、稍后再读与阅读统计、同步与历史、本地/导入/源组件、图片收藏与图表） |
| `lib/pages/search_page.dart` | 搜索入口与新旧搜索记录切换，跳转 `SearchResultPage` 或聚合搜索 |
| `lib/pages/aggregated_search_page.dart` | 聚合搜索：`aggregateSelection()` 合并已启用源与用户保存的自选源 |
| `lib/pages/search_result_page.dart` | 搜索分页列表，绑定 `source.searchPageData.loadPage/loadNext`，退出时同步进度 |
| `lib/components/search_results_list.dart` | 搜索专用分页列表组件：页码恢复、游标源逐页补齐、页间分隔与页码标注 |
| `lib/utils/search_options.dart` | 搜索选项 schema 快照与白名单校验（选项变更回退第 1 页） |
| `lib/components/comic.dart` | 漫画卡片/网格/列表通用组件与共享辅助函数；组件拆为 `lib/components/comic/` 下 4 个 part（comic_tile、comic_list、comic_rating、simple_comic_tile） |
| `lib/pages/comic_details_page/comic_page.dart` | 详情页：`loadComicInfo`、章节、收藏、评论、进入阅读器；`comic_page_widgets.dart` 为同库 part（动作按钮、选章下载、加载占位） |
| `lib/pages/comic_details_page/actions.dart` | 详情页动作入口（收藏/下载/进入阅读器等）；选章下载弹窗由 `comic_page_widgets.dart` 的 `SelectDownloadChapter` 提供（含长按拖选与边缘自动滚动） |
| `lib/pages/reader/reader.dart` | 阅读器入口库：分页、预载、节流写回历史；核心 `Reader`/`_ReaderState` 在 `reader_state.dart` part，`scaffold*.dart` 分拆顶栏/底栏/控制与小组件，`images*.dart` 分拆图库/连续/滑动进度，共享常量与图片辅助在 `images_helpers.dart`，瀑布流/手势/章节/评论等仍为同库 part |
| `lib/pages/reader/waterfall.dart` | 瀑布流跨章节连续阅读（`_WaterfallMode`，`part of reader.dart`） |
| `lib/utils/reader_spread_geometry.dart` | 双页排版几何：宽图判定、统一页高、封面/尾页空位预留 |
| `lib/utils/reader_page_layout.dart` | 阅读页排版（单页/双页/连续，配对与聚焦） |
| `lib/utils/chapter_title_sort.dart` | 章节名混合排序：中英文前缀、中文/全角数字、小数话号统一比较 |
| `lib/pages/local_comics_page.dart` | 本地漫画列表：作者/语言/章节数/页数信息行、体积/来源页脚、虚拟分类、批量操作、多选；`local_comics_page_actions.dart` 与 `local_comics_actions.dart` 为同库 part |
| `lib/pages/local_restore_conflicts_page.dart` | 接管/迁移后列出新旧根同名目录（重复副本），可删除或改名为 `原名 (old copy)` |
| `lib/pages/comic_source_page.dart` | 漫画源管理页入口库；页面主体、管理页、源库目录、编辑文件、更新检查、登录页等拆分为 `lib/pages/comic_source_page/` 下 8 个 part，`source_check.dart` 为同库 part |
| `lib/pages/source_check.dart` | 单个与批量漫画源检测对话框（样例章节与图片，可中途停止，`part of comic_source_page.dart`） |
| `lib/pages/settings/settings_page.dart` | 设置页入口库；`app.dart` 保留 `AppSettings`，WebDAV QR、日志页、WebDAV 设置与搜索索引拆为 `webdav_qr.dart`、`logs_page.dart`、`webdav_setting.dart`、`settings_search_index.dart` 等 part |
| `lib/pages/favorites/local_favorites_page.dart` | 本地收藏页；重排、更新页数、筛选对话框拆为同库 part `local_favorites_dialogs.dart` |
| `lib/pages/history_page.dart` | 历史记录列表：多选后批量下载（先经历史与本地收藏夹去重） |
| `lib/pages/project_notice.dart` | 首次确认的项目说明（`ProjectNoticeReceipt` 独立存储，不入 appdata/备份） |
| `lib/foundation/comic_type.dart` | `ComicType`（local / 网络源 key），参与模型身份判定 |
| `packages/avif_native/` | AVIF 解码 FFI 子包（C shim、Android `.so`、CMake 构建） |
| `packages/flutter_saf/` | Android SAF 存储访问子包：Kotlin `FlutterSafPlugin` + C++ `pathwrapper.cpp` + Dart `AndroidFile/AndroidDirectory`（stat、字节与文本 IO、真实文档 ID） |
| `packages/flutter_7zip/` | 从上游固定提交 vendored 的 7z FFI 插件；本地补丁校验解码块边界与文件写入结果 |
| `tool/sync-upstream.ps1` | 上游同步：默认 dry-run（含 `git merge-tree --write-tree` 不改工作区的冲突预检），`-Execute` 备份分支 + rebase/merge + 移动 `upstream` + fork/翻译/版本校验 + analyze；`-TrackBranch -Merge` 用于上游历史重写；`-Push` 才推送远端 |
| `tool/test_sync_upstream.ps1` | `sync-upstream.ps1` 回归脚本：临时仓库验证冲突预检、冲突诊断、clean 推送成功、fork 校验失败阻断与校验成功路径（stub python/flutter 写 stderr），pwsh 7 与 5.1 均可运行 |
| `tool/test.ps1` | Windows 本地测试封装：默认 `flutter build windows --debug` 并注入原生库 `PATH`，支持 `-NoBuild`、`-Native`（`PRIME_NATIVE_ZIP_TEST=1`）与透传 `flutter test` 参数 |
| `tool/release.ps1` | 发布助手：默认 dry-run，`-Execute` 提交版本文件、打 `mX.Y.Z` 标签、推送并调度 `dispatch-release.yml` |
| `tool/check_version.py` / `check_release_identity.py` | 版本（含 `m` 前缀）与提交身份校验 |
| `tool/check_fork_invariants.py` / `check_translation.py` | fork 不变量门禁（关键脚本/文档、lint 设置、`Quality` job 步骤）与翻译键覆盖检查 |
| `.github/workflows/main.yml` | 六平台构建、版本校验、发布与 AltStore 更新 |
| `.github/workflows/dispatch-release.yml` | 手动触发（workflow_dispatch）的发布流程 |
| `doc/release-policy.md` | 发布流程与版本约束（`AGENTS.md` 强制先读） |
| `doc/release-2.9.1.md` | 上一版本（m2.9.1）发布说明，发布时基线 `v2.8.5` / `d119763`；当前 master 已合入 `v2.8.7` 与后续 `[2.8.8]` 提交，下一版本发布说明待建 |
| `doc/archive/CODE_REVIEW-2026-11-23-merge-upstream.md` | 2.8.1 合并的两轴评审记录（历史） |

## 5 条最关键编码约定

1. **命名与文件组织**：文件 `snake_case`、类 `PascalCase`、全局单例小写（`App`、`appdata`）；大模块用 `part` / `part of` 拆分（`comic_source.dart` 拆出 models/parser/types 等，`reader.dart` 拆出 waterfall 等）。UI 文案一律 `"Text".tl` 或 `"… @x".tlParams({...})`，新增文案同步 `assets/translation.json`。
2. **错误处理**：跨层返回 `Res<T>`（`Res.error(...)`），不以异常穿透 UI；底层 `try/catch` 后调用 `Log.error("Tag", message, "$e\n$s")`；可重试初始化统一用 `Init` mixin 的 `ensureInit()`；数据库损坏时先重命名为 `.corrupt.<timestamp>` 再重建。
3. **导航**：不使用命名路由；页面通过构造函数接收参数，统一 `context.to(() => Page())`、`App.rootContext.to()`、`toReplacement()`；全局只维护 root/main 两个 `NavigatorState` Key。
4. **状态与持久化**：单例 + `ChangeNotifier` + `ListenableBuilder`，不引入第三方状态管理；设置存 JSON（写前 sanitize、`atomicWriteString` 原子落盘），业务数据各自独立 SQLite 文件，原生 sqlite 句柄不跨 isolate 共享。新增 SQLite 列走增量迁移（如本地库 `language` / `page_count`），旧数据首开时回填。
5. **测试与提交**：单元/组件测试放 `test/<feature>_test.dart`（143 个 Dart 文件），设备级流程放 `integration_test/`（22 个文件），临时目录统一用 `test/support/temp_cleanup.dart` 的 `deleteTempDir`；提交信息为英文祈使句，发布相关改动必须先读 `doc/release-policy.md`，不得擅自升版或改动既有 Release。PowerShell 脚本（`tool/*.ps1`）需同时兼容 5.1 与 7，默认 dry-run、显式 `-Execute` 才执行。

## 已知风险指针（2026-12-28 复核）

- **上游同步现状**：本地 `master` 已并入 `v2.8.7`（`7abb4ae`，合并提交 `4b26b44`），并已合入 `up/master` `6f95150` 的 5 个 `[2.8.8]`/AltStore 提交；本地 `upstream` 分支与 `up/master` 对齐。后续同步前先 `git fetch` 检查上游是否有新提交。
- **同步方式**：以后同步上游统一用 `tool/sync-upstream.ps1 -TrackBranch -Merge -Execute -Push`（`-Execute` 只完成本地同步与校验，`-Push` 才推送远端；默认 rebase 模式对上千个本地提交不现实）；dry-run 会用 `git merge-tree --write-tree` 做不改工作区的冲突预检（会在对象库写入临时树对象，不影响索引与工作区）。同步后默认依次执行 `tool/check_fork_invariants.py`、`tool/check_translation.py`、`tool/check_version.py` 与 `flutter analyze`（`-SkipVerify` 可跳过）。上游若再次重写历史，先看 `git merge-base master up/master` 是否回退，冲突失控时改为把 fork 差异整理成小补丁栈重放到新历史上。
- **历史形态**：因早期多次 rebase，master 相对 `up/master` 多出上千个提交（含等价重放提交，数量随每次提交增长），同步计划会显示「本地待重放 N 个提交」；这只是统计口径，实际以 merge-base 之后的 delta 为准。
- **旧分支清理**：原 4 个本地 `feat/*` 与 6 个远端旧分支已删除；`origin/CC_vibe_coding`、`origin/docs/agent-onboarding` 的提交已转存为 `archive/CC_vibe_coding`、`archive/docs-agent-onboarding` 标签后删分支。
- **验证边界**：Windows 全量 `tool/test.ps1 -Native` 在 2.9.1 + `v2.8.8` 提交合入后（2026-12-28）记录为 564 通过 / 4 跳过 / 0 失败（开启 `PRIME_NATIVE_ZIP_TEST=1`，前提是先 `flutter build windows --debug` 并把 `build/windows/x64/runner/Debug` 加入 `PATH`；跳过项为外部更新源配置、Windows symlink 权限与非 Linux 平台门控）；CI `Quality` job（windows-2025）已设置 `PRIME_NATIVE_ZIP_TEST=1`，强制执行 analyze、Windows debug 构建、全量 Flutter 测试（含原生 zip/rhttp 用例）和工具脚本检查。六平台发布构建、Android SAF 真机读写与迁移、iOS/macOS 书签重启恢复、覆盖升级安装及第三方真实源均未在本地验证，不得表述为通过。
- **签名材料位置**：`android/venera-release.jks`、`android/key.properties` 位于仓库目录内（已被 `.gitignore` 忽略、未入库），注意勿误提交或复制到别处。
- 历史问题与复核结论见 `doc/archive/CODE_REVIEW-2026-11-23-merge-upstream.md` 与各 `doc/archive/release-*.md`；上一版本发布说明在 `doc/release-2.9.1.md`。
