final class RuleBPrefix {
  const RuleBPrefix({
    required this.label,
    this.source,
    this.target,
    required this.length,
  });
  final String label;
  final String? source;
  final String? target;
  final int length;
  bool get isDirectional => source != null;
}

abstract final class RuleBPrefixParser {
  static RuleBPrefix? parse(String text) {
    if (!text.startsWith('【')) return null;
    final close = text.indexOf('】');
    if (close <= 1 ||
        close + 1 >= text.length ||
        text.codeUnitAt(close + 1) != 0x20)
      return null;
    final label = text.substring(1, close);
    if (label.contains(RegExp(r'[\r\n【】]'))) return null;
    String? source;
    String? target;
    if (label.contains(' -> ')) {
      final parts = label.split(' -> ');
      if (parts.length != 2 ||
          parts[0].isEmpty ||
          parts[1].isEmpty ||
          parts[0] != parts[0].trim() ||
          parts[1] != parts[1].trim())
        return null;
      source = parts[0];
      target = parts[1];
    }
    return RuleBPrefix(
      label: label,
      source: source,
      target: target,
      length: close + 2,
    );
  }

  static String stripBody(String text) {
    final prefix = parse(text);
    return prefix == null ? text : text.substring(prefix.length);
  }
}
