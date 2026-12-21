import 'dart:async';
import 'dart:io';

import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/routing/route_options.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/core/widgets/rate_limit_banner.dart';
import 'package:ai_translator/core/widgets/target_language_picker.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/application/document_list_controller.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
import 'package:ai_translator/features/documents/presentation/document_preview_state.dart';
import 'package:ai_translator/features/documents/presentation/pdf_synced_viewer.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

export 'package:ai_translator/features/documents/presentation/document_preview_state.dart'
    show documentFullPreviewProvider;

final documentDualPaneProvider = StateProvider<bool>((ref) => false);
final documentPdfCompareProvider = StateProvider<bool>((ref) => true);

String _formatTokens(int tokens) => tokens.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
  (match) => '${match[1]},',
);

ModelProfile? _modelForRoute(SessionState session, Route? route) {
  if (route == null) return null;
  for (final provider in session.providers) {
    if (provider.providerId != route.providerId) continue;
    for (final model in provider.models) {
      if (model.modelId == route.modelId) return model;
    }
  }
  return null;
}

final class DocumentTranslationPage extends ConsumerStatefulWidget {
  const DocumentTranslationPage({super.key, this.documentPicker});
  final Future<LocalFileGrant?> Function()? documentPicker;
  @override
  ConsumerState<DocumentTranslationPage> createState() =>
      _DocumentTranslationPageState();
}

