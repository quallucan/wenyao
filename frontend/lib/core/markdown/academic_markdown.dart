import 'package:ai_translator/core/markdown/code_builder.dart';
import 'package:ai_translator/core/markdown/math_builder.dart';
import 'package:ai_translator/core/markdown/safe_link_policy.dart';
import 'package:ai_translator/core/markdown/streaming_block_projector.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

final class AcademicMarkdownRenderer extends StatelessWidget {
  const AcademicMarkdownRenderer({
    super.key,
    required this.source,
    this.isFinal = true,
    this.onConfirmLink,
    this.onOpenLink,
    this.onLoadExternalImage,
  });
  final String source;
  final bool isFinal;
  final Future<bool> Function(Uri uri)? onConfirmLink;
  final void Function(Uri uri)? onOpenLink;
  final void Function(Uri uri)? onLoadExternalImage;

  static md.Document document() => md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
    blockSyntaxes: [MathBlockSyntax()],
    inlineSyntaxes: [MathInlineSyntax()],
  );

  @override
  Widget build(BuildContext context) {
    final projection = StreamingBlockProjector.project(
      source,
      isFinal: isFinal,
    );
    final nodes = document().parse(projection.stable);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final node in nodes) _block(context, node),
        if (projection.unstableTail.isNotEmpty)
          SelectableText(
            projection.unstableTail,
            style: AppTheme.readingStyle(context),
          ),
      ],
    );
  }

  Widget _block(BuildContext context, md.Node node) {
    if (node is md.Text)
      return SelectableText(node.text, style: AppTheme.readingStyle(context));
    final element = node as md.Element;
    final heading = RegExp(r'^h([1-6])$').firstMatch(element.tag);
    if (heading != null) {
      final level = int.parse(heading.group(1)!);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: SelectableText.rich(
          _inline(context, element.children),
          style: TextStyle(
            fontSize: 30 - level * 2,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    return switch (element.tag) {
      'p' => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SelectableText.rich(
          _inline(context, element.children),
          style: AppTheme.readingStyle(context),
        ),
      ),
      'pre' => _code(element),
      'math_block' => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: AcademicMath(
          element.textContent,
          display: true,
          style: AppTheme.readingStyle(context),
        ),
      ),
      'ul' || 'ol' => _list(context, element),
      'blockquote' => Container(
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: Theme.of(context).colorScheme.outline,
              width: 3,
            ),
          ),
        ),
        child: Column(
          children:
              element.children?.map((n) => _block(context, n)).toList() ?? [],
        ),
      ),
      'table' => _table(context, element),
      'hr' => const Divider(),
      _ => SelectableText(
        element.textContent,
        style: AppTheme.readingStyle(context),
      ),
    };
  }

  Widget _code(md.Element pre) {
    final code = pre.children?.whereType<md.Element>().firstWhere(
      (e) => e.tag == 'code',
      orElse: () => md.Element.text('code', pre.textContent),
    );
    final language = code?.attributes['class']?.replaceFirst('language-', '');
    return AcademicCodeBlock(code: code?.textContent ?? '', language: language);
  }

  Widget _list(BuildContext context, md.Element list) {
    var index = 0;
    return Column(
      children:
          list.children?.map((node) {
            index++;
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(list.tag == 'ol' ? '$index. ' : '• '),
                  Expanded(
                    child: SelectableText.rich(
                      _inline(
                        context,
                        node is md.Element ? node.children : [node],
                      ),
                      style: AppTheme.readingStyle(context),
                    ),
                  ),
                ],
              ),
            );
          }).toList() ??
          [],
    );
  }

  Widget _table(BuildContext context, md.Element table) {
    final rows = <md.Element>[];
    void visit(md.Node node) {
      if (node is md.Element) {
        if (node.tag == 'tr') rows.add(node);
        node.children?.forEach(visit);
      }
    }

    visit(table);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        defaultColumnWidth: const IntrinsicColumnWidth(),
        children: rows
            .map(
              (row) => TableRow(
                children:
                    row.children?.map((cell) {
                      return Padding(
                        padding: const EdgeInsets.all(8),
                        child: SelectableText.rich(
                          _inline(
                            context,
                            cell is md.Element ? cell.children : [cell],
                          ),
                        ),
                      );
                    }).toList() ??
                    [],
              ),
            )
            .toList(),
      ),
    );
  }

  TextSpan _inline(
    BuildContext context,
    List<md.Node>? nodes, [
    TextStyle? style,
  ]) {
    final spans = <InlineSpan>[];
    for (final node in nodes ?? const <md.Node>[]) {
      if (node is md.Text) {
        spans.add(TextSpan(text: node.text, style: style));
      } else if (node is md.Element) {
        switch (node.tag) {
          case 'math_inline':
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: AcademicMath(
                  node.textContent,
                  style: AppTheme.readingStyle(context),
                ),
              ),
            );
          case 'a':
            final uri = Uri.tryParse(node.attributes['href'] ?? '');
            spans.add(
              WidgetSpan(
                child: _SafeLink(
                  uri: uri,
                  label: node.textContent,
                  policy: const SafeLinkPolicy(),
                  confirmation: onConfirmLink,
                  onOpen: onOpenLink,
                ),
              ),
            );
          case 'img':
            final uri = Uri.tryParse(node.attributes['src'] ?? '');
            spans.add(
              WidgetSpan(
                child: _ExternalImage(
                  uri: uri,
                  alt: node.attributes['alt'] ?? node.textContent,
                  onLoad: onLoadExternalImage,
                ),
              ),
            );
          case 'code':
            spans.add(
              TextSpan(
                text: node.textContent,
                style: AppTheme.codeStyle(context).copyWith(
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest,
                ),
              ),
            );
          case 'strong':
            spans.add(
              _inline(
                context,
                node.children,
                const TextStyle(fontWeight: FontWeight.w600).merge(style),
              ),
            );
          case 'em':
            spans.add(
              _inline(
                context,
                node.children,
                const TextStyle(fontStyle: FontStyle.italic).merge(style),
              ),
            );
          case 'br':
            spans.add(const TextSpan(text: '\n'));
          default:
            spans.add(_inline(context, node.children, style));
        }
      }
    }
    return TextSpan(children: spans, style: style);
  }
}

