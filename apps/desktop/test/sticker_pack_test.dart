import 'support/memory_bot_token_store.dart';
import 'support/wait_for_widget.dart';

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_desktop/app.dart';
import 'package:tgpictoqq_desktop/services/sticker_pack.dart';

Future<({int width, int height, Uint8List rgba})> pixels(File file) async {
  final codec = await ui.instantiateImageCodec(await file.readAsBytes());
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      return (
        width: frame.image.width,
        height: frame.image.height,
        rgba: Uint8List.sublistView(data!),
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory pack;
  setUp(() async {
    final cache = await Directory('.dart_tool').absolute.create(recursive: true);
    pack = await cache.createTemp('pack-test-');
    for (final ext in ['png', 'webp']) {
      await File('test/fixtures/static.$ext')
          .copy(File.fromUri(pack.uri.resolve('face.$ext')).path);
    }
    await File.fromUri(pack.uri.resolve('animation.tgs')).writeAsBytes([1]);
  });
  tearDown(() => pack.delete(recursive: true));

  test('exports actual transparent sources, skips animations and isolates each batch', () async {
    await Directory.fromUri(pack.uri.resolve('.partial-1/')).create();
    await File.fromUri(pack.uri.resolve('unfinished.part')).writeAsBytes([1]);
    await File.fromUri(pack.uri.resolve('video.WEBM')).writeAsBytes([1]);
    await File.fromUri(pack.uri.resolve('broken.png')).writeAsBytes([0, 1]);
    final items = await readStickerPack(pack);
    expect(items.map((s) => s.name), [
      'animation.tgs',
      'broken.png',
      'face.png',
      'face.webp',
      'video.WEBM',
    ]);
    final progress = <(int, int)>[];
    final first = await exportPng(
      pack,
      items,
      onProgress: (a, b) => progress.add((a, b)),
    );
    expect(first.exported, 2);
    expect(first.failures.single, contains('broken.png'));
    expect(progress, [(1, 3), (2, 3), (3, 3)]);
    final outputs = await first.directory!
        .list()
        .where((e) => e is File)
        .cast<File>()
        .toList();
    expect(
      outputs.map((f) => f.uri.pathSegments.last),
      unorderedEquals(['face.png', 'face (2).png']),
    );
    for (final output in outputs) {
      final source = output.uri.pathSegments.last == 'face.png'
          ? 'face.png'
          : 'face.webp';
      final original = await pixels(File.fromUri(pack.uri.resolve(source)));
      final converted = await pixels(output);
      expect((converted.width, converted.height), (96, 80));
      expect(converted.rgba, original.rgba);
      expect(converted.rgba[3], 0);
      expect(converted.rgba[(42 * 96 + 48) * 4 + 3], 255);
      expect((await output.readAsBytes()).take(8), [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ]);
    }
    final second = await exportPng(
      pack,
      items.where((s) => s.format == StickerFormat.webp),
    );
    expect(second.directory!.path, isNot(first.directory!.path));
    expect(await first.directory!.list().length, 2);
    expect((await readStickerPack(pack)).length, items.length);
    final unusable = await exportPng(
      pack,
      items.where((s) => s.name == 'broken.png'),
    );
    expect(unusable.directory, isNull);
    expect(unusable.failures, hasLength(1));
    final empty = await exportPng(pack, items.where((s) => !s.format.isStatic));
    expect(empty.directory, isNull);
    expect(
      await pack
          .list()
          .where((e) => e is Directory && e.path.contains('QQ-PNG-'))
          .length,
      2,
    );
  });

  testWidgets(
    'opens a local pack, filters, previews and exports selected stickers',
    (tester) async {
      tester.view.physicalSize = const Size(980, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        StickerApp(tokenStore: MemoryBotTokenStore(), environmentToken: ''),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('directory')), pack.path);
      await tester.tap(find.text('打开本地贴纸包'));
      await tester.pump();
      await waitForWidget(tester, find.text('此目录下没有子文件夹'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择此文件夹'));
      await tester.pump();
      await waitForWidget(tester, find.text('静态 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('动画 1'));
      await tester.pumpAndSettle();
      expect(find.text('animation.tgs'), findsOneWidget);
      expect(find.text('face.webp'), findsNothing);
      await tester.tap(find.text('静态 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('放大预览 face.webp'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('face.webp'));
      await tester.pump();
      expect(find.text('已选 1 张静态贴纸'), findsOneWidget);
      await tester.tap(find.text('全选静态'));
      await tester.pump();
      expect(find.text('已选 2 张静态贴纸'), findsOneWidget);
      await tester.tap(find.text('导出 PNG'));
      await tester.pump();
      await waitForWidget(tester, find.text('已导出 2 张 PNG'));
      expect(find.text('打开导出目录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
