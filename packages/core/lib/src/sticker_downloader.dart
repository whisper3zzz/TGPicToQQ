import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'local_pack.dart';

final _shortName = RegExp(r'^[A-Za-z0-9_]{1,64}$');
const _networkTimeout = Duration(seconds: 30);

String parseStickerSetName(String reference) {
  final value = reference.trim();
  if (_shortName.hasMatch(value)) return value;

  final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
  const packActions = {'addstickers', 'addemoji'};
  String? name;
  if (uri != null) {
    if (uri.scheme == 'tg' && packActions.contains(uri.host)) {
      name = uri.queryParameters['set'];
    } else if ({'http', 'https'}.contains(uri.scheme) &&
        {'t.me', 'telegram.me'}.contains(uri.host)) {
      final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
      if (parts.length == 2 && packActions.contains(parts.first)) {
        name = parts.last;
      }
    }
  }
  if (name != null && _shortName.hasMatch(name)) return name;
  throw const FormatException('请输入贴纸包短名或 t.me/addstickers/包名 链接。');
}

class DownloadException implements Exception {
  final String message;
  final Duration? _retryAfter;
  const DownloadException(this.message, [this._retryAfter]);

  @override
  String toString() => message;
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

typedef DownloadSummary = ({
  Directory directory,
  int downloaded,
  int reused,
  int failed,
});

class StickerDownloader {
  final String _token;
  final Uri _origin;
  final HttpClient _http = HttpClient()..connectionTimeout = _networkTimeout;
  final _cancelled = Completer<void>();

  StickerDownloader(this._token, {Uri? apiOrigin})
      : _origin = apiOrigin ?? Uri.https('api.telegram.org', '');

  void close() => _http.close(force: true);

  void cancel() {
    if (_cancelled.isCompleted) return;
    _cancelled.complete();
    close();
  }

  void _checkCancellation() {
    if (_cancelled.isCompleted) throw const DownloadCancelled();
  }

  static final _activePacks = <String>{};