final class _DocumentTranslationPageState
    extends ConsumerState<DocumentTranslationPage> {
  Object? _importError;
  late PdfParserMode _pdfParser;
  Route? _parserRoute;
  bool _importing = false;
  String? _lastImportPath;
  FileGrantSource? _lastImportSource;
  final _languageKey = GlobalKey<TargetLanguagePickerState>();
  final _unregisters = <VoidCallback>[];

  @override
  void initState() {
    super.initState();
    _pdfParser = ref.read(sessionControllerProvider).settings.pdfParser;
  }

  List<ProviderModelOption> _parserOptions(SessionState session) =>
      routeModelOptions(
        session.providers,
        includePureOcr: _pdfParser == PdfParserMode.ocr,
        prioritizeOcr: _pdfParser == PdfParserMode.ocr,
      );

  Route? _effectiveParserRoute(
    SessionState session,
    List<ProviderModelOption> options,
  ) {
    for (final option in options) {
      if (option.route == _parserRoute) return _parserRoute;
    }
    final configured = switch (_pdfParser) {
      PdfParserMode.vlm => session.settings.routes.vlm,
      PdfParserMode.ocr => session.settings.routes.ocr,
      PdfParserMode.local_text => null,
    };
    for (final option in options) {
      if (option.route == configured) return configured;
    }
    return options.isEmpty ? null : options.first.route;
  }

  String get _activeParserLabel => switch (_pdfParser) {
    PdfParserMode.local_text => '本地文本',
    PdfParserMode.vlm => '视觉模型 (VLM)',
    PdfParserMode.ocr => 'OCR 模型',
  };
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
    if (_importing) return;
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
    final parserRoute = _pdfParser == PdfParserMode.local_text
        ? null
        : _effectiveParserRoute(session, _parserOptions(session));
    if (_pdfParser != PdfParserMode.local_text && parserRoute == null) return;
    setState(() {
      _importing = true;
      _importError = null;
      _lastImportPath = grant.absolutePath;
      _lastImportSource = grant.source;
    });
    try {
      final overview = await ref
          .read(documentListControllerProvider.notifier)
          .importSelected(
            grant,
            pdfParser: _pdfParser,
            parserRoute: parserRoute,
          );
      ref.read(selectedDocumentIdProvider.notifier).state = overview.docId;
      if (mounted) {
        setState(() {
          _importError = null;
          _importing = false;
        });
        await _SelectedDocumentBody._confirmStart(
          context,
          ref,
          docId: overview.docId,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _importError = error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _retryWithAdvancedParser() async {
    final path = _lastImportPath;
    if (path == null || _importing) return;
    final session = ref.read(sessionControllerProvider);
    final ocrOptions = routeModelOptions(
      session.providers,
      includePureOcr: true,
      prioritizeOcr: true,
    );
    final vlmOptions = routeModelOptions(session.providers);
    setState(() {
      _pdfParser = ocrOptions.isNotEmpty || vlmOptions.isEmpty
          ? PdfParserMode.ocr
          : PdfParserMode.vlm;
      _parserRoute = null;
      _importError = null;
    });
    if (ocrOptions.isEmpty && vlmOptions.isEmpty) return;
    final integration = const DesktopIntegration();
    final grant = _lastImportSource == FileGrantSource.systemDrop
        ? integration.trackDrop(path)
        : integration.trackPicker(path);
    await _import(grant);
  }

  Widget _parserControls(SessionState session) {
    final options = _parserOptions(session);
    final parserRoute = _effectiveParserRoute(session, options);
    ProviderDto? parserProvider;
    for (final option in options) {
      if (option.route == parserRoute) {
        parserProvider = option.provider;
        break;
      }
    }
    final description = switch (_pdfParser) {
      PdfParserMode.local_text => '本地免费，但仅用于简单排版',
      PdfParserMode.vlm => '复杂公式与双栏论文推荐',
      PdfParserMode.ocr => '扫描件与高难排版推荐',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 280,
              child: DropdownButtonFormField<PdfParserMode>(
                key: const Key('document-pdf-parser'),
                initialValue: _pdfParser,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'PDF 解析方式'),
                items: const [
                  DropdownMenuItem(
                    value: PdfParserMode.local_text,
                    child: Text('本地文本'),
                  ),
                  DropdownMenuItem(
                    value: PdfParserMode.vlm,
                    child: Text('视觉模型 (VLM)'),
                  ),
                  DropdownMenuItem(
                    value: PdfParserMode.ocr,
                    child: Text('OCR 模型'),
                  ),
                ],
                onChanged: _importing
                    ? null
                    : (mode) {
                        if (mode == null) return;
                        setState(() {
                          _pdfParser = mode;
                          _parserRoute = null;
                          _importError = null;
                        });
                      },
              ),
            ),
            if (_pdfParser != PdfParserMode.local_text && options.isNotEmpty)
              SizedBox(
                width: 360,
                child: DropdownButtonFormField<Route>(
                  key: const Key('document-parser-route'),
                  initialValue: parserRoute,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '解析模型'),
                  items: [
                    for (final option in options)
                      DropdownMenuItem(
                        value: option.route,
                        child: Text(
                          '${option.provider.name} / ${ref.read(sessionControllerProvider.notifier).modelDisplayName(option.provider.providerId, option.model.modelId)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _importing
                      ? null
                      : (route) => setState(() => _parserRoute = route),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(description, style: Theme.of(context).textTheme.bodySmall),
        if (_pdfParser != PdfParserMode.local_text && options.isEmpty)
          Card(
            key: const Key('parser-model-empty'),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('尚未配置兼容的视觉 / OCR 模型，请先添加预配置提供商与模型。'),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('add-parser-provider'),
                    onPressed: () => context.go('/settings/providers'),
                    icon: const Icon(Icons.add),
                    label: const Text('前往添加预配置 OCR / 视觉模型'),
                  ),
                ],
              ),
            ),
          ),
        if (_pdfParser != PdfParserMode.local_text &&
            parserProvider != null &&
            !parserProvider.isLocal)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_upload_outlined, size: 18),
                SizedBox(width: 8),
                Expanded(child: Text('PDF 页面图像将发送至所选云端视觉/OCR 模型进行解析')),
              ],
            ),
          ),
        if (_importing)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              key: const Key('document-parsing-progress'),
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('正在解析文档… · $_activeParserLabel')),
              ],
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedDocumentIdProvider);
    final fullPreview = ref.watch(documentFullPreviewProvider);
    ref.listen(selectedDocumentIdProvider, (previous, next) {
      if (previous != next) {
        ref.read(documentFullPreviewProvider.notifier).state = false;
      }
    });
    if (fullPreview && selected != null) {
      return _SelectedDocumentBody(docId: selected);
    }
    if (selected != null) {
      return CustomScrollView(
        key: const Key('document-active-task-view'),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: _SelectedDocumentBody(
                docId: selected,
                languageKey: _languageKey,
              ),
            ),
          ),
        ],
      );
    }
    final session = ref.watch(sessionControllerProvider);
    final sessionController = ref.read(sessionControllerProvider.notifier);
    final documentRoute = sessionController.routeFor(TaskType.document);
    final documentModel = _modelForRoute(session, documentRoute);
    final documentDisplayName = documentRoute == null
        ? null
        : sessionController.modelDisplayName(
            documentRoute.providerId,
            documentRoute.modelId,
          );
    final formats =
        session.info?.formats.map((f) => f.name).join(' / ') ??
        'pdf / docx / markdown / txt';
    return CustomScrollView(
      key: const Key('document-new-task-view'),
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
                    if (_importing) return;
                    for (final file in details.files) {
                      _import(const DesktopIntegration().trackDrop(file.path));
                    }
                  },
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _parserControls(session),
                          const Center(
                            child: Icon(Icons.upload_file, size: 40),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '1 导入：拖拽 $formats 至此，或选择文件',
                            textAlign: TextAlign.center,
                          ),
                          Text(
                            documentModel == null
                                ? '当前模型上下文大小：未配置文档翻译模型（请先前往设置配置）'
                                : '当前模型上下文大小：${_formatTokens(documentModel.contextWindow)} tokens（$documentDisplayName · 最大输出 ${_formatTokens(documentModel.maxTokens)} tokens）',
                            key: const Key('document-model-context-info'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          FilledButton.icon(
                            key: const Key('document-import'),
                            onPressed: _importing
                                ? null
                                : () async {
                                    final grant =
                                        await (widget.documentPicker?.call() ??
                                            const DesktopIntegration()
                                                .pickDocument());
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
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _error(Object error) {
    final apiError = switch (error) {
      final ApiException exception => exception.error,
      final ApiErrorDto dto => dto,
      _ => null,
    };
    final feedback = apiError != null
        ? ErrorFeedbackMapper.fromError(apiError.code)
        : const ErrorFeedback(
            message: '导入失败，请检查文件与连接。',
            tier: FeedbackTier.inline,
            action: '显式重试',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorFeedbackBanner(feedback: feedback),
        if (apiError?.code == ApiErrorCode.E_DOC_NO_TEXT_LAYER)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('retry-advanced-parser'),
              onPressed: _retryWithAdvancedParser,
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('改用 OCR / 视觉模型重新解析'),
            ),
          ),
      ],
    );
  }
}

