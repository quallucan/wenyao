import 'package:ai_translator/core/language/rule_b_prefix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'parses label and directional prefixes and strips exactly one ASCII space',
    () {
      final simple = RuleBPrefixParser.parse('【英语】 translated')!;
      expect(simple.label, '英语');
      expect(simple.source, isNull);
      expect(RuleBPrefixParser.stripBody('【英语】 translated'), 'translated');
      final directional = RuleBPrefixParser.parse('【Deutsch -> English】 Spin')!;
      expect(directional.source, 'Deutsch');
      expect(directional.target, 'English');
      expect(RuleBPrefixParser.stripBody('【英语】  two spaces'), ' two spaces');
    },
  );

  test('preserves Markdown, LaTeX, notes, and untranslatable explanations verbatim', () {
    const source = '【英语】 # Heading\n\n\$E=mc^2\$\n\n注：判定存疑\n无法翻译部分已说明';
    expect(
      RuleBPrefixParser.stripBody(source),
      '# Heading\n\n\$E=mc^2\$\n\n注：判定存疑\n无法翻译部分已说明',
    );
  });

  test(
    'rejects missing space, non-start, multiline, nested, and malformed arrows',
    () {
      const invalid = [
        '【英语】no-space',
        '\n【英语】 text',
        '【英语】\ntext',
        '【英语】',
        '【英【语】 text',
        '【英语 -> 】 text',
        '【 -> 英语】 text',
        '【英语  ->  中文】 text',
        '【a -> b -> c】 text',
        'prefix【英语】 text',
      ];
      for (final text in invalid) {
        expect(RuleBPrefixParser.parse(text), isNull, reason: text);
        expect(RuleBPrefixParser.stripBody(text), text);
      }
    },
  );
}
