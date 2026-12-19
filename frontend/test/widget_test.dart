import 'package:ai_translator/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('application shell starts', (tester) async {
    await tester.pumpWidget(const AiTranslatorApp());
    expect(find.text('AI Translator'), findsOneWidget);
  });
}
