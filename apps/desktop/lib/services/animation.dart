import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:lottie/lottie.dart';

Future<String> _ffmpeg() async {
  final bundled = File.fromUri(
    File(Platform.resolvedExecutable).uri.resolve('media/ffmpeg.exe'),
  );
  if (await bundled.exists()) return bundled.path;
  for (var dir = Directory.current.absolute; ;) {
    final local = File.fromUri(
      dir.uri.resolve('.tools/ffmpeg-9.1-essentials_build/bin/ffmpeg.exe'),
    );
    if (await local.exists()) return local.path;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw const FormatException('找不到动画转换器，请完整解压便携包或运行项目的 prepare-media.ps1。');
}

Stream<List<int>> _renderFrames(
  LottieComposition composition,
  int width,
  int height,
  int count,
) async* {
  final drawable = LottieDrawable(composition);
  final bounds = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  for (var i = 0; i < count; i++) {
    drawable.setProgress(i / count);
    final recorder = ui.PictureRecorder();
    drawable.draw(ui.Canvas(recorder), bounds);
    final picture = recorder.endRecording();
    try {
      final frame = await picture.toImage(width, height);
      try {
        final data = await frame.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (data == null) throw const FormatException('无法读取动画帧。');
        yield Uint8List.sublistView(data);
      } finally {
        frame.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}

Future<void> writeAnimatedGif(
  File source,
  File destination, {
  int maxSide = 512,
}) async {
  final executable = await _ffmpeg();
  if (!source.path.toLowerCase().endsWith('.tgs')) {
    final filters =
        "fps=25,scale=w='min(iw,$maxSide)':h='min(ih,$maxSide)':force_original_aspect_ratio=decrease,";
    // The libvpx decoders preserve WebM's separate alpha plane.
    for (final decoder in ['libvpx-vp9', 'libvpx', null]) {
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
        await _encodeGif(executable, input, filters, destination);
        return;
      } on FormatException {
        if (decoder == null) rethrow;
      }
    }
    return;
  }
  try {
    final composition = await LottieComposition.fromBytes(
      await source.readAsBytes(),
      decoder: LottieComposition.decodeGZip,
    );
    final size = composition.bounds;
    final duration = composition.durationFrames / composition.frameRate;
    if (size.width <= 0 ||
        size.height <= 0 ||
        !duration.isFinite ||
        duration <= 0)
      throw const FormatException('TGS 画布或时长无效。');
    final scale = math.min(1.0, maxSide / math.max(size.width, size.height));
    final width = math.max(1, (size.width * scale).round()),
        height = math.max(1, (size.height * scale).round());
    final count = math.max(
      1,
      (duration * math.min(25.0, composition.frameRate)).round(),
    );
    final input = <String>[
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgba',
      '-video_size',
      '${width}x$height',
      '-framerate',
      (count / duration).toStringAsFixed(6),
      '-i',
      'pipe:0',
    ];
    await _encodeGif(
      executable,
      input,
      '',
      destination,
      frames: _renderFrames(composition, width, height, count),
    );
  } on Error catch (e) {
    // Lottie may report malformed JSON fields as type, range or state errors.
    if (e is OutOfMemoryError || e is StackOverflowError) rethrow;
    throw const FormatException('TGS 动画结构无效或无法渲染。');
  }
}

Future<void> _encodeGif(
  String executable,
  List<String> input,
  String filters,
  File destination, {
  Stream<List<int>>? frames,
}) async {
  final process = await Process.start(executable, [
    '-nostdin',
    '-hide_banner',
    '-loglevel',
    'error',
    '-xerror',
    '-y',
    ...input,
    '-filter_complex',
    '${filters}split[a][b];[a]palettegen=stats_mode=single:reserve_transparent=1[p];[b][p]paletteuse=new=1:dither=bayer[out]',
    '-map',
    '[out]',
    '-an',
    '-loop',
    '0',
    '-f',
    'gif',
    destination.absolute.path,
  ]);
  final errors = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final stdoutDone = process.stdout.drain<void>();
  final watchdog = Timer(const Duration(minutes: 2), () => process.kill());
  process.stdin.done.ignore();
  try {
    try {
      if (frames != null) await process.stdin.addStream(frames);
      await process.stdin.close();
    } on IOException {
      // A failed decoder can close the pipe early; report its diagnostic below.
    }
    final code = await process.exitCode;
    final diagnostic = (await errors).trim();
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
    process.kill();
    await process.exitCode;
    await stdoutDone;
    await errors;
  }
}

Future<Uint8List> animationPreview(File source) async {
  final dir = await Directory.systemTemp.createTemp('tgpictoqq-preview-');
  final gif = File.fromUri(dir.uri.resolve('preview.gif'));
  try {
    await writeAnimatedGif(source, gif, maxSide: 320);
    return await gif.readAsBytes();
  } finally {
    if (await gif.exists()) await gif.delete();
    await dir.delete();
  }
}
