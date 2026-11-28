import 'package:material_ui/material_ui.dart';
import 'package:tgpictoqq_core/tgpictoqq_core.dart';

import 'app.dart';
import 'services/app_settings.dart';

const appVersion = '2.0.0';

void main() => runApp(
  StickerApp(
    tokenStore: createPlatformBotTokenStore(),
    settingsStore: const FileAppSettingsStore(),
    checkForUpdates: (proxyUrl) =>
        checkLatestRelease(currentVersion: appVersion, proxyUrl: proxyUrl),
  ),
);
