import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/core/theme/density_tokens.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final testHealth = const Health(
  status: 'ready',
  apiVersion: 'v1',
  appVersion: '1.0.0',
  db: 'ok',
  typstAvailable: true,
);
final testInfo = const Info(
  mode: 'sidecar',
  platform: 'windows',
  arch: 'x64',
  detectors: ['llm_auto'],
  exportEngines: ['markdown', 'typst'],
  formats: [
    DocumentFormat.pdf,
    DocumentFormat.docx,
    DocumentFormat.markdown,
    DocumentFormat.txt,
  ],
  maxUploadBytes: 104857600,
);

SessionState readySession({
  ApiClient? client,
  SettingsDto settings = const SettingsDto(),
  List<ProviderDto> providers = const [],
  Catalog? catalog,
  Health? health,
  Info? info,
  bool thinkingEnabled = false,
  TextNewlineShortcut textNewlineShortcut = TextNewlineShortcut.enter,
}) => SessionState(
  status: SessionStatus.ready,
  client: client,
  health: health ?? testHealth,
  info: info ?? testInfo,
  settings: settings,
  providers: providers,
  catalog: catalog,
  trustDomainKey: 'test:trust-domain',
  thinkingEnabled: thinkingEnabled,
  textNewlineShortcut: textNewlineShortcut,
);

class TestSessionController extends SessionController {
  TestSessionController(this.initial);
  final SessionState initial;
  @override
  SessionState build() => initial;
  @override
  Future<void> bootstrap() async {}
  @override
  Future<void> restart() async {}
  @override
  Future<void> shutdown() async {}
  @override
  Future<void> saveClientPreferences() async {}
}

List<Override> testOverrides(
  SessionState session, {
  List<Override> extra = const [],
}) => [
  sessionControllerProvider.overrideWith(() => TestSessionController(session)),
  desktopIntegrationEnabledProvider.overrideWithValue(false),
  ...extra,
];

Widget testPage(
  Widget child, {
  required SessionState session,
  ThemeData? theme,
  MediaQueryData media = const MediaQueryData(),
  List<Override> extra = const [],
}) {
  return ProviderScope(
    overrides: testOverrides(session, extra: extra),
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: MediaQuery(
        data: media,
        child: Scaffold(body: child),
      ),
    ),
  );
}

ProviderContainer testContainer(
  SessionState session, {
  List<Override> extra = const [],
}) {
  final container = ProviderContainer(
    overrides: testOverrides(session, extra: extra),
  );
  addTearDown(container.dispose);
  return container;
}

final testCatalog = const Catalog(
  version: '1',
  items: [
    Language(
      code: 'zh',
      nameZh: '中文',
      nameEn: 'Chinese',
      keywords: ['汉语'],
      pinned: true,
    ),
    Language(
      code: 'en',
      nameZh: '英语',
      nameEn: 'English',
      keywords: ['英文'],
      pinned: true,
    ),
    Language(
      code: 'ja',
      nameZh: '日语',
      nameEn: 'Japanese',
      keywords: ['日本語'],
      pinned: true,
    ),
    Language(
      code: 'de',
      nameZh: '德语',
      nameEn: 'German',
      keywords: ['Deutsch'],
      pinned: true,
    ),
    Language(
      code: 'fr',
      nameZh: '法语',
      nameEn: 'French',
      keywords: ['Français'],
      pinned: true,
    ),
    Language(
      code: 'ru',
      nameZh: '俄语',
      nameEn: 'Russian',
      keywords: ['Русский'],
      pinned: true,
    ),
    Language(
      code: 'ko',
      nameZh: '韩语',
      nameEn: 'Korean',
      keywords: ['한국어'],
      pinned: true,
    ),
    Language(
      code: 'es',
      nameZh: '西班牙语',
      nameEn: 'Spanish',
      keywords: ['Español'],
      pinned: true,
    ),
    Language(
      code: 'it',
      nameZh: '意大利语',
      nameEn: 'Italian',
      keywords: ['Italiano'],
      pinned: true,
    ),
    Language(
      code: 'pt',
      nameZh: '葡萄牙语',
      nameEn: 'Portuguese',
      keywords: ['Português'],
      pinned: true,
    ),
  ],
);

ThemeData testTheme({
  bool dark = false,
  bool compact = false,
  int scale = 100,
}) => (dark ? AppTheme.dark : AppTheme.light).call(
  scalePercent: scale,
  density: compact ? AppDensity.compact : AppDensity.comfortable,
);