  Future<DownloadSummary> downloadSet(
    String reference, {
    required Directory output,
    bool failedOnly = false,
    Directory? retryDirectory,
    void Function(String)? onProgress,
    void Function(int completed, int total)? onCount,
  }) async {
    final name = parseStickerSetName(reference);
    final reserved =
        RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$', caseSensitive: false);
    final folder =
        Platform.isWindows && reserved.hasMatch(name) ? '~$name' : name;
    final directory = failedOnly && retryDirectory != null
        ? retryDirectory.absolute
        : Directory.fromUri(output.absolute.uri.resolve('$folder/'));
    if (failedOnly && !await directory.exists()) {
      throw const DownloadException('这个保存位置没有该包的下载记录。');
    }
    final meta = LocalPack.metadata(directory);
    if (await FileSystemEntity.type(meta.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const DownloadException('本地清单目录不能是符号链接。');
    }
    await meta.create(recursive: true);
    final path = await directory.resolveSymbolicLinks();
    final key = Platform.isWindows ? path.toLowerCase() : path;
    if (!_activePacks.add(key)) throw const DownloadException('这个贴纸包正在同步。');
    RandomAccessFile? lock;
    try {
      lock = await packFile(meta, 'sync.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.exclusive);
      } on FileSystemException {
        throw const DownloadException('这个贴纸包正在另一个进程中同步。');
      }
      return await _sync(name, directory, failedOnly, onProgress, onCount);
    } finally {
      try {
        await lock?.close();
      } finally {
        _activePacks.remove(key);
      }
    }
  }

  Future<DownloadSummary> _sync(
      String name,
      Directory directory,
      bool failedOnly,
      void Function(String)? log,
      void Function(int, int)? count) async {
    LocalPack? prior;
    try {
      prior = await LocalPack.read(directory);
    } on FormatException {
      if (failedOnly) throw const DownloadException('本地清单无法读取，请先重新下载整包。');
      log?.call('将从 Telegram 重建本地清单并重新校验原件。');
    }
    if (failedOnly && prior == null)
      throw const DownloadException('没有失败项记录，请先下载整包。');
    if (failedOnly && prior!.name.toLowerCase() != name.toLowerCase()) {
      throw const DownloadException('所选文件夹属于另一个贴纸包。');
    }
    if (failedOnly && !prior!.entries.any((entry) => entry.failed)) {
      count?.call(0, 0);
      log?.call('没有需要重试的失败项。');
      return (directory: directory, downloaded: 0, reused: 0, failed: 0);
    }
    final remote = await _api('getStickerSet', {'name': name});
    final stickers = remote['stickers'];
    if (stickers is! List) throw const DownloadException('Telegram 响应中缺少贴纸列表。');
    final previous = <String, List<PackEntry>>{};
    for (final entry in prior?.entries ?? <PackEntry>[]) {
      previous.putIfAbsent(entry.id, () => []).add(entry);
    }
    final entries = <PackEntry>[];
    for (var i = 0; i < stickers.length; i++) {
      final item = stickers[i];
      final id = item is Map && item['file_unique_id'] is String
          ? item['file_unique_id'] as String
          : '#invalid-$i';
      final matches = previous[id];
      entries.add(matches == null || matches.isEmpty
          ? PackEntry(id)
          : matches.removeAt(0));
    }
    final retired = prior == null
        ? await LocalPack.legacyOriginals(directory)
        : {...prior.retired};
    for (final group in previous.values) {
      for (final entry in group) {
        if (entry.saved case final saved?) retired.add(saved.name);
      }
    }
    final pack = LocalPack(name, entries, retired);
    final selected = [
      for (var i = 0; i < entries.length; i++)
        if (!failedOnly || entries[i].failed) i
    ];
    await pack.write(directory);
    log?.call(failedOnly
        ? '本次仅重试 ${selected.length} 张失败贴纸'
        : '$name 共 ${entries.length} 张贴纸');
    count?.call(0, selected.length);
    final staging = await LocalPack.metadata(directory).createTemp('partial-');
    final partial = packFile(staging, 'sticker.part');
    var downloaded = 0, reused = 0, failed = 0, processed = 0;
    try {
      for (final i in selected) {
        _checkCancellation();
        final entry = entries[i];
        final old = entry.saved;
        final prefix = '[${i + 1}/${entries.length}]';
        try {
          final result =
              await _saveSticker(stickers[i], i + 1, directory, partial, old);
          entry.saved = result.file;
          entry.failed = false;
          if (result.reused) {
            reused++;
          } else {
            downloaded++;
          }
          log?.call(
              '$prefix ${result.reused ? "已校验" : "已下载"} ${result.file.name}');
        } on DownloadException catch (error) {
          entry.failed = true;
          entry.saved = null;
          failed++;
          log?.call('$prefix 失败：${error.message}');
        } on FileSystemException catch (error) {
          _checkCancellation();
          entry.failed = true;
          entry.saved = null;
          failed++;
          log?.call(
              '$prefix 无法读写文件：${error.osError?.message ?? error.message}');
        }
        if (old != null && old.name != entry.saved?.name)
          pack.retired.add(old.name);
        await pack.write(directory);
        count?.call(++processed, selected.length);
      }
      await pack.archiveRetired(directory);
    } finally {
      if (await partial.exists()) await partial.delete();
      await staging.delete();
    }
    return (
      directory: directory,
      downloaded: downloaded,
      reused: reused,
      failed: failed
    );
  }

  Future<({SavedSticker file, bool reused})> _saveSticker(
      Object? sticker,
      int position,
      Directory directory,
      File partial,
      SavedSticker? known) async {
    if (sticker is! Map<String, dynamic> ||
        sticker['file_id'] is! String ||
        sticker['file_unique_id'] is! String ||
        (sticker['file_unique_id'] as String).isEmpty) {
      throw const DownloadException('贴纸缺少文件标识。');
    }
    final id = sticker['file_unique_id'] as String;
    if (known != null &&
        (sticker['file_size'] == null || sticker['file_size'] == known.size)) {
      final old = packFile(directory, known.name);
      if (await FileSystemEntity.type(old.path, followLinks: false) ==
              FileSystemEntityType.file &&
          await old.length() == known.size &&
          (await sha256.bind(old.openRead()).first).toString() == known.hash) {
        final name = stickerFilename(position, id, known.name.split('.').last);
        if (name != known.name) {
          await old.copy(partial.path);
          _checkCancellation();
          await partial.rename(packFile(directory, name).path);
        }
        return (file: SavedSticker(name, known.size, known.hash), reused: true);
      }
    }
    final info =
        await _api('getFile', {'file_id': sticker['file_id'] as String});
    final path = info['file_path'];
    if (path is! String || path.isEmpty)
      throw const DownloadException('Telegram 未返回原文件的下载路径。');
    final extension = switch (sticker) {
      {'is_video': true} => 'webm',
      {'is_animated': true} => 'tgs',
      _ => path.toLowerCase().endsWith('.png') ? 'png' : 'webp',
    };
    final name = stickerFilename(position, id, extension);
    final size = info['file_size'] ?? sticker['file_size'];
    final uri = _origin
        .replace(pathSegments: ['file', 'bot$_token', ...path.split('/')]);
    await _get(uri, (response) async {
      final file = await partial.open(mode: FileMode.write);
      try {
        await for (final chunk in response.timeout(_networkTimeout)) {
          _checkCancellation();
          await file.writeFrom(chunk);
        }
      } finally {
        await file.close();
      }
      final received = await partial.length();
      if (received == 0 || (size is int && received != size)) {
        throw const DownloadException('原文件下载不完整。', Duration.zero);
      }
    });
    final saved = SavedSticker(name, await partial.length(),
        (await sha256.bind(partial.openRead()).first).toString());
    _checkCancellation();
    await partial.rename(packFile(directory, name).path);
    return (file: saved, reused: false);
  }

  Future<Map<String, dynamic>> _api(
      String method, Map<String, String> parameters) {
    final uri = _origin.replace(
        pathSegments: ['bot$_token', method], queryParameters: parameters);
    return _get(uri, (response) async {
      final body = await _readJson(response);
      if (body['ok'] != true) throw _apiError(response, body);
      final result = body['result'];
      if (result is! Map<String, dynamic>) {
        throw const DownloadException('Telegram 响应中缺少结果。');
      }
      return result;
    });
  }

  Future<Map<String, dynamic>> _readJson(HttpClientResponse response) async {
    final body = jsonDecode(
        await utf8.decoder.bind(response.timeout(_networkTimeout)).join());
    if (body is! Map<String, dynamic>) throw const FormatException();
    return body;
  }

  DownloadException _apiError(
      HttpClientResponse response, Map<String, dynamic> body) {
    final code = body['error_code'] ?? response.statusCode;
    final detail = body['description'];
    final description =
        detail is String ? detail.replaceAll(_token, '***') : '';
    if (code == 401) {
      return const DownloadException('请检查本机的 Telegram Bot Token。');
    }
    if (description.toUpperCase().contains('STICKERSET_INVALID')) {
      return const DownloadException('找不到该贴纸包，请检查包名或链接。');
    }
    if (code == 429) {
      final parameters = body['parameters'];
      final seconds = parameters is Map ? parameters['retry_after'] : null;
      final retry = seconds is int
          ? seconds
          : int.tryParse(response.headers.value('retry-after') ?? '');
      return DownloadException(
          'Telegram 请求频率受限。', Duration(seconds: retry ?? 0));
    }
    final transient = code is int && (code == 408 || code >= 500 && code < 600);
    return DownloadException('Telegram 返回 $code $description'.trimRight(),
        transient ? Duration.zero : null);
  }

  Future<T> _get<T>(
      Uri uri, Future<T> Function(HttpClientResponse) read) async {
    for (var attempt = 1;; attempt++) {
      _checkCancellation();
      DownloadException failure;
      try {
        final request = await _http.getUrl(uri).timeout(_networkTimeout);
        final response =
            await request.close().timeout(_networkTimeout, onTimeout: () {
          request.abort();
          throw TimeoutException('Telegram');
        });
        if (response.statusCode != HttpStatus.ok) {
          Map<String, dynamic> body = {};
          try {
            body = await _readJson(response);
          } on FormatException {
            // A proxy or file server can return a plain-text HTTP error.
          }
          throw _apiError(response, body);
        }
        return await read(response);
      } on DownloadException catch (error) {
        failure = error;
      } on TimeoutException {
        failure = const DownloadException('连接 Telegram 超时。', Duration.zero);
      } on FileSystemException {
        _checkCancellation();
        rethrow;
      } on IOException {
        // Transport exception strings can include the token in the request URL.
        failure =
            const DownloadException('连接 Telegram 失败，请检查网络或代理。', Duration.zero);
      } on FormatException {
        failure =
            const DownloadException('Telegram 返回了无法解析的数据。', Duration.zero);
      } on StateError {
        _checkCancellation();
        rethrow;
      }
      _checkCancellation();
      final delay = failure._retryAfter;
      if (attempt >= 3 || delay == null) throw failure;
      await _cancelled.future.timeout(
          delay > Duration.zero ? delay : Duration(seconds: attempt),
          onTimeout: () {});
    }
  }
}
