# TGPicToQQ 开发入口

项目面向 Windows（并已预留 macOS/Linux 凭据与桌面路径适配），采用 Dart Pub Workspace Monorepo 结构。Telegram 整包同步共用核心包 `packages/core`（`tgpictoqq_core`），导出预设、FFmpeg 转换与批量导出位于共享包 `packages/exporter`（`tgpictoqq_exporter`），命令行位于 `apps/cli`，桌面端 `apps/desktop` 使用 Flutter Material。

| 修改内容 | 实现入口 |
| --- | --- |
| 核心包公共导出 | [packages/core/lib/tgpictoqq_core.dart](packages/core/lib/tgpictoqq_core.dart) |
| 包链接、代理、并发同步、Token 校验、原文件落盘 | [packages/core/lib/src/sticker_downloader.dart](packages/core/lib/src/sticker_downloader.dart) |
| 包成员顺序、SHA-256 记录、失败状态和旧原件归档 | [packages/core/lib/src/local_pack.dart](packages/core/lib/src/local_pack.dart) |
| 跨平台本机 Bot Token 加密存储 | [packages/core/lib/src/bot_token_store.dart](packages/core/lib/src/bot_token_store.dart) |
| GitHub Releases 版本检查 | [packages/core/lib/src/update_checker.dart](packages/core/lib/src/update_checker.dart) |
| 共享导出包公共导出 | [packages/exporter/lib/tgpictoqq_exporter.dart](packages/exporter/lib/tgpictoqq_exporter.dart) |
| 贴纸读取、QQ 导出预设与取消令牌 | [packages/exporter/lib/src/models.dart](packages/exporter/lib/src/models.dart) |
| FFmpeg 查找、体积自适应压缩、白底合成与缩略图提取 | [packages/exporter/lib/src/ffmpeg.dart](packages/exporter/lib/src/ffmpeg.dart) |
| 并发批量导出与临时文件管理 | [packages/exporter/lib/src/batch_exporter.dart](packages/exporter/lib/src/batch_exporter.dart) |
| 命令行参数、多包下载、离线/自动导出、退出码 | [apps/cli/bin/tgpictoqq.dart](apps/cli/bin/tgpictoqq.dart) |
| 桌面端入口与主题/更新/偏好配置 | [apps/desktop/lib/main.dart](apps/desktop/lib/main.dart)、[apps/desktop/lib/app.dart](apps/desktop/lib/app.dart)、[apps/desktop/lib/services/app_settings.dart](apps/desktop/lib/services/app_settings.dart) |
| 下载表单、多包队列、代理测试、本地包库与目录选择 | [apps/desktop/lib/screens/download_screen.dart](apps/desktop/lib/screens/download_screen.dart)、[apps/desktop/lib/widgets/folder_picker.dart](apps/desktop/lib/widgets/folder_picker.dart) |
| 本地贴纸包浏览、缩略图预览、剪贴板复制与导出控制 | [apps/desktop/lib/screens/pack_screen.dart](apps/desktop/lib/screens/pack_screen.dart) |
| 桌面端静态 PNG / 剪贴板准备与批量导出桥接 | [apps/desktop/lib/services/sticker_pack.dart](apps/desktop/lib/services/sticker_pack.dart) |
| TGS Lottie 渲染、缩略图/预览缓存与编码 | [apps/desktop/lib/services/animation.dart](apps/desktop/lib/services/animation.dart) |
| 统一测试、构建与媒体准备脚本 | [tool/test.ps1](tool/test.ps1)、[tool/build-desktop.ps1](tool/build-desktop.ps1)、[tool/build-cli.ps1](tool/build-cli.ps1)、[tool/prepare-media.ps1](tool/prepare-media.ps1) |

## 开发约定

- 根目录 [pubspec.yaml](pubspec.yaml) 与 [pubspec.lock](pubspec.lock) 统一管理 `packages/core`、`packages/exporter`、`apps/cli`、`apps/desktop` 四个 Workspace 成员的依赖。
- 核心、共享导出包与命令行仅依赖纯 Dart SDK；桌面端通过 Workspace 依赖 `tgpictoqq_core` 与 `tgpictoqq_exporter`，用户界面由 Flutter Material 控件实现。
- 下载保留 Telegram 原文件。导出写到包内单独的批次目录。已有下载目录可以直接打开。
- Bot Token 由用户在本机提供。测试使用固定的虚构 Token 和回环 HTTP 服务，错误信息、日志和测试夹具都应避免包含真实凭据。
- 工具优先使用项目的 `.tools`，Pub 缓存位于 `.dart_tool/pub-cache`。新增依赖遵循项目级安装或用户指定的 Scoop、npm 方式。

在仓库根目录运行 `.\tool\test.ps1` 验证依赖锁、静态分析、核心/导出/CLI 测试以及桌面端测试（动画与导出测试需要项目内的 FFmpeg）。构建与发布步骤见 [README](README.md)。
