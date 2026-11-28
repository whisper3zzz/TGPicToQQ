import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq/bot_token_store.dart';
import 'package:tgpictoqq/sticker_downloader.dart';

import 'src/folder_picker.dart';
import 'src/pack_screen.dart';

void main() => runApp(const StickerApp());

class StickerApp extends StatelessWidget {
  const StickerApp({
    super.key,
    this.createDownloader = StickerDownloader.new,
    this.tokenStore = const WindowsBotTokenStore(),
    this.environmentToken,
  });
  final StickerDownloader Function(String) createDownloader;
  final BotTokenStore tokenStore;
  final String? environmentToken;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: const Color(0xff196f87));
    return MaterialApp(
      title: 'TGPicToQQ · 贴纸下载器',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colors,
        fontFamily: 'Segoe UI',
        fontFamilyFallback: const ['Microsoft YaHei UI', 'Microsoft YaHei'],
        scaffoldBackgroundColor: const Color(0xfff4f7f8),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xfff8fafb),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xffc9d5d9)),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 16,
          ),
        ),
      ),
      home: DownloadScreen(
        createDownloader: createDownloader,
        tokenStore: tokenStore,
        environmentToken: environmentToken,
      ),
    );
  }
}

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({
    super.key,
    required this.createDownloader,
    this.tokenStore = const WindowsBotTokenStore(),
    this.environmentToken,
  });
  final StickerDownloader Function(String) createDownloader;
  final BotTokenStore tokenStore;
  final String? environmentToken;
  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  final _form = GlobalKey<FormState>();
  final _pack = TextEditingController();
  final _token = TextEditingController();
  final _output = TextEditingController();
  late final _environmentToken =
      (widget.environmentToken ??
              Platform.environment['TELEGRAM_BOT_TOKEN'] ??
              '')
          .trim();
  String? _savedToken, _tokenIssue;
  bool _unreadableToken = false;
  Future<void>? _tokenTask;
  bool get _remembersToken => _savedToken != null || _unreadableToken;
  bool get _editedSavedToken {
    final typed = _token.text.trim();
    return _remembersToken && typed.isNotEmpty && typed != _savedToken;
  }

  String get _effectiveToken {
    final typed = _token.text.trim();
    if (typed.isNotEmpty) return typed;
    return _environmentToken.isNotEmpty ? _environmentToken : _savedToken ?? '';
  }

  final _lines = <String>[];
  late final AppLifecycleListener _lifecycle;
  StickerDownloader? _client;
  Future<void>? _job;
  Directory? _saved;
  ({String name, Directory directory})? _retrySource;
  bool _stopping = false, _showToken = false, _error = false;
  int _done = 0;
  int? _total;
  String _status = '等待下载';
  bool get _busy => _client != null;

  @override
  void initState() {
    super.initState();
    _tokenTask = _restoreToken();
    final home = Platform.environment['USERPROFILE'];
    _output.text = home == null
        ? Directory('downloads').absolute.path
        : Directory.fromUri(Directory(home).uri.resolve('Downloads/TGPicToQQ'))
              .path;
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _client?.cancel();
        await _job;
        await _tokenTask;
        return AppExitResponse.exit;
      },
    );
  }

  Future<void> _restoreToken() async {
    try {
      final saved = await widget.tokenStore.read();
      if (!mounted) return;
      _savedToken = saved;
      if (saved != null && _environmentToken.isEmpty && _token.text.isEmpty) {
        _token.text = saved;
      }
    } on Exception {
      if (!mounted) return;
      _unreadableToken = true;
      _tokenIssue = '无法读取本机记录。可输入新 Token，或取消勾选以清除记录。';
    } finally {
      if (mounted) setState(() => _tokenTask = null);
    }
  }

  void _remember(String? token) {
    if (_busy || _tokenTask != null) return;
    setState(() {
      _tokenIssue = null;
      _tokenTask = _persistToken(token);
    });
  }

  Future<void> _persistToken(String? token) async {
    try {
      if (token == null) {
        await widget.tokenStore.forget();
      } else {
        await widget.tokenStore.save(token);
      }
      if (!mounted) return;
      if (token == null && _token.text.trim() == _savedToken) _token.clear();
      _showToken = false;
      _savedToken = token;
      _unreadableToken = false;
    } on Exception {
      if (mounted) {
        _tokenIssue = token == null ? '清除本机记录失败，请重试。' : '保存失败，请重试。当前输入仍可用于下载。';
      }
    } finally {
      if (mounted) setState(() => _tokenTask = null);
    }
  }

  String get _tokenHint {
    if (_tokenIssue case final issue?) return issue;
    if (_tokenTask != null) return '正在访问本机 Token…';
    if (_editedSavedToken) {
      return '点「保存更改」可替换记住的 Token。';
    }
    if (_environmentToken.isNotEmpty) return '留空时使用环境变量 TELEGRAM_BOT_TOKEN';
    if (_savedToken != null) return '已保存在当前 Windows 账户，下次启动可直接使用。';
    return '可在 Telegram 的 @BotFather 获取';
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _client?.cancel();
    _pack.dispose();
    _token.dispose();
    _output.dispose();
    super.dispose();
  }

  String? _validatePack(String? value) {
    try {
      parseStickerSetName(value ?? '');
      return null;
    } on FormatException {
      return '请输入贴纸包短名或有效的 Telegram 贴纸包链接';
    }
  }

  void _start({bool failedOnly = false}) {
    if (_busy || _tokenTask != null || !_form.currentState!.validate()) return;
    final client = widget.createDownloader(_effectiveToken);
    setState(() {
      _client = client;
      _saved = null;
      _stopping = false;
      _error = false;
      _done = 0;
      _total = null;
      _lines.clear();
      _status = failedOnly ? '正在读取本地失败记录…' : '正在读取贴纸包…';
    });
    _job = _download(
      client,
      parseStickerSetName(_pack.text),
      Directory(_output.text.trim()),
      failedOnly,
    );
  }

  Future<void> _download(
    StickerDownloader client,
    String name,
    Directory destination,
    bool failedOnly,
  ) async {
    try {
      final source = _retrySource;
      final result = await client.downloadSet(
        name,
        output: destination,
        failedOnly: failedOnly,
        retryDirectory:
            failedOnly &&
                source != null &&
                source.name == name &&
                source.directory.parent.path == destination.absolute.path
            ? source.directory
            : null,
        onProgress: (line) {
          if (mounted) setState(() => _lines.add(line));
        },
        onCount: (done, total) {
          if (mounted)
            setState(() {
              _done = done;
              _total = total;
              if (!_stopping)
                _status = failedOnly ? '正在重试 $name 的失败项' : '正在下载 $name';
            });
        },
      );
      if (mounted)
        setState(() {
          _saved = result.directory;
          _error = result.failed > 0;
          _status =
              failedOnly &&
                  result.downloaded + result.reused + result.failed == 0
              ? '没有需要重试的失败项。'
              : '已下载 ${result.downloaded} 张，复用 ${result.reused} 张，失败 ${result.failed} 张。';
        });
    } on DownloadCancelled {
      if (mounted) setState(() => _status = '已停止。再次下载可复用完整文件。');
    } on DownloadException catch (e) {
      _showFailure(e.message);
    } on FileSystemException catch (e) {
      _showFailure('无法读写保存位置。${e.osError?.message ?? e.message}');
    } catch (_) {
      _showFailure('未能完成下载，请重试。');
    } finally {
      client.close();
      if (mounted)
        setState(() {
          _client = null;
          _stopping = false;
        });
      _job = null;
    }
  }

  void _showFailure(String message) {
    if (mounted)
      setState(() {
        _error = true;
        _status = message;
        _lines.add(message);
      });
  }

  void _stop() {
    setState(() {
      _stopping = true;
      _status = '正在停止下载…';
    });
    _client?.cancel();
  }

  Future<void> _browse() async {
    final path = await pickFolder(context, _output.text.trim());
    if (mounted && path != null) _output.text = path;
  }

  Future<void> _viewPack(Directory directory) async {
    final retry = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PackScreen(directory: directory, allowRetry: !_busy),
      ),
    );
    await _tokenTask;
    if (!mounted || retry == null || _busy) return;
    _pack.text = retry;
    _retrySource = (name: retry, directory: directory.absolute);
    _output.text = directory.absolute.parent.path;
    if (_effectiveToken.isEmpty) {
      setState(() => _status = '填入 Bot Token 后，点击「仅重试失败项」。');
    }
    _start(failedOnly: true);
  }

  Future<void> _choosePack() async {
    final path = await pickFolder(
      context,
      _output.text.trim(),
      title: '打开本地贴纸包',
    );
    if (mounted && path != null) await _viewPack(Directory(path));
  }

  Widget _localPackButton() => OutlinedButton.icon(
    onPressed: _choosePack,
    icon: const Icon(Icons.photo_library_outlined),
    label: const Text('打开本地贴纸包'),
  );

  Future<void> _openFolder() async {
    final folder = _saved;
    if (folder == null) return;
    try {
      await openInExplorer(folder);
    } on ProcessException {
      _showFailure('请在文件资源管理器中打开 ${folder.path}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 840;
            return SingleChildScrollView(
              padding: EdgeInsets.all(wide ? 36 : 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(
                                Icons.layers_outlined,
                                color: Colors.white,
                                size: 28,
                              ),
                            ),
                          ),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Telegram 贴纸下载器',
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '同步整包原件，挑选贴纸导出 PNG 或 GIF',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (wide) _localPackButton(),
                        ],
                      ),
                      if (!wide) ...[
                        const SizedBox(height: 12),
                        _localPackButton(),
                      ],
                      const SizedBox(height: 26),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 5, child: _settings()),
                            const SizedBox(width: 20),
                            Expanded(flex: 4, child: _progress()),
                          ],
                        )
                      else ...[
                        _settings(),
                        const SizedBox(height: 16),
                        _progress(),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _settings() {
    final theme = Theme.of(context);
    final tokenEditable = !_busy && _tokenTask == null;
    final typed = _token.text.trim();
    return _Panel(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '下载设置',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 24),
            TextFormField(
              key: const Key('pack'),
              controller: _pack,
              enabled: !_busy,
              validator: _validatePack,
              decoration: const InputDecoration(
                labelText: '贴纸包链接或短名',
                hintText: 'https://t.me/addstickers/Animals',
                prefixIcon: Icon(Icons.link),
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 20),
            TextFormField(
              key: const Key('token'),
              controller: _token,
              enabled: tokenEditable,
              obscureText: !_showToken,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              onChanged: (_) => setState(() {}),
              validator: (_) => _effectiveToken.isEmpty
                  ? '请输入从 @BotFather 获取的 Bot Token'
                  : null,
              decoration: InputDecoration(
                labelText: 'Bot Token',
                prefixIcon: const Icon(Icons.key_outlined),
                helperText: _tokenHint,
                helperMaxLines: 2,
                helperStyle: _tokenIssue == null
                    ? null
                    : TextStyle(color: theme.colorScheme.error),
                suffixIcon: IconButton(
                  tooltip: _showToken ? '隐藏 Token' : '显示 Token',
                  onPressed: tokenEditable
                      ? () => setState(() => _showToken = !_showToken)
                      : null,
                  icon: Icon(
                    _showToken
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
              textInputAction: TextInputAction.next,
            ),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('在此电脑记住 Bot Token'),
                    tristate: _unreadableToken,
                    value: _unreadableToken ? null : _savedToken != null,
                    onChanged:
                        tokenEditable && (_remembersToken || typed.isNotEmpty)
                        ? (remember) =>
                              _remember(remember == true ? typed : null)
                        : null,
                  ),
                ),
                if (_editedSavedToken)
                  TextButton(
                    onPressed: tokenEditable ? () => _remember(typed) : null,
                    child: const Text('保存更改'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('directory'),
              controller: _output,
              enabled: !_busy,
              validator: (v) => (v ?? '').trim().isEmpty ? '请选择保存位置' : null,
              decoration: InputDecoration(
                labelText: '保存位置',
                prefixIcon: const Icon(Icons.folder_outlined),
                suffixIcon: IconButton(
                  tooltip: '选择保存文件夹',
                  onPressed: _busy ? null : _browse,
                  icon: const Icon(Icons.drive_folder_upload_outlined),
                ),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _stopping || _tokenTask != null
                  ? null
                  : (_busy ? _stop : _start),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
              icon: Icon(
                _busy ? Icons.stop_circle_outlined : Icons.download_rounded,
              ),
              label: Text(_busy ? '停止下载' : '下载整包'),
            ),
            TextButton.icon(
              onPressed: tokenEditable ? () => _start(failedOnly: true) : null,
              icon: const Icon(Icons.replay),
              label: const Text('仅重试失败项'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progress() {
    final theme = Theme.of(context);
    final total = _total;
    final fraction = total == null
        ? (_busy ? null : 0.0)
        : total == 0
        ? 0.0
        : _done / total;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '下载进度',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (total != null)
                Text('$_done / $total', style: theme.textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 18),
          LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Text(
              _status,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _error
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Divider(height: 1),
          const SizedBox(height: 16),
          Text('下载记录', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 135,
            child: _lines.isEmpty
                ? Align(
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.downloading_outlined,
                      size: 32,
                      color: theme.colorScheme.outlineVariant,
                    ),
                  )
                : ListView.separated(
                    itemCount: _lines.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => SelectableText(
                      _lines[_lines.length - 1 - i],
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              if (_saved case final directory?)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _viewPack(directory),
                  icon: const Icon(Icons.grid_view_outlined),
                  label: const Text('浏览贴纸'),
                ),
              OutlinedButton.icon(
                onPressed: _saved == null || _busy ? null : _openFolder,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('打开文件夹'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: Color(0xffdbe3e6)),
    ),
    child: Padding(padding: const EdgeInsets.all(24), child: child),
  );
}
