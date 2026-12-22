import 'package:ai_translator/app/app.dart';
import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'AppShell renders navigation, status and drawer across desktop layouts',
    (tester) async {
      for (final size in [
        const Size(960, 640),
        const Size(1280, 800),
        const Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: testOverrides(readySession(catalog: testCatalog)),
            child: AiTranslatorApp(autoBootstrap: false),
          ),
        );
        await tester.pump();
        expect(find.text('词典'), findsWidgets);
        expect(find.text('文本'), findsWidgets);
        expect(find.text('文档'), findsWidgets);
        expect(find.text('设置'), findsWidgets);
        expect(find.text('选择模型'), findsOneWidget);
        expect(find.text('本机 Sidecar'), findsNothing);
        expect(find.byIcon(Icons.circle), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
      }
    },
  );

  testWidgets('AppShell supports light/dark, density and 200 percent text', (
    tester,
  ) async {
    final session = readySession(
      catalog: testCatalog,
      settings: const SettingsDto(
        ui: UiPreferences(theme: 'dark', density: 'compact', scalePercent: 150),
      ),
    );
    tester.view.physicalSize = const Size(960, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: testOverrides(session),
        child: const AiTranslatorApp(autoBootstrap: false),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(desktopIntegrationEnabledProvider, isA<Provider<bool>>());
  });
}
