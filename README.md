<img src="assets/tgpictoqq.png" width="72" height="72" alt="">

# TGPicToQQ

Windows 上的 Telegram 贴纸包下载器。输入一个或多个贴纸包链接/短名，即可并发下载整包原件，在 Flutter 桌面端直接预览全部静态与动态贴纸，复制粘贴到 QQ，并按 QQ 兼容预设导出为 PNG 或循环 GIF。

[下载 Windows x64 桌面便携包](https://github.com/whisper3zzz/TGPicToQQ/releases/latest/download/TGPicToQQ-Windows-x64.zip) · [下载命令行版](https://github.com/whisper3zzz/TGPicToQQ/releases/latest/download/TGPicToQQ.exe) · [版本与校验值](https://github.com/whisper3zzz/TGPicToQQ/releases)

## 项目结构

仓库采用 Dart Pub Workspace Monorepo 结构：

- `packages/core`（`tgpictoqq_core`）：纯 Dart 核心库，负责贴纸包解析、代理支持、并发下载与 `429` 全局退避、Token 校验、本地清单同步、更新检查以及跨平台凭据存储（Windows DPAPI / macOS Keychain / Linux Secret Service）。
- `packages/exporter`（`tgpictoqq_exporter`）：共享媒体导出库，负责 QQ 导出预设、GIF 体积自动压缩、可选白底合成、导出取消与并发调度、WebM 首帧缩略图提取。
- `apps/cli`（`tgpictoqq_cli`）：命令行入口，支持多包下载、代理、并发设置以及离线/自动导出。
- `apps/desktop`（`tgpictoqq_desktop`）：基于 Flutter Material 的桌面端（含深色模式、偏好持久化、多包队列、本地包库、盘符快选、网格缩略图、Lottie 实时预览、剪贴板复制）。
- `tool/`：媒体准备、全量测试与跨端打包脚本。

## Windows 图形界面（Flutter）

完整解压桌面便携包，双击其中的 `TGPicToQQ-GUI.exe`。粘贴一个或多个贴纸包链接或短名（换行分隔），输入自己的 Telegram Bot Token，再点「下载整包」。首次使用可向 Telegram 的 [@BotFather](https://t.me/BotFather) 获取 Token。

展开「网络代理与高级设置」可填写 HTTP 代理（如 `http://127.0.0.1:7890`）、调整并发下载数，并点击「测试连接」即时校验 Token 与代理连通性。

输入 Token 后勾选「在此电脑记住 Bot Token」即可立即保存。下次启动会自动填入并以圆点显示。输入替换值后点「保存更改」，取消勾选即可清除本机记录。手动输入优先于环境变量 `TELEGRAM_BOT_TOKEN`。已设置环境变量时，留空会使用环境变量，其他情况下会使用已保存的 Token。

桌面版和命令行共用当前 Windows 账户的凭据。应用通过系统自带的 Windows PowerShell 调用 DPAPI，将密文写入 `%LOCALAPPDATA%\TGPicToQQ\bot-token.dpapi`。移动或升级程序后，同一账户仍可使用已保存的 Token。[微软关于账户加密范围的说明](https://learn.microsoft.com/en-us/dotnet/api/system.security.cryptography.dataprotectionscope)

默认保存到用户目录的 `Downloads\TGPicToQQ\<包名>`。点击「保存位置」右侧的文件夹图标，可在支持盘符快选的目录选择器中浏览，或直接输入路径。首页下方会自动列出当前保存目录下的「本地贴纸包」，点击即可直接浏览或重试失败项。右上角支持在「跟随系统 / 浅色 / 深色」主题间切换，启动时也会静默检查 GitHub Releases 新版本。

再次下载同一包时，程序按 Telegram 的贴纸 ID 对齐最新成员和顺序。通过 SHA-256 校验的原件会直接复用。文件一旦损坏，即使大小相同也会重新下载。移出包的原件和换序前的旧文件保存在包内的 `.tgpictoqq/retired/`。

### 浏览贴纸、直接复制到 QQ 与导出 PNG / GIF

下载完成后点「浏览贴纸」，或在首页下方「本地贴纸包」直接点击进入。浏览本地文件、复制和导出都可以离线使用。

网格中会直接展示静态图以及 TGS / WebM 动画的首帧缩略图。点击左上角图标可放大查看静态图、实时矢量播放 TGS 或缓冲播放循环 WebM。点击卡片或弹窗里的「复制」，会将当前贴纸按所选预设转为 PNG 或 GIF 并写入系统剪贴板，可直接在 QQ 聊天窗口 `Ctrl+V` 发送。

底部导出栏提供三种预设：**QQ 兼容**（300px · 15fps · ≤1MB）、**QQ 高清**（512px · 25fps · ≤2MB）与**原画**（512px · 25fps · 不限体积），并支持开启「白底」消除透明边缘锯齿；超体积上限时会自动降分辨率/降帧重试，导出期间也可随时点击「取消导出」。

便携包自带离线动画转换器。复制到其他 Windows x64 电脑时，请一起保留程序、`flutter_windows.dll`、`data` 和 `media` 两个目录。`media` 内附 FFmpeg 的上游许可证、构建信息和对应源码地址。[FFmpeg Windows 构建来源](https://www.gyan.dev/ffmpeg/builds/)

## Windows 命令行

```powershell
# 交互输入或下载单个/多个贴纸包
.\TGPicToQQ.exe
.\TGPicToQQ.exe --output D:\Stickers --proxy 127.0.0.1:7890 --export https://t.me/addstickers/Animals Animals2

# 离线直接导出本地包目录（无需 Bot Token）
.\TGPicToQQ.exe --export-only D:\Stickers\Animals --preset qq --white-bg

# 管理本机加密凭据
.\TGPicToQQ.exe --save-token
.\TGPicToQQ.exe --forget-token
```

常用参数：`--retry-failed`、`--concurrency <1-8>`、`--preset <qq|hd|original>`、`--white-bg`、`--ffmpeg <路径>`。无人值守运行可通过 `TELEGRAM_BOT_TOKEN` 环境变量提供 Token。

### 命令行导出与 FFmpeg 配置

单文件版 `TGPicToQQ.exe` 仅包含下载核心，使用 `--export` 或 `--export-only` 转换 WebP/PNG/WebM 时需要本机具备 `ffmpeg`（`.tgs` 矢量动画暂需使用桌面端导出）。程序会按以下顺序自动查找 FFmpeg：

1. `--ffmpeg <路径>` 参数指定的路径
2. 环境变量 `FFMPEG_PATH`
3. 程序同目录下的 `media\ffmpeg.exe`（例如将桌面便携包中的 `media` 目录放在旁侧）
4. 本机缓存目录 `%LOCALAPPDATA%\TGPicToQQ\media\ffmpeg.exe`
5. 系统 `PATH` 中的 `ffmpeg`

Windows 下可任选以下命令安装后加入 `PATH`，或将 `ffmpeg.exe` 放到上述目录中：

```powershell
winget install Gyan.FFmpeg
# 或使用 Scoop：
scoop install ffmpeg
```

## 开发与测试

CI 使用 Flutter 3.50.1 自带的 Dart。在 Windows 上将 Flutter SDK 的 `bin` 加入当前 PowerShell 会话的 `PATH`，然后从仓库根目录运行测试脚本（使用项目内 SDK 时可执行 `$env:Path = "$PWD\.tools\flutter\bin;$env:Path"`）。[Flutter SDK 归档](https://docs.flutter.dev/install/archive)

```powershell
.\tool\test.ps1
```

测试脚本会自动校验 `pubspec.lock`、拉取 FFmpeg 媒体运行时，并依次运行 `dart analyze`、核心库/共享导出包/命令行 `dart test`、桌面端 `flutter analyze` 与 `flutter test`。

## 构建与发布

```powershell
.\tool\build-desktop.ps1 -Zip
.\tool\build-cli.ps1
```

本地桌面程序位于 `build/desktop-<版本>/TGPicToQQ-GUI.exe`。便携包和命令行程序位于 `build/`。

推送到 `main` 或提交 PR 会触发 Windows 测试。发布时，先更新 `apps/desktop/pubspec.yaml` 的版本并提交，再推送对应的 `v主版本.次版本.修订号` 标签。标签上的测试通过后，GitHub Actions 会构建并发布桌面 ZIP、命令行 EXE 和 `SHA256SUMS.txt`。[工作流](.github/workflows/windows.yml)
