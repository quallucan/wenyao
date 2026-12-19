import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

final class AcademicMath extends StatelessWidget {
  const AcademicMath(
    this.source, {
    super.key,
    this.display = false,
    this.style,
  });
  final String source;
  final bool display;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final math = Math.tex(
      source,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style?.copyWith(
        fontSize: (style?.fontSize ?? 16) * (display ? 1.08 : 1.02),
      ),
      onErrorFallback: (_) =>
          MathSourceFallback(source: source, display: display),
    );
    final semantic = Semantics(label: 'LaTeX: $source', child: math);
    if (!display) return semantic;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Center(child: semantic),
    );
  }
}

final class MathSourceFallback extends StatelessWidget {
  const MathSourceFallback({
    super.key,
    required this.source,
    this.display = false,
  });
  final String source;
  final bool display;
  @override
  Widget build(BuildContext context) {
    final inline = '\$$source\$';
    return Semantics(
      label: '公式按源码显示: $source',
      child: SelectableText(
        display ? '\$\$\n$source\n\$\$' : inline,
        style: const TextStyle(fontFamily: 'monospace'),
      ),
    );
  }
}
