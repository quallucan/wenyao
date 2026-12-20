import 'package:ai_translator/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('startup shows only the app icon and progress indicator', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: AiTranslatorApp(autoBootstrap: false)),
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('连接后端'), findsNothing);
  });
}
