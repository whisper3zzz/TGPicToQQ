import 'dart:async';
import 'dart:convert';
import 'dart:io';

abstract interface class BotTokenStore {
  Future<String?> read();
  Future<void> save(String token);
  Future<void> forget();
}

class TokenStoreException implements Exception {
  const TokenStoreException();

  @override
  String toString() => '无法访问本机保存的 Bot Token。';
}

class WindowsBotTokenStore implements BotTokenStore {
  const WindowsBotTokenStore({Directory? directory}) : _directory = directory;

  final Directory? _directory;

  File get _file {
    final local = Platform.environment['LOCALAPPDATA'];
    if (!Platform.isWindows ||
        (_directory == null && (local == null || local.isEmpty))) {
      throw const TokenStoreException();
    }
    final directory = _directory ??
        Directory.fromUri(Directory(local!).uri.resolve('TGPicToQQ/'));
    return File.fromUri(directory.uri.resolve('bot-token.dpapi'));
  }

  @override
  Future<String?> read() async {
    if (!Platform.isWindows) return null;
    try {
      final data = await _file.readAsBytes();
      final token = utf8.decode(await _dpapi(data, protect: false)).trim();
      if (token.isEmpty) throw const TokenStoreException();
      return token;
    } on PathNotFoundException {
      return null;
    } on Exception {
      throw const TokenStoreException();
    }
  }

  @override
  Future<void> save(String token) async {
    final value = token.trim();
    if (value.isEmpty) throw const TokenStoreException();
    try {
      await _replace(await _dpapi(utf8.encode(value), protect: true));
    } on Exception {
      throw const TokenStoreException();
    }
  }

  @override
  Future<void> forget() async {
    try {
      await _replace(null);
    } on PathNotFoundException {
      // The application has never created a profile directory.
    } on Exception {
      throw const TokenStoreException();
    }
  }

  Future<void> _replace(List<int>? encrypted) async {
    final target = _file;
    if (encrypted != null) await target.parent.create(recursive: true);
    final lock = await File('${target.path}.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final pending = File('${target.path}.pending');
      try {
        if (encrypted == null) {
          await _deleteIfPresent(target);
        } else {
          await pending.writeAsBytes(encrypted, flush: true);
          await pending.rename(target.path);
        }
      } finally {
        // Also clear ciphertext left by a process interrupted before its rename.
        await _deleteIfPresent(pending);
      }
    } finally {
      await lock.close();
    }
  }

  static Future<void> _deleteIfPresent(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    }
  }
}

// The helper receives bytes through pipes. Its command line is independent of the token.
Future<List<int>> _dpapi(List<int> input, {required bool protect}) async {
  final system = Platform.environment['SystemRoot'];
  if (system == null || system.isEmpty) throw const TokenStoreException();
  final powershell = File.fromUri(Directory(system)
      .uri
      .resolve('System32/WindowsPowerShell/v1.0/powershell.exe'));
  const script = r'''
$ErrorActionPreference = 'Stop'
try {
  Add-Type -AssemblyName System.Security
  $buffer = [IO.MemoryStream]::new()
  [Console]::OpenStandardInput().CopyTo($buffer)
  $result = [Security.Cryptography.ProtectedData]::METHOD(
    $buffer.ToArray(), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
  [Console]::OpenStandardOutput().Write($result, 0, $result.Length)
} catch { exit 1 }
''';
  final process = await Process.start(powershell.path, [
    '-NoLogo',
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script.replaceFirst('METHOD', protect ? 'Protect' : 'Unprotect'),
  ], environment: const {
    'TELEGRAM_BOT_TOKEN': ''
  });
  final timeout = Timer(const Duration(seconds: 15), () => process.kill());
  final output = <int>[];
  try {
    process.stdin.add(input);
    await Future.wait<void>([
      process.stdout.forEach(output.addAll),
      process.stderr.drain<void>(),
      process.stdin.close(),
    ]);
    if (await process.exitCode != 0 || output.isEmpty) {
      throw const TokenStoreException();
    }
    return output;
  } finally {
    timeout.cancel();
    process.kill();
  }
}
