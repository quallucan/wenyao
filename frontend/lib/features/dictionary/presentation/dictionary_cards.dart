import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final class A1DictionaryCard extends StatelessWidget {
  const A1DictionaryCard({super.key, required this.result});
  final DictionaryParseResult result;
  @override
  Widget build(BuildContext context) => Card(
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
          for (final definition in result.a1Definitions)
            ListTile(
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
          if (result.unparsedTail.isNotEmpty)
            SelectableText(result.unparsedTail),
        ],
      ),
    ),
  );
}

final class A2DictionaryCards extends StatelessWidget {
  const A2DictionaryCards({super.key, required this.result});
  final DictionaryParseResult result;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText(
        '${result.sourceWord} -> 【${result.targetLanguage}】',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      for (final entry in result.a2Translations)
        Card(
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
    ],
  );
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
