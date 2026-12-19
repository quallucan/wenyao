import 'package:ai_translator/features/dictionary/presentation/dictionary_page.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:ai_translator/features/settings/presentation/settings_page.dart';
import 'package:ai_translator/features/text_translation/presentation/text_translation_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  final pages = <String, Widget>{
    'dictionary': const DictionaryPage(),
    'text': const TextTranslationPage(),
    'documents': const DocumentTranslationPage(),
    'settings': const SettingsPage(),
  };
  for (final entry in pages.entries) {
    testWidgets(
      '${entry.key} page renders all desktop breakpoints without overflow',
      (tester) async {
        for (final config in [
          (const Size(960, 640), 85, false, false),
          (const Size(1280, 800), 100, true, true),
          (const Size(1440, 900), 150, false, true),
          (const Size(960, 640), 150, true, false),
        ]) {
          await tester.pumpWidget(
            testPage(
              entry.value,
              session: readySession(catalog: testCatalog),
              theme: testTheme(
                dark: config.$3,
                compact: config.$4,
                scale: config.$2,
              ),
              media: MediaQueryData(size: config.$1),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: '${entry.key} $config',
          );
        }
      },
    );
    testWidgets('${entry.key} page supports 200 percent system text scaling', (
      tester,
    ) async {
      await tester.pumpWidget(
        testPage(
          entry.value,
          session: readySession(catalog: testCatalog),
          theme: testTheme(scale: 150),
          media: const MediaQueryData(
            size: Size(960, 640),
            textScaler: TextScaler.linear(2),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
