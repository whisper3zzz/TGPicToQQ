import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:lottie/lottie.dart';
import 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart';

class _AsyncLimiter {
  _AsyncLimiter(this.limit);
  final int limit;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue();

  Future<T> run<T>(Future<T> Function() action) async {
    if (_active >= limit) {
      final gate = Completer<void>();
      _waiters.addLast(gate);
      await gate.future;
    }
    _active++;
    try {
      return await action();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }
}

final _thumbLimiter = _AsyncLimiter(2);

Stream<List<int>> _renderFrames(
  LottieComposition composition,
  int width,
  int height,
  int count, {
  ExportCancelToken? cancelToken,
}) async* {
  final drawable = LottieDrawable(composition);
  final bounds = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  for (var i = 0; i < count; i++) {
    cancelToken?.throwIfCancelled();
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
  ExportOptions? options,
  ExportCancelToken? cancelToken,
}) async {
  final effective = options ?? ExportOptions(maxSide: maxSide);
  if (!source.path.toLowerCase().endsWith('.tgs')) {
    await convertWebmToGif(
      source,
      destination,
      options: effective,
      cancelToken: cancelToken,
    );
    return;
  }
  final executable = await findFfmpeg();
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
        duration <= 0) {
      throw const FormatException('TGS 画布或时长无效。');
    }

    await runGifWithSizeBudget(
      destination: destination,
      options: effective,
      cancelToken: cancelToken,
      render: (side, fps, target) async {
        final scale = math.min(
          1.0,
          side / math.max(size.width, size.height),
        );
        final width = math.max(1, (size.width * scale).round());
        final height = math.max(1, (size.height * scale).round());
        final count = math.max(
          1,
          (duration * math.min(fps.toDouble(), composition.frameRate)).round(),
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
        await encodeGifFromInput(
          executable,
          input,
          '',
          target,
          frames: _renderFrames(
            composition,
            width,
            height,
            count,
            cancelToken: cancelToken,
          ),
          whiteBackground: effective.whiteBackground,
          cancelToken: cancelToken,
        );
      },
    );
  } on ExportCancelled {
    rethrow;
  } on Error catch (e) {
    // Lottie may report malformed JSON fields as type, range or state errors.
    if (e is OutOfMemoryError || e is StackOverflowError) rethrow;
    throw const FormatException('TGS 动画结构无效或无法渲染。');
  }
}

Future<Uint8List?> animationThumbnail(File source, {int maxSide = 240}) {
  return _thumbLimiter.run(() async {
    try {
      final dir = await cacheDirectory('thumbs');
      final cached = File.fromUri(
        dir.uri.resolve('${fileCacheKey(source, 't$maxSide')}.png'),
      );
      if (await cached.exists() && await cached.length() > 0) {
        return await cached.readAsBytes();
      }
      if (!source.path.toLowerCase().endsWith('.tgs')) {
        final out = await extractWebmThumbnail(source, cached, maxSide: maxSide);
        if (out == null) return null;
        return await out.readAsBytes();
      }
      final composition = await LottieComposition.fromBytes(
        await source.readAsBytes(),
        decoder: LottieComposition.decodeGZip,
      );
      final size = composition.bounds;
      if (size.width <= 0 || size.height <= 0) return null;
      final scale = math.min(1.0, maxSide / math.max(size.width, size.height));
      final width = math.max(1, (size.width * scale).round());
      final height = math.max(1, (size.height * scale).round());
      final drawable = LottieDrawable(composition)..setProgress(0);
      final recorder = ui.PictureRecorder();
      drawable.draw(
        ui.Canvas(recorder),
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      );
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(width, height);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) return null;
          final bytes = Uint8List.sublistView(data);
          final pending = File('${cached.path}.part');
          await pending.writeAsBytes(bytes, flush: true);
          if (await cached.exists()) await cached.delete();
          await pending.rename(cached.path);
          return bytes;
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    } on Exception {
      return null;
    } on Error {
      return null;
    }
  });
}

Future<Uint8List> animationPreview(File source) async {
  final dir = await cacheDirectory('previews');
  final gif = File.fromUri(dir.uri.resolve('${fileCacheKey(source, 'p320')}.gif'));
  if (await gif.exists() && await gif.length() > 0) {
    return await gif.readAsBytes();
  }
  final temp = File('${gif.path}.part');
  try {
    await writeAnimatedGif(source, temp, maxSide: 320);
    if (await gif.exists()) await gif.delete();
    await temp.rename(gif.path);
    return await gif.readAsBytes();
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}
