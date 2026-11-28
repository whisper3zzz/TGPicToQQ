import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

import 'screens/download_screen.dart';
import 'services/app_settings.dart';

typedef UpdateChecker = Future<ReleaseInfo?> Function(String? proxyUrl);

class StickerApp extends StatefulWidget {
  StickerApp({
    super.key,
    this.createDownloader,
    this.createClient,
    BotTokenStore? tokenStore,
    AppSettingsStore? settingsStore,
    this.environmentToken,
    this.checkForUpdates,
  }) : tokenStore = tokenStore ?? const WindowsBotTokenStore(),
       settingsStore = settingsStore ?? MemoryAppSettingsStore();

  final StickerDownloader Function(String)? createDownloader;
  final StickerDownloader Function(
    String token, {
    String? proxyUrl,
    int concurrency,
  })?
  createClient;
  final BotTokenStore tokenStore;
  final AppSettingsStore settingsStore;
  final String? environmentToken;
  final UpdateChecker? checkForUpdates;

  @override
  State<StickerApp> createState() => _StickerAppState();
}

class _StickerAppState extends State<StickerApp> {
  AppSettings _settings = const AppSettings();
  ReleaseInfo? _availableUpdate;
  bool _updateDismissed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final loaded = await widget.settingsStore.load();
    if (!mounted) return;
    setState(() => _settings = loaded);
    final checker = widget.checkForUpdates;
    if (checker != null) {
      final release = await checker(loaded.proxyUrl);
      if (mounted && release != null) {
        setState(() => _availableUpdate = release);
      }
    }
  }

  Future<void> _updateSettings(AppSettings next) async {
    setState(() => _settings = next);
    try {
      await widget.settingsStore.save(next);
    } on Exception {
      // Non-fatal: keep in-memory preference for current session.
    }
  }

  ThemeData _buildTheme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff196f87),
      brightness: brightness,
    );
    final isLight = brightness == Brightness.light;
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      fontFamily: 'Segoe UI',
      fontFamilyFallback: const ['Microsoft YaHei UI', 'Microsoft YaHei'],
      scaffoldBackgroundColor: isLight
          ? const Color(0xfff4f7f8)
          : colors.surface,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight
            ? const Color(0xfff8fafb)
            : colors.surfaceContainerHighest.withValues(alpha: 0.45),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: isLight ? const Color(0xffc9d5d9) : colors.outlineVariant,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TGPicToQQ · 贴纸下载器',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: _settings.themeMode,
      home: DownloadScreen(
        createDownloader: widget.createDownloader,
        createClient: widget.createClient,
        tokenStore: widget.tokenStore,
        environmentToken: widget.environmentToken,
        settings: _settings,
        onSettingsChanged: _updateSettings,
        availableUpdate: _updateDismissed ? null : _availableUpdate,
        onDismissUpdate: () => setState(() => _updateDismissed = true),
      ),
    );
  }
}
