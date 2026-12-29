import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/glossary/application/glossary_controller.dart';
import 'package:ai_translator/features/glossary/presentation/glossary_picker.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/features/settings/presentation/settings_row.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const academicPromptSummary =
    '面向物理学与人工智能科研文献，准确保留术语、公式、符号与专业缩写，采用严谨、简洁、符合学术规范的目标语言表达。';
const generalPromptSummary = '在准确保留原意的基础上采用自然流畅的目标语言表达，兼顾上下文连贯性与可读性。';
const physicsAiPromptTemplate = '''你是一名物理学与人工智能领域的专业学术译者。请在完整理解上下文后翻译，并遵守：
1. 准确保留科学概念、公式、变量、单位、引用、代码与专业缩写，不臆造事实。
2. 采用目标语言科研文献的规范术语与简洁句式，保持全篇术语一致、指代清晰、逻辑连贯。
3. 保留原文 Markdown 标题、列表、表格、链接与数学环境结构，不增删章节。
4. 对歧义或不确定术语选择最符合上下文的译法；确有必要时在末尾简短说明。
5. 仅输出符合要求的译文，不解释翻译过程，不添加与原文无关的内容。''';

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
  bool _editingPrompt = false;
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

  String _activePrompt(SettingsDto settings) =>
      switch (settings.translationMode) {
        TranslationMode.academic_research => academicPromptSummary,
        TranslationMode.general => generalPromptSummary,
        TranslationMode.custom => settings.customPrompt,
      };

  Future<void> _openCustomPrompt() async {
    final settings = ref.read(settingsControllerProvider).settings;
    final controller = TextEditingController(
      text: settings.translationMode == TranslationMode.custom
          ? settings.customPrompt
          : _activePrompt(settings),
    );
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('用户自定义提示词'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '物理 / AI 学术翻译参考模板',
                          style: Theme.of(dialogContext).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          physicsAiPromptTemplate,
                          maxLines: 7,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            key: const Key('fill-reference-prompt'),
                            onPressed: () {
                              controller.text = physicsAiPromptTemplate;
                              controller.selection = TextSelection.collapsed(
                                offset: controller.text.length,
                              );
                            },
                            icon: const Icon(Icons.content_copy_outlined),
                            label: const Text('填入参考模板'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                TextField(
                  key: const Key('custom-prompt-dialog-editor'),
                  controller: controller,
                  minLines: 8,
                  maxLines: 14,
                  maxLength: 8000,
                  decoration: const InputDecoration(
                    labelText: '附加提示词',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('custom-prompt-dialog-save'),
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null || !mounted) return;
    ref
        .read(settingsControllerProvider.notifier)
        .updateDraft(
          settings.copyWith(
            translationMode: TranslationMode.custom,
            customPrompt: saved,
          ),
        );
    await ref.read(settingsControllerProvider.notifier).save();
  }

  Widget _activePromptCard(SettingsDto settings) {
    final prompt = _activePrompt(settings);
    return Card(
      key: const Key('active-prompt-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('当前已选提示词', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_editingPrompt)
              TextField(
                key: const Key('active-prompt-editor'),
                controller: _prompt,
                minLines: 5,
                maxLines: 10,
                maxLength: 8000,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              )
            else
              SelectableText(
                prompt.isEmpty ? '尚未设置自定义提示词，请点击“编辑”开始撰写。' : prompt,
              ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_editingPrompt) ...[
                  TextButton(
                    onPressed: () => setState(() => _editingPrompt = false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('active-prompt-save'),
                    onPressed: _saveActivePrompt,
                    child: const Text('保存'),
                  ),
                ] else
                  OutlinedButton.icon(
                    key: const Key('active-prompt-edit'),
                    onPressed: () => _editActivePrompt(settings),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('编辑'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _editActivePrompt(SettingsDto settings) {
    final prompt = _activePrompt(settings);
    setState(() {
      _prompt.text = prompt;
      _editingPrompt = true;
    });
    ref
        .read(settingsControllerProvider.notifier)
        .updateDraft(
          settings.copyWith(
            translationMode: TranslationMode.custom,
            customPrompt: prompt,
          ),
        );
  }

  Future<void> _saveActivePrompt() async {
    ref
        .read(settingsControllerProvider.notifier)
        .updateDraft(
          ref
              .read(settingsControllerProvider)
              .settings
              .copyWith(
                translationMode: TranslationMode.custom,
                customPrompt: _prompt.text,
              ),
        );
    setState(() => _editingPrompt = false);
    await ref.read(settingsControllerProvider.notifier).save();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final newlineShortcut = ref.watch(
      sessionControllerProvider.select((s) => s.textNewlineShortcut),
    );
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsSectionHeader(title: '翻译模式与术语'),
          SettingsItemRow(
            label: '翻译模式',
            control: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
                  child: DropdownButtonFormField<TranslationMode>(
                    value: settings.translationMode,
                    isExpanded: true,
                    decoration: settingsControlDecoration(),
                    items: const [
                      DropdownMenuItem(
                        value: TranslationMode.academic_research,
                        child: Text('学术科研（物理 / AI 标准）'),
                      ),
                      DropdownMenuItem(
                        value: TranslationMode.general,
                        child: Text('通用流畅'),
                      ),
                      DropdownMenuItem(
                        value: TranslationMode.custom,
                        child: Text('用户自定义'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _editingPrompt = false);
                      ref
                          .read(settingsControllerProvider.notifier)
                          .updateDraft(settings.copyWith(translationMode: v));
                    },
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('custom-prompt-open'),
                  onPressed: _openCustomPrompt,
                  icon: const Icon(Icons.tune),
                  label: const Text('用户自定义提示词'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _activePromptCard(settings),
          const SizedBox(height: 8),
          SettingsItemRow(
            label: '输出严格度',
            control: DropdownButtonFormField<Strictness>(
              value: settings.strictness,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: const [
                DropdownMenuItem(
                  value: Strictness.strict,
                  child: Text('严格遵循模板'),
                ),
                DropdownMenuItem(
                  value: Strictness.balanced,
                  child: Text('均衡容错'),
                ),
              ],
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(strictness: v)),
            ),
          ),
          SettingsItemRow(
            label: '限流最大重试次数（0–8）',
            control: TextField(
              controller: _retries,
              keyboardType: TextInputType.number,
              decoration: settingsControlDecoration(),
            ),
          ),
          SettingsItemRow(
            label: '短期限流自动等待',
            description: '不是硬额度换模',
            control: Align(
              alignment: Alignment.centerRight,
              child: Switch(
                value: settings.autoWait,
                onChanged: (v) => ref
                    .read(settingsControllerProvider.notifier)
                    .updateDraft(settings.copyWith(autoWait: v)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const GlossaryManager(),
          const Divider(height: 36),
          const SettingsSectionHeader(title: '词典查询'),
          SettingsItemRow(
            label: '发送快捷键',
            description: '词典查询仅使用 Enter 发送，不受文本翻译快捷键影响',
            control: DropdownButtonFormField<String>(
              key: const Key('dictionary-submit-shortcut'),
              value: 'enter',
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: const [
                DropdownMenuItem(value: 'enter', child: Text('Enter')),
              ],
              onChanged: (_) {},
            ),
          ),
          const Divider(height: 36),
          const SettingsSectionHeader(title: '文本翻译'),
          SettingsItemRow(
            label: '换行快捷键',
            description:
                '当前：${newlineShortcut.displayLabel} 换行，${newlineShortcut.submitShortcutLabel} 开始翻译',
            control: DropdownButtonFormField<TextNewlineShortcut>(
              key: const Key('text-newline-shortcut'),
              value: newlineShortcut,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: TextNewlineShortcut.values
                  .map(
                    (value) => DropdownMenuItem(
                      value: value,
                      child: Text(value.displayLabel),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                ref
                    .read(sessionControllerProvider.notifier)
                    .setTextNewlineShortcut(value);
              },
            ),
          ),
          const Divider(height: 36),
          const SettingsSectionHeader(title: '文档翻译'),
          SettingsItemRow(
            label: '默认 PDF 解析方式',
            control: DropdownButtonFormField<PdfParserMode>(
              key: const Key('default-pdf-parser'),
              value: settings.pdfParser,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: PdfParserMode.values
                  .map(
                    (mode) => DropdownMenuItem(
                      value: mode,
                      child: Text(mode.displayLabel),
                    ),
                  )
                  .toList(),
              onChanged: (mode) {
                if (mode == null) return;
                ref
                    .read(settingsControllerProvider.notifier)
                    .updatePdfParser(mode);
              },
            ),
          ),
          SettingsItemRow(
            label: '文档并发数（1–5）',
            control: TextField(
              controller: _concurrency,
              keyboardType: TextInputType.number,
              decoration: settingsControlDecoration(),
            ),
          ),
          SettingsItemRow(
            label: '常规分块上限（Token，256–8192）',
            control: TextField(
              controller: _chunks,
              keyboardType: TextInputType.number,
              decoration: settingsControlDecoration(),
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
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
                        docConcurrency: concurrency,
                        chunkTokens: chunks,
                        maxRetries: retries,
                      ),
                    );
                ref.read(settingsControllerProvider.notifier).save();
              },
              child: const Text('保存翻译设置'),
            ),
          ),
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
