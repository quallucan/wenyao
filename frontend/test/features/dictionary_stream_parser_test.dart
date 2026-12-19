import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a1 = '【英语】spin\n/spɪn/\n\n**释义**：\n1. （名词） 自旋\n2. （动词） 旋转';
  test(
    'A1 survives arbitrary code-unit splits without fabricated examples',
    () {
      final parser = DictionaryStreamParser();
      for (var i = 0; i < a1.length; i++) {
        parser.append(a1[i]);
      }
      final result = parser.complete(a1);
      expect(result.kind, DictionaryViewKind.a1Partial);
      expect(result.a1Definitions, hasLength(2));
      expect(
        result.a1Definitions.singleWhere((v) => v.number == 1).partOfSpeech,
        '名词',
      );
      expect(result.pronunciation, '/spɪn/');
      expect(result.rawText, a1);
      expect(result.authoritativeText, a1);
      expect(result.unparsedTail, isEmpty);
    },
  );

  for (final sample in [
    ('【日语】量子もつれ', 'りょうしもつれ', '量子纠缠'),
    ('【德语】Eigenwert', '/aɪ̯ɡn̩ˌveːɐ̯t/', '本征值'),
    ('【俄语】спин', '/spʲin/', '自旋'),
  ]) {
    test('A1 multilingual projection ${sample.$1}', () {
      final text =
          '${sample.$1}\n${sample.$2}\n\n**释义**：\n1. （名词） ${sample.$3}';
      final result = DictionaryStreamParser.parse(rawText: text, done: true);
      expect(result.kind, DictionaryViewKind.a1Partial);
      expect(result.a1Definitions.single.definition, sample.$3);
    });
  }

  const a2 =
      '量子纠缠 -> 【英语】\n\n**可能的翻译**：\n'
      '1. quantum entanglement（名词）\n'
      '  - 发音：/ˌkwɒntəm ɪnˈtæŋɡlmənt/\n'
      '  - 使用场景：（量子信息论文）\n'
      '  - 例句：（Quantum entanglement is nonlocal.）\n'
      '2. entanglement（名词）\n'
      '  - 发音：/ɪnˈtæŋɡlmənt/\n'
      '  - 使用场景：（简洁术语）\n'
      '  - 例句：（Entanglement is a resource.）';
  test('A2 keeps pronunciation, scenario, and example inside each entry', () {
    final result = DictionaryStreamParser.parse(rawText: a2, done: true);
    expect(result.kind, DictionaryViewKind.a2Partial);
    expect(result.targetLanguage, '英语');
    expect(result.a2Translations, hasLength(2));
    expect(result.a2Translations[0].usageScenario, contains('量子信息'));
    expect(result.a2Translations[0].example, contains('nonlocal'));
    expect(
      result.a2Translations[1].pronunciation,
      isNot(result.a2Translations[0].pronunciation),
    );
  });

  test('A2 supports explicit Japanese, German, and French targets', () {
    for (final target in ['日语', '德语', '法语']) {
      final text =
          '量子纠缠 -> 【$target】\n\n**可能的翻译**：\n1. translation（名词）\n'
          '  - 发音：/ipa/\n  - 使用场景：（科研）\n  - 例句：（Example.）';
      expect(
        DictionaryStreamParser.parse(rawText: text, done: true).kind,
        DictionaryViewKind.a2Partial,
      );
    }
  });

  test('missing fields are partial while streaming but strict at Done', () {
    const partial =
        '量子纠缠 -> 【英语】\n\n**可能的翻译**：\n1. entanglement（名词）\n  - 发音：/ipa/';
    expect(
      DictionaryStreamParser.parse(rawText: partial).kind,
      DictionaryViewKind.a2Partial,
    );
    final done = DictionaryStreamParser.parse(rawText: partial, done: true);
    expect(done.kind, DictionaryViewKind.markdownFallback);
    expect(done.rawText, partial);
    expect(done.authoritativeText, partial);
  });

  test('FORMAT_DEVIATION and untranslatable output fall back with zero character loss', () {
    final parser = DictionaryStreamParser()..append(a1);
    final warned = parser.warn(
      const WarningDto(WarningCode.FORMAT_DEVIATION, 'format'),
    );
    expect(warned.kind, DictionaryViewKind.markdownFallback);
    expect(warned.rawText, a1);
    const impossible = '无法翻译：输入是无意义二进制符号 😀\n第二行完整保留';
    final result = DictionaryStreamParser.parse(
      rawText: impossible,
      done: true,
    );
    expect(result.kind, DictionaryViewKind.markdownFallback);
    expect(result.rawText, impossible);
    expect(result.authoritativeText, impossible);
  });

  test('Done authoritative text replaces a conflicting partial preview', () {
    final parser = DictionaryStreamParser()..append('not a dictionary');
    final result = parser.complete(a1);
    expect(result.kind, DictionaryViewKind.a1Partial);
    expect(result.rawText, a1);
    expect(result.authoritativeText, a1);
  });
}
