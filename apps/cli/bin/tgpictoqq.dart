import 'dart:io';

import 'package:tgpictoqq_core/tgpictoqq_core.dart';
import 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart';

const _usage = '''
用法：tgpictoqq [选项] <贴纸包链接或短名>...
      tgpictoqq --export-only <本地包目录> [--preset qq|hd|original] [--white-bg]
      tgpictoqq --save-token
      tgpictoqq --forget-token
示例：tgpictoqq https://t.me/addstickers/Animals
      tgpictoqq -o D:\\Stickers --proxy 127.0.0.1:7890 --export Animals

选项：
  -o, --output <目录>      指定下载目录（默认当前目录下的 downloads）
      --retry-failed       仅重试上次失败的贴纸
      --proxy <URL>        使用 HTTP/HTTPS 代理（如 http://127.0.0.1:7890）
      --concurrency <1-8>  并发下载数量（默认 4）
      --export             下载完成后导出为 PNG / GIF
      --export-only <目录> 离线导出本地贴纸包目录（无需 Bot Token）
      --preset <预设>      导出预设：qq（默认）、hd、original
      --white-bg           GIF 启用白色背景（替代透明背景）
      --ffmpeg <路径>      指定 ffmpeg 可执行文件（也可设置 FFMPEG_PATH 环境变量）
      --save-token         保存或更换当前账户的 Token
      --forget-token       清除本机保存的 Token

不指定包名时可在终端中粘贴链接。
优先使用 TELEGRAM_BOT_TOKEN，然后使用本机保存的 Token，最后提示隐藏输入。''';

Future<void> main(List<String> arguments) async {
  if (arguments.contains('--help') || arguments.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  try {
    final store = createPlatformBotTokenStore();
    if (arguments.length == 1 && arguments.single == '--save-token') {
      await store.save(await _readToken());
      stdout.writeln('已在当前系统账户保存 Bot Token。');
      return;
    }
    if (arguments.length == 1 && arguments.single == '--forget-token') {
      await store.forget();
      stdout.writeln('已清除本机保存的 Bot Token。');
      return;
    }

    final references = <String>[];
    var output = 'downloads';
    var failedOnly = false;
    String? proxyUrl;
    var concurrency = 4;
    var exportAfterDownload = false;
    String? exportOnlyDir;
    var preset = ExportPreset.qqStandard;
    var whiteBackground = false;
    String? ffmpegPath;

    String nextValue(int index, String flag) {
      if (index >= arguments.length || arguments[index].trim().isEmpty) {
        throw FormatException('$flag 需要一个参数值。');
      }
      return arguments[index];
    }

    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      if (argument == '-o' || argument == '--output') {
        output = nextValue(++i, argument);
      } else if (argument == '--retry-failed') {
        failedOnly = true;
      } else if (argument == '--proxy') {
        proxyUrl = normalizeProxyUrl(nextValue(++i, argument));
      } else if (argument == '--concurrency') {
        final raw = nextValue(++i, argument);
        final parsed = int.tryParse(raw);
        if (parsed == null || parsed < 1 || parsed > 8) {
          throw const FormatException('--concurrency 需要 1 到 8 之间的整数。');
        }
        concurrency = parsed;
      } else if (argument == '--export') {
        exportAfterDownload = true;
      } else if (argument == '--export-only') {
        exportOnlyDir = nextValue(++i, argument);
      } else if (argument == '--preset') {
        preset = ExportPreset.fromCliKey(nextValue(++i, argument));
      } else if (argument == '--white-bg') {
        whiteBackground = true;
      } else if (argument == '--ffmpeg') {
        ffmpegPath = nextValue(++i, argument);
      } else if (argument.startsWith('-')) {
        throw FormatException('未知参数：$argument，使用 --help 查看用法。');
      } else {
        references.add(argument);
      }
    }

    final exportOptions = ExportOptions.fromPreset(
      preset,
      whiteBackground: whiteBackground,
      ffmpegPath: ffmpegPath,
    );

    if (exportOnlyDir != null) {
      if (references.isNotEmpty) {
        throw const FormatException('--export-only 不能与贴纸包链接同时使用。');
      }
      final directory = Directory(exportOnlyDir);
      if (!await directory.exists()) {
        throw FileSystemException('找不到指定贴纸包目录', directory.path);
      }
      final failed = await _exportPack(directory, exportOptions);
      if (failed > 0) exitCode = 1;
      return;
    }

    if (references.isEmpty && stdin.hasTerminal) {
      stdout.write('Telegram 贴纸包链接或短名（多个可用空格分隔）：');
      final line = stdin.readLineSync() ?? '';
      references.addAll(
        line.split(RegExp(r'\s+')).where((part) => part.isNotEmpty),
      );
    }
    if (references.isEmpty) {
      parseStickerSetName('');
    }
    final names = [for (final ref in references) parseStickerSetName(ref)];
    final token = await _readToken(store: store);
    final downloader = StickerDownloader(
      token,
      proxyUrl: proxyUrl,
      concurrency: concurrency,
    );
    var totalFailed = 0;
    try {
      for (final name in names) {
        final result = await downloader.downloadSet(
          name,
          output: Directory(output),
          failedOnly: failedOnly,
          onProgress: stdout.writeln,
        );
        stdout.writeln(
          '下载 ${result.downloaded} 张，复用 ${result.reused} 张，失败 ${result.failed} 张。',
        );
        stdout.writeln('保存位置：${result.directory.path}');
        totalFailed += result.failed;
        if (exportAfterDownload) {
          totalFailed += await _exportPack(result.directory, exportOptions);
        }
      }
      if (totalFailed > 0) exitCode = 1;
    } finally {
      downloader.close();
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    stderr.writeln(_usage);
    exitCode = 64;
  } on DownloadException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on FfmpegNotFoundException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on TokenStoreException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(
      '无法读写本地文件：${error.path ?? ''} ${error.osError?.message ?? error.message}',
    );
    exitCode = 1;
  }
}

