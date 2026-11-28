<img src="assets/tgpictoqq.png" width="72" height="72" alt="">

# TGPicToQQ

Windows 上的 Telegram 贴纸包下载器。输入贴纸包链接或短名，即可下载整包原件，在 Flutter 桌面端预览，并把静态贴纸导出为 PNG、动画导出为循环 GIF。

[下载 Windows x64 桌面便携包](https://github.com/whisper3zzz/TGPicToQQ/releases/latest/download/TGPicToQQ-Windows-x64.zip) · [下载命令行版](https://github.com/whisper3zzz/TGPicToQQ/releases/latest/download/TGPicToQQ.exe) · [版本与校验值](https://github.com/whisper3zzz/TGPicToQQ/releases)

## 项目结构

仓库采用 Dart Pub Workspace Monorepo 结构：

- `packages/core`（`tgpictoqq_core`）：纯 Dart 核心库，负责贴纸包解析、Telegram 下载与校验、本地清单同步以及 Windows DPAPI Token 存储。
- `apps/cli`（`tgpictoqq_cli`）：命令行入口与集成测试。
- `apps/desktop`（`tgpictoqq_desktop`）：基于 Flutter Material 的 Windows 桌面端（含界面、PNG/GIF 导出及 `windows/` 宿主 Runner）。
- `tool/`：媒体准备、全量测试与跨端打包脚本。

## Windows 图形界面（Flutter）

完整解压桌面便携包，双击其中的 `TGPicToQQ-GUI.exe`。粘贴贴纸包链接或短名，输入自己的 Telegram Bot Token，再点「下载整包」。首次使用可向 Telegram 的 [@BotFather](https://t.me/BotFather) 获取 Token。

输入 Token 后勾选「在此电脑记住 Bot Token」即可立即保存。下次启动会自动填入并以圆点显示。输入替换值后点「保存更改」，取消勾选即可清除本机记录。手动输入优先于环境变量 `TELEGRAM_BOT_TOKEN`。已设置环境变量时，留空会使用环境变量，其他情况下会使用已保存的 Token。

桌面版和命令行共用当前 Windows 账户的凭据。应用通过系统自带的 Windows PowerShell 调用 DPAPI，将密文写入 `%LOCALAPPDATA%\TGPicToQQ\bot-token.dpapi`。移动或升级程序后，同一账户仍可使用已保存的 Token。[微软关于账户加密范围的说明](https://learn.microsoft.com/en-us/dotnet/api/system.security.cryptography.dataprotectionscope)

默认保存到用户目录的 `Downloads\TGPicToQQ\<包名>`。点击「保存位置」右侧的文件夹图标，可在 Flutter 目录选择器中浏览，或直接输入路径。点击「下载整包」后，窗口会显示已处理张数、总张数和逐张记录。下载期间可点击「停止下载」，完成后可点击「打开文件夹」。

再次下载同一包时，程序按 Telegram 的贴纸 ID 对齐最新成员和顺序。通过 SHA-256 校验的原件会直接复用。文件一旦损坏，即使大小相同也会重新下载。旧版包首次同步时会重新下载原件，建立校验基准。移出包的原件和换序前的旧文件保存在包内的 `.tgpictoqq/retired/`。旧版按「序号_文件标识」命名的原件也会迁入这套管理流程。

一张或多张失败时可点「仅重试失败项」。重新启动后也能打开本地包，点「重试 N 张下载失败的贴纸」继续。重试会读取远端最新成员列表，只请求仍在包里的失败原件。整包更新、修复损坏或下载新增贴纸使用「下载整包」。

### 浏览贴纸与导出 PNG、GIF

下载完成后点「浏览贴纸」。也可以从首页点「打开本地贴纸包」，选择以前下载的包目录。浏览本地文件和导出都可以离线使用。

静态贴纸可用放大镜查看，TGS 和 WebM 可点播放图标循环预览。打开纯动画包后直接点「导出全部 GIF」，即可导出当前筛选下的全部动画。也可以点卡片选择部分贴纸再导出。混选时，静态图保存为 PNG，动画保存为循环 GIF。GIF 保留宽高比，最长边不超过 512 像素，最高 25 帧/秒。GIF 只支持完全透明或完全不透明的像素，包内保留原始 TGS 和 WebM。每次导出会生成独立子目录，可点「打开导出目录」查看。

便携包自带离线动画转换器。复制到其他 Windows x64 电脑时，请一起保留程序、`flutter_windows.dll`、`data` 和 `media` 两个目录。`media` 内附 FFmpeg 的上游许可证、构建信息和对应源码地址。[FFmpeg Windows 构建来源](https://www.gyan.dev/ffmpeg/builds/)

## Windows 命令行

在命令行版所在目录打开 PowerShell，运行下载器，然后按提示粘贴贴纸包链接。命令行优先使用环境变量，其次使用本机保存的 Token。两者都为空时，会提示隐藏输入，仅用于本次下载。

```powershell
.\TGPicToQQ.exe
```

需要保存或更换 Token 时运行以下命令，然后在终端隐藏输入。如果设置了 `TELEGRAM_BOT_TOKEN`，该命令会保存环境变量中的值。需要清除记录时单独运行 `.\TGPicToQQ.exe --forget-token`。

```powershell
.\TGPicToQQ.exe --save-token
```

也可以直接传入包名和输出目录。下面的命令会把对应包保存到 `D:\Stickers\Animals`。

```powershell
.\TGPicToQQ.exe --output D:\Stickers https://t.me/addstickers/Animals
```

默认输出位置为当前目录的 `downloads\<包名>\`。文件名包含包内序号和 Telegram 文件标识。单张贴纸下载失败后会继续处理其余贴纸，最后报告失败数并返回非零退出码。目录内的 `.tgpictoqq/pack.json` 记录顺序、校验值和失败状态。无人值守运行可通过 `TELEGRAM_BOT_TOKEN` 环境变量提供 Token。

```powershell
.\TGPicToQQ.exe --retry-failed --output D:\Stickers Animals
```

## 开发与测试

CI 使用 Flutter 3.50.1 自带的 Dart。在 Windows 上将 Flutter SDK 的 `bin` 加入当前 PowerShell 会话的 `PATH`，然后从仓库根目录运行测试脚本（使用项目内 SDK 时可执行 `$env:Path = "$PWD\.tools\flutter\bin;$env:Path"`）。[Flutter SDK 归档](https://docs.flutter.dev/install/archive)

```powershell
.\tool\test.ps1
```

测试脚本会自动校验 `pubspec.lock`、拉取 FFmpeg 媒体运行时，并依次运行 `dart analyze`、核心库与命令行 `dart test`、桌面端 `flutter analyze` 与 `flutter test`。

下载测试使用回环 HTTP 服务和虚构 Token。桌面测试覆盖下载表单、停止和重试、本机凭据、离线预览、选中导出和整包导出，以及实际 PNG 和 GIF 的像素、透明度与动画帧。

## 构建与发布

从仓库根目录构建 Windows x64 桌面便携包和命令行程序。构建脚本优先使用项目内的 SDK，可用 `-FlutterSdk` 或 `-LlvmMingw` 指定已有工具链。首次构建会把缺少的 FFmpeg 和 LLVM-MinGW 下载并校验到 `.tools` 目录。

```powershell
.\tool\build-desktop.ps1 -Zip
.\tool\build-cli.ps1
```

本地桌面程序位于 `build/desktop-<版本>/TGPicToQQ-GUI.exe`。便携包和命令行程序位于 `build/`。

推送到 `main` 或提交 PR 会触发 Windows 测试。发布时，先更新 `apps/desktop/pubspec.yaml` 的版本并提交，再推送对应的 `v主版本.次版本.修订号` 标签。标签上的测试通过后，GitHub Actions 会构建并发布桌面 ZIP、命令行 EXE 和 `SHA256SUMS.txt`。[工作流](.github/workflows/windows.yml)
