import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

void expectTrue(bool value, String detail) {
  expect(value, isTrue, reason: detail);
}

void main() {
  test(
      'migrates, reorders, repairs and selectively retries downloaded stickers',
      _syncPack);
}

Future<void> _syncPack() async {
  var order = ['a', 'b', 'c'];
  final missing = <String>{};
  final lookups = <String>[], downloads = <String>[];
  Future<void> Function()? onList;
  final bytes = {
    for (final id in ['a', 'b', 'c', 'd', 'e']) id: utf8.encode('image-$id')
  };
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final url = request.uri, response = request.response;
    void reply(Object data) =>
        response.write(jsonEncode({'ok': true, 'result': data}));
    if (url.path.endsWith('/getStickerSet')) {
      await onList?.call();
      reply({
        'stickers': [
          for (final id in order)
            {
              'file_unique_id': id,
              'file_id': id,
              'file_size': bytes[id]!.length
            }
        ]
      });
    } else if (url.path.endsWith('/getFile')) {
      final id = url.queryParameters['file_id']!;
      lookups.add(id);
      if (missing.contains(id)) {
        response.statusCode = 404;
      } else {
        reply({'file_path': '$id.png'});
      }
    } else {
      final id = url.pathSegments.last.split('.').first;
      downloads.add(id);
      response.add(bytes[id]!);
    }
    await response.close();
  });
  final working = await Directory('.dart_tool').absolute.create(recursive: true);
  final scratch = await working.createTemp('sync-test-');
  final pack = await Directory.fromUri(scratch.uri.resolve('Pack/')).create();
  final client = StickerDownloader(
    '123:fixture',
    apiOrigin: Uri.http('127.0.0.1:${server.port}', ''),
    concurrency: 1,
  );
  Future<DownloadSummary> run({bool failedOnly = false}) =>
      client.downloadSet('Pack', output: scratch, failedOnly: failedOnly);
  Future<void> damage(String name, String id) =>
      packFile(pack, name).writeAsBytes(List.filled(bytes[id]!.length, 0));
  try {
    await damage('001_a.png', 'a'); // Legacy output has no trusted digest.
    await packFile(pack, '007_old.png')
        .writeAsString('legacy removed original');
    await packFile(pack, 'personal.png').writeAsString('user file');
    final first = await run();
    expectTrue(first.downloaded == 3 && downloads.length == 3,
        'Legacy files must acquire a trusted digest.');
    order = ['b', 'a'];
    lookups.clear();
    downloads.clear();
    final moved = await run();
    expectTrue(moved.reused == 2 && downloads.isEmpty && lookups.isEmpty,
        'Reordering fetched file metadata or bytes.');
    final top = await pack
        .list()
        .where((e) => e is File)
        .map((e) => e.uri.pathSegments.last)
        .toList()
      ..sort();
    expectTrue(top.join(',') == '001_b.png,002_a.png,personal.png',
        'Stale originals remained in the active directory: $top');
    final retired =
        Directory.fromUri(LocalPack.metadata(pack).uri.resolve('retired/'));
    expectTrue(
        await retired
            .list(recursive: true)
            .any((e) => e.uri.pathSegments.last == '003_c.png'),
        'Removed original was not recoverable.');
    await damage('001_b.png', 'b');
    final repair = await run();
    expectTrue(
        repair.downloaded == 1 && repair.reused == 1 && downloads.join() == 'b',
        'Same-length corruption was reused.');
    expectTrue(
        utf8.decode(await packFile(pack, '001_b.png').readAsBytes()) ==
            'image-b',
        'Repair did not restore the bytes.');
    order = ['b', 'a', 'd', 'e'];
    missing.addAll(['d', 'e']);
    expectTrue((await run()).failed == 2, 'Failures were not persisted.');
    final before = await LocalPack.read(pack);
    expectTrue(before!.entries.where((e) => e.failed).length == 2,
        'Failed set missing in manifest.');
    // A new process/client can retry even if a different good file was altered meanwhile.
    await damage('002_a.png', 'a');
    missing.remove('d');
    lookups.clear();
    downloads.clear();
    final other = StickerDownloader('456:fixture',
        apiOrigin: Uri.http('127.0.0.1:${server.port}', ''));
    try {
      final retry = await other.downloadSet('Pack',
          output: Directory.fromUri(scratch.uri.resolve('elsewhere/')),
          retryDirectory: pack,
          failedOnly: true);
      expectTrue(
          retry.downloaded == 1 &&
              retry.failed == 1 &&
              lookups.join() == 'de' &&
              downloads.join() == 'd',
          'Selective retry touched unrelated originals.');
    } finally {
      other.close();
    }
    missing.clear();
    lookups.clear();
    expectTrue(
        (await run(failedOnly: true)).downloaded == 1 && lookups.join() == 'e',
        'Second retry did not narrow to remaining failure.');
    lookups.clear();
    expectTrue((await run(failedOnly: true)).downloaded == 0 && lookups.isEmpty,
        'Empty retry was not a no-op.');
    expectTrue((await run()).downloaded == 1 && lookups.join() == 'a',
        'Full sync did not verify unrelated originals.');
    final json =
        await packFile(LocalPack.metadata(pack), 'pack.json').readAsString();
    expectTrue(!json.contains('fixture') && json.contains('sha256'),
        'Unexpected manifest contents.');
    final started = Completer<void>(), release = Completer<void>();
    onList = () {
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    final syncing = run();
    try {
      await started.future.timeout(const Duration(seconds: 5));
      try {
        await run().timeout(const Duration(seconds: 3));
        throw StateError('Concurrent sync was allowed.');
      } on DownloadException catch (e) {
        expectTrue(e.message.contains('正在'), 'Expected a busy pack.');
      }
    } finally {
      release.complete();
      await syncing;
    }
  } finally {
    client.close();
    await server.close(force: true);
    if (!await FileSystemEntity.identical(scratch.parent.path, working.path))
      throw StateError('Unexpected test path.');
    await scratch.delete(recursive: true);
  }
}
