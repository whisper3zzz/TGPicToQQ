# TGPicToQQ 开发入口

项目面向 Windows，采用 Dart Pub Workspace Monorepo 结构。Telegram 整包同步共用核心包 `packages/core`（`tgpictoqq_core`），命令行位于 `apps/cli`，桌面端 `apps/desktop` 使用 Flutter Material，静态 PNG 与动态 GIF 均在本机导出。

| 修改内容 | 实现入口 |
| --- | --- |
| 核心包公共导出 | [packages/core/lib/tgpictoqq_core.dart](packages/core/lib/tgpictoqq_core.dart) |
| 包链接、Telegram 请求、重试、取消、原文件落盘 | [packages/core/lib/src/sticker_downloader.dart](packages/core/lib/src/sticker_downloader.dart) |
| 包成员顺序、SHA-256 记录、失败状态和旧原件归档 | [packages/core/lib/src/local_pack.dart](packages/core/lib/src/local_pack.dart) |
| 两个入口共用的本机 Bot Token 加密存储 | [packages/core/lib/src/bot_token_store.dart](packages/core/lib/src/bot_token_store.dart) |
| 命令行参数、终端凭据、退出码 | [apps/cli/bin/tgpictoqq.dart](apps/cli/bin/tgpictoqq.dart) |
| 桌面端入口与主题配置 | [apps/desktop/lib/main.dart](apps/desktop/lib/main.dart)、[apps/desktop/lib/app.dart](apps/desktop/lib/app.dart) |
| 下载表单、进度与目录选择 | [apps/desktop/lib/screens/download_screen.dart](apps/desktop/lib/screens/download_screen.dart)、[apps/desktop/lib/widgets/folder_picker.dart](apps/desktop/lib/widgets/folder_picker.dart) |
| 本地贴纸包浏览和选择 | [apps/desktop/lib/screens/pack_screen.dart](apps/desktop/lib/screens/pack_screen.dart) |
| 本地文件枚举和 PNG 编码 | [apps/desktop/lib/services/sticker_pack.dart](apps/desktop/lib/services/sticker_pack.dart) |
| TGS 渲染、WebM 解码、循环 GIF 预览与编码 | [apps/desktop/lib/services/animation.dart](apps/desktop/lib/services/animation.dart) |
| 统一测试、构建与媒体准备脚本 | [tool/test.ps1](tool/test.ps1)、[tool/build-desktop.ps1](tool/build-desktop.ps1)、[tool/build-cli.ps1](tool/build-cli.ps1)、[tool/prepare-media.ps1](tool/prepare-media.ps1) |

## 开发约定

- 根目录 [pubspec.yaml](pubspec.yaml) 与 [pubspec.lock](pubspec.lock) 统一管理 `packages/core`、`apps/cli`、`apps/desktop` 三个 Workspace 成员的依赖。
- 核心与命令行仅依赖纯 Dart SDK；桌面端通过 Workspace 依赖 `tgpictoqq_core`，用户界面由 Flutter Material 控件实现。
- 下载保留 Telegram 原文件。导出写到包内单独的批次目录。已有下载目录可以直接打开。
- Bot Token 由用户在本机提供。测试使用固定的虚构 Token 和回环 HTTP 服务，错误信息、日志和测试夹具都应避免包含真实凭据。
- 工具优先使用项目的 `.tools`，Pub 缓存位于 `.dart_tool/pub-cache`。新增依赖遵循项目级安装或用户指定的 Scoop、npm 方式。

在仓库根目录运行 `.\tool\test.ps1` 验证依赖锁、静态分析、核心/CLI 测试以及桌面端测试（动画测试需要项目内的 FFmpeg）。构建与发布步骤见 [README](README.md)。
