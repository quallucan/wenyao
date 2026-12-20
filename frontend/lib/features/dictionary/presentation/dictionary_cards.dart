import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final class A1DictionaryCard extends StatelessWidget {
  const A1DictionaryCard({
    super.key,
    required this.result,
    this.isStreaming = false,
  });
  final DictionaryParseResult result;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    if (isStreaming && !result.rawText.contains('**释义**：')) {
      return const _DictionaryProgressCard(label: '正在生成释义…');
    }
    final definitions = [...result.a1Definitions];
    if (isStreaming && definitions.isNotEmpty) {
      final lastLine = result.rawText.split('\n').last;
      if (RegExp(r'^\d+\. ').hasMatch(lastLine)) definitions.removeLast();
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(label: Text('【${result.language}】')),
                SelectableText(
                  result.sourceWord ?? '',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (result.pronunciation != null)
                  SelectableText(
                    result.pronunciation!,
                    style: AppTheme.ipaStyle(context),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('释义', style: Theme.of(context).textTheme.titleMedium),
            const Divider(),
            for (final definition in definitions)
              ListTile(
                key: Key('dictionary-a1-definition-${definition.number}'),
                leading: CircleAvatar(
                  radius: 14,
                  child: Text('${definition.number}'),
                ),
                title: Text('（${definition.partOfSpeech}）'),
                subtitle: SelectableText(
                  definition.definition,
                  style: AppTheme.readingStyle(context),
                ),
                trailing: IconButton(
                  tooltip: '复制单项',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: definition.definition),
                  ),
                ),
              ),
            if (isStreaming)
              const _DictionaryProgressRow(label: '正在生成释义…')
            else if (result.unparsedTail.isNotEmpty)
              SelectableText(result.unparsedTail),
          ],
        ),
      ),
    );
  }
}

final class A2DictionaryCards extends StatelessWidget {
  const A2DictionaryCards({
    super.key,
    required this.result,
    this.isStreaming = false,
  });
  final DictionaryParseResult result;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    final entries = isStreaming
        ? result.a2Translations.where((entry) => entry.isComplete)
        : result.a2Translations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          '${result.sourceWord} -> 【${result.targetLanguage}】',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        for (final entry in entries)
          Card(
            key: Key('dictionary-a2-entry-${entry.number}'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(radius: 14, child: Text('${entry.number}')),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SelectableText(
                          entry.translation,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: '复制单项',
                        icon: const Icon(Icons.copy_outlined),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: entry.translation),
                        ),
                      ),
                    ],
                  ),
                  Chip(
                    label: Text(entry.partOfSpeech),
                    visualDensity: VisualDensity.compact,
                  ),
                  _field(context, '发音', entry.pronunciation, ipa: true),
                  _field(context, '使用场景', entry.usageScenario),
                  _field(context, '例句', entry.example),
                ],
              ),
            ),
          ),
        if (isStreaming) const _DictionaryProgressRow(label: '正在生成下一条词典卡片…'),
      ],
    );
  }

  static Widget _field(
    BuildContext context,
    String label,
    String? value, {
    bool ipa = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(
      spacing: 8,
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: Theme.of(context).textTheme.labelLarge),
        ),
        SelectableText(
          value ?? '…',
          style: ipa
              ? AppTheme.ipaStyle(context)
              : AppTheme.readingStyle(context),
        ),
      ],
    ),
  );
}

final class _DictionaryProgressCard extends StatelessWidget {
  const _DictionaryProgressCard({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: _DictionaryProgressRow(label: label),
    ),
  );
}

final class _DictionaryProgressRow extends StatelessWidget {
  const _DictionaryProgressRow({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 10),
      Flexible(child: Text(label)),
    ],
  );
}