String _documentStatusLabel(JobState status) => switch (status) {
  JobState.ready => '待翻译',
  JobState.running || JobState.waiting || JobState.pausing => '翻译中',
  JobState.completed => '翻译完成',
  JobState.paused => '已暂停',
  JobState.failed => '失败',
  JobState.cancelled => '已取消',
};

final class _SelectedDocumentBody extends ConsumerWidget {
  const _SelectedDocumentBody({required this.docId, this.languageKey});
  final String docId;
  final GlobalKey<TargetLanguagePickerState>? languageKey;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(documentJobControllerProvider(docId));
    ref.listen(documentJobControllerProvider(docId), (previous, next) {
      if (previous?.status != JobState.completed &&
          next.status == JobState.completed) {
        ref.read(documentFullPreviewProvider.notifier).state = true;
      }
    });
    if (ref.watch(documentFullPreviewProvider)) {
      return _FullDocumentPreview(docId: docId, state: state);
    }
    final overview = state.overview;
    final canPreview =
        overview != null &&
        (state.status == JobState.completed ||
            state.slotState.wholeTranslatedMarkdown.trim().isNotEmpty ||
            overview.hasSourcePdf);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Text(
                    overview?.fileName ?? docId,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(height: 8),
                Chip(label: Text(_documentStatusLabel(state.status))),
              ],
            ),
            OutlinedButton.icon(
              key: const Key('document-close-task'),
              onPressed: () => unawaited(_closeTask(context, ref)),
              icon: const Icon(Icons.close),
              label: const Text('关闭任务'),
            ),
          ],
        ),
        if (state.status == JobState.ready) ...[
          const SizedBox(height: 16),
          TargetLanguagePicker(
            key: languageKey,
            target: ref.watch(documentLanguageProvider).target,
            source: ref.watch(documentLanguageProvider).source,
            catalog: ref.watch(sessionControllerProvider).catalog,
            onChanged: (target, source) =>
                ref.read(documentLanguageProvider.notifier).state = (
                  target: target,
                  source: source,
                ),
          ),
        ],
        const SizedBox(height: 16),
        if (state.error != null) _SelectedDocumentBody._error(state.error!),
        if (overview == null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (state.error == null)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  Text(
                    state.error == null ? '正在加载文档任务…' : '无法加载文档任务，请重试或关闭任务。',
                  ),
                  OutlinedButton.icon(
                    key: const Key('document-retry-detail'),
                    onPressed: () => unawaited(
                      ref
                          .read(documentJobControllerProvider(docId).notifier)
                          .loadDetail()
                          .catchError((Object _) {}),
                    ),
                    icon: const Icon(Icons.refresh),
                    label: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        if (overview != null) ...[
          _PreflightCard(overview: overview, state: state),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('document-open-preview'),
                  onPressed: canPreview
                      ? () =>
                            ref
                                    .read(documentFullPreviewProvider.notifier)
                                    .state =
                                true
                      : null,
                  icon: const Icon(Icons.preview_outlined),
                  label: const Text('打开翻译预览'),
                ),
                FilledButton.tonalIcon(
                  key: const Key('document-start'),
                  onPressed: state.active
                      ? null
                      : state.status == JobState.paused ||
                            state.status == JobState.failed
                      ? ref
                            .read(documentJobControllerProvider(docId).notifier)
                            .resume
                      : () => _confirmStart(context, ref),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    state.status == JobState.paused ||
                            state.status == JobState.failed
                        ? '恢复翻译'
                        : '开始翻译',
                  ),
                ),
              ],
            ),
          ),
        ],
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
        if (state.status == JobState.completed) _ExportBar(docId: docId),
        if (state.exportMessage != null) Text(state.exportMessage!),
        _PrivacyCleanupBar(docId: docId),
      ],
    );
  }

  Future<void> _closeTask(BuildContext context, WidgetRef ref) async {
    final state = ref.read(documentJobControllerProvider(docId));
    if (state.active) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('关闭当前任务？'),
          content: const Text(
            '当前任务仍在后台翻译，关闭界面不会删除任务或中断已保存进度，可随时从右侧文档任务列表重新打开。是否返回新建任务？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('关闭并返回'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }
    ref.read(documentFullPreviewProvider.notifier).state = false;
    ref.read(selectedDocumentIdProvider.notifier).state = null;
  }

  static Future<void> _confirmStart(
    BuildContext context,
    WidgetRef ref, {
    String? docId,
  }) async {
    final session = ref.read(sessionControllerProvider);
    final route = ref
        .read(sessionControllerProvider.notifier)
        .routeFor(TaskType.document);
    final model = _modelForRoute(session, route);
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
        title: const Text('是否立即开始翻译？'),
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
            if (model != null) ...[
              Text(
                '模型上下文大小：${_formatTokens(model.contextWindow)} tokens（最大输出 ${_formatTokens(model.maxTokens)} tokens）',
              ),
              if ((model.contextWindow <= 16384 || model.maxTokens <= 4096) &&
                  session.thinkingEnabled)
                const Text(
                  '提示：当前模型上下文或最大输出较小且已开启深度思考，长段落将自动分段并按需回退标准模式。',
                ),
            ],
            Text('数据去向：${privacy.label}'),
            Text('深度思考：${session.thinkingEnabled ? '已开启' : '已关闭'}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('暂不翻译'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始翻译'),
          ),
        ],
      ),
    );
    final selectedDocId = docId ?? ref.read(selectedDocumentIdProvider);
    if (confirmed == true && selectedDocId != null) {
      await ref
          .read(documentJobControllerProvider(selectedDocId).notifier)
          .start(
            request: DocumentStartRequest(
              fullContext: true,
              thinkingEnabled: session.thinkingEnabled,
            ),
          );
    }
  }

  static Widget _error(Object error) {
    final apiError = switch (error) {
      final ApiException exception => exception.error,
      final ApiErrorDto dto => dto,
      _ => null,
    };
    return ErrorFeedbackBanner(
      feedback: apiError != null
          ? ErrorFeedbackMapper.fromError(apiError.code)
          : const ErrorFeedback(
              message: '任务操作失败，已完成快照仍保留。',
              tier: FeedbackTier.banner,
              action: '读取详情后重试',
            ),
    );
  }
}

