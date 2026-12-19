import 'package:ai_translator/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('application shell starts', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: AiTranslatorApp(autoBootstrap: false)),
    );
    expect(find.textContaining('AI Translator'), findsOneWidget);
  });
}
