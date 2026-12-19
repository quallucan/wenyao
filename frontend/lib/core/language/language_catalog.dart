import 'package:ai_translator/core/contracts/contracts.dart';

final class LanguageSelection {
  const LanguageSelection._(this.value);
  static const auto = LanguageSelection._('auto');
  final String value;
  bool get isAuto => value == 'auto';

  factory LanguageSelection.custom(String input) {
    final value = input.trim();
    if (value.isEmpty ||
        value.runes.length > 128 ||
        value.contains(RegExp(r'[\x00-\x1F\x7F]'))) {
      throw ArgumentError.value(
        input,
        'input',
        'Language must contain 1–128 codepoints and no controls',
      );
    }
    return LanguageSelection._(value);
  }

  @override
  bool operator ==(Object other) =>
      other is LanguageSelection && value == other.value;
  @override
  int get hashCode => value.hashCode;
  @override
  String toString() => value;
}

final class LanguageCatalog {
  const LanguageCatalog(this.catalog);
  final Catalog catalog;

  List<Language> get pinned =>
      catalog.items.where((item) => item.pinned).toList(growable: false);

  List<Language> search(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return catalog.items;
    if (normalized.runes.length > 64)
      throw ArgumentError('Search query exceeds 64 codepoints');
    return catalog.items
        .where((item) {
          return item.code.toLowerCase().contains(normalized) ||
              item.nameZh.toLowerCase().contains(normalized) ||
              item.nameEn.toLowerCase().contains(normalized) ||
              item.keywords.any(
                (keyword) => keyword.toLowerCase().contains(normalized),
              );
        })
        .toList(growable: false);
  }

  LanguageSelection selectionFor(String input) => input.trim() == 'auto'
      ? LanguageSelection.auto
      : LanguageSelection.custom(input);
}
