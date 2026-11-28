import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';

import '../services/animation.dart';
import '../services/sticker_pack.dart';
import '../widgets/folder_picker.dart';

enum _Filter { all, still, animated }

class PackScreen extends StatefulWidget {
  const PackScreen({
    super.key,
    required this.directory,
    this.allowRetry = true,
    this.exportPreset = ExportPreset.qqStandard,
    this.whiteBackground = false,
    this.onExportPresetChanged,
    this.onWhiteBackgroundChanged,
  });

  final Directory directory;
  final bool allowRetry;
  final ExportPreset exportPreset;
  final bool whiteBackground;
  final ValueChanged<ExportPreset>? onExportPresetChanged;
  final ValueChanged<bool>? onWhiteBackgroundChanged;

  @override
  State<PackScreen> createState() => _PackScreenState();
}

class _PackScreenState extends State<PackScreen> {
  List<PackSticker> _items = [];
  int _failedDownloads = 0;
  String? _sourceName;
  final _selected = <PackSticker>{};
  _Filter _filter = _Filter.all;
  late ExportPreset _preset = widget.exportPreset;
  late bool _whiteBackground = widget.whiteBackground;
  bool _loading = true;
  Future<void>? _pendingExport;
  ExportCancelToken? _cancelToken;
  bool get _exporting => _pendingExport != null;
  late final AppLifecycleListener _lifecycle;
  int _processed = 0, _exportTotal = 0;
  String? _readError, _writeError;
  StickerExport? _result;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        _cancelToken?.cancel();
        await _pendingExport;
        return AppExitResponse.exit;
      },
    );
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _cancelToken?.cancel();
    super.dispose();
  }

  ExportOptions get _currentOptions => ExportOptions.fromPreset(
    _preset,
    whiteBackground: _whiteBackground,
  );

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _readError = null;
      _items = [];
      _failedDownloads = 0;
      _sourceName = null;
      _selected.clear();
    });
    try {
      final pack = await loadPack(widget.directory);
      if (mounted) {
        setState(() {
          _items = pack.stickers;
          _failedDownloads = pack.failures;
          _sourceName = pack.name;
        });
      }
    } on FormatException {
      if (mounted) setState(() => _readError = '本地清单无法读取，请重新同步整包。');
    } on FileSystemException catch (e) {
      if (mounted) {
        setState(
          () => _readError = '无法读取文件夹 · ${e.osError?.message ?? e.message}',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggle(PackSticker item) => setState(() {
    if (!_selected.remove(item)) _selected.add(item);
  });

  void _startExport(List<PackSticker> batch) {
    if (batch.isEmpty || _exporting) return;
    final token = ExportCancelToken();
    setState(() {
      _processed = 0;
      _exportTotal = batch.length;
      _writeError = null;
      _result = null;
      _cancelToken = token;
      _pendingExport = _export(batch, token);
    });
  }

  void _cancelExport() {
    _cancelToken?.cancel();
  }

  Future<void> _export(
    List<PackSticker> batch,
    ExportCancelToken cancelToken,
  ) async {
    try {
      final result = await exportStickers(
        widget.directory,
        batch,
        options: _currentOptions,
        cancelToken: cancelToken,
        onProgress: (done, _) {
          if (mounted) setState(() => _processed = done);
        },
      );
      if (mounted) setState(() => _result = result);
    } on FileSystemException catch (e) {
      if (mounted) {
        setState(
          () => _writeError = '无法写入导出目录 · ${e.osError?.message ?? e.message}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _pendingExport = null;
          _cancelToken = null;
        });
      }
    }
  }

  Future<void> _copySticker(PackSticker sticker) async {
    try {
      final file = await prepareClipboardStickerFile(
        sticker,
        options: _currentOptions,
      );
      await copyFileToClipboard(file);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已复制 ${sticker.name}，可直接粘贴到 QQ')),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('复制失败，请稍后重试。')));
      }
    }
  }

  Future<void> _showFailures(List<String> failures) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('导出失败的贴纸'),
      content: SingleChildScrollView(
        child: SelectableText(failures.join('\n')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  Future<void> _openDirectory(Directory directory) async {
    try {
      await openInExplorer(directory);
    } on ProcessException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: SelectableText(directory.path)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = _items.where((item) => item.format.isStatic).toList();
    final visible = switch (_filter) {
      _Filter.all => _items,
      _Filter.still => still,
      _Filter.animated =>
        _items.where((item) => !item.format.isStatic).toList(),
    };
    final packName =
        widget.directory.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .lastOrNull ??
        widget.directory.path;
    final result = _result;
    final allVisibleSelected =
        visible.isNotEmpty && visible.every(_selected.contains);
    final selectLabel = switch (_filter) {
      _Filter.all => '全选贴纸',
      _Filter.animated => '全选动画',
      _Filter.still => '全选静态',
    };
    final batch = _selected.isEmpty
        ? visible
        : _items.where(_selected.contains).toList();
    final animationCount = batch.where((s) => !s.format.isStatic).length;
    final formats = [
      if (batch.length > animationCount) 'PNG',
      if (animationCount > 0) 'GIF',
    ].join(' 和 ');
    final verb = _selected.isEmpty && batch.isNotEmpty ? '导出全部' : '导出';
    final exportLabel = formats.isEmpty ? verb : '$verb $formats';
    return PopScope(
      canPop: !_exporting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(packName),
          actions: [
            IconButton(
              tooltip: '打开原文件夹',
              onPressed: () => _openDirectory(widget.directory),
              icon: const Icon(Icons.folder_open_outlined),
            ),
            IconButton(
              tooltip: '重新读取文件夹',
              onPressed: _loading || _exporting ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            widget.directory.path,
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          if (_failedDownloads > 0)
                            TextButton.icon(
                              icon: const Icon(Icons.replay),
                              onPressed: widget.allowRetry && !_exporting
                                  ? () => Navigator.pop(context, _sourceName)
                                  : null,
                              label: Text('重试 $_failedDownloads 张下载失败的贴纸'),
                            ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final (filter, label) in [
                                (_Filter.all, '全部 ${_items.length}'),
                                (_Filter.still, '静态 ${still.length}'),
                                (
                                  _Filter.animated,
                                  '动画 ${_items.length - still.length}',
                                ),
                              ])
                                ChoiceChip(
                                  label: Text(label),
                                  selected: filter == _filter,
                                  onSelected: (_) =>
                                      setState(() => _filter = filter),
                                ),
                              if (visible.isNotEmpty)
                                TextButton(
                                  onPressed: _exporting
                                      ? null
                                      : () => setState(() {
                                          if (allVisibleSelected) {
                                            _selected.removeAll(visible);
                                          } else {
                                            _selected.addAll(visible);
                                          }
                                        }),
                                  child: Text(
                                    allVisibleSelected ? '取消全选' : selectLabel,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_loading || _readError != null || visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: _loading
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  _readError ??
                                      (_items.isEmpty
                                          ? (_sourceName == null
                                                ? '文件夹里没有贴纸。请选择包含 WebP、PNG、TGS 或 WebM 的文件夹。'
                                                : '当前包还没有可浏览的已下载原件。')
                                          : '这个包里没有此类贴纸。'),
                                ),
                              ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
                      sliver: SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 190,
                              mainAxisExtent: 164,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                            ),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final sticker = visible[index];
                          return _StickerTile(
                            sticker: sticker,
                            selected: _selected.contains(sticker),
                            onSelect: !_exporting
                                ? () => _toggle(sticker)
                                : null,
                            onCopy: () => _copySticker(sticker),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: Material(
          color: theme.colorScheme.surface,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_writeError != null)
                  Text(
                    _writeError!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                if (result != null)
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        result.cancelled
                            ? '已取消导出（已保留 ${result.png} 张 PNG、${result.gif} 张 GIF）'
                            : '已导出 ${[if (result.png > 0 || result.gif == 0) "${result.png} 张 PNG", if (result.gif > 0) "${result.gif} 张 GIF"].join("、")}',
                      ),
                      if (result.directory case final output?)
                        Tooltip(
                          message: output.path,
                          child: TextButton.icon(
                            onPressed: () => _openDirectory(output),
                            icon: const Icon(Icons.folder_open_outlined),
                            label: const Text('打开导出目录'),
                          ),
                        ),
                      if (result.failures.isNotEmpty)
                        TextButton(
                          onPressed: () => _showFailures(result.failures),
                          child: Text('失败 ${result.failures.length} 张 · 查看原因'),
                        ),
                    ],
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final preset in ExportPreset.values)
                        Tooltip(
                          message: preset.summary,
                          child: ChoiceChip(
                            label: Text(preset.label),
                            visualDensity: VisualDensity.compact,
                            selected: _preset == preset,
                            onSelected: _exporting
                                ? null
                                : (_) {
                                    setState(() => _preset = preset);
                                    widget.onExportPresetChanged?.call(preset);
                                  },
                          ),
                        ),
                      FilterChip(
                        label: const Text('白底'),
                        visualDensity: VisualDensity.compact,
                        selected: _whiteBackground,
                        onSelected: _exporting
                            ? null
                            : (value) {
                                setState(() => _whiteBackground = value);
                                widget.onWhiteBackgroundChanged?.call(value);
                              },
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _exporting
                            ? '正在处理 $_processed / $_exportTotal'
                            : _selected.isEmpty
                            ? (visible.isEmpty
                                  ? '当前没有可导出的贴纸'
                                  : '当前显示 ${visible.length} 张，可点选部分贴纸')
                            : animationCount == 0
                            ? '已选 ${_selected.length} 张静态贴纸'
                            : '已选 ${_selected.length} 张，含 $animationCount 张动画',
                      ),
                    ),
                    if (_exporting) ...[
                      OutlinedButton.icon(
                        onPressed: _cancelExport,
                        icon: const Icon(Icons.close),
                        label: const Text('取消导出'),
                      ),
                      const SizedBox(width: 10),
                    ],
                    FilledButton.icon(
                      onPressed: batch.isEmpty || _exporting
                          ? null
                          : () => _startExport(batch),
                      icon: const Icon(Icons.save_alt),
                      label: Text(exportLabel),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StickerTile extends StatelessWidget {
  const _StickerTile({
    required this.sticker,
    required this.selected,
    required this.onSelect,
    required this.onCopy,
  });

  final PackSticker sticker;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback onCopy;

  Widget _picture({int? cacheWidth}) => Image.file(
    sticker.file,
    cacheWidth: cacheWidth,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) =>
        const Icon(Icons.broken_image_outlined, size: 36),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isStatic = sticker.format.isStatic;
    return Material(
      color: selected ? colors.primaryContainer : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? colors.primary : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        selected: selected,
        child: InkWell(
          onTap: onSelect,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: isStatic
                            ? _picture(cacheWidth: 240)
                            : _AnimatedThumbnail(sticker: sticker),
                      ),
                    ),
                    Positioned(
                      top: 5,
                      right: 6,
                      child: Icon(
                        selected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 19,
                        color: selected ? colors.primary : colors.outline,
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      child: IconButton(
                        tooltip: isStatic
                            ? '放大预览 ${sticker.name}'
                            : '播放动画 ${sticker.name}',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          isStatic ? Icons.zoom_in : Icons.play_circle_outline,
                          size: 22,
                        ),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text(
                              sticker.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            content: SizedBox(
                              width: 400,
                              height: 300,
                              child: isStatic
                                  ? InteractiveViewer(child: _picture())
                                  : _AnimationPlayer(sticker: sticker),
                            ),
                            actions: [
                              TextButton.icon(
                                onPressed: onCopy,
                                icon: const Icon(Icons.copy_outlined, size: 18),
                                label: const Text('复制'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('关闭'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: IconButton(
                        tooltip: '复制 ${sticker.name}',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_outlined, size: 16),
                        onPressed: onCopy,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: sticker.name,
                      child: Text(
                        sticker.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    Text(
                      isStatic
                          ? sticker.format.name.toUpperCase()
                          : '${sticker.format.name.toUpperCase()} · 可导出 GIF',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedThumbnail extends StatefulWidget {
  const _AnimatedThumbnail({required this.sticker});
  final PackSticker sticker;

  @override
  State<_AnimatedThumbnail> createState() => _AnimatedThumbnailState();
}

class _AnimatedThumbnailState extends State<_AnimatedThumbnail> {
  late final Future<Uint8List?> _thumb = animationThumbnail(widget.sticker.file);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _thumb,
      builder: (_, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null) {
          return Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          );
        }
        return Center(
          child: Icon(
            widget.sticker.format == StickerFormat.tgs
                ? Icons.animation
                : Icons.movie_outlined,
            size: 40,
            color: colors.secondary,
          ),
        );
      },
    );
  }
}

class _AnimationPlayer extends StatefulWidget {
  const _AnimationPlayer({required this.sticker});
  final PackSticker sticker;
  @override
  State<_AnimationPlayer> createState() => _AnimationPlayerState();
}

class _AnimationPlayerState extends State<_AnimationPlayer> {
  late final Future<Object> _loaded = _prepare();

  Future<Object> _prepare() async {
    if (widget.sticker.format == StickerFormat.tgs) {
      return LottieComposition.fromBytes(
        await widget.sticker.file.readAsBytes(),
        decoder: LottieComposition.decodeGZip,
      );
    }
    return animationPreview(widget.sticker.file);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Object>(
    future: _loaded,
    builder: (_, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Text('无法播放动画 · ${snapshot.error}'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final data = snapshot.requireData;
      if (data is LottieComposition) {
        return Semantics(
          label: '循环动画预览',
          child: Lottie(composition: data, fit: BoxFit.contain),
        );
      }
      return Image.memory(
        data as Uint8List,
        fit: BoxFit.contain,
        semanticLabel: '循环动画预览',
      );
    },
  );
}
