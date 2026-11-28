import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'models.dart';

Future<Directory> cacheDirectory(String bucket) async {
  final dir = Directory.fromUri(
    Directory.systemTemp.uri.resolve('tgpictoqq-cache/$bucket/'),
  );
  return dir.create(recursive: true);
}

String fileCacheKey(File source, [String suffix = '']) {
  final stat = source.statSync();
  final raw =
      '${source.absolute.path}|${stat.size}|${stat.modified.microsecondsSinceEpoch}|$suffix';
  var hash = 0xcbf29ce484222325;
  for (final code in utf8.encode(raw)) {
    hash ^= code;
    hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
  }
  return hash.toRadixString(16);
}

Future<String> findFfmpeg() async {
  final binary = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
  final bundled = File.fromUri(
    File(Platform.resolvedExecutable).uri.resolve('media/$binary'),
  );
  if (await bundled.exists()) return bundled.path;
  for (var dir = Directory.current.absolute; ;) {
    final local = File.fromUri(
      dir.uri.resolve('.tools/ffmpeg-9.1-essentials_build/bin/$binary'),
    );
    if (await local.exists()) return local.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  final pathEnv = Platform.environment['PATH'] ?? '';
  for (final entry in pathEnv.split(Platform.isWindows ? ';' : ':')) {
    if (entry.trim().isEmpty) continue;
    final candidate = File.fromUri(Directory(entry.trim()).uri.resolve(binary));
    if (await candidate.exists()) return candidate.path;
  }
  throw const FormatException('找不到动画转换器，请完整解压便携包或运行项目的 prepare-media.ps1。');
}

String buildGifFilterGraph(String prefixFilters, {required bool whiteBackground}) {
  if (whiteBackground) {
    return '${prefixFilters}format=rgba,split[bg][fg];'
        '[bg]format=rgb24,lutrgb=r=255:g=255:b=255[w];'
        '[w][fg]overlay=0:0:shortest=1,split[a][b];'
        '[a]palettegen=stats_mode=single[p];'
        '[b][p]paletteuse=new=1:dither=bayer[out]';
  }
  return '${prefixFilters}split[a][b];'
      '[a]palettegen=stats_mode=single:reserve_transparent=1[p];'
      '[b][p]paletteuse=new=1:dither=bayer[out]';
}

Future<void> encodeGifFromInput(
  String executable,
  List<String> input,
  String prefixFilters,
  File destination, {
  Stream<List<int>>? frames,
  bool whiteBackground = false,
  ExportCancelToken? cancelToken,
}) async {
  cancelToken?.throwIfCancelled();
  final process = await Process.start(executable, [
    '-nostdin',
    '-hide_banner',
    '-loglevel',
    'error',
    '-xerror',
    '-y',
    ...input,
    '-filter_complex',
    buildGifFilterGraph(prefixFilters, whiteBackground: whiteBackground),
    '-map',
    '[out]',
    '-an',
    '-loop',
    '0',
    '-f',
    'gif',
    destination.absolute.path,
  ]);
  cancelToken?.attachProcess(process);
  final errors = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final stdoutDone = process.stdout.drain<void>();
  final watchdog = Timer(const Duration(minutes: 2), () => process.kill());
  process.stdin.done.ignore();
  try {
    try {
      if (frames != null) {
        await process.stdin.addStream(
          frames.map((chunk) {
            cancelToken?.throwIfCancelled();
            return chunk;
          }),
        );
      }
      await process.stdin.close();
    } on IOException {
      // A failed decoder can close the pipe early; report its diagnostic below.
    }
    final code = await process.exitCode;
    final diagnostic = (await errors).trim();
    cancelToken?.throwIfCancelled();
    if (code != 0 ||
        !await destination.exists() ||
        await destination.length() == 0) {
      throw FormatException(
        diagnostic.isEmpty
            ? '动画转换失败。'
            : '动画转换失败 · ${diagnostic.split('\n').first}',
      );
    }
  } finally {
    watchdog.cancel();
    cancelToken?.detachProcess(process);
    process.kill();
    await process.exitCode;
    await stdoutDone;
    await errors;
  }
}

Future<void> runGifWithSizeBudget({
  required File destination,
  required ExportOptions options,
  required Future<void> Function(int maxSide, int maxFps, File target) render,
  ExportCancelToken? cancelToken,
}) async {
  final budget = options.maxGifBytes;
  var side = options.maxSide;
  var fps = options.maxFps;
  await render(side, fps, destination);
  if (budget == null) return;

  var bestSize = await destination.length();
  if (bestSize <= budget) return;

  final temp = File('${destination.path}.shrink');
  try {
    for (var attempt = 0; attempt < 3; attempt++) {
      cancelToken?.throwIfCancelled();
      final nextSide = math.max(120, (side * 0.78).round());
      final nextFps = math.max(8, (fps * 0.78).round());
      if (nextSide == side && nextFps == fps) break;
      side = nextSide;
      fps = nextFps;
      await render(side, fps, temp);
      final candidateSize = await temp.length();
      if (candidateSize < bestSize) {
        bestSize = candidateSize;
        if (await destination.exists()) await destination.delete();
        await temp.rename(destination.path);
      }
      if (bestSize <= budget) break;
    }
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

Future<void> convertWebmToGif(
  File source,
  File destination, {
  ExportOptions options = const ExportOptions.original(),
  ExportCancelToken? cancelToken,
}) async {
  final executable = await findFfmpeg();
  await runGifWithSizeBudget(
    destination: destination,
    options: options,
    cancelToken: cancelToken,
    render: (side, fps, target) async {
      final filters =
          "fps=$fps,scale=w='min(iw,$side)':h='min(ih,$side)':force_original_aspect_ratio=decrease,";
      // The libvpx decoders preserve WebM's separate alpha plane.
      for (final decoder in ['libvpx-vp9', 'libvpx', null]) {
        cancelToken?.throwIfCancelled();
        final input = [
          '-protocol_whitelist',
          'file',
          '-f',
          'matroska',
          if (decoder != null) ...['-c:v', decoder],
          '-i',
          source.absolute.path,
        ];
        try {
          await encodeGifFromInput(
            executable,
            input,
            filters,
            target,
            whiteBackground: options.whiteBackground,
            cancelToken: cancelToken,
          );
          return;
        } on ExportCancelled {
          rethrow;
        } on FormatException {
          if (decoder == null) rethrow;
        }
      }
    },
  );
}

Future<void> convertStaticToPngWithFfmpeg(
  File source,
  File destination, {
  ExportCancelToken? cancelToken,
}) async {
  cancelToken?.throwIfCancelled();
  final executable = await findFfmpeg();
  final process = await Process.start(executable, [
    '-nostdin',
    '-hide_banner',
    '-loglevel',
    'error',
    '-xerror',
    '-y',
    '-i',
    source.absolute.path,
    '-frames:v',
    '1',
    '-f',
    'image2',
    '-c:v',
    'png',
    destination.absolute.path,
  ]);
  cancelToken?.attachProcess(process);
  final errors = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final stdoutDone = process.stdout.drain<void>();
  final watchdog = Timer(const Duration(seconds: 30), () => process.kill());
  try {
    final code = await process.exitCode;
    final diagnostic = (await errors).trim();
    cancelToken?.throwIfCancelled();
    if (code != 0 ||
        !await destination.exists() ||
        await destination.length() == 0) {
      throw FormatException(
        diagnostic.isEmpty
            ? 'PNG 转换失败。'
            : 'PNG 转换失败 · ${diagnostic.split('\n').first}',
      );
    }
  } finally {
    watchdog.cancel();
    cancelToken?.detachProcess(process);
    process.kill();
    await process.exitCode;
    await stdoutDone;
    await errors;
  }
}

Future<File?> extractWebmThumbnail(
  File source,
  File destination, {
  int maxSide = 240,
}) async {
  if (await destination.exists() && await destination.length() > 0) {
    return destination;
  }
  final executable = await findFfmpeg();
  final temp = File('${destination.path}.part');
  try {
    for (final decoder in ['libvpx-vp9', 'libvpx', null]) {
      final result = await Process.run(executable, [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-protocol_whitelist',
        'file',
        '-f',
        'matroska',
        if (decoder != null) ...['-c:v', decoder],
        '-i',
        source.absolute.path,
        '-frames:v',
        '1',
        '-vf',
        "scale=w='min(iw,$maxSide)':h='min(ih,$maxSide)':force_original_aspect_ratio=decrease",
        '-f',
        'image2',
        '-c:v',
        'png',
        temp.absolute.path,
      ]);
      if (result.exitCode == 0 &&
          await temp.exists() &&
          await temp.length() > 0) {
        if (await destination.exists()) await destination.delete();
        await temp.rename(destination.path);
        return destination;
      }
    }
    return null;
  } on ProcessException {
    return null;
  } finally {
    if (await temp.exists()) {
      try {
        await temp.delete();
      } on FileSystemException {
        // Ignore cleanup failure.
      }
    }
  }
}
