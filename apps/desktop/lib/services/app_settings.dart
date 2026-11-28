import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_exporter/tgpictoqq_exporter.dart';

class AppSettings {
  const AppSettings({
    this.outputDirectory,
    this.proxyUrl = '',
    this.themeMode = ThemeMode.system,
    this.exportPreset = ExportPreset.qqStandard,
    this.whiteBackground = false,
    this.concurrency = 4,
  });

  final String? outputDirectory;
  final String proxyUrl;
  final ThemeMode themeMode;
  final ExportPreset exportPreset;
  final bool whiteBackground;
  final int concurrency;

  AppSettings copyWith({
    String? outputDirectory,
    bool clearOutputDirectory = false,
    String? proxyUrl,
    ThemeMode? themeMode,
    ExportPreset? exportPreset,
    bool? whiteBackground,
    int? concurrency,
  }) => AppSettings(
    outputDirectory: clearOutputDirectory
        ? null
        : (outputDirectory ?? this.outputDirectory),
    proxyUrl: proxyUrl ?? this.proxyUrl,
    themeMode: themeMode ?? this.themeMode,
    exportPreset: exportPreset ?? this.exportPreset,
    whiteBackground: whiteBackground ?? this.whiteBackground,
    concurrency: concurrency ?? this.concurrency,
  );

  Map<String, Object?> toJson() => {
    if (outputDirectory != null) 'outputDirectory': outputDirectory,
    'proxyUrl': proxyUrl,
    'themeMode': themeMode.name,
    'exportPreset': exportPreset.cliKey,
    'whiteBackground': whiteBackground,
    'concurrency': concurrency,
  };

  factory AppSettings.fromJson(Map<String, dynamic> data) {
    final modeName = data['themeMode'];
    final mode = switch (modeName) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final presetRaw = data['exportPreset'];
    var preset = ExportPreset.qqStandard;
    if (presetRaw is String) {
      try {
        preset = ExportPreset.fromCliKey(presetRaw);
      } on FormatException {
        preset = ExportPreset.qqStandard;
      }
    }
    final concurrencyRaw = data['concurrency'];
    final concurrency = concurrencyRaw is int
        ? concurrencyRaw.clamp(1, 8)
        : 4;
    return AppSettings(
      outputDirectory: data['outputDirectory'] is String
          ? data['outputDirectory'] as String
          : null,
      proxyUrl: data['proxyUrl'] is String ? data['proxyUrl'] as String : '',
      themeMode: mode,
      exportPreset: preset,
      whiteBackground: data['whiteBackground'] == true,
      concurrency: concurrency,
    );
  }
}

abstract interface class AppSettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class MemoryAppSettingsStore implements AppSettingsStore {
  MemoryAppSettingsStore([this.current = const AppSettings()]);
  AppSettings current;

  @override
  Future<AppSettings> load() async => current;

  @override
  Future<void> save(AppSettings settings) async {
    current = settings;
  }
}

class FileAppSettingsStore implements AppSettingsStore {
  const FileAppSettingsStore({Directory? directory}) : _directory = directory;
  final Directory? _directory;

  File get _file {
    if (_directory case final custom?) {
      return File.fromUri(custom.uri.resolve('settings.json'));
    }
    Directory? base;
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local != null && local.isNotEmpty) {
        base = Directory.fromUri(Directory(local).uri.resolve('TGPicToQQ/'));
      }
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        base = Directory.fromUri(
          Directory(home).uri.resolve('Library/Application Support/TGPicToQQ/'),
        );
      }
    } else {
      final xdg = Platform.environment['XDG_CONFIG_HOME'];
      final home = Platform.environment['HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        base = Directory.fromUri(Directory(xdg).uri.resolve('tgpictoqq/'));
      } else if (home != null && home.isNotEmpty) {
        base = Directory.fromUri(
          Directory(home).uri.resolve('.config/tgpictoqq/'),
        );
      }
    }
    base ??= Directory.current;
    return File.fromUri(base.uri.resolve('settings.json'));
  }

  @override
  Future<AppSettings> load() async {
    try {
      final file = _file;
      if (!await file.exists()) return const AppSettings();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return const AppSettings();
      return AppSettings.fromJson(decoded);
    } on Exception {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    final target = _file;
    await target.parent.create(recursive: true);
    final pending = File('${target.path}.pending');
    await pending.writeAsString(jsonEncode(settings.toJson()), flush: true);
    await pending.rename(target.path);
  }
}
