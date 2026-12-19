import 'package:flutter/material.dart';
import 'package:highlight/highlight.dart' as hl;

final class AcademicCodeBlock extends StatelessWidget {
  const AcademicCodeBlock({super.key, required this.code, this.language});
  final String code;
  final String? language;

  @override
  Widget build(BuildContext context) {
    TextSpan span;
    try {
      final result = hl.highlight.parse(code, language: language);
      span = TextSpan(
        children: result.nodes?.map(_span).toList(),
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 13.5,
          height: 1.55,
        ),
      );
    } on Object {
      span = TextSpan(
        text: code,
        style: const TextStyle(fontFamily: 'monospace'),
      );
    }
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText.rich(span),
      ),
    );
  }

  static TextSpan _span(hl.Node node) {
    final style = switch (node.className) {
      'keyword' || 'literal' => const TextStyle(color: Color(0xFF7C3AED)),
      'string' || 'regexp' => const TextStyle(color: Color(0xFF237A57)),
      'number' => const TextStyle(color: Color(0xFFB45309)),
      'comment' => const TextStyle(
        color: Color(0xFF718096),
        fontStyle: FontStyle.italic,
      ),
      'title' || 'function' => const TextStyle(color: Color(0xFF285C8D)),
      _ => null,
    };
    return TextSpan(
      text: node.value,
      style: style,
      children: node.children?.map(_span).toList(),
    );
  }
}