Future<int> _exportPack(Directory directory, ExportOptions options) async {
  final stickers = await readStickerPack(directory);
  if (stickers.isEmpty) {
    stdout.writeln('目录中没有可导出的贴纸：${directory.path}');
    return 0;
  }
  if (stickers.any((s) => s.format != StickerFormat.tgs)) {
    await findFfmpeg(customPath: options.ffmpegPath);
  }
  final result = await exportStickerBatch(
    directory,
    stickers,
    options: options,
    animationConverter: (sticker, destination, opts, cancelToken) {
      if (sticker.format == StickerFormat.tgs) {
        throw const FormatException('命令行暂不支持 TGS 矢量动画导出，请使用桌面端导出');
      }
      return convertWebmToGif(
        sticker.file,
        destination,
        options: opts,
        cancelToken: cancelToken,
      );
    },
  );
  stdout.writeln('已导出 ${result.png} 张 PNG、${result.gif} 张 GIF。');
  if (result.directory case final out?) {
    stdout.writeln('导出目录：${out.path}');
  }
  for (final failure in result.failures) {
    stderr.writeln('导出失败：$failure');
  }
  return result.failures.length;
}

Future<String> _readToken({BotTokenStore? store}) async {
  var token = Platform.environment['TELEGRAM_BOT_TOKEN']?.trim() ?? '';
  if (token.isEmpty && store != null) {
    try {
      token = await store.read() ?? '';
    } on TokenStoreException {
      stderr.writeln(
        '无法读取已保存的 Bot Token，可用 --save-token 更换，或用 --forget-token 清除。',
      );
    }
  }
  if (token.isEmpty && stdin.hasTerminal) {
    stdout.write('Telegram Bot Token（输入时隐藏）：');
    final echo = stdin.echoMode;
    try {
      stdin.echoMode = false;
      token = stdin.readLineSync()?.trim() ?? '';
    } finally {
      stdin.echoMode = echo;
      stdout.writeln();
    }
  }
  if (token.isEmpty) {
    throw const DownloadException(
      '需要 Telegram Bot Token。请在终端中输入，或设置 TELEGRAM_BOT_TOKEN 环境变量。',
    );
  }
  return token;
}
