# TGPicToQQ 开发入口

项目面向 Windows。Telegram 整包同步共用一个 Dart 核心，桌面交互使用 Flutter Material，静态 PNG 与动态 GIF 均在本机导出。

| 修改内容 | 实现入口 |
| --- | --- |
| 包链接、Telegram 请求、重试、取消、原文件落盘 | [lib/sticker_downloader.dart](lib/sticker_downloader.dart) |
| 包成员顺序、SHA-256 记录、失败状态和旧原件归档 | [lib/local_pack.dart](lib/local_pack.dart) |
| 命令行参数、终端凭据、退出码 | [bin/tgpictoqq.dart](bin/tgpictoqq.dart) |
| 两个入口共用的本机 Bot Token 加密存储 | [lib/bot_token_store.dart](lib/bot_token_store.dart) |
| 下载表单、进度、目录选择 | [windows_gui/lib/main.dart](windows_gui/lib/main.dart)、[folder_picker.dart](windows_gui/lib/src/folder_picker.dart) |
| 本地贴纸包浏览和选择 | [pack_screen.dart](windows_gui/lib/src/pack_screen.dart) |
| 本地文件枚举和 PNG 编码 | [sticker_pack.dart](windows_gui/lib/src/sticker_pack.dart) |
| TGS 渲染、WebM 解码、循环 GIF 预览与编码 | [animation.dart](windows_gui/lib/src/animation.dart) |

## 开发约定

- 核心可用独立 Dart SDK 运行。Flutter 包通过 `path: ..` 使用同一份下载逻辑，用户界面由 Flutter 控件实现。
- 下载保留 Telegram 原文件。导出写到包内单独的批次目录。已有下载目录可以直接打开。
- Bot Token 由用户在本机提供。测试使用固定的虚构 Token 和回环 HTTP 服务，错误信息、日志和测试夹具都应避免包含真实凭据。
- 工具优先使用项目的 `.tools`，Pub 缓存位于 `.dart_tool/pub-cache`。新增依赖遵循项目级安装或用户指定的 Scoop、npm 方式。

在项目根目录运行 `dart test` 验证下载核心和命令行。在 `windows_gui` 下运行 `flutter test` 验证 Flutter 界面和 PNG、GIF 导出。动画测试需要项目内的 FFmpeg。环境准备和发布步骤见 [README](README.md)。
