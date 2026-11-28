import 'dart:io';
import 'dart:math' as math;

import 'ffmpeg.dart';
import 'models.dart';

typedef StickerConverter =
    Future<void> Function(
      PackSticker sticker,
      File destination,
      ExportOptions options,
      ExportCancelToken? cancelToken,
    );

/// Exports a selection of stickers into an isolated batch directory.
Future<StickerExport> exportStickerBatch(
  Directory pack,
  Iterable<PackSticker> selection, {
  ExportOptions options = const ExportOptions.original(),
  ExportCancelToken? cancelToken,
  StickerConverter? staticConverter,
  StickerConverter? animationConverter,
  void Function(int completed, int total)? onProgress,
}) async {
  final images = selection.toList();
  final failures = <String>[];
  if (images.isEmpty || cancelToken?.isCancelled == true) {
    return (
      directory: null,
      png: 0,
      gif: 0,
      failures: failures,
      cancelled: cancelToken?.isCancelled == true,
    );
  }

  final directory = await pack.createTemp(
    images.every((item) => item.format.isStatic) ? 'QQ-PNG-' : 'QQ-Stickers-',
  );
  final convertStatic =
      staticConverter ??
      (sticker, destination, opts, token) => convertStaticToPngWithFfmpeg(
        sticker.file,
        destination,
        ffmpegPath: opts.ffmpegPath,
        cancelToken: token,
      );
  final convertAnimation =
      animationConverter ??
      (sticker, destination, opts, token) =>
          convertWebmToGif(sticker.file, destination, options: opts, cancelToken: token);

  final names = <String>{};
  var png = 0, gif = 0, completed = 0;
  var cursor = 0;
  var wasCancelled = false;

  final workerCount = math.min(options.concurrency.clamp(1, 4), images.length);

  Future<void> runWorker() async {
    while (true) {
      if (cancelToken?.isCancelled == true) {
        wasCancelled = true;
        return;
      }
      if (cursor >= images.length) return;
      final index = cursor++;
      final sticker = images[index];
      final partial = File.fromUri(
        directory.uri.resolve('.export-$index.part'),
      );
      var succeeded = false;
      final isStatic = sticker.format.isStatic;
      try {
        if (isStatic) {
          await convertStatic(sticker, partial, options, cancelToken);
        } else {
          await convertAnimation(sticker, partial, options, cancelToken);
        }
        succeeded = true;
      } on ExportCancelled {
        wasCancelled = true;
      } on FfmpegNotFoundException catch (e) {
        failures.add('${sticker.name} · ${e.message.split('\n').first}');
      } on FileSystemException catch (e) {
        failures.add('${sticker.name} · ${e.osError?.message ?? e.message}');
      } on FormatException catch (e) {
        failures.add('${sticker.name} · ${e.message}');
      } on Exception {
        failures.add('${sticker.name} · 无法解码该图片');
      }

      if (succeeded) {
        final stem = sticker.name.substring(0, sticker.name.lastIndexOf('.'));
        final ext = isStatic ? 'png' : 'gif';
        var name = '$stem.$ext';
        for (var copy = 2; !names.add(name.toLowerCase()); copy++) {
          name = '$stem ($copy).$ext';
        }
        await partial.rename('${directory.path}${Platform.pathSeparator}$name');
        if (isStatic) {
          png++;
        } else {
          gif++;
        }
      } else if (await partial.exists()) {
        try {
          await partial.delete();
        } on FileSystemException {
          // Ignore temporary file cleanup error.
        }
      }
      if (!wasCancelled) {
        onProgress?.call(++completed, images.length);
      }
    }
  }

  try {
    await Future.wait([for (var i = 0; i < workerCount; i++) runWorker()]);
  } finally {
    if (png + gif == 0 && await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }

  return (
    directory: png + gif == 0 ? null : directory,
    png: png,
    gif: gif,
    failures: failures,
    cancelled: wasCancelled,
  );
}
