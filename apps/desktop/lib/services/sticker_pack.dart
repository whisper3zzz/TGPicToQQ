import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:tgpictoqq_core/tgpictoqq_core.dart';

import 'animation.dart';

enum StickerFormat {
  webp,
  png,
  tgs,
  webm;

  bool get isStatic => this == png || this == webp;
}

class PackSticker {
  const PackSticker(this.file, this.format);

  final File file;
  final StickerFormat format;
  String get name => file.uri.pathSegments.last;
}

final _formats = {
  for (final format in StickerFormat.values) format.name: format,
};

typedef PackContents = ({
  List<PackSticker> stickers,
  String? name,
  int failures,
});

Future<List<PackSticker>> readStickerPack(Directory directory) async =>
    (await loadPack(directory)).stickers;

Future<PackContents> loadPack(Directory directory) async {
  final stickers = <PackSticker>[];
  final manifest = await LocalPack.read(directory);
  if (manifest != null) {
    for (final entry in manifest.entries) {
      final saved = entry.saved;
      if (saved == null || entry.failed) continue;
      final file = packFile(directory, saved.name);
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        stickers.add(PackSticker(file, _formats[saved.name.split('.').last]!));
      }
    }
    return (
      stickers: stickers,
      name: manifest.name,
      failures: manifest.entries.where((e) => e.failed).length,
    );
  }
  await for (final item in directory.list(followLinks: false)) {
    if (item is! File) continue;
    final name = item.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) continue;
    final format = _formats[name.substring(dot + 1).toLowerCase()];
    if (format != null) stickers.add(PackSticker(item, format));
  }
  stickers.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return (stickers: stickers, name: null, failures: 0);
}

typedef PngExport = ({
  Directory? directory,
  int exported,
  List<String> failures,
});
typedef StickerExport = ({
  Directory? directory,
  int png,
  int gif,
  List<String> failures,
});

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
  void Function(int completed, int total)? onProgress,
}) async {
  final images = selection.toList();
  final failures = <String>[];
  if (images.isEmpty)
    return (directory: null, png: 0, gif: 0, failures: failures);
  final directory = await pack.createTemp(
    images.every((item) => item.format.isStatic) ? 'QQ-PNG-' : 'QQ-Stickers-',
  );
  final partial = File.fromUri(directory.uri.resolve('.export.part'));
  final names = <String>{};
  var png = 0, gif = 0;
  try {
    for (final (index, sticker) in images.indexed) {
      try {
        final isStatic = sticker.format.isStatic;
        if (isStatic) {
          await partial.writeAsBytes(
            await _encodePng(sticker.file),
            flush: true,
          );
        } else {
          await writeAnimatedGif(sticker.file, partial);
        }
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
      } on FileSystemException catch (e) {
        failures.add('${sticker.name} · ${e.osError?.message ?? e.message}');
      } on FormatException catch (e) {
        failures.add('${sticker.name} · ${e.message}');
      } on Exception {
        failures.add('${sticker.name} · 无法解码该图片');
      }
      onProgress?.call(index + 1, images.length);
    }
  } finally {
    if (await partial.exists()) await partial.delete();
    if (png + gif == 0) await directory.delete();
  }
  return (
    directory: png + gif == 0 ? null : directory,
    png: png,
    gif: gif,
    failures: failures,
  );
}
