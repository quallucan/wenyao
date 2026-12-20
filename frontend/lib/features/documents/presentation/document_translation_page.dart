import 'dart:async';
import 'dart:io';

import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/core/widgets/rate_limit_banner.dart';
import 'package:ai_translator/core/widgets/target_language_picker.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/application/document_list_controller.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';

final documentDualPaneProvider = StateProvider<bool>((ref) => false);

final class DocumentTranslationPage extends ConsumerStatefulWidget {
  const DocumentTranslationPage({super.key});
  @override
  ConsumerState<DocumentTranslationPage> createState() =>
      _DocumentTranslationPageState();
}

final class _DocumentTranslationPageState
    extends ConsumerState<DocumentTranslationPage> {
  Object? _importError;
  final _languageKey = GlobalKey<TargetLanguagePickerState>();
  final _unregisters = <VoidCallback>[];
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unregisters.isNotEmpty) return;
    final registry = ref.read(appActionRegistryProvider)..scope = 'documents';
    _unregisters.add(
      registry.register(
        AppActions.language,
        () => _languageKey.currentState?.open(),
      ),
    );
    _unregisters.add(
      registry.register(AppActions.submit, () {
        if (ref.read(selectedDocumentIdProvider) != null) {
          _SelectedDocumentBody._confirmStart(context, ref);
        }
      }),
    );
    _unregisters.add(
      registry.register(AppActions.save, () {
        final id = ref.read(selectedDocumentIdProvider);
        if (id != null &&
            ref.read(documentJobControllerProvider(id)).status ==
                JobState.completed) {
          unawaited(
            showDialog<void>(
              context: context,
              builder: (dialogContext) =>
                  _ExportDialog(docId: id, format: ExportFormat.markdown),
            ),
          );
        }
      }),
    );
  }

  @override
  void dispose() {
    for (final unregister in _unregisters) unregister();
    super.dispose();
  }

  Future<void> _import(LocalFileGrant grant) async {
    final session = ref.read(sessionControllerProvider);
    if (session.info?.mode == 'remote') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('确认上传文件'),
          content: Text(
            '文件将上传至 ${session.info?.mode == 'remote' ? session.trustDomainKey : '远程后端'}，模型处理路由将在开始前再次确认。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认上传'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    try {
      final overview = await ref
          .read(documentListControllerProvider.notifier)
          .importSelected(grant);
      ref.read(selectedDocumentIdProvider.notifier).state = overview.docId;
      setState(() => _importError = null);
    } catch (error) {
      setState(() => _importError = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedDocumentIdProvider);
    final session = ref.watch(sessionControllerProvider);
    final formats =
        session.info?.formats.map((f) => f.name).join(' / ') ??
        'pdf / docx / markdown / txt';
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('文档翻译', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                TargetLanguagePicker(
                  key: _languageKey,
                  target: ref.watch(documentLanguageProvider).target,
                  source: ref.watch(documentLanguageProvider).source,
                  catalog: session.catalog,
                  onChanged: (target, source) =>
                      ref.read(documentLanguageProvider.notifier).state = (
                        target: target,
                        source: source,
                      ),
                ),
                const SizedBox(height: 12),
                DropTarget(
                  onDragDone: (details) {
                    for (final file in details.files)
                      _import(const DesktopIntegration().trackDrop(file.path));
                  },
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          const Icon(Icons.upload_file, size: 40),
                          Text('1 导入：拖拽 $formats 至此，或选择文件'),
                          Text(
                            '上限 ${session.info?.maxUploadBytes ?? 104857600} 字节；本地路径拒收时自动回退 multipart。',
                          ),
                          FilledButton.icon(
                            key: const Key('document-import'),
                            onPressed: () async {
                              final grant = await const DesktopIntegration()
                                  .pickDocument();
                              if (grant != null) await _import(grant);
                            },
                            icon: const Icon(Icons.folder_open),
                            label: const Text('选择文件'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_importError != null) _error(_importError!),
                if (selected != null) _SelectedDocumentBody(docId: selected),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static Widget _error(Object error) {
    final feedback = error is ApiErrorDto
        ? ErrorFeedbackMapper.fromError(error.code)
        : const ErrorFeedback(
            message: '导入失败，请检查文件与连接。',
            tier: FeedbackTier.inline,
            action: '显式重试',
          );
    return ErrorFeedbackBanner(feedback: feedback);
  }
}

final class _SelectedDocumentBody extends ConsumerWidget {
  const _SelectedDocumentBody({required this.docId});
  final String docId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(documentJobControllerProvider(docId));
    final overview = state.overview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error != null) _SelectedDocumentBody._error(state.error!),
        if (overview != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '2 预检：${overview.fileName} · ${overview.totalChunks} 块 · ${overview.sections.length} 章节',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '行内公式 ${overview.protection.mathInline} · 块公式 ${overview.protection.mathBlock} · '
                    '代码 ${overview.protection.code} · 其他 ${overview.protection.other}',
                  ),
                  ExpansionTile(
                    title: Text('章节结构（${overview.sections.length}）'),
                    initiallyExpanded: overview.sections.length <= 6,
                    tilePadding: EdgeInsets.zero,
                    children: [
                      for (final section in overview.sections)
                        _SectionTree(section: section),
                    ],
                  ),
                  for (final warning in overview.warnings)
                    ErrorFeedbackBanner(
                      feedback: ErrorFeedbackMapper.fromWarning(warning.code),
                    ),
                  FilledButton.icon(
                    key: const Key('document-start'),
                    onPressed: state.active
                        ? null
                        : () => _confirmStart(context, ref),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('开始翻译'),
                  ),
                ],
              ),
            ),
          ),
        if (state.detail != null || state.active)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '3 运行：${state.status.name} · ${state.slotState.lastSequence} 帧',
                  ),
                  if (state.active) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '翻译中…',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Spacer(),
                        FilledButton.tonalIcon(
                          key: const Key('document-interrupt-inline'),
                          onPressed: ref
                              .read(
                                documentJobControllerProvider(docId).notifier,
                              )
                              .cancel,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: const Text('打断翻译'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '翻译中… 已完成 ${state.detail?.completedChunks ?? state.overview?.completedChunks ?? 0} / ${state.detail?.totalChunks ?? state.overview?.totalChunks ?? 0} 块',
                    ),
                  ],
                  LinearProgressIndicator(
                    value:
                        (state.detail?.progressPercent ??
                            state.overview?.progressPercent ??
                            0) /
                        100,
                  ),
                  if (state.retryAfterMs != null)
                    RateLimitBanner(
                      retryAfterMs: state.retryAfterMs!,
                      onPause: ref
                          .read(documentJobControllerProvider(docId).notifier)
                          .pause,
                      onCancel: ref
                          .read(documentJobControllerProvider(docId).notifier)
                          .cancel,
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: state.active
                            ? ref
                                  .read(
                                    documentJobControllerProvider(docId)
                                        .notifier,
                                  )
                                  .pause
                            : null,
                        child: const Text('暂停'),
                      ),
                      TextButton(
                        onPressed:
                            state.status == JobState.paused ||
                                state.status == JobState.failed
                            ? ref
                                  .read(
                                    documentJobControllerProvider(docId)
                                        .notifier,
                                  )
                                  .resume
                            : null,
                        child: const Text('恢复'),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('document-interrupt'),
                        style: FilledButton.styleFrom(
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onErrorContainer,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .errorContainer,
                        ),
                        onPressed: state.active
                            ? ref
                                  .read(
                                    documentJobControllerProvider(docId)
                                        .notifier,
                                  )
                                  .cancel
                            : null,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('打断翻译'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (state.slotState.slots.isNotEmpty || state.active) ...[
          Row(
            children: [
              const Expanded(child: Text('4 预览')),
              if (state.detail?.detectedLanguageLabel != null)
                Chip(label: Text('【${state.detail!.detectedLanguageLabel}】')),
              TextButton(
                onPressed: () =>
                    ref.read(documentDualPaneProvider.notifier).state = !ref
                        .read(documentDualPaneProvider),
                child: Text(
                  ref.watch(documentDualPaneProvider) ? '单栏译文' : '原文-译文对照',
                ),
              ),
            ],
          ),
          WholeDocumentOutput(slotState: state.slotState),
          if (state.slotState.exceptionSlots.isNotEmpty)
            _DocumentExceptionTray(
              docId: docId,
              slots: state.slotState.exceptionSlots,
            ),
        ],
        if (state.status == JobState.completed) _ExportBar(docId: docId),
        if (state.exportMessage != null) Text(state.exportMessage!),
        _PrivacyCleanupBar(docId: docId),
      ],
    );
  }

  static Future<void> _confirmStart(BuildContext context, WidgetRef ref) async {
    final session = ref.read(sessionControllerProvider);
    final route = ref
        .read(sessionControllerProvider.notifier)
        .routeFor(TaskType.document);
    ProviderDto? provider;
    for (final item in session.providers) {
      if (item.providerId == route?.providerId) provider = item;
    }
    final privacy = RoutePrivacyResolver.resolve(
      backendMode: session.info?.mode == 'remote'
          ? BackendMode.remote
          : BackendMode.sidecar,
      isLocal: provider?.isLocal ?? false,
      baseUrl: provider?.baseUrl,
      proxy: provider?.proxy,
      detectorProvider: session.settings.detectorProvider,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认模型与数据去向'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '文档翻译默认使用所选模型的全量上下文窗口以获得最佳全篇学术连贯性。长文档单次请求消耗的 Token 额度较高，请注意模型额度消耗。',
            ),
            const SizedBox(height: 16),
            Text(
              '当前模型：${route == null ? '使用场景默认模型' : ref.read(sessionControllerProvider.notifier).modelDisplayName(route.providerId, route.modelId)}',
            ),
            Text('数据去向：${privacy.label}'),
            Text('深度思考：${session.thinkingEnabled ? '已开启' : '已关闭'}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认开始'),
          ),
        ],
      ),
    );
    if (confirmed == true)
      await ref
          .read(
            documentJobControllerProvider(ref.read(selectedDocumentIdProvider)!)
                .notifier,
          )
          .start(
            request: DocumentStartRequest(
              fullContext: true,
              thinkingEnabled: session.thinkingEnabled,
            ),
          );
  }

  static Widget _error(Object error) => ErrorFeedbackBanner(
    feedback: error is ApiErrorDto
        ? ErrorFeedbackMapper.fromError(error.code)
        : const ErrorFeedback(
            message: '任务操作失败，已完成快照仍保留。',
            tier: FeedbackTier.banner,
            action: '读取详情后重试',
          ),
  );
}

