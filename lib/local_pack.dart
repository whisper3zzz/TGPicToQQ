import 'dart:convert';
import 'dart:io';

final _managedFile =
    RegExp(r'^[0-9]{3,}_[A-Za-z0-9_.!~()*%\x27-]+\.(png|webp|webm|tgs)$');
final _digest = RegExp(r'^[a-f0-9]{64}$');

String stickerFilename(int position, String id, String extension) {
  final encoded = Uri.encodeComponent(id).replaceAll('*', '%2A');
  return '${position.toString().padLeft(3, '0')}_$encoded.$extension';
}

File packFile(Directory directory, String name) =>
    File('${directory.path}${Platform.pathSeparator}$name');

class SavedSticker {
  SavedSticker(this.name, this.size, this.hash);
  final String name;
  final int size;
  final String hash;

  Map<String, Object> toJson() => {'name': name, 'size': size, 'sha256': hash};
}

class PackEntry {
  PackEntry(this.id, {this.saved, this.failed = false});
  final String id;
  SavedSticker? saved;
  bool failed;

  Map<String, Object> toJson() => {
        'id': id,
        if (saved != null) 'file': saved!.toJson(),
        if (failed) 'failed': true,
      };
}

/// The entry order is Telegram's current order. Only successfully saved entries are visible.
class LocalPack {
  LocalPack(this.name, this.entries, this.retired);
  final String name;
  final List<PackEntry> entries;
  final Set<String> retired;

  static Directory metadata(Directory pack) =>
      Directory.fromUri(pack.uri.resolve('.tgpictoqq/'));

  static Future<Set<String>> legacyOriginals(Directory pack) async {
    final names = <String>{};
    await for (final item in pack.list(followLinks: false)) {
      if (item is! File) continue;
      final name = item.uri.pathSegments.last;
      if (!_managedFile.hasMatch(name)) continue;
      final separator = name.indexOf('_'), dot = name.lastIndexOf('.');
      final index = int.tryParse(name.substring(0, separator));
      if (index == null || index < 1) continue;
      try {
        final id = Uri.decodeComponent(name.substring(separator + 1, dot));
        if (name == stickerFilename(index, id, name.substring(dot + 1)))
          names.add(name);
      } on ArgumentError {
        continue;
      } on FormatException {
        continue;
      }
    }
    return names;
  }

  static Future<LocalPack?> read(Directory pack) async {
    final file = packFile(metadata(pack), 'pack.json');
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    const invalid = FormatException('本地贴纸清单损坏，请重新同步整包。');
    if (data is! Map ||
        data['version'] != 1 ||
        data['name'] is! String ||
        data['stickers'] is! List ||
        data['retired'] is! List) throw invalid;
    final entries = <PackEntry>[];
    for (final row in data['stickers']) {
      if (row is! Map || row['id'] is! String) throw invalid;
      final id = row['id'] as String;
      final file = row['file'];
      SavedSticker? saved;
      if (file != null) {
        if (file is! Map ||
            file['name'] is! String ||
            file['size'] is! int ||
            file['size'] <= 0 ||
            file['sha256'] is! String ||
            !_managedFile.hasMatch(file['name']) ||
            !_digest.hasMatch(file['sha256'])) throw invalid;
        final name = file['name'] as String;
        final position = int.tryParse(name.substring(0, name.indexOf('_')));
        if (position == null ||
            name != stickerFilename(position, id, name.split('.').last))
          throw invalid;
        saved = SavedSticker(name, file['size'], file['sha256']);
      }
      entries.add(PackEntry(id, saved: saved, failed: row['failed'] == true));
    }
    final retired = <String>{};
    for (final name in data['retired']) {
      if (name is! String || !_managedFile.hasMatch(name)) throw invalid;
      retired.add(name);
    }
    return LocalPack(data['name'], entries, retired);
  }

  Future<void> write(Directory pack) async {
    final dir = metadata(pack);
    final temp = packFile(dir, 'pack.new');
    await temp.writeAsString(
        jsonEncode({
          'version': 1,
          'name': name,
          'stickers': entries.map((e) => e.toJson()).toList(),
          'retired': retired.toList()
        }),
        flush: true);
    await temp.rename(packFile(dir, 'pack.json').path);
  }

  /// Obsolete managed originals are recoverable; unrelated user files are never enumerated here.
  Future<void> archiveRetired(Directory pack) async {
    if (retired.isEmpty) return;
    final live = entries.map((e) => e.saved?.name.toLowerCase()).toSet();
    Directory? batch;
    for (final name in retired.toList()) {
      final file = packFile(pack, name);
      if (!live.contains(name.toLowerCase()) &&
          await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file) {
        final archive =
            Directory.fromUri(metadata(pack).uri.resolve('retired/'));
        await archive.create(recursive: true);
        batch ??= await archive.createTemp('sync-');
        await file.rename(packFile(batch, name).path);
      }
      retired.remove(name);
    }
    await write(pack);
  }
}