final class _PreflightCard extends StatefulWidget {
  const _PreflightCard({required this.overview, required this.state});

  final DocumentOverview overview;
  final DocumentJobState state;

  @override
  State<_PreflightCard> createState() => _PreflightCardState();
}

final class _PreflightCardState extends State<_PreflightCard> {
  bool _preflightExpanded = false;

  @override
  Widget build(BuildContext context) {
    final overview = widget.overview;
    final formulas =
        overview.protection.mathInline + overview.protection.mathBlock;
    final figures =
        widget.state.detail?.pages.fold<int>(
          0,
          (total, page) => total + page.figures.length,
        ) ??
        0;
    return Card(
      key: const Key('document-preflight-card'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_outline, color: Colors.green),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '提取校验完成 · ${overview.fileName} · ${overview.pageCount ?? '-'}页 / ${overview.totalChunks}块 · 公式 $formulas · 独立图注 $figures',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  key: const Key('document-preflight-toggle'),
                  onPressed: () =>
                      setState(() => _preflightExpanded = !_preflightExpanded),
                  icon: Icon(
                    _preflightExpanded ? Icons.expand_less : Icons.expand_more,
                  ),
                  label: Text(_preflightExpanded ? '收起详情' : '展开详情'),
                ),
              ],
            ),
            AnimatedCrossFade(
              firstChild: const SizedBox(width: double.infinity),
              secondChild: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(),
                  Text(
                    '2 预检 / 提取校验 · ${overview.sections.length} 章节',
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
                ],
              ),
              crossFadeState: _preflightExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 180),
            ),
          ],
        ),
      ),
    );
  }
}

