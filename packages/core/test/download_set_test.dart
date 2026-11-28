import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

void check(bool condition, String message) {
  expect(condition, isTrue, reason: message);
}

// Exercise the complete HTTP and file-writing path without a Telegram account.
void main() {
  test(
      'downloads mixed originals, retries interrupted transfers and resumes after cancellation',
      _downloadAndResume);
}

Future<void> _downloadAndResume() async {
  const token = '123:fixture';
  final files = {
    'static': ('webp', [82, 73, 70, 70, 1, 2, 3]),
    'vector': ('tgs', gzip.encode(utf8.encode('{"fr":60}'))),
    'video': ('webm', [0x1a, 0x45, 0xdf, 0xa3, 3, 2, 1]),
    'image': ('png', [137, 80, 78, 71, 13, 10, 26, 10]),
  };
  final blobs = <String>[];
  var blockVector = true;
  var rateLimited = true;
  Future<void> Function()? onVectorChunk;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final path = request.uri.pathSegments;
    final response = request.response;
    void json(Object result) =>
        response.write(jsonEncode({'ok': true, 'result': result}));
    if (request.uri.path == '/bot$token/getStickerSet' &&
        request.uri.queryParameters['name'] == 'Mixed') {
      json({
        'name': 'Mixed',
        'stickers': [
          for (final entry in files.entries)
            {
              'file_id': entry.key,
              'file_unique_id': 'id_${entry.key}',
              'file_size': entry.value.$2.length,
              'is_animated': entry.key == 'vector',
              'is_video': entry.key == 'video',
              'thumbnail': {'file_id': 'unused-thumbnail'},
            },
        ],
      });
    } else if (request.uri.path == '/bot$token/getFile' &&
        files.containsKey(request.uri.queryParameters['file_id'])) {
      final id = request.uri.queryParameters['file_id']!;
      if (rateLimited) {
        rateLimited = false;
        response.statusCode = 429;
        response.write(
            '{"ok":false,"error_code":429,"parameters":{"retry_after":1}}');
      } else {
        json({'file_path': 'stickers/$id.${files[id]!.$1}'});
      }
    } else if (path.length == 4 &&
        path[0] == 'file' &&
        path[1] == 'bot$token' &&
        path[2] == 'stickers') {
      final id = path.last.split('.').first;
      final data = files[id]!.$2;
      final interrupt = onVectorChunk;
      if (id == 'vector' && interrupt != null) {
        response.add([data.first]);
        await response.flush();
        await interrupt();
      } else if (id == 'vector' && blockVector) {
        response.statusCode = 404;
      } else if (id == 'video' && !blobs.contains('video')) {
        response.add(data.sublist(0, 2));
      } else {
        response.add(data);
      }
      blobs.add(id);
    } else {
      response.statusCode = 400;
    }
    await response.close();
  });

  final working = await Directory('.dart_tool').create(recursive: true);
  final output = await working.createTemp('sticker-test-');
  final origin = Uri.http('127.0.0.1:${server.port}', '');
  final downloader = StickerDownloader(token, apiOrigin: origin, concurrency: 1);
  try {
    final first = await downloader.downloadSet('https://t.me/addstickers/Mixed',
        output: output);
    check(first.downloaded == 3 && first.failed == 1,
        'A failed sticker must not stop the pack.');
    check(blobs.where((id) => id == 'video').length == 2,
        'Incomplete file did not retry.');
    check(await first.directory.list().where((e) => e is File).length == 3,
        'An incomplete file was published.');

    final png = File.fromUri(first.directory.uri.resolve('004_id_image.png'));
    await png.writeAsBytes([0]);
    blockVector = false;
    final second = await downloader.downloadSet('Mixed', output: output);
    check(second.downloaded == 2 && second.reused == 2 && second.failed == 0,
        'Failed and truncated files must be recoverable on a rerun.');
    var index = 0;
    for (final entry in files.entries) {
      final number = (++index).toString().padLeft(3, '0');
      final filename = '${number}_id_${entry.key}.${entry.value.$1}';
      final bytes = await File.fromUri(second.directory.uri.resolve(filename))
          .readAsBytes();
      check(base64.encode(bytes) == base64.encode(entry.value.$2),
          'Original bytes changed for $filename.');
    }

    final reads = blobs.length;
    final third = await downloader.downloadSet('tg://addstickers?set=Mixed',
        output: output);
    check(third.reused == files.length && blobs.length == reads,
        'Repeated run downloaded originals again.');

    final cancelOutput = Directory.fromUri(output.uri.resolve('cancel/'));
    final releaseResponse = Completer<void>();
    onVectorChunk = () {
      downloader.cancel();
      return releaseResponse.future;
    };
    try {
      await downloader
          .downloadSet('Mixed', output: cancelOutput)
          .timeout(const Duration(seconds: 10));
      throw StateError('The client did not report cancellation.');
    } on DownloadCancelled {
      final pack = Directory.fromUri(cancelOutput.uri.resolve('Mixed/'));
      final remaining = await pack.list().where((e) => e is File).toList();
      check(
          remaining.length == 1 &&
              remaining.single.uri.pathSegments.last == '001_id_static.webp',
          'Cancellation must retain only the first completed original.');
    } finally {
      onVectorChunk = null;
      releaseResponse.complete();
    }
    final retry = StickerDownloader(token, apiOrigin: origin, concurrency: 1);
    try {
      final resumed = await retry.downloadSet('Mixed', output: cancelOutput);
      check(
          resumed.reused == 1 && resumed.downloaded == 3 && resumed.failed == 0,
          'A new client must finish an interrupted pack.');
    } finally {
      retry.close();
    }
  } finally {
    downloader.close();
    await server.close(force: true);
    final destination = Directory(await output.resolveSymbolicLinks());
    if (!await FileSystemEntity.identical(
        destination.parent.path, working.path)) {
      throw StateError('Unexpected test output path.');
    }
    await destination.delete(recursive: true);
  }
}