final class MathInlineSyntax extends md.InlineSyntax {
  MathInlineSyntax()
    : super(
        r'(?<!\\)\$(?![$\d\s])((?:\\.|[^$\r\n])+?)(?<!\\)\$',
        startCharacter: 36,
      );
  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('math_inline', match.group(1)!));
    return true;
  }
}

final class MathBlockSyntax extends md.BlockSyntax {
  @override
  RegExp get pattern => RegExp(r'^\s*\$\$');
  @override
  md.Node parse(md.BlockParser parser) {
    final first = parser.current.content.trim();
    parser.advance();
    if (first.length > 2 && first.endsWith('\$\$')) {
      return md.Element.text(
        'math_block',
        first.substring(2, first.length - 2).trim(),
      );
    }
    final lines = <String>[];
    while (!parser.isDone) {
      final line = parser.current.content;
      parser.advance();
      if (line.trim().endsWith('\$\$')) {
        if (line.trim() != '\$\$')
          lines.add(line.trim().substring(0, line.trim().length - 2));
        break;
      }
      lines.add(line);
    }
    return md.Element.text('math_block', lines.join('\n').trim());
  }
}

final class _SafeLink extends StatelessWidget {
  const _SafeLink({
    required this.uri,
    required this.label,
    required this.policy,
    this.confirmation,
    this.onOpen,
  });
  final Uri? uri;
  final String label;
  final SafeLinkPolicy policy;
  final Future<bool> Function(Uri uri)? confirmation;
  final void Function(Uri uri)? onOpen;
  @override
  Widget build(BuildContext context) {
    final allowed = uri != null && policy.isAllowed(uri!);
    return InkWell(
      onTap: !allowed || onOpen == null
          ? null
          : () async {
              if (await policy.confirm(uri!, confirmation)) onOpen!(uri!);
            },
      child: Text(
        label.isEmpty ? uri.toString() : label,
        style: TextStyle(
          color: allowed ? Theme.of(context).colorScheme.primary : null,
          decoration: allowed ? TextDecoration.underline : null,
        ),
      ),
    );
  }
}

final class _ExternalImage extends StatelessWidget {
  const _ExternalImage({required this.uri, required this.alt, this.onLoad});
  final Uri? uri;
  final String alt;
  final void Function(Uri uri)? onLoad;
  @override
  Widget build(BuildContext context) {
    final https = uri != null && uri!.scheme == 'https';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text('$alt${uri?.host == null ? '' : ' (${uri!.host})'}'),
        ),
        if (https && onLoad != null)
          TextButton(
            onPressed: () => onLoad!(uri!),
            child: const Text('加载外部图片'),
          ),
      ],
    );
  }
}
