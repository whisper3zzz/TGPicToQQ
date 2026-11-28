import 'dart:io';

import 'package:tgpictoqq_core/tgpictoqq_core.dart';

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

enum ExportPreset {
  qqStandard('qq', 'QQ 兼容', '300px · 15fps · ≤1MB'),
  qqHd('hd', 'QQ 高清', '512px · 25fps · ≤2MB'),
  original('original', '原画', '512px · 25fps · 不限体积');

  const ExportPreset(this.cliKey, this.label, this.summary);

  final String cliKey;
  final String label;
  final String summary;

  static ExportPreset fromCliKey(String value) => switch (value.toLowerCase()) {
    'qq' || 'qq_standard' => qqStandard,
    'hd' || 'qq_hd' => qqHd,
    'original' => original,
    _ => throw FormatException('不支持的导出预设：$value（可选：qq、hd、original）。'),
  };
}

class ExportOptions {
  const ExportOptions({
    this.maxSide = 512,
    this.maxFps = 25,
    this.maxGifBytes,
    this.whiteBackground = false,
    this.concurrency = 2,
    this.ffmpegPath,
  });

  const ExportOptions.original({
    this.whiteBackground = false,
    this.concurrency = 2,
    this.ffmpegPath,
  }) : maxSide = 512,
       maxFps = 25,
       maxGifBytes = null;

  factory ExportOptions.fromPreset(
    ExportPreset preset, {
    bool whiteBackground = false,
    int concurrency = 2,
    String? ffmpegPath,
  }) => switch (preset) {
    ExportPreset.qqStandard => ExportOptions(
      maxSide: 300,
      maxFps: 15,
      maxGifBytes: 1024 * 1024,
      whiteBackground: whiteBackground,
      concurrency: concurrency,
      ffmpegPath: ffmpegPath,
    ),
    ExportPreset.qqHd => ExportOptions(
      maxSide: 512,
      maxFps: 25,
      maxGifBytes: 2 * 1024 * 1024,
      whiteBackground: whiteBackground,
      concurrency: concurrency,
      ffmpegPath: ffmpegPath,
    ),
    ExportPreset.original => ExportOptions.original(
      whiteBackground: whiteBackground,
      concurrency: concurrency,
      ffmpegPath: ffmpegPath,
    ),
  };

  final int maxSide;
  final int maxFps;
  final int? maxGifBytes;
  final bool whiteBackground;
  final int concurrency;
  final String? ffmpegPath;

  ExportOptions copyWith({
    int? maxSide,
    int? maxFps,
    int? maxGifBytes,
    bool? whiteBackground,
    int? concurrency,
    String? ffmpegPath,
  }) => ExportOptions(
    maxSide: maxSide ?? this.maxSide,
    maxFps: maxFps ?? this.maxFps,
    maxGifBytes: maxGifBytes ?? this.maxGifBytes,
    whiteBackground: whiteBackground ?? this.whiteBackground,
    concurrency: concurrency ?? this.concurrency,
    ffmpegPath: ffmpegPath ?? this.ffmpegPath,
  );
}

class FfmpegNotFoundException implements Exception {
  const FfmpegNotFoundException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ExportCancelled implements Exception {
  const ExportCancelled();
}

class ExportCancelToken {
  bool _cancelled = false;
  final Set<Process> _activeProcesses = {};

  bool get isCancelled => _cancelled;

  void throwIfCancelled() {
    if (_cancelled) throw const ExportCancelled();
  }

  void attachProcess(Process process) {
    if (_cancelled) {
      process.kill();
      throw const ExportCancelled();
    }
    _activeProcesses.add(process);
  }

  void detachProcess(Process process) {
    _activeProcesses.remove(process);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final process in _activeProcesses.toList()) {
      process.kill();
    }
    _activeProcesses.clear();
  }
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
  bool cancelled,
});
