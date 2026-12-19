import 'package:ai_translator/core/contracts/contracts.dart';

enum DictionaryViewKind { probe, a1Partial, a2Partial, markdownFallback }

final class A1Definition {
  const A1Definition({
    required this.number,
    required this.partOfSpeech,
    required this.definition,
  });
  final int number;
  final String partOfSpeech;
  final String definition;
}

final class A2Translation {
  const A2Translation({
    required this.number,
    required this.translation,
    required this.partOfSpeech,
    this.pronunciation,
    this.usageScenario,
    this.example,
  });
  final int number;
  final String translation;
  final String partOfSpeech;
  final String? pronunciation;
  final String? usageScenario;
  final String? example;
  bool get isComplete =>
      pronunciation != null && usageScenario != null && example != null;
}

final class DictionaryParseResult {
  const DictionaryParseResult({
    required this.kind,
    required this.rawText,
    required this.authoritativeText,
    this.language,
    this.sourceWord,
    this.targetLanguage,
    this.pronunciation,
    this.a1Definitions = const [],
    this.a2Translations = const [],
    this.unparsedTail = '',
  });
  final DictionaryViewKind kind;
  final String rawText;
  final String authoritativeText;
  final String? language;
  final String? sourceWord;
  final String? targetLanguage;
  final String? pronunciation;
  final List<A1Definition> a1Definitions;
  final List<A2Translation> a2Translations;
  final String unparsedTail;
  bool get isStructured =>
      kind == DictionaryViewKind.a1Partial ||
      kind == DictionaryViewKind.a2Partial;
}

final class DictionaryStreamParser {
  String _raw = '';
  String _authoritative = '';
  bool _done = false;
  WarningCode? _warning;

  String get rawText => _raw;
  String get authoritativeText => _authoritative;
  DictionaryParseResult get result => parse(
    rawText: _raw,
    authoritativeText: _authoritative,
    done: _done,
    warning: _warning,
  );

  void reset() {
    _raw = '';
    _authoritative = '';
    _done = false;
    _warning = null;
  }

  DictionaryParseResult append(String delta) {
    if (_done) throw StateError('Cannot append after done');
    _raw += delta;
    return result;
  }

  DictionaryParseResult warn(WarningDto warning) {
    if (warning.code == WarningCode.FORMAT_DEVIATION) _warning = warning.code;
    return result;
  }

  DictionaryParseResult complete(String finalText) {
    _raw = finalText;
    _authoritative = finalText;
    _done = true;
    return result;
  }

  static DictionaryParseResult parse({
    required String rawText,
    String? authoritativeText,
    bool done = false,
    WarningCode? warning,
  }) {
    final authority = authoritativeText ?? rawText;
    final text = done ? authority : rawText;
    DictionaryParseResult fallback() => DictionaryParseResult(
      kind: DictionaryViewKind.markdownFallback,
      rawText: rawText,
      authoritativeText: authority,
    );
    if (warning == WarningCode.FORMAT_DEVIATION ||
        text.contains('无法翻译') ||
        text.startsWith('```')) {
      return fallback();
    }
    if (text.isEmpty) {
      return DictionaryParseResult(
        kind: DictionaryViewKind.probe,
        rawText: rawText,
        authoritativeText: authority,
      );
    }
    final lines = text.split('\n');
    if (lines.first.contains(' -> 【'))
      return _a2(lines, rawText, authority, done, fallback);
    if (lines.first.startsWith('【'))
      return _a1(lines, rawText, authority, done, fallback);
    return done || lines.length > 1
        ? fallback()
        : DictionaryParseResult(
            kind: DictionaryViewKind.probe,
            rawText: rawText,
            authoritativeText: authority,
          );
  }