final class _SectionTree extends StatelessWidget {
  const _SectionTree({required this.section});
  final SectionNode section;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: (section.level - 1) * 12.0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('§ ${section.title}', maxLines: 2),
        for (final child in section.children) _SectionTree(section: child),
      ],
    ),
  );
}

String documentDisplayMarkdown(String source) =>
    source.replaceFirst(RegExp(r'^【[^【】\r\n]+】\r?\n\r?\n'), '');

final class WholeDocumentOutput extends ConsumerWidget {
  const WholeDocumentOutput({super.key, required this.slotState});
  final DocumentSlotState slotState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final translated = documentDisplayMarkdown(
      slotState.wholeTranslatedMarkdown,
    );
    final source = slotState.wholeSourceMarkdown;
    final dual = ref.watch(documentDualPaneProvider);
    return Card(
      key: const Key('document-unified-output'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: translated.isEmpty
            ? const SizedBox(
                height: 120,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Flexible(child: Text('正在使用全量上下文翻译文档，首块完成后将整块呈现结果…')),
                  ],
                ),
              )
            : SizedBox(
                height: 560,
                child: dual
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.only(right: 16),
                              decoration: BoxDecoration(
                                border: Border(
                                  right: BorderSide(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outlineVariant,
                                  ),
                                ),
                              ),
                              child: SingleChildScrollView(
                                child: AcademicMarkdownRenderer(
                                  source: source,
                                  isFinal: true,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: SingleChildScrollView(
                              child: AcademicMarkdownRenderer(
                                key: const Key('document-whole-translation'),
                                source: translated,
                                isFinal: true,
                              ),
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        child: AcademicMarkdownRenderer(
                          key: const Key('document-whole-translation'),
                          source: translated,
                          isFinal: true,
                        ),
                      ),
              ),
      ),
    );
  }
}

