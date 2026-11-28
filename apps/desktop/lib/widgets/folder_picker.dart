import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

Future<void> openInExplorer(Directory directory) async {
  if (Platform.isWindows) {
    await Process.start('explorer.exe', [
      directory.path,
    ], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    await Process.start('open', [
      directory.path,
    ], mode: ProcessStartMode.detached);
  } else {
    await Process.start('xdg-open', [
      directory.path,
    ], mode: ProcessStartMode.detached);
  }
}

Future<void> openExternalUrl(Uri url) async {
  if (Platform.isWindows) {
    await Process.start('cmd', [
      '/c',
      'start',
      '',
      url.toString(),
    ], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    await Process.start('open', [
      url.toString(),
    ], mode: ProcessStartMode.detached);
  } else {
    await Process.start('xdg-open', [
      url.toString(),
    ], mode: ProcessStartMode.detached);
  }
}

Future<void> copyFileToClipboard(File file) async {
  final target = file.absolute.path;
  if (Platform.isWindows) {
    final escaped = target.replaceAll("'", "''");
    final script =
        "Add-Type -AssemblyName System.Windows.Forms; "
        r"$files = New-Object System.Collections.Specialized.StringCollection; "
        "[void]\$files.Add('$escaped'); "
        "[System.Windows.Forms.Clipboard]::SetFileDropList(\$files)";
    final result = await Process.run('powershell.exe', [
      '-NoLogo',
      '-NoProfile',
      '-NonInteractive',
      '-STA',
      '-WindowStyle',
      'Hidden',
      '-Command',
      script,
    ]);
    if (result.exitCode != 0) {
      throw const FormatException('无法写入系统剪贴板。');
    }
    return;
  }
  if (Platform.isMacOS) {
    final escaped = target.replaceAll('"', r'\"');
    final result = await Process.run('osascript', [
      '-e',
      'set the clipboard to (POSIX file "$escaped")',
    ]);
    if (result.exitCode != 0) throw const FormatException('无法写入系统剪贴板。');
    return;
  }
  final result = await Process.run('sh', [
    '-c',
    'printf "file://%s\n" "\$1" | xclip -selection clipboard -t text/uri-list',
    '_',
    target,
  ]);
  if (result.exitCode != 0) throw const FormatException('无法写入系统剪贴板。');
}

Future<String?> pickFolder(
  BuildContext context,
  String initialPath, {
  String title = '选择保存文件夹',
}) => showDialog<String>(
  context: context,
  builder: (_) => _FolderPicker(initialPath, title),
);

class _FolderPicker extends StatefulWidget {
  const _FolderPicker(this.initialPath, this.title);
  final String initialPath;
  final String title;
  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  late final TextEditingController _path;
  Directory? _current;
  List<Directory> _folders = [];
  List<String> _drives = [];
  String? _error;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _path = TextEditingController(text: widget.initialPath);
    _load(widget.initialPath, nearestParent: true);
    if (Platform.isWindows) _loadDrives();
  }

  Future<void> _loadDrives() async {
    const letters = 'CDEFGHIJKLMNOPQRSTUVWXYZAB';
    final available = <String>[];
    for (final code in letters.codeUnits) {
      final root = '${String.fromCharCode(code)}:\\';
      if (await Directory(root).exists()) available.add(root);
    }
    if (mounted) setState(() => _drives = available);
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<bool> _load(String input, {bool nearestParent = false}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var dir = Directory(input.trim().isEmpty ? '.' : input.trim()).absolute;
      while (nearestParent &&
          !await dir.exists() &&
          dir.parent.path != dir.path) {
        dir = dir.parent;
      }
      final folders = await dir
          .list()
          .where((f) => f is Directory)
          .cast<Directory>()
          .toList();
      folders.sort(
        (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
      );
      if (!mounted || request != _request) return false;
      setState(() {
        _current = dir;
        _path.text = dir.path;
        _folders = folders;
        _loading = false;
      });
      return true;
    } on FileSystemException {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
          _error = '无法读取该目录，请检查路径或访问权限。';
        });
      }
      return false;
    }
  }

  Future<void> _select() async {
    if (_path.text.trim() != _current?.path || _error != null) {
      if (!await _load(_path.text)) return;
    }
    if (mounted && _current != null) Navigator.pop(context, _current!.path);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 520,
        height: math.min(370, MediaQuery.sizeOf(context).height * .52),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_drives.length > 1) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final drive in _drives)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text(drive.substring(0, 2)),
                          visualDensity: VisualDensity.compact,
                          onPressed: _loading ? null : () => _load(drive),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                IconButton(
                  tooltip: '上一级',
                  onPressed:
                      _loading ||
                          current == null ||
                          current.parent.path == current.path
                      ? null
                      : () => _load(current.parent.path),
                  icon: const Icon(Icons.arrow_upward),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: TextField(
                    controller: _path,
                    onSubmitted: _load,
                    decoration: InputDecoration(
                      labelText: '目录路径',
                      suffixIcon: IconButton(
                        tooltip: '前往目录',
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: () => _load(_path.text),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text(_error!))
                  : _folders.isEmpty
                  ? const Center(child: Text('此目录下没有子文件夹'))
                  : ListView.builder(
                      itemCount: _folders.length,
                      itemBuilder: (context, i) {
                        final folder = _folders[i];
                        final name = folder.uri.pathSegments
                            .where((part) => part.isNotEmpty)
                            .last;
                        return ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(name, overflow: TextOverflow.ellipsis),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _load(folder.path),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _loading ? null : _select,
          child: const Text('选择此文件夹'),
        ),
      ],
    );
  }
}
