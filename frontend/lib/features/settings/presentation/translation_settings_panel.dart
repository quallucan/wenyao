import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/glossary/application/glossary_controller.dart';
import 'package:ai_translator/features/glossary/presentation/glossary_picker.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class TranslationSettingsPanel extends ConsumerStatefulWidget {
  const TranslationSettingsPanel({super.key});
  @override
  ConsumerState<TranslationSettingsPanel> createState() =>
      _TranslationSettingsPanelState();
}

final class _TranslationSettingsPanelState
    extends ConsumerState<TranslationSettingsPanel> {
  late final TextEditingController _prompt;
  late final TextEditingController _concurrency;
  late final TextEditingController _chunks;
  late final TextEditingController _retries;
  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsControllerProvider).settings;
    _prompt = TextEditingController(text: settings.customPrompt);
    _concurrency = TextEditingController(text: '${settings.docConcurrency}');
    _chunks = TextEditingController(text: '${settings.chunkTokens}');
    _retries = TextEditingController(text: '${settings.maxRetries}');
  }

  @override
  void dispose() {
    for (final c in [_prompt, _concurrency, _chunks, _retries]) c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider).settings;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('翻译模式与术语', style: Theme.of(context).textTheme.titleLarge),
          DropdownButtonFormField<TranslationMode>(
            value: settings.translationMode,
            decoration: const InputDecoration(labelText: '翻译模式'),
            items: TranslationMode.values
                .map((v) => DropdownMenuItem(value: v, child: Text(v.name)))
                .toList(),
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(translationMode: v)),
          ),
          TextField(
            controller: _prompt,
            maxLines: 4,
            maxLength: 8000,
            decoration: const InputDecoration(
              labelText: 'custom_prompt（仅 custom 附加）',
            ),
          ),
          DropdownButtonFormField<Strictness>(
            value: settings.strictness,
            decoration: const InputDecoration(labelText: '输出严格度'),
            items: Strictness.values
                .map((v) => DropdownMenuItem(value: v, child: Text(v.name)))
                .toList(),
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(strictness: v)),
          ),
          Wrap(
            spacing: 12,
            children: [
              SizedBox(
                width: 160,
                child: TextField(
                  controller: _concurrency,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'doc_concurrency 1–5',
                  ),
                ),
              ),
              SizedBox(
                width: 180,
                child: TextField(
                  controller: _chunks,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'chunk_tokens 256–8192',
                  ),
                ),
              ),
              SizedBox(
                width: 160,
                child: TextField(
                  controller: _retries,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'max_retries 0–8',
                  ),
                ),
              ),
            ],
          ),
          SwitchListTile(
            value: settings.autoWait,
            title: const Text('短期限流自动等待（不是硬额度换模）'),
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(autoWait: v)),
          ),
          FilledButton(
            onPressed: () {
              final concurrency = int.tryParse(_concurrency.text) ?? 0;
              final chunks = int.tryParse(_chunks.text) ?? 0;
              final retries = int.tryParse(_retries.text) ?? -1;
              if (concurrency < 1 ||
                  concurrency > 5 ||
                  chunks < 256 ||
                  chunks > 8192 ||
                  retries < 0 ||
                  retries > 8) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('请检查并发、分块和重试范围')));
                return;
              }
              ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(
                    settings.copyWith(
                      customPrompt: _prompt.text,
                      docConcurrency: concurrency,
                      chunkTokens: chunks,
                      maxRetries: retries,
                    ),
                  );
              ref.read(settingsControllerProvider.notifier).save();
            },
            child: const Text('保存翻译设置'),
          ),
          const Divider(height: 32),
          const GlossaryManager(),
        ],
      ),
    );
  }
}

final class GlossaryManager extends ConsumerWidget {
  const GlossaryManager({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final glossaries = ref.watch(glossaryListProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            Text('术语表', style: Theme.of(context).textTheme.titleMedium),
            TextButton(
              onPressed: () => _edit(context, ref),
              child: const Text('新建'),
            ),
            TextButton(
              onPressed: () => _import(context, ref, csv: true),
              child: const Text('导入 CSV'),
            ),
            TextButton(
              onPressed: () => _import(context, ref, csv: false),
              child: const Text('导入 JSON'),
            ),
          ],
        ),
        ...glossaries.when(
          data: (items) => items
              .map(
                (glossary) => Card(
                  child: ListTile(
                    title: Text(glossary.name),
                    subtitle: Text('${glossary.terms.length} 条术语'),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit),
                          onPressed: () =>
                              _edit(context, ref, glossary: glossary),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete),
                          onPressed: () => ref
                              .read(glossaryControllerProvider.notifier)
                              .delete(glossary.glossaryId),
                        ),
                      ],
                    ),
                  ),
                ),
              )
              .toList(),
          loading: () => [const LinearProgressIndicator()],
          error: (error, _) => [Text('术语表加载失败：$error')],
        ),
      ],
    );
  }

  static Future<void> _edit(
    BuildContext context,
    WidgetRef ref, {
    GlossaryDto? glossary,
  }) async {
    final name = TextEditingController(text: glossary?.name ?? '');
    final terms = TextEditingController(
      text:
          glossary?.terms
              .map((t) => '${t.source},${t.target},${t.note}')
              .join('\n') ??
          '',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(glossary == null ? '新建术语表' : '编辑 ${glossary.name}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: '名称'),
                ),
                TextField(
                  controller: terms,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: 'source,target,note（每行一条，最多一万条）',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final parsed = <GlossaryTerm>[];
      for (final line in terms.text.split('\n')) {
        if (line.trim().isEmpty) continue;
        final parts = line.split(',');
        parsed.add(
          GlossaryTerm(
            source: parts[0],
            target: parts.length > 1 ? parts[1] : '',
            note: parts.length > 2 ? parts.sublist(2).join(',') : '',
          ),
        );
      }
      final write = GlossaryWrite(name: name.text, terms: parsed);
      try {
        if (glossary == null)
          await ref.read(glossaryControllerProvider.notifier).create(write);
        else
          await ref
              .read(glossaryControllerProvider.notifier)
              .update(glossary.glossaryId, write);
      } on ApiException catch (error) {
        if (context.mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '保存失败${error.error?.details.line == null ? '' : '，行 ${error.error!.details.line}'}：${error.message}',
              ),
            ),
          );
      }
    }
    name.dispose();
    terms.dispose();
  }

  static Future<void> _import(
    BuildContext context,
    WidgetRef ref, {
    required bool csv,
  }) async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: csv ? 'CSV' : 'JSON',
          extensions: [csv ? 'csv' : 'json'],
        ),
      ],
    );
    if (file == null) return;
    final nameController = TextEditingController(
      text: file.name.replaceAll(RegExp(r'\.(csv|json)$'), ''),
    );
    if (!context.mounted) return;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入术语表名称'),
        content: TextField(controller: nameController),
        actions: [
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(nameController.text),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (name == null) return;
    if (csv) {
      await ref
          .read(glossaryControllerProvider.notifier)
          .importCsv(
            name,
            await MultipartFile.fromFile(file.path, filename: file.name),
          );
    } else {
      final json = jsonDecode(await File(file.path).readAsString());
      await ref
          .read(glossaryControllerProvider.notifier)
          .create(GlossaryWrite.fromJson(jsonMap(json)));
    }
    nameController.dispose();
  }
}