  static DictionaryParseResult _a1(
    List<String> lines,
    String raw,
    String authority,
    bool done,
    DictionaryParseResult Function() fallback,
  ) {
    final header = RegExp(r'^【([^【】]+)】(.+)$').firstMatch(lines.first);
    if (header == null) {
      return done
          ? fallback()
          : DictionaryParseResult(
              kind: DictionaryViewKind.probe,
              rawText: raw,
              authoritativeText: authority,
            );
    }
    final marker = lines.indexOf('**释义**：');
    if (marker < 0) {
      if (done ||
          lines.any(
            (line) => line.contains('**例句**') || line.contains('**使用场景**'),
          )) {
        return fallback();
      }
      return DictionaryParseResult(
        kind: DictionaryViewKind.a1Partial,
        rawText: raw,
        authoritativeText: authority,
        language: header.group(1),
        sourceWord: header.group(2),
        pronunciation: _pronunciation(lines),
      );
    }
    final definitions = <A1Definition>[];
    final tail = <String>[];
    var conflict = false;
    for (var i = marker + 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) continue;
      final match = RegExp(r'^(\d+)\. （([^）]+)） (.+)$').firstMatch(line);
      if (match == null) {
        tail.add(line);
        if (done ||
            (!line.startsWith(RegExp(r'^\d+\. ')) && !line.startsWith('（')))
          conflict = true;
      } else {
        definitions.add(
          A1Definition(
            number: int.parse(match.group(1)!),
            partOfSpeech: match.group(2)!,
            definition: match.group(3)!,
          ),
        );
      }
    }
    if (conflict || (done && definitions.isEmpty)) return fallback();
    return DictionaryParseResult(
      kind: DictionaryViewKind.a1Partial,
      rawText: raw,
      authoritativeText: authority,
      language: header.group(1),
      sourceWord: header.group(2),
      pronunciation: _pronunciation(lines),
      a1Definitions: definitions,
      unparsedTail: tail.join('\n'),
    );
  }

  static String? _pronunciation(List<String> lines) {
    for (var i = 1; i < lines.length; i++) {
      if (lines[i] == '**释义**：') break;
      if (lines[i].isNotEmpty) return lines[i];
    }
    return null;
  }

  static DictionaryParseResult _a2(
    List<String> lines,
    String raw,
    String authority,
    bool done,
    DictionaryParseResult Function() fallback,
  ) {
    final header = RegExp(r'^(.+) -> 【([^【】]+)】$').firstMatch(lines.first);
    if (header == null) {
      return done
          ? fallback()
          : DictionaryParseResult(
              kind: DictionaryViewKind.probe,
              rawText: raw,
              authoritativeText: authority,
            );
    }
    final marker = lines.indexOf('**可能的翻译**：');
    if (marker < 0) {
      if (done) {
        return fallback();
      }
      return DictionaryParseResult(
        kind: DictionaryViewKind.a2Partial,
        rawText: raw,
        authoritativeText: authority,
        sourceWord: header.group(1),
        targetLanguage: header.group(2),
      );
    }
    final entries = <A2Translation>[];
    var conflict = false;
    final tail = <String>[];
    for (var i = marker + 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) continue;
      final item = RegExp(r'^(\d+)\. (.+)（([^（）]+)）$').firstMatch(line);
      if (item != null) {
        entries.add(
          A2Translation(
            number: int.parse(item.group(1)!),
            translation: item.group(2)!.trim(),
            partOfSpeech: item.group(3)!,
          ),
        );
        continue;
      }
      final bullet = RegExp(r'^  - (发音|使用场景|例句)：(.*)$').firstMatch(line);
      if (bullet != null && entries.isNotEmpty) {
        final old = entries.removeLast();
        final value = bullet.group(2)!;
        final replacement = switch (bullet.group(1)) {
          '发音' => A2Translation(
            number: old.number,
            translation: old.translation,
            partOfSpeech: old.partOfSpeech,
            pronunciation: value.isEmpty ? null : value,
            usageScenario: old.usageScenario,
            example: old.example,
          ),
          '使用场景' => A2Translation(
            number: old.number,
            translation: old.translation,
            partOfSpeech: old.partOfSpeech,
            pronunciation: old.pronunciation,
            usageScenario: value.isEmpty ? null : value,
            example: old.example,
          ),
          _ => A2Translation(
            number: old.number,
            translation: old.translation,
            partOfSpeech: old.partOfSpeech,
            pronunciation: old.pronunciation,
            usageScenario: old.usageScenario,
            example: value.isEmpty ? null : value,
          ),
        };
        entries.add(replacement);
      } else if (line.startsWith('  - ') || RegExp(r'^\d+\. ').hasMatch(line)) {
        tail.add(line);
      } else {
        conflict = true;
      }
    }
    if (conflict ||
        (done &&
            (entries.isEmpty || entries.any((entry) => !entry.isComplete))))
      return fallback();
    return DictionaryParseResult(
      kind: DictionaryViewKind.a2Partial,
      rawText: raw,
      authoritativeText: authority,
      sourceWord: header.group(1),
      targetLanguage: header.group(2),
      a2Translations: entries,
      unparsedTail: tail.join('\n'),
    );
  }
}