final class _DocumentExceptionTray extends ConsumerWidget {
  const _DocumentExceptionTray({required this.docId, required this.slots});
  final String docId;
  final List<DocumentChunkSlot> slots;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: ExpansionTile(
      title: Text('异常片段重译（${slots.length}）'),
      subtitle: const Text('保留原文或翻译失败的片段可在此单独重译'),
      children: [
        for (final slot in slots)
          ListTile(
            leading: Icon(
              slot.status == BlockState.failed
                  ? Icons.error_outline
                  : Icons.shield_outlined,
            ),
            title: Text(
              '片段 ${slot.chunkIndex + 1} · ${slot.status == BlockState.failed ? '翻译失败' : '已保留原文'}',
            ),
            subtitle: Text(
              slot.errorCode?.name ?? '公式或结构校验未通过',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: TextButton(
              key: Key('document-retry-${slot.chunkIndex}'),
              onPressed: () => _retry(context, ref, slot.chunkIndex),
              child: const Text('单块重译'),
            ),
          ),
      ],
    ),
  );

  Future<void> _retry(
    BuildContext context,
    WidgetRef ref,
    int chunkIndex,
  ) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('单块重译'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(labelText: '附加偏好（1–2000 码点，可留空）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始重译'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(documentJobControllerProvider(docId).notifier)
          .retryChunk(
            chunkIndex,
            extraPrompt: controller.text.isEmpty ? null : controller.text,
          );
    }
    controller.dispose();
  }
}

