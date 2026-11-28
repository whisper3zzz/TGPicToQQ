import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';
import 'package:tgpictoqq_desktop/app.dart';
import 'package:tgpictoqq_desktop/services/app_settings.dart';

import 'support/memory_bot_token_store.dart';
import 'support/wait_for_widget.dart';

class _Download extends StickerDownloader {
  _Download(super.token);
  final finished = Completer<DownloadSummary>();
  String? requested;
  bool retryOnly = false;
  Directory? retryFolder;
  late Directory directory;
  void Function(int, int)? count;

  @override
  Future<DownloadSummary> downloadSet(
    String reference, {
    required Directory output,
    bool failedOnly = false,
    Directory? retryDirectory,
    void Function(String)? onProgress,
    void Function(int, int)? onCount,
  }) {
    requested = reference;
    retryOnly = failedOnly;
    retryFolder = retryDirectory;
    directory = output;
    count = onCount;
    onCount?.call(1, 3);
    onProgress?.call('[1/3] 已下载 001.webp');
    return finished.future;
  }

  @override
  void cancel() {
    super.cancel();
    if (!finished.isCompleted)
      finished.completeError(const DownloadCancelled());
  }
}

void main() {
  final tokenField = find.byKey(const Key('token'));
  final remember = find.text('在此电脑记住 Bot Token');
  EditableText tokenInput(WidgetTester tester) => tester.widget<EditableText>(
    find.descendant(of: tokenField, matching: find.byType(EditableText)),
  );

  Future<void> openTokenForm(
    WidgetTester tester,
    MemoryBotTokenStore store, {
    String environment = '',
    void Function(String)? onUse,
  }) async {
    await tester.pumpWidget(
      StickerApp(
        key: UniqueKey(),
        tokenStore: store,
        environmentToken: environment,
        createDownloader: (token) {
          onUse?.call(token);
          final job = _Download(token);
          job.finished.complete((
            directory: Directory('fixture'),
            downloaded: 0,
            reused: 0,
            failed: 0,
          ));
          return job;
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'remembers only on request, restores masked, replaces and forgets across restarts',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryBotTokenStore();
      final used = <String>[];
      await openTokenForm(tester, store);
      await tester.enterText(tokenField, '123:fixture-session');
      await openTokenForm(tester, store);
      expect(tokenInput(tester).controller.text, isEmpty);
      await tester.enterText(tokenField, ' 123:fixture-first ');
      await tester.pump();
      await tester.tap(remember);
      await tester.pumpAndSettle();
      expect(store.value, '123:fixture-first');
      await openTokenForm(tester, store);
      expect(tokenInput(tester).obscureText, isTrue);
      expect(tokenInput(tester).controller.text, '123:fixture-first');
      await tester.enterText(tokenField, '456:fixture-second');
      await tester.pump();
      await tester.tap(find.text('保存更改'));
      await tester.pumpAndSettle();
      await openTokenForm(tester, store, onUse: used.add);
      await tester.enterText(find.byKey(const Key('pack')), 'Mixed');
      await tester.tap(find.text('下载整包'));
      await tester.pumpAndSettle();
      expect(used, ['456:fixture-second']);
      await tester.tap(remember);
      await tester.pumpAndSettle();
      expect(store.value, isNull);
      expect(tokenInput(tester).controller.text, isEmpty);
      await openTokenForm(tester, store);
      expect(tokenInput(tester).controller.text, isEmpty);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
    },
  );

  testWidgets('manual and environment overrides leave the saved token intact', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryBotTokenStore('123:fixture-saved');
    final used = <String>[];
    await openTokenForm(
      tester,
      store,
      environment: '123:fixture-env',
      onUse: used.add,
    );
    expect(tokenInput(tester).controller.text, isEmpty);
    await tester.enterText(find.byKey(const Key('pack')), 'Mixed');
    await tester.tap(find.text('下载整包'));
    await tester.pumpAndSettle();
    await tester.enterText(tokenField, '123:fixture-override');
    await tester.tap(find.text('仅重试失败项'));
    await tester.pumpAndSettle();
    expect(used, ['123:fixture-env', '123:fixture-override']);
    expect(store.value, '123:fixture-saved');
  });

  testWidgets('a storage error allows manual downloading and a later retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryBotTokenStore('123:fixture-old')..failRead = true;
    final used = <String>[];
    await openTokenForm(tester, store, onUse: used.add);
    expect(find.textContaining('无法读取本机记录'), findsOneWidget);
    store.failForget = true;
    await tester.tap(remember);
    await tester.pumpAndSettle();
    expect(find.textContaining('清除本机记录失败'), findsOneWidget);
    expect(store.value, '123:fixture-old');
    store.failForget = false;
    await tester.tap(remember);
    await tester.pumpAndSettle();
    store.failSave = true;
    await tester.enterText(tokenField, '456:fixture-manual');
    await tester.pump();
    await tester.tap(remember);
    await tester.pumpAndSettle();
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(store.value, isNull);
    await tester.enterText(find.byKey(const Key('pack')), 'Mixed');
    await tester.tap(find.text('下载整包'));
    await tester.pumpAndSettle();
    expect(used, ['456:fixture-manual']);
    store.failSave = false;
    await tester.tap(remember);
    await tester.pumpAndSettle();
    expect(store.value, '456:fixture-manual');
  });

  testWidgets('reopens a renamed local pack and retries its saved failures', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pack = (await tester.runAsync(() async {
      final cache = await Directory('.dart_tool').absolute.create(
        recursive: true,
      );
      final folder = await cache.createTemp('renamed-pack-');
      await LocalPack.metadata(folder).create();
      await LocalPack('RemotePack', [
        PackEntry('id', failed: true),
      ], {}).write(folder);
      return folder;
    }))!;
    addTearDown(() => pack.delete(recursive: true));
    final job = _Download('123:fixture');
    await tester.pumpWidget(
      StickerApp(
        createDownloader: (_) => job,
        tokenStore: MemoryBotTokenStore(),
        environmentToken: '',
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('token')), '123:fixture');
    await tester.enterText(find.byKey(const Key('directory')), pack.path);
    await tester.tap(find.text('打开本地贴纸包'));
    await tester.pump();
    await waitForWidget(tester, find.text('.tgpictoqq'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择此文件夹'));
    await tester.pump();
    await waitForWidget(tester, find.text('重试 1 张下载失败的贴纸'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试 1 张下载失败的贴纸'));
    await tester.pumpAndSettle();
    expect(job.requested, 'RemotePack');
    expect(job.retryOnly, isTrue);
    expect(job.retryFolder?.path, pack.path);
    job.finished.complete((
      directory: pack,
      downloaded: 1,
      reused: 0,
      failed: 0,
    ));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'validates a pack, shows progress, stops and finishes a subsequent download',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final jobs = <_Download>[];
      await tester.pumpWidget(
        StickerApp(
          tokenStore: MemoryBotTokenStore(),
          environmentToken: '',
          createDownloader: (token) {
            final job = _Download(token);
            jobs.add(job);
            return job;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载整包'));
      await tester.pump();
      expect(jobs, isEmpty);
      expect(find.text('请输入贴纸包短名或有效的 Telegram 贴纸包链接'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('pack')),
        'https://t.me/addstickers/Mixed',
      );
      await tester.enterText(find.byKey(const Key('token')), '123:fixture');
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('token'))).enabled,
        isTrue,
      );
      await tester.tap(find.text('下载整包'));
      await tester.pump();
      expect(jobs.single.requested, 'Mixed');
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text('[1/3] 已下载 001.webp'), findsOneWidget);
      await tester.tap(find.text('停止下载'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已停止'), findsOneWidget);
      await tester.tap(find.text('下载整包'));
      await tester.pump();
      jobs.last.count?.call(3, 3);
      jobs.last.finished.complete((
        directory: jobs.last.directory,
        downloaded: 2,
        reused: 1,
        failed: 0,
      ));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.textContaining('已下载 2 张，复用 1 张'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '浏览贴纸'), findsOneWidget);
      await tester.tap(find.text('仅重试失败项'));
      await tester.pump();
      expect(jobs.last.retryOnly, isTrue);
      jobs.last.finished.complete((
        directory: jobs.last.directory,
        downloaded: 0,
        reused: 0,
        failed: 0,
      ));
      await tester.pumpAndSettle();
      expect(find.text('没有需要重试的失败项。'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, '打开文件夹'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'opens and dismisses the Flutter folder picker at narrow widths',
    (tester) async {
      tester.view.physicalSize = const Size(560, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        StickerApp(tokenStore: MemoryBotTokenStore(), environmentToken: ''),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选择保存文件夹'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.widgetWithText(AlertDialog, '选择保存文件夹'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'supports proxy validation, multi-pack queue, theme toggle and update banner',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settingsStore = MemoryAppSettingsStore();
      final requestedPacks = <String>[];
      await tester.pumpWidget(
        StickerApp(
          tokenStore: MemoryBotTokenStore(),
          settingsStore: settingsStore,
          environmentToken: '123:fixture',
          checkForUpdates: (_) async => (
            version: '9.9.9',
            tagName: 'v9.9.9',
            url: Uri.https('github.com', '/whisper3zzz/TGPicToQQ/releases'),
          ),
          createClient: (token, {proxyUrl, concurrency = 4}) {
            final job = _Download(token);
            job.finished.complete((
              directory: Directory('fixture'),
              downloaded: 1,
              reused: 0,
              failed: 0,
            ));
            return _TrackingDownload(job, requestedPacks);
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('发现新版本 v9.9.9'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      expect(find.textContaining('发现新版本 v9.9.9'), findsNothing);

      await tester.tap(find.byKey(const Key('theme_toggle')));
      await tester.pumpAndSettle();
      expect(settingsStore.current.themeMode, ThemeMode.light);

      await tester.tap(find.text('网络代理与高级设置'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('proxy')),
        'socks5://127.0.0.1:1080',
      );
      await tester.tap(find.byKey(const Key('test_connection')));
      await tester.pump();
      expect(find.textContaining('暂仅支持 HTTP/HTTPS 代理'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('proxy')),
        'http://127.0.0.1:7890',
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const Key('pack')),
        'PackOne\nhttps://t.me/addstickers/PackTwo',
      );
      await tester.tap(find.text('下载整包'));
      await tester.pumpAndSettle();
      expect(requestedPacks, ['PackOne', 'PackTwo']);
      expect(find.textContaining('已完成 2 个包'), findsOneWidget);
    },
  );
}

class _TrackingDownload extends StickerDownloader {
  _TrackingDownload(this.inner, this.requestedPacks) : super('123:fixture');
  final _Download inner;
  final List<String> requestedPacks;

  @override
  Future<DownloadSummary> downloadSet(
    String reference, {
    required Directory output,
    bool failedOnly = false,
    Directory? retryDirectory,
    void Function(String)? onProgress,
    void Function(int, int)? onCount,
  }) {
    requestedPacks.add(reference);
    return inner.downloadSet(
      reference,
      output: output,
      failedOnly: failedOnly,
      retryDirectory: retryDirectory,
      onProgress: onProgress,
      onCount: onCount,
    );
  }
}
