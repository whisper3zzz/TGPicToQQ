import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

import 'screens/download_screen.dart';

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