final class DocumentChunkCard extends ConsumerWidget {
  const DocumentChunkCard({
    super.key,
    required this.docId,
    required this.chunkIndex,
  });
  final String docId;
  final int chunkIndex;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = ref.watch(
      documentJobControllerProvider(docId)
          .select((s) => s.slotState.slots[chunkIndex]),
    );
    if (slot == null) return const SizedBox.shrink();
    final dual = ref.watch(documentDualPaneProvider);
    final preserved = slot.status == BlockState.preserved;
    return Card(
      color: preserved ? Theme.of(context).colorScheme.tertiaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: preserved
              ? Colors.amber
              : Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                Chip(label: Text('块 ${chunkIndex + 1} · ${slot.status.name}')),
                if (preserved) const Text('已保留原文，公式/结构校验未通过'),
                if (preserved || slot.status == BlockState.failed)
                  TextButton(
                    onPressed: () => _retry(context, ref, chunkIndex),
                    child: const Text('单块重译'),
                  ),
              ],
            ),
            if (dual)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.only(right: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                      child: AcademicMarkdownRenderer(
                        source: slot.sourceMarkdown,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AcademicMarkdownRenderer(source: slot.displayText),
                  ),
                ],
              )
            else
              AcademicMarkdownRenderer(source: slot.displayText),
          ],
        ),
      ),
    );
  }

  Future<void> _retry(
    BuildContext context,
    WidgetRef ref,
    int chunkIndex,
  ) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('单块重译'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          maxLength: 2000,
          decoration: const InputDecoration(labelText: '附加偏好（1–2000 码点，可留空）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始重译'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(documentJobControllerProvider(docId).notifier)
          .retryChunk(
            chunkIndex,
            extraPrompt: controller.text.isEmpty ? null : controller.text,
          );
    }
    controller.dispose();
  }
}

final class _ExportBar extends ConsumerWidget {
  const _ExportBar({required this.docId});
  final String docId;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Wrap(
    spacing: 8,
    children: [
      FilledButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (dialogContext) =>
              _ExportDialog(docId: docId, format: ExportFormat.markdown),
        ),
        icon: const Icon(Icons.download),
        label: const Text('导出 Markdown'),
      ),
      FilledButton.icon(
        onPressed: ref.watch(sessionControllerProvider).pdfEnabled
            ? () => showDialog<void>(
                context: context,
                builder: (dialogContext) =>
                    _ExportDialog(docId: docId, format: ExportFormat.pdf),
              )
            : null,
        icon: const Icon(Icons.picture_as_pdf),
        label: const Text('导出 PDF'),
      ),
    ],
  );
}

