import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

import '../services/app_settings.dart';
import '../services/sticker_pack.dart';
import '../widgets/folder_picker.dart';
import 'pack_screen.dart';

typedef _LocalPackItem = ({
  String name,
  Directory directory,
  int count,
  int failures,
});

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({
    super.key,
    this.createDownloader,
    this.createClient,
    this.tokenStore = const WindowsBotTokenStore(),
    this.environmentToken,
    this.settings = const AppSettings(),
    this.onSettingsChanged,
    this.availableUpdate,
    this.onDismissUpdate,
  });

  final StickerDownloader Function(String)? createDownloader;
  final StickerDownloader Function(
    String token, {
    String? proxyUrl,
    int concurrency,
  })?
  createClient;
  final BotTokenStore tokenStore;
  final String? environmentToken;
  final AppSettings settings;
  final ValueChanged<AppSettings>? onSettingsChanged;
  final ReleaseInfo? availableUpdate;
  final VoidCallback? onDismissUpdate;

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  final _form = GlobalKey<FormState>();
  final _pack = TextEditingController();
  final _token = TextEditingController();
  final _output = TextEditingController();
  final _proxy = TextEditingController();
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
  bool _testingConnection = false;
  String? _connectionStatus;
  bool _connectionOk = false;
  bool _outputEdited = false;
  bool _proxyEdited = false;
  int _done = 0;
  int? _total;
  String _status = '等待下载';
  List<_LocalPackItem> _localPacks = const [];
  bool _scanningPacks = false;
  int _scanGeneration = 0;

  bool get _busy => _client != null;

  static String _defaultOutputPath() {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    return home == null
        ? Directory('downloads').absolute.path
        : Directory.fromUri(
            Directory(home).uri.resolve('Downloads/TGPicToQQ'),
          ).path;
  }

  @override
  void initState() {
    super.initState();
    _tokenTask = _restoreToken();
    _output.text =
        widget.settings.outputDirectory ?? _defaultOutputPath();
    _proxy.text = widget.settings.proxyUrl;
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _client?.cancel();
        await _job;
        await _tokenTask;
        return AppExitResponse.exit;
      },
    );
    _scanLocalPacks();
  }

  @override
  void didUpdateWidget(covariant DownloadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_outputEdited &&
        widget.settings.outputDirectory != oldWidget.settings.outputDirectory &&
        widget.settings.outputDirectory != null &&
        widget.settings.outputDirectory != _output.text) {
      _output.text = widget.settings.outputDirectory!;
      _scanLocalPacks();
    }
    if (!_proxyEdited &&
        widget.settings.proxyUrl != oldWidget.settings.proxyUrl &&
        widget.settings.proxyUrl != _proxy.text) {
      _proxy.text = widget.settings.proxyUrl;
    }
  }

  StickerDownloader _buildClient(String token, {String? proxyUrl}) {
    if (widget.createDownloader case final legacy?) {
      return legacy(token);
    }
    final factory = widget.createClient ?? StickerDownloader.new;
    return factory(
      token,
      proxyUrl: proxyUrl,
      concurrency: widget.settings.concurrency,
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
        _tokenIssue = token == null
            ? '清除本机记录失败，请重试。'
            : '保存失败，请重试。当前输入仍可用于下载。';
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
    if (_savedToken != null) return '已保存在当前系统账户，下次启动可直接使用。';
    return '可在 Telegram 的 @BotFather 获取';
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _client?.cancel();
    _pack.dispose();
    _token.dispose();
    _output.dispose();
    _proxy.dispose();
    super.dispose();
  }

  List<String> _parseReferences(String raw) {
    final parts = raw
        .split(RegExp(r'\s+'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      parseStickerSetName('');
    }
    return [for (final part in parts) parseStickerSetName(part)];
  }

  String? _validatePack(String? value) {
    try {
      _parseReferences(value ?? '');
      return null;
    } on FormatException {
      return '请输入贴纸包短名或有效的 Telegram 贴纸包链接';
    }
  }

  String? _validateProxy(String? value) {
    try {
      normalizeProxyUrl(value);
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }

  Future<void> _scanLocalPacks() async {
    final generation = ++_scanGeneration;
    final rootPath = _output.text.trim();
    if (rootPath.isEmpty) {
      if (mounted) setState(() => _localPacks = const []);
      return;
    }
    if (mounted) setState(() => _scanningPacks = true);
    final found = <_LocalPackItem>[];
    try {
      final root = Directory(rootPath);
      if (await root.exists()) {
        final children = await root
            .list(followLinks: false)
            .where((e) => e is Directory)
            .cast<Directory>()
            .toList();
        children.sort(
          (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
        );
        for (final dir in children) {
          if (generation != _scanGeneration) return;
          final folderName = dir.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .lastOrNull;
          if (folderName == null ||
              folderName.startsWith('.') ||
              folderName.startsWith('QQ-')) {
            continue;
          }
          try {
            final pack = await loadPack(dir);
            if (pack.name != null || pack.stickers.isNotEmpty) {
              found.add((
                name: pack.name ?? folderName,
                directory: dir,
                count: pack.stickers.length,
                failures: pack.failures,
              ));
            }
          } on FormatException {
            // Skip malformed folders during passive scan.
          } on FileSystemException {
            // Skip unreadable folders.
          }
          if (found.length >= 24) break;
        }
      }
    } on FileSystemException {
      // Ignore invalid paths typed mid-edit.
    } finally {
      if (mounted && generation == _scanGeneration) {
        setState(() {
          _localPacks = found;
          _scanningPacks = false;
        });
      }
    }
  }

  Future<void> _testConnection() async {
    if (_busy || _testingConnection || _tokenTask != null) return;
    final token = _effectiveToken;
    if (token.isEmpty) {
      setState(() {
        _connectionOk = false;
        _connectionStatus = '请先输入 Bot Token';
      });
      return;
    }
    String? proxyUrl;
    try {
      proxyUrl = normalizeProxyUrl(_proxy.text);
    } on FormatException catch (e) {
      setState(() {
        _connectionOk = false;
        _connectionStatus = e.message;
      });
      return;
    }

    setState(() {
      _testingConnection = true;
      _connectionStatus = '正在连接 Telegram…';
      _connectionOk = false;
    });
    final client = _buildClient(token, proxyUrl: proxyUrl);
    try {
      final info = await client.verifyToken();
      if (!mounted) return;
      final label = info.username.isNotEmpty
          ? '@${info.username}'
          : info.firstName;
      setState(() {
        _connectionOk = true;
        _connectionStatus = '连接正常：$label';
      });
    } on DownloadException catch (e) {
      if (mounted) {
        setState(() {
          _connectionOk = false;
          _connectionStatus = e.message;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _connectionOk = false;
          _connectionStatus = '连接失败，请检查代理或网络。';
        });
      }
    } finally {
      client.close();
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  void _start({bool failedOnly = false}) {
    if (_busy || _tokenTask != null || !_form.currentState!.validate()) return;
    final names = _parseReferences(_pack.text);
    final proxyUrl = normalizeProxyUrl(_proxy.text);
    final destination = Directory(_output.text.trim());
    widget.onSettingsChanged?.call(
      widget.settings.copyWith(
        outputDirectory: destination.path,
        proxyUrl: _proxy.text.trim(),
      ),
    );
    final client = _buildClient(_effectiveToken, proxyUrl: proxyUrl);
    setState(() {
      _client = client;
      _saved = null;
      _stopping = false;
      _error = false;
      _done = 0;
      _total = null;
      _lines.clear();
      _status = failedOnly
          ? '正在读取本地失败记录…'
          : (names.length > 1
                ? '正在排队下载 ${names.length} 个贴纸包…'
                : '正在读取贴纸包…');
    });
    _job = _download(client, names, destination, failedOnly);
  }

  Future<void> _download(
    StickerDownloader client,
    List<String> names,
    Directory destination,
    bool failedOnly,
  ) async {
    try {
      final source = _retrySource;
      var totalDownloaded = 0;
      var totalReused = 0;
      var totalFailed = 0;
      Directory? lastSaved;

      for (var index = 0; index < names.length; index++) {
        final name = names[index];
        final multi = names.length > 1;
        if (multi && mounted) {
          setState(() {
            _lines.add('--- 开始同步 ($index/${names.length} -> ${index + 1}/${names.length}) $name ---');
          });
        }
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
            if (mounted) {
              setState(() {
                _done = done;
                _total = total;
                if (!_stopping) {
                  final prefix = multi ? '(${index + 1}/${names.length}) ' : '';
                  _status = failedOnly
                      ? '${prefix}正在重试 $name 的失败项'
                      : '${prefix}正在下载 $name';
                }
              });
            }
          },
        );
        lastSaved = result.directory;
        totalDownloaded += result.downloaded;
        totalReused += result.reused;
        totalFailed += result.failed;
      }

      if (mounted) {
        setState(() {
          _saved = lastSaved;
          _error = totalFailed > 0;
          if (names.length > 1) {
            _status =
                '已完成 ${names.length} 个包：已下载 $totalDownloaded 张，复用 $totalReused 张，失败 $totalFailed 张。';
          } else {
            _status =
                failedOnly && totalDownloaded + totalReused + totalFailed == 0
                ? '没有需要重试的失败项。'
                : '已下载 $totalDownloaded 张，复用 $totalReused 张，失败 $totalFailed 张。';
          }
        });
      }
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
      if (mounted) {
        setState(() {
          _client = null;
          _stopping = false;
        });
        _scanLocalPacks();
      }
      _job = null;
    }
  }

  void _showFailure(String message) {
    if (mounted) {
      setState(() {
        _error = true;
        _status = message;
        _lines.add(message);
      });
    }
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
    if (mounted && path != null) {
      _outputEdited = true;
      _output.text = path;
      widget.onSettingsChanged?.call(
        widget.settings.copyWith(outputDirectory: path),
      );
      await _scanLocalPacks();
    }
  }

  Future<void> _viewPack(Directory directory) async {
    final retry = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PackScreen(
          directory: directory,
          allowRetry: !_busy,
          exportPreset: widget.settings.exportPreset,
          whiteBackground: widget.settings.whiteBackground,
          onExportPresetChanged: (preset) => widget.onSettingsChanged?.call(
            widget.settings.copyWith(exportPreset: preset),
          ),
          onWhiteBackgroundChanged: (whiteBg) => widget.onSettingsChanged?.call(
            widget.settings.copyWith(whiteBackground: whiteBg),
          ),
        ),
      ),
    );
    await _tokenTask;
    if (!mounted) return;
    _scanLocalPacks();
    if (retry == null || _busy) return;
    _pack.text = retry;
    _retrySource = (name: retry, directory: directory.absolute);
    _outputEdited = true;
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

  void _cycleThemeMode() {
    final next = switch (widget.settings.themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    widget.onSettingsChanged?.call(widget.settings.copyWith(themeMode: next));
  }

  Widget _themeToggleButton() {
    final (icon, label) = switch (widget.settings.themeMode) {
      ThemeMode.system => (Icons.brightness_auto_outlined, '主题：跟随系统'),
      ThemeMode.light => (Icons.light_mode_outlined, '主题：浅色'),
      ThemeMode.dark => (Icons.dark_mode_outlined, '主题：深色'),
    };
    return IconButton(
      key: const Key('theme_toggle'),
      tooltip: label,
      onPressed: _cycleThemeMode,
      icon: Icon(icon),
    );
  }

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
                      if (widget.availableUpdate case final release?) ...[
                        _UpdateBanner(
                          release: release,
                          onDownload: () => openExternalUrl(release.url),
                          onDismiss: widget.onDismissUpdate,
                        ),
                        const SizedBox(height: 16),
                      ],
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.asset(
                              'assets/tgpictoqq.png',
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover,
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
                          _themeToggleButton(),
                          if (wide) ...[
                            const SizedBox(width: 8),
                            _localPackButton(),
                          ],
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
                      const SizedBox(height: 20),
                      _localLibrary(),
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
              minLines: 1,
              maxLines: 4,
              validator: _validatePack,
              decoration: const InputDecoration(
                labelText: '贴纸包链接或短名',
                hintText: 'https://t.me/addstickers/Animals（支持换行批量输入）',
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
              onChanged: (_) => _outputEdited = true,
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
            const SizedBox(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(
                '网络代理与高级设置',
                style: theme.textTheme.titleSmall,
              ),
              children: [
                TextFormField(
                  key: const Key('proxy'),
                  controller: _proxy,
                  enabled: !_busy,
                  onChanged: (value) {
                    _proxyEdited = true;
                    widget.onSettingsChanged?.call(
                      widget.settings.copyWith(proxyUrl: value.trim()),
                    );
                  },
                  validator: _validateProxy,
                  decoration: const InputDecoration(
                    labelText: 'HTTP 代理（可选）',
                    hintText: 'http://127.0.0.1:7890',
                    prefixIcon: Icon(Icons.lan_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      key: const Key('test_connection'),
                      onPressed: _busy || _testingConnection
                          ? null
                          : _testConnection,
                      icon: _testingConnection
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering_outlined, size: 18),
                      label: const Text('测试连接'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _connectionStatus ?? '可留空，默认跟随系统代理',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _connectionStatus == null
                              ? theme.colorScheme.onSurfaceVariant
                              : _connectionOk
                              ? theme.colorScheme.primary
                              : theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('并发下载数', style: theme.textTheme.bodyMedium),
                    const SizedBox(width: 12),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final count in [1, 2, 4, 6])
                          ChoiceChip(
                            label: Text('$count'),
                            selected: widget.settings.concurrency == count,
                            visualDensity: VisualDensity.compact,
                            onSelected: _busy
                                ? null
                                : (_) => widget.onSettingsChanged?.call(
                                    widget.settings.copyWith(
                                      concurrency: count,
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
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
            height: 170,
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

  Widget _localLibrary() {
    final theme = Theme.of(context);
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '本地贴纸包',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '刷新本地贴纸包',
                onPressed: _scanningPacks ? null : _scanLocalPacks,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_scanningPacks && _localPacks.isEmpty)
            Text(
              '正在扫描本地贴纸包…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else if (_localPacks.isEmpty)
            Text(
              '当前保存目录下暂无已下载的贴纸包。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final pack in _localPacks)
                  ActionChip(
                    avatar: const Icon(Icons.folder_copy_outlined, size: 18),
                    label: Text(
                      pack.failures > 0
                          ? '${pack.name}（${pack.count} 张 · ${pack.failures} 失败）'
                          : '${pack.name}（${pack.count} 张）',
                    ),
                    onPressed: () => _viewPack(pack.directory),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.release,
    required this.onDownload,
    this.onDismiss,
  });

  final ReleaseInfo release;
  final VoidCallback onDownload;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Icon(
              Icons.system_update_alt_rounded,
              color: theme.colorScheme.onPrimaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '发现新版本 ${release.tagName}，可前往 GitHub Releases 下载更新。',
                style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
              ),
            ),
            TextButton(onPressed: onDownload, child: const Text('前往下载')),
            if (onDismiss != null)
              IconButton(
                tooltip: '关闭提示',
                onPressed: onDismiss,
                icon: const Icon(Icons.close, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(padding: const EdgeInsets.all(24), child: child),
    );
  }
}
