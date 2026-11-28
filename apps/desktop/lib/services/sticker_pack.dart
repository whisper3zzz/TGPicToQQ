import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart';

import 'animation.dart';

export 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart'
    show
        ExportCancelToken,
        ExportCancelled,
        ExportOptions,
        ExportPreset,
        PackContents,
        PackSticker,
        PngExport,
        StickerExport,
        StickerFormat,
        cacheDirectory,
        fileCacheKey,
        loadPack,
        readStickerPack;

Future<Uint8List> _encodePng(File source) async {
  final codec = await ui.instantiateImageCodec(await source.readAsBytes());
  try {
    if (codec.frameCount != 1) throw const FormatException('多帧图片无法导出为静态 PNG');
    final frame = await codec.getNextFrame();
    try {
      final bytes = await frame.image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (bytes == null) throw const FormatException('无法编码 PNG');
      return Uint8List.sublistView(bytes);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<File> prepareClipboardStickerFile(
  PackSticker sticker, {
  ExportOptions options = const ExportOptions.original(),
}) async {
  final dir = await cacheDirectory('clipboard');
  final ext = sticker.format.isStatic ? 'png' : 'gif';
  final key = fileCacheKey(
    sticker.file,
    '${options.maxSide}_${options.maxFps}_${options.maxGifBytes}_${options.whiteBackground}',
  );
  final target = File.fromUri(dir.uri.resolve('$key.$ext'));
  if (await target.exists() && await target.length() > 0) return target;
  final pending = File('${target.path}.part');
  try {
    if (sticker.format.isStatic) {
      await pending.writeAsBytes(await _encodePng(sticker.file), flush: true);
    } else {
      await writeAnimatedGif(sticker.file, pending, options: options);
    }
    if (await target.exists()) await target.delete();
    await pending.rename(target.path);
    return target;
  } finally {
    if (await pending.exists()) await pending.delete();
  }
}

/// Each batch owns its output directory. A PNG becomes visible after its write completes.
Future<PngExport> exportPng(
  Directory pack,
  Iterable<PackSticker> selection, {
  void Function(int completed, int total)? onProgress,
}) async {
  final result = await exportStickers(
    pack,
    selection.where((s) => s.format.isStatic),
    onProgress: onProgress,
  );
  return (
    directory: result.directory,
    exported: result.png,
    failures: result.failures,
  );
}

Future<StickerExport> exportStickers(
  Directory pack,
  Iterable<PackSticker> selection, {
  ExportOptions options = const ExportOptions.original(),
  ExportCancelToken? cancelToken,
  void Function(int completed, int total)? onProgress,
}) => exportStickerBatch(
  pack,
  selection,
  options: options,
  cancelToken: cancelToken,
  onProgress: onProgress,
  staticConverter: (sticker, destination, _, token) async {
    token?.throwIfCancelled();
    await destination.writeAsBytes(await _encodePng(sticker.file), flush: true);
  },
  animationConverter: (sticker, destination, opts, token) => writeAnimatedGif(
    sticker.file,
    destination,
    options: opts,
    cancelToken: token,
  ),
);
