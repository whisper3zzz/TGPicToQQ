import 'dart:io';

import 'package:tgpictoqq/bot_token_store.dart';
import 'package:tgpictoqq/sticker_downloader.dart';

const _usage = '''
用法：tgpictoqq [--output 目录] [--retry-failed] <贴纸包链接或短名>
      tgpictoqq --save-token
      tgpictoqq --forget-token
示例：tgpictoqq https://t.me/addstickers/Animals
      tgpictoqq -o D:\\Stickers Animals

不指定包名时可在终端中粘贴链接。
优先使用 TELEGRAM_BOT_TOKEN，然后使用本机保存的 Token，最后提示隐藏输入。
--save-token 保存或更换当前账户的 Token，--forget-token 清除已保存的 Token。
默认保存到当前目录下的 downloads。''';

Future<void> main(List<String> arguments) async {
  if (arguments.contains('--help') || arguments.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  try {
    const store = WindowsBotTokenStore();
    if (arguments.length == 1 && arguments.single == '--save-token') {
      await store.save(await _readToken());
      stdout.writeln('已在当前 Windows 账户保存 Bot Token。');
      return;
    }
    if (arguments.length == 1 && arguments.single == '--forget-token') {
      await store.forget();
      stdout.writeln('已清除本机保存的 Bot Token。');
      return;
    }
    String? reference;
    var output = 'downloads';
    var failedOnly = false;
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      if (argument == '-o' || argument == '--output') {
        if (++i >= arguments.length || arguments[i].trim().isEmpty) {
          throw const FormatException('--output 需要一个目录路径。');
        }
        output = arguments[i];
      } else if (argument == '--retry-failed') {
        failedOnly = true;
      } else if (argument.startsWith('-') || reference != null) {
        throw const FormatException('每次请输入一个贴纸包，使用 --help 查看用法。');
      } else {
        reference = argument;
      }
    }
    if (reference == null && stdin.hasTerminal) {
      stdout.write('Telegram 贴纸包链接或短名：');
      reference = stdin.readLineSync();
    }
    final name = parseStickerSetName(reference ?? '');
    final token = await _readToken(store: store);
    final downloader = StickerDownloader(token);
    try {
      final result = await downloader.downloadSet(
        name,
        output: Directory(output),
        failedOnly: failedOnly,
        onProgress: stdout.writeln,
      );
      stdout.writeln(
          '下载 ${result.downloaded} 张，复用 ${result.reused} 张，失败 ${result.failed} 张。');
      stdout.writeln('保存位置：${result.directory.path}');
      if (result.failed > 0) exitCode = 1;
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
  } on TokenStoreException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(
        '无法读写本地文件：${error.path ?? ''} ${error.osError?.message ?? error.message}');
    exitCode = 1;
  }
}

Future<String> _readToken({BotTokenStore? store}) async {
  var token = Platform.environment['TELEGRAM_BOT_TOKEN']?.trim() ?? '';
  if (token.isEmpty && store != null) {
    try {
      token = await store.read() ?? '';
    } on TokenStoreException {
      stderr.writeln(
          '无法读取已保存的 Bot Token，可用 --save-token 更换，或用 --forget-token 清除。');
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
        '需要 Telegram Bot Token。请在终端中输入，或设置 TELEGRAM_BOT_TOKEN 环境变量。');
  }
  return token;
}
