import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

void check(bool condition, String message) {
  expect(condition, isTrue, reason: message);
}

void main() {
  final cache = Directory('.dart_tool').absolute;
  late Directory profile;
  setUp(() async {
    await cache.create(recursive: true);
    profile = await cache.createTemp('cli-profile-');
  });
  tearDown(() async {
    if (!await FileSystemEntity.identical(profile.parent.path, cache.path)) {
      throw StateError('Unexpected CLI test directory.');
    }
    await profile.delete(recursive: true);
  });
  Future<ProcessResult> runCli(List<String> arguments,
      {String token = ''}) async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['bin/tgpictoqq.dart', ...arguments],
      environment: {
        'TELEGRAM_BOT_TOKEN': token,
        'LOCALAPPDATA': profile.path,
      },
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    check(
        !result.stdout.toString().contains(':fixture') &&
            !result.stderr.toString().contains(':fixture'),
        'CLI exposed a fixture credential.');
    return result;
  }

  test('help describes downloads, export and credentials', () async {
    final help = await runCli(['--help']);
    expect(help.exitCode, 0);
    expect(
        help.stdout,
        allOf(contains('--output'), contains('--save-token'),
            contains('--forget-token'), contains('--proxy'),
            contains('--export-only'), contains('--preset'),
            contains('--ffmpeg')));
  });
  test('invalid flags produce usage errors', () async {
    final invalid = await runCli(['--output']);
    expect(invalid.exitCode, 64);
    expect(invalid.stderr, contains('--output'));

    final badProxy = await runCli(['--proxy', 'socks5://127.0.0.1:1080', 'Mixed']);
    expect(badProxy.exitCode, 64);

    final badConcurrency = await runCli(['--concurrency', '99', 'Mixed']);
    expect(badConcurrency.exitCode, 64);

    final badPreset = await runCli(['--preset', 'unknown', '--export-only', '.']);
    expect(badPreset.exitCode, 64);
  });
  test('export-only converts offline pack without token', () async {
    final pack = await profile.createTemp('offline-pack-');
    final fixtures = Directory('../../apps/desktop/test/fixtures').absolute;
    await File.fromUri(fixtures.uri.resolve('static.webp'))
        .copy(packFile(pack, '001_static.webp').path);
    await File.fromUri(fixtures.uri.resolve('motion.webm'))
        .copy(packFile(pack, '002_motion.webm').path);
    final result = await runCli([
      '--export-only',
      pack.path,
      '--preset',
      'qq',
      '--white-bg',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(result.stdout.toString(), contains('1 张 PNG、1 张 GIF'));
    final exportedFiles = await pack
        .list(recursive: true)
        .where((e) => e is File && (e.path.endsWith('.png') || e.path.endsWith('.gif')))
        .length;
    expect(exportedFiles, 2);

    final missingFfmpeg = await runCli([
      '--export-only',
      pack.path,
      '--ffmpeg',
      '${pack.path}${Platform.pathSeparator}no-such-ffmpeg.exe',
    ]);
    expect(missingFfmpeg.exitCode, 1);
    expect(missingFfmpeg.stderr.toString(), contains('指定的 FFmpeg 不存在'));
  });
  test('noninteractive downloads require credentials', () async {
    final noToken = await runCli(['Mixed']);
    expect(noToken.exitCode, 1);
    expect(noToken.stderr, contains('TELEGRAM_BOT_TOKEN'));
  });
  test(
      'Windows credentials survive restart, replacement and concurrent writes, and can be forgotten',
      () async {
    const first = '123:fixture-first', second = '456:fixture-second';
    final appData = Directory.fromUri(profile.uri.resolve('TGPicToQQ/'));
    final store = WindowsBotTokenStore(directory: appData);
    check(!await appData.exists(),
        'Looking up a missing token wrote into the profile.');
    check((await runCli(['--save-token'], token: first)).exitCode == 0,
        'CLI could not save a token using Windows DPAPI.');
    check(await store.read() == first,
        'A new store did not recover the saved token.');
    final encrypted = packFile(appData, 'bot-token.dpapi');
    check(
        await appData.list().length == 2 &&
            await packFile(appData, 'bot-token.dpapi.lock').length() == 0,
        'Unexpected credential files.');
    final blob = await encrypted.readAsBytes();
    check(blob.isNotEmpty && !latin1.decode(blob).contains(first),
        'Credential file contains plaintext.');

    final pack = Directory.fromUri(profile.uri.resolve('Mixed/'));
    await LocalPack.metadata(pack).create(recursive: true);
    await LocalPack('Mixed', [], {}).write(pack);
    final retry = ['--retry-failed', '--output', profile.path, 'Mixed'];
    check((await runCli(retry)).exitCode == 0,
        'A separate CLI process did not use the saved token.');
    check(
        (await runCli(['--save-token'], token: second)).exitCode == 0 &&
            await store.read() == second,
        'Replacing the saved token failed.');
    check(
        (await runCli(['--save-token'])).exitCode == 1 &&
            await store.read() == second,
        'An empty save must preserve the last successful value.');
    final writes = await Future.wait([
      runCli(['--save-token'], token: first),
      runCli(['--save-token'], token: second),
    ]);
    check(
        writes.every((result) => result.exitCode == 0) &&
            {first, second}.contains(await store.read()),
        'Concurrent processes should leave one complete credential.');
    final pending = packFile(appData, 'bot-token.dpapi.pending');
    await pending.writeAsBytes(blob);
    await encrypted.writeAsBytes([1, 2, 3]);
    final broken = await runCli(retry);
    check(
        broken.exitCode == 1 &&
            broken.stderr.toString().contains('--forget-token'),
        'Unreadable credentials need a recovery message.');
    final override = await runCli(retry, token: first);
    check(override.exitCode == 0 && override.stderr.toString().isEmpty,
        'An environment override must take precedence over saved credentials.');
    check(
        (await runCli(['--forget-token'])).exitCode == 0 &&
            (await runCli(['--forget-token'])).exitCode == 0 &&
            await store.read() == null &&
            !await pending.exists(),
        'Forgetting a token should also work on a corrupt or absent file.');
    check((await runCli(retry)).exitCode == 1,
        'A forgotten token remained usable.');
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 2)));
}