final class _ExportDialog extends ConsumerStatefulWidget {
  const _ExportDialog({required this.docId, required this.format});
  final String docId;
  final ExportFormat format;
  @override
  ConsumerState<_ExportDialog> createState() => _ExportDialogState();
}

final class _ExportDialogState extends ConsumerState<_ExportDialog> {
  bool languageTag = true;
  bool frontmatter = false;
  String paper = 'a4';
  double fontPt = 11;
  double marginMm = 22;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('导出 ${widget.format.name}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            value: languageTag,
            onChanged: (v) => setState(() => languageTag = v),
            title: const Text('包含语言标签'),
          ),
          if (widget.format == ExportFormat.markdown)
            SwitchListTile(
              value: frontmatter,
              onChanged: (v) => setState(() => frontmatter = v),
              title: const Text('包含 YAML Frontmatter'),
            ),
          if (widget.format == ExportFormat.pdf) ...[
            DropdownButtonFormField(
              value: paper,
              decoration: const InputDecoration(labelText: '纸张'),
              items: const [
                DropdownMenuItem(value: 'a4', child: Text('A4')),
                DropdownMenuItem(value: 'letter', child: Text('Letter')),
              ],
              onChanged: (v) => setState(() => paper = v ?? 'a4'),
            ),
            DropdownButtonFormField(
              value: fontPt,
              decoration: const InputDecoration(labelText: '字号'),
              items: const [8.0, 10.0, 11.0, 12.0, 14.0, 16.0]
                  .map((v) => DropdownMenuItem(value: v, child: Text('$v pt')))
                  .toList(),
              onChanged: (v) => setState(() => fontPt = v ?? 11),
            ),
            DropdownButtonFormField(
              value: marginMm,
              decoration: const InputDecoration(labelText: '页边距 mm'),
              items: const [10.0, 16.0, 22.0, 30.0, 40.0]
                  .map((v) => DropdownMenuItem(value: v, child: Text('$v')))
                  .toList(),
              onChanged: (v) => setState(() => marginMm = v ?? 22),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () async {
          final extension = widget.format == ExportFormat.pdf ? 'pdf' : 'md';
          final path = await const DesktopIntegration().chooseSavePath(
            'translation.$extension',
          );
          if (path == null || !context.mounted) return;
          final request = DocumentExportRequest(
            format: widget.format,
            includeLanguageTag: languageTag,
            includeFrontmatter:
                widget.format == ExportFormat.markdown && frontmatter,
            style: widget.format == ExportFormat.pdf
                ? PdfStyle(paper: paper, fontPt: fontPt, marginMm: marginMm)
                : null,
          );
          await ref
              .read(documentJobControllerProvider(widget.docId).notifier)
              .export(request, File(path));
          if (context.mounted) Navigator.of(context).pop();
        },
        child: const Text('选择位置并导出'),
      ),
    ],
  );
}

final class _PrivacyCleanupBar extends ConsumerWidget {
  const _PrivacyCleanupBar({required this.docId});
  final String docId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(sessionControllerProvider).settings;
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            value: settings.purgeUpload,
            title: const Text('仅清理临时上传副本'),
            subtitle: const Text('原始用户文件永不删除；数据库手稿、译文与断点仍保留。'),
            onChanged: (value) {
              ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(purgeUpload: value));
              ref.read(settingsControllerProvider.notifier).save();
            },
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('删除整个文档任务'),
                content: const Text('删除数据库手稿、IR、全部块、译文、回放缓存、断点及工作区。此操作不可撤销。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () {
                      ref
                          .read(documentJobControllerProvider(docId).notifier)
                          .delete();
                      Navigator.of(dialogContext).pop();
                    },
                    child: const Text('永久删除'),
                  ),
                ],
              ),
            ),
            icon: const Icon(Icons.delete_forever),
            label: const Text('删除整个文档任务'),
          ),
        ],
      ),
    );
  }
}
