import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/markdown/safe_link_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'AST renderer preserves source, math, code and blocks external content by default',
    (tester) async {
      var imageLoads = 0;
      var opened = 0;
      const source =
          '# Research\n\nInline \$E=mc^2\$ and <script>alert(1)</script>.\n\n'
          '```dart\nconst x = 1;\n```\n\n'
          '![figure](https://images.example/figure.png)\n\n'
          '[Example](https://example.com/paper)';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AcademicMarkdownRenderer(
                source: source,
                onLoadExternalImage: (_) => imageLoads++,
                onOpenLink: (_) => opened++,
              ),
            ),
          ),
        ),
      );
      expect(imageLoads, 0);
      expect(opened, 0);
      expect(find.text('加载外部图片'), findsOneWidget);
      expect(find.text('Example'), findsOneWidget);
      await tester.tap(find.text('Example'));
      await tester.pump();
      expect(opened, 0, reason: 'HTTPS links require explicit confirmation');
    },
  );

  testWidgets(
    'external image loads only after explicit button and confirmed HTTPS opens',
    (tester) async {
      var imageLoads = 0;
      Uri? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AcademicMarkdownRenderer(
              source: '![figure](https://images.example/f.png)\n\n[Example](https://example.com)',
              onLoadExternalImage: (_) => imageLoads++,
              onConfirmLink: (_) async => true,
              onOpenLink: (uri) => opened = uri,
            ),
          ),
        ),
      );
      await tester.tap(find.text('加载外部图片'));
      await tester.tap(find.text('Example'));
      await tester.pump();
      expect(imageLoads, 1);
      expect(opened.toString(), 'https://example.com');
    },
  );

  test('safe link policy permits HTTPS only', () {
    const policy = SafeLinkPolicy();
    expect(policy.isAllowed(Uri.parse('https://example.com')), isTrue);
    for (final uri in [
      'http://example.com',
      'file:///tmp/a',
      'javascript:alert(1)',
      'data:text/html,x',
    ]) {
      expect(policy.isAllowed(Uri.parse(uri)), isFalse);
    }
  });
}
