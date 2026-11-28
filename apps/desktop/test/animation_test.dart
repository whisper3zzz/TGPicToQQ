import 'support/wait_for_widget.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';
import 'package:tgpictoqq_desktop/screens/pack_screen.dart';
import 'package:tgpictoqq_desktop/services/sticker_pack.dart';

Future<void> checkGif(File file, int width, int height) async {
  final bytes = await file.readAsBytes();
  expect(String.fromCharCodes(bytes.take(6)), 'GIF89a');
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    expect(codec.frameCount, greaterThan(1));
    expect(codec.repetitionCount, -1);
    final frameSamples = <int>{};
    var duration = Duration.zero;
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      try {
        expect((frame.image.width, frame.image.height), (width, height));
        duration += frame.duration;
        final rgba = (await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        expect(rgba.getUint8(3), 0, reason: 'Transparent background lost');
        final sample = <int>[
          for (var y = 8; y < height; y += 24)
            for (var x = 8; x < width; x += 24)
              rgba.getUint32((y * width + x) * 4),
        ];
        expect(
          sample.any((v) => v & 255 != 0),
          isTrue,
          reason: 'All sampled pixels are transparent',
        );
        frameSamples.add(Object.hashAll(sample));
      } finally {
        frame.image.dispose();
      }
    }
    expect(
      frameSamples.length,
      greaterThan(1),
      reason: 'Every frame showed the same image',
    );
    expect(duration.inMilliseconds, closeTo(1000, 100));
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory pack;
  setUp(() async {
    final cache = await Directory('.dart_tool').absolute.create(recursive: true);
    pack = await cache.createTemp('animation-test-');
    for (final name in ['static.png', 'motion.tgs', 'motion.webm']) {
      await File('test/fixtures/$name').copy(packFile(pack, name).path);
    }
  });
  tearDown(() => pack.delete(recursive: true));

  test(
    'exports moving, transparent, looping TGS and VP9 alongside PNG',
    () async {
      await packFile(pack, 'bad.tgs').writeAsBytes([1, 2, 3]);
      await packFile(
        pack,
        'malformed.tgs',
      ).writeAsBytes(gzip.encode('{"w":{},"layers":27}'.codeUnits));
      final result = await exportStickers(pack, await readStickerPack(pack));
      expect(
        (result.png, result.gif),
        (1, 2),
        reason: result.failures.join('\n'),
      );
      expect(result.failures, hasLength(2));
      expect(
        result.failures.join('\n'),
        allOf(contains('bad.tgs'), contains('malformed.tgs')),
      );
      await checkGif(packFile(result.directory!, 'motion.gif'), 512, 512);
      await checkGif(packFile(result.directory!, 'motion (2).gif'), 512, 426);
      expect(await result.directory!.list().length, 3);
    },
  );

  test(
    'catalog uses the synchronized manifest order and ignores unmanaged files',
    () async {
      final saved = SavedSticker('001_x.png', 10, '0' * 64);
      final saved2 = SavedSticker('002_y.tgs', 10, '0' * 64);
      await File('test/fixtures/static.png')
          .copy(packFile(pack, saved.name).path);
      await File('test/fixtures/motion.tgs')
          .copy(packFile(pack, saved2.name).path);
      await LocalPack.metadata(pack).create();
      await LocalPack('Pack', [
        PackEntry('y', saved: saved2),
        PackEntry('gone', failed: true),
        PackEntry('x', saved: saved),
      ], {}).write(pack);
      expect((await readStickerPack(pack)).map((s) => s.name), [
        saved2.name,
        saved.name,
      ]);
    },
  );

  testWidgets(
    'exports an entire WebM-only pack as GIF from the initial gallery',
    (tester) async {
      final videos = (await tester.runAsync(() async {
        final dir = await pack.createTemp('videos-');
        for (final name in ['one.webm', 'two.webm']) {
          await packFile(pack, 'motion.webm').copy(packFile(dir, name).path);
        }
        return dir;
      }))!;
      await tester.pumpWidget(MaterialApp(home: PackScreen(directory: videos)));
      final export = find.widgetWithText(FilledButton, '导出全部 GIF');
      await waitForWidget(tester, export);
      expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
      await tester.tap(export);
      await tester.pump();
      await waitForWidget(tester, find.text('已导出 2 张 GIF'));
      final outputs = await tester.runAsync(
        () => videos
            .list(recursive: true)
            .where((f) => f is File && f.path.endsWith('.gif'))
            .length,
      );
      expect(outputs, 2);
    },
  );

  testWidgets(
    'plays a video sticker and exports a mixed selection from the gallery',
    (tester) async {
      tester.view.physicalSize = const Size(960, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: PackScreen(directory: pack)));
      await waitForWidget(tester, find.text('全部 3'));
      await tester.tap(find.byTooltip('播放动画 motion.webm'));
      await tester.pump();
      await waitForWidget(
        tester,
        find.byWidgetPredicate(
          (w) => w is Image && w.semanticLabel == '循环动画预览',
        ),
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('motion.webm'));
      await tester.pump();
      expect(find.text('导出 GIF'), findsOneWidget);
      await tester.tap(find.text('static.png'));
      await tester.pump();
      await tester.tap(find.text('导出 PNG 和 GIF'));
      await tester.pump();
      await waitForWidget(tester, find.text('已导出 1 张 PNG、1 张 GIF'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders Lottie TGS preview and exports with QQ preset and white background',
    (tester) async {
      tester.view.physicalSize = const Size(960, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: PackScreen(directory: pack)));
      await waitForWidget(tester, find.text('全部 3'));
      await tester.tap(find.byTooltip('播放动画 motion.tgs'));
      await tester.pump();
      await waitForWidget(tester, find.byType(Lottie));
      await tester.tap(find.text('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(Lottie), findsNothing);

      await tester.tap(find.text('QQ 高清'));
      await tester.pump();
      await tester.tap(find.text('白底'));
      await tester.pump();
      await tester.tap(find.text('motion.tgs'));
      await tester.pump();
      await tester.tap(find.text('导出 GIF'));
      await tester.pump();
      await waitForWidget(tester, find.text('已导出 1 张 GIF'));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'supports QQ presets, white background matte, and export cancellation',
    () async {
      final items = (await readStickerPack(pack))
          .where((s) => !s.format.isStatic)
          .toList();
      final result = await exportStickers(
        pack,
        items,
        options: ExportOptions.fromPreset(
          ExportPreset.qqStandard,
          whiteBackground: true,
        ),
      );
      expect(result.gif, 2);
      expect(result.failures, isEmpty);
      for (final file in await result.directory!
          .list()
          .where((e) => e is File)
          .cast<File>()
          .toList()) {
        final codec = await ui.instantiateImageCodec(await file.readAsBytes());
        try {
          final frame = await codec.getNextFrame();
          try {
            final rgba = (await frame.image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            expect(
              rgba.getUint8(3),
              255,
              reason: 'Opaque white background lost for ${file.path}',
            );
            expect(
              rgba.getUint8(0),
              greaterThanOrEqualTo(240),
              reason: 'Background not white (R) for ${file.path}',
            );
            expect(
              rgba.getUint8(1),
              greaterThanOrEqualTo(240),
              reason: 'Background not white (G) for ${file.path}',
            );
            expect(
              rgba.getUint8(2),
              greaterThanOrEqualTo(240),
              reason: 'Background not white (B) for ${file.path}',
            );
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }

      final token = ExportCancelToken()..cancel();
      final cancelled = await exportStickers(
        pack,
        items,
        options: ExportOptions.fromPreset(
          ExportPreset.qqStandard,
          whiteBackground: true,
        ),
        cancelToken: token,
      );
      expect(cancelled.cancelled, isTrue);
      expect(cancelled.directory, isNull);
    },
  );
}
