import 'dart:io';

import 'package:test/test.dart';
import 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart';

void main() {
  late Directory pack;
  final fixtures = Directory('../../apps/desktop/test/fixtures').absolute;

  setUp(() async {
    final cache = await Directory('.dart_tool').absolute.create(recursive: true);
    pack = await cache.createTemp('exporter-test-');
    await File.fromUri(
      fixtures.uri.resolve('static.webp'),
    ).copy(File.fromUri(pack.uri.resolve('static.webp')).path);
    await File.fromUri(
      fixtures.uri.resolve('motion.webm'),
    ).copy(File.fromUri(pack.uri.resolve('motion.webm')).path);
  });

  tearDown(() => pack.delete(recursive: true));

  test('converts webp to png, extracts thumbnail, and writes transparent/white-bg gifs', () async {
    final webp = File.fromUri(pack.uri.resolve('static.webp'));
    final pngOut = File.fromUri(pack.uri.resolve('out.png'));
    await convertStaticToPngWithFfmpeg(webp, pngOut);
    final pngBytes = await pngOut.readAsBytes();
    expect(pngBytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);

    final webm = File.fromUri(pack.uri.resolve('motion.webm'));
    final thumb = File.fromUri(pack.uri.resolve('thumb.png'));
    expect(await extractWebmThumbnail(webm, thumb), isNotNull);
    expect((await thumb.readAsBytes()).take(8), [137, 80, 78, 71, 13, 10, 26, 10]);

    final transparentGif = File.fromUri(pack.uri.resolve('transparent.gif'));
    await convertWebmToGif(
      webm,
      transparentGif,
      options: ExportOptions.fromPreset(ExportPreset.qqStandard),
    );
    expect(
      String.fromCharCodes((await transparentGif.readAsBytes()).take(6)),
      'GIF89a',
    );

    final whiteBgGif = File.fromUri(pack.uri.resolve('white.gif'));
    await convertWebmToGif(
      webm,
      whiteBgGif,
      options: ExportOptions.fromPreset(
        ExportPreset.qqStandard,
        whiteBackground: true,
      ),
    );
    expect(
      String.fromCharCodes((await whiteBgGif.readAsBytes()).take(6)),
      'GIF89a',
    );
  });

  test('auto-shrinks GIF when maxGifBytes budget is exceeded and supports cancellation', () async {
    final webm = File.fromUri(pack.uri.resolve('motion.webm'));
    final fullGif = File.fromUri(pack.uri.resolve('full.gif'));
    await convertWebmToGif(webm, fullGif, options: const ExportOptions.original());
    final fullSize = await fullGif.length();

    final shrunkGif = File.fromUri(pack.uri.resolve('shrunk.gif'));
    await convertWebmToGif(
      webm,
      shrunkGif,
      options: ExportOptions(
        maxSide: 512,
        maxFps: 25,
        maxGifBytes: (fullSize * 0.5).round(),
      ),
    );
    expect(await shrunkGif.length(), lessThan(fullSize));

    final token = ExportCancelToken()..cancel();
    final stickers = await readStickerPack(pack);
    final cancelled = await exportStickerBatch(
      pack,
      stickers,
      cancelToken: token,
    );
    expect(cancelled.cancelled, isTrue);
    expect(cancelled.directory, isNull);
  });

  test('findFfmpeg honors customPath and throws FfmpegNotFoundException when missing', () async {
    final resolved = await findFfmpeg();
    expect(await findFfmpeg(customPath: resolved), resolved);
    await expectLater(
      findFfmpeg(customPath: '${pack.path}${Platform.pathSeparator}missing-ffmpeg.exe'),
      throwsA(isA<FfmpegNotFoundException>()),
    );
  });
}
