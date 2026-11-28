import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

void main() {
  test('normalizeProxyUrl validates http/https and rejects socks5', () {
    expect(normalizeProxyUrl(null), isNull);
    expect(normalizeProxyUrl('   '), isNull);
    expect(normalizeProxyUrl('127.0.0.1:7890'), 'http://127.0.0.1:7890');
    expect(
      normalizeProxyUrl('https://user:pass@proxy.local:8443'),
      'https://user:pass@proxy.local:8443',
    );
    expect(
      () => normalizeProxyUrl('socks5://127.0.0.1:1080'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => normalizeProxyUrl('127.0.0.1'),
      throwsA(isA<FormatException>()),
    );
  });

  test('verifyToken succeeds and reports 401 failures', () async {
    const token = '123:fixture';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/bot$token/getMe') {
        response.write(
          jsonEncode({
            'ok': true,
            'result': {'id': 42, 'username': 'sticker_bot', 'first_name': 'Bot'},
          }),
        );
      } else {
        response.statusCode = 401;
        response.write(jsonEncode({'ok': false, 'error_code': 401}));
      }
      await response.close();
    });
    final origin = Uri.http('127.0.0.1:${server.port}', '');
    final good = StickerDownloader(token, apiOrigin: origin);
    final bad = StickerDownloader('wrong', apiOrigin: origin);
    try {
      final info = await good.verifyToken();
      expect(info.id, 42);
      expect(info.username, 'sticker_bot');
      expect(info.firstName, 'Bot');
      await expectLater(bad.verifyToken(), throwsA(isA<DownloadException>()));
    } finally {
      good.close();
      bad.close();
      await server.close(force: true);
    }
  });

  test('downloads concurrently with shared 429 rate-limit backoff and proxy', () async {
    const token = '123:fixture';
    final proxyRequests = <String>[];
    var rateLimited = false;
    var active = 0;
    var maxConcurrent = 0;

    final targetServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    targetServer.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/bot$token/getStickerSet') {
        response.write(
          jsonEncode({
            'ok': true,
            'result': {
              'name': 'Burst',
              'stickers': [
                for (var i = 0; i < 6; i++)
                  {
                    'file_id': 'f$i',
                    'file_unique_id': 'u$i',
                    'file_size': 3,
                  },
              ],
            },
          }),
        );
      } else if (request.uri.path == '/bot$token/getFile') {
        final id = request.uri.queryParameters['file_id']!;
        if (!rateLimited && id == 'f0') {
          rateLimited = true;
          response.statusCode = 429;
          response.write(
            jsonEncode({
              'ok': false,
              'error_code': 429,
              'parameters': {'retry_after': 1},
            }),
          );
        } else {
          response.write(jsonEncode({'ok': true, 'result': {'file_path': '$id.png'}}));
        }
      } else {
        active++;
        if (active > maxConcurrent) maxConcurrent = active;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        active--;
        response.add([1, 2, 3]);
      }
      await response.close();
    });

    final proxyServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    proxyServer.listen((request) async {
      proxyRequests.add(request.uri.toString());
      final client = HttpClient();
      try {
        final targetUri = request.uri.hasScheme
            ? request.uri
            : Uri.http('127.0.0.1:${targetServer.port}', request.uri.path, request.uri.queryParameters);
        final forwarded = await client.getUrl(targetUri);
        final upstream = await forwarded.close();
        request.response.statusCode = upstream.statusCode;
        await upstream.forEach(request.response.add);
      } finally {
        client.close(force: true);
        await request.response.close();
      }
    });

    final working = await Directory('.dart_tool').absolute.create(recursive: true);
    final temp = await working.createTemp('core-features-');
    final client = StickerDownloader(
      token,
      apiOrigin: Uri.http('127.0.0.1:${targetServer.port}', ''),
      proxyUrl: '127.0.0.1:${proxyServer.port}',
      concurrency: 4,
    );
    try {
      final summary = await client.downloadSet('Burst', output: temp);
      expect(summary.downloaded, 6);
      expect(summary.failed, 0);
      expect(proxyRequests, isNotEmpty);
      expect(maxConcurrent, greaterThan(1));
      final manifest = await LocalPack.read(summary.directory);
      expect(manifest?.entries, hasLength(6));
      expect(manifest?.entries.every((e) => e.saved != null && !e.failed), isTrue);
    } finally {
      client.close();
      await targetServer.close(force: true);
      await proxyServer.close(force: true);
      await temp.delete(recursive: true);
    }
  });

  test('compareSemver and checkLatestRelease detect newer versions', () async {
    expect(compareSemver('v1.2.3', '1.2.2+5'), greaterThan(0));
    expect(compareSemver('1.2.2', 'v1.2.2'), 0);
    expect(compareSemver('1.2.1', '1.2.2'), lessThan(0));

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.write(
        jsonEncode({
          'tag_name': 'v1.3.0',
          'html_url': 'https://github.com/whisper3zzz/TGPicToQQ/releases/tag/v1.3.0',
        }),
      );
      await request.response.close();
    });
    try {
      final origin = Uri.http('127.0.0.1:${server.port}', '');
      final update = await checkLatestRelease(
        currentVersion: '1.2.2+5',
        apiOrigin: origin,
      );
      expect(update, isNotNull);
      expect(update!.version, '1.3.0');
      expect(update.tagName, 'v1.3.0');

      final upToDate = await checkLatestRelease(
        currentVersion: '1.3.0',
        apiOrigin: origin,
      );
      expect(upToDate, isNull);
    } finally {
      await server.close(force: true);
    }
  });
}