final class _FullDocumentPreview extends ConsumerWidget {
  const _FullDocumentPreview({required this.docId, required this.state});

  final String docId;
  final DocumentJobState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = state.detail;
    final pdfAvailable =
        detail?.hasSourcePdf == true && (detail?.pageCount ?? 0) > 0;
    final compare = ref.watch(documentPdfCompareProvider);
    final dual = ref.watch(documentDualPaneProvider);
    final overview = state.overview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: const Key('preview-back-button'),
                  onPressed: () =>
                      ref.read(documentFullPreviewProvider.notifier).state =
                          false,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('返回'),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Text(
                    overview?.fileName ?? docId,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (overview?.detectedLanguageLabel != null)
                  Chip(label: Text('【${overview!.detectedLanguageLabel}】')),
                Chip(
                  label: Text(
                    state.status == JobState.completed
                        ? '翻译完成'
                        : state.active
                        ? '翻译中'
                        : state.status.name,
                  ),
                ),
                if (state.active) ...[
                  TextButton(
                    onPressed: ref
                        .read(documentJobControllerProvider(docId).notifier)
                        .pause,
                    child: const Text('暂停'),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('preview-interrupt'),
                    onPressed: ref
                        .read(documentJobControllerProvider(docId).notifier)
                        .cancel,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('打断翻译'),
                  ),
                ],
                if (pdfAvailable)
                  SegmentedButton<bool>(
                    key: const Key('document-preview-mode'),
                    segments: const [
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.picture_as_pdf_outlined),
                        label: Text('原 PDF 对照'),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.article_outlined),
                        label: Text('整篇译文'),
                      ),
                    ],
                    selected: {compare},
                    onSelectionChanged: (selection) =>
                        ref.read(documentPdfCompareProvider.notifier).state =
                            selection.single,
                  )
                else
                  SegmentedButton<bool>(
                    key: const Key('document-non-pdf-preview-mode'),
                    segments: const [
                      ButtonSegment(value: false, label: Text('单栏译文')),
                      ButtonSegment(value: true, label: Text('原文对照')),
                    ],
                    selected: {dual},
                    onSelectionChanged: (selection) =>
                        ref.read(documentDualPaneProvider.notifier).state =
                            selection.single,
                  ),
                if (state.status == JobState.completed)
                  _ExportBar(docId: docId),
                if (state.slotState.exceptionSlots.isNotEmpty)
                  CompactExceptionButton(docId: docId, state: state),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: pdfAvailable && compare
                ? PdfSyncedViewer(
                    docId: docId,
                    detail: detail!,
                    isRunning: state.active,
                    fillViewport: true,
                  )
                : WholeDocumentOutput(
                    slotState: state.slotState,
                    fillViewport: true,
                  ),
          ),
        ),
      ],
    );
  }
}

final class CompactExceptionButton extends StatelessWidget {
  const CompactExceptionButton({
    super.key,
    required this.docId,
    required this.state,
  });

  final String docId;
  final DocumentJobState state;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('preview-exception-retry'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: SizedBox(
          width: 520,
          height: 420,
          child: SingleChildScrollView(
            child: _DocumentExceptionTray(
              docId: docId,
              slots: state.slotState.exceptionSlots,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    ),
    icon: const Icon(Icons.healing_outlined),
    label: Text('异常片段重译（${state.slotState.exceptionSlots.length}）'),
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
  const WholeDocumentOutput({
    super.key,
    required this.slotState,
    this.fillViewport = false,
  });
  final DocumentSlotState slotState;
  final bool fillViewport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final translated = documentDisplayMarkdown(
      slotState.wholeTranslatedMarkdown,
    );
    final source = slotState.wholeSourceMarkdown;
    final dual = ref.watch(documentDualPaneProvider);
    final output = dual
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.only(right: 16),
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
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
          );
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
            : fillViewport
            ? Column(children: [Expanded(child: output)])
            : SizedBox(height: 560, child: output),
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
      initiallyExpanded: true,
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
            key: const Key('document-delete-task'),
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
                    onPressed: () async {
                      Navigator.of(dialogContext).pop();
                      try {
                        await ref
                            .read(documentJobControllerProvider(docId).notifier)
                            .delete();
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('文档任务删除失败，请检查连接后重试')),
                          );
                        }
                      }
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
