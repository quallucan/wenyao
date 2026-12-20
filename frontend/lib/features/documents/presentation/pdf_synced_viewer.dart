import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class PdfSyncedViewer extends ConsumerStatefulWidget {
  const PdfSyncedViewer({
    super.key,
    required this.docId,
    required this.detail,
    required this.isRunning,
    this.apiClient,
    this.fillViewport = false,
  });

  final String docId;
  final DocumentDetail detail;
  final bool isRunning;
  final ApiClient? apiClient;
  final bool fillViewport;

  @override
  ConsumerState<PdfSyncedViewer> createState() => _PdfSyncedViewerState();
}

final class _PdfSyncedViewerState extends ConsumerState<PdfSyncedViewer> {
  static const _cacheLimit = 16;
  final _cache = <int, Uint8List>{};
  final _loading = <int>{};
  final _errors = <int, Object>{};
  final _focusNode = FocusNode(debugLabel: 'PDF synchronized viewer');
  final _pdfHScrollController = ScrollController();
  final _pdfVScrollController = ScrollController();
  final _captionsScrollController = ScrollController();
  final _bodyScrollController = ScrollController();
  int _currentPage = 1;
  int _generation = 0;
  double _zoom = 1;

  int get _pageCount => widget.detail.pageCount ?? 0;

  @override
  void initState() {
    super.initState();
    _ensurePage(_currentPage);
  }

  @override
  void didUpdateWidget(covariant PdfSyncedViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.docId != widget.docId) {
      _generation++;
      _cache.clear();
      _loading.clear();
      _errors.clear();
      _currentPage = 1;
      _zoom = 1;
      _ensurePage(_currentPage);
      return;
    }
    if (_currentPage > _pageCount && _pageCount > 0) {
      _currentPage = _pageCount;
      _ensurePage(_currentPage);
    }
  }

  @override
  void dispose() {
    _generation++;
    _cache.clear();
    _focusNode.dispose();
    _pdfHScrollController.dispose();
    _pdfVScrollController.dispose();
    _captionsScrollController.dispose();
    _bodyScrollController.dispose();
    super.dispose();
  }

  void _resetScrollPositions() {
    for (final controller in [
      _pdfVScrollController,
      _captionsScrollController,
      _bodyScrollController,
    ]) {
      if (controller.hasClients) controller.jumpTo(0);
    }
  }

  void _ensurePage(int page, {bool force = false}) {
    if (page < 1 || page > _pageCount || _loading.contains(page)) return;
    if (!force && _cache.containsKey(page)) return;
    final client =
        widget.apiClient ?? ref.read(sessionControllerProvider).client;
    if (client == null) {
      _errors[page] = StateError('后端尚未连接');
      return;
    }
    if (force) _cache.remove(page);
    _errors.remove(page);
    _loading.add(page);
    unawaited(_fetchPage(client, page, _generation));
  }

  Future<void> _fetchPage(ApiClient client, int page, int generation) async {
    try {
      final bytes = await client.fetchDocumentPageImage(
        widget.docId,
        page,
        dpi: 160,
      );
      if (!mounted || generation != _generation) return;
      _cache
        ..remove(page)
        ..[page] = bytes;
      while (_cache.length > _cacheLimit) {
        _cache.remove(_cache.keys.first);
      }
      _errors.remove(page);
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      _errors[page] = error;
    } finally {
      if (mounted && generation == _generation) {
        _loading.remove(page);
        setState(() {});
        if (page == _currentPage) _ensurePage(_currentPage + 1);
      }
    }
  }

  void _goToPage(int page) {
    if (page < 1 || page > _pageCount || page == _currentPage) return;
    setState(() {
      _currentPage = page;
      final cached = _cache.remove(page);
      if (cached != null) _cache[page] = cached;
    });
    _resetScrollPositions();
    _ensurePage(page);
    _ensurePage(page + 1);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext?.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      final previous = _currentPage;
      _goToPage(_currentPage - 1);
      return previous == _currentPage
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      final previous = _currentPage;
      _goToPage(_currentPage + 1);
      return previous == _currentPage
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;
    return Card(
      key: const Key('pdf-synced-viewer'),
      clipBehavior: Clip.antiAlias,
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _focusNode.requestFocus,
          child: Column(
            children: [
              _Toolbar(
                page: _currentPage,
                pageCount: _pageCount,
                zoom: _zoom,
                onPageChanged: _goToPage,
                onZoomChanged: (zoom) => setState(() => _zoom = zoom),
              ),
              const Divider(height: 1),
              if (widget.fillViewport)
                Expanded(child: _buildPanes(context, wide))
              else
                SizedBox(
                  height: wide ? 640 : 900,
                  child: _buildPanes(context, wide),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanes(BuildContext context, bool wide) => wide
      ? Row(
          children: [
            Expanded(child: _buildOriginalPane()),
            Container(
              width: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            Expanded(child: _buildTranslationPane()),
          ],
        )
      : Column(
          children: [
            Expanded(child: _buildOriginalPane()),
            const Divider(height: 1),
            Expanded(child: _buildTranslationPane()),
          ],
        );

  Widget _buildOriginalPane() {
    final bytes = _cache[_currentPage];
    final error = _errors[_currentPage];
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Column(
        children: [
          _PaneLabel(
            icon: Icons.picture_as_pdf_outlined,
            label: '原 PDF 页面 · 第 $_currentPage 页',
          ),
          Expanded(
            child: bytes != null
                ? LayoutBuilder(
                    builder: (context, constraints) => Scrollbar(
                      controller: _pdfHScrollController,
                      child: SingleChildScrollView(
                        controller: _pdfHScrollController,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: constraints.maxWidth * _zoom,
                          child: Scrollbar(
                            controller: _pdfVScrollController,
                            child: SingleChildScrollView(
                              controller: _pdfVScrollController,
                              child: Image.memory(
                                bytes,
                                key: const Key('pdf-original-page-image'),
                                semanticLabel: '原 PDF 第 $_currentPage 页',
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.high,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : Center(
                    child: error != null
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.broken_image_outlined, size: 32),
                              const SizedBox(height: 12),
                              const Text('PDF 页面加载失败'),
                              const SizedBox(height: 8),
                              FilledButton.tonalIcon(
                                key: const Key('pdf-page-retry'),
                                onPressed: () =>
                                    _ensurePage(_currentPage, force: true),
                                icon: const Icon(Icons.refresh),
                                label: const Text('重试'),
                              ),
                            ],
                          )
                        : const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(strokeWidth: 2),
                              SizedBox(height: 12),
                              Text('正在加载原 PDF 页面…'),
                            ],
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  DocumentPageView? get _currentPageView {
    for (final page in widget.detail.pages) {
      if (page.page == _currentPage) return page;
    }
    return null;
  }

  Widget _buildTranslationPane() {
    final page = _currentPageView;
    final figures = page?.figures ?? const <FigureCaptionView>[];
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          _PaneLabel(icon: Icons.translate, label: '第 $_currentPage 页正文译文'),
          if (figures.isEmpty)
            Expanded(
              child: _PageBodyPane(
                page: page,
                isRunning: widget.isRunning,
                scrollController: _bodyScrollController,
              ),
            )
          else
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    flex: 1,
                    child: _FigureCaptions(
                      figures: figures,
                      scrollController: _captionsScrollController,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    flex: 2,
                    child: _PageBodyPane(
                      page: page,
                      isRunning: widget.isRunning,
                      scrollController: _bodyScrollController,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

final class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.page,
    required this.pageCount,
    required this.zoom,
    required this.onPageChanged,
    required this.onZoomChanged,
  });

  final int page;
  final int pageCount;
  final double zoom;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<double> onZoomChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            key: const Key('pdf-previous-page'),
            onPressed: page <= 1 ? null : () => onPageChanged(page - 1),
            icon: const Icon(Icons.chevron_left),
            tooltip: '上一页',
          ),
          DropdownButton<int>(
            key: const Key('pdf-page-selector'),
            value: page,
            underline: const SizedBox.shrink(),
            items: [
              for (var number = 1; number <= pageCount; number++)
                DropdownMenuItem(
                  value: number,
                  child: Text('第 $number / $pageCount 页'),
                ),
            ],
            onChanged: (number) {
              if (number != null) onPageChanged(number);
            },
          ),
          IconButton(
            key: const Key('pdf-next-page'),
            onPressed: page >= pageCount ? null : () => onPageChanged(page + 1),
            icon: const Icon(Icons.chevron_right),
            tooltip: '下一页',
          ),
          const SizedBox(width: 12),
          IconButton(
            key: const Key('pdf-zoom-out'),
            onPressed: zoom <= 0.6
                ? null
                : () => onZoomChanged((zoom - 0.2).clamp(0.6, 2.2)),
            icon: const Icon(Icons.remove),
            tooltip: '缩小',
          ),
          Text('${(zoom * 100).round()}%'),
          IconButton(
            key: const Key('pdf-zoom-in'),
            onPressed: zoom >= 2.2
                ? null
                : () => onZoomChanged((zoom + 0.2).clamp(0.6, 2.2)),
            icon: const Icon(Icons.add),
            tooltip: '放大',
          ),
        ],
      ),
    );
  }
}

final class _PaneLabel extends StatelessWidget {
  const _PaneLabel({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
        ],
      ),
    );
  }
}

final class _PageBodyPane extends StatelessWidget {
  const _PageBodyPane({
    required this.page,
    required this.isRunning,
    required this.scrollController,
  });

  final DocumentPageView? page;
  final bool isRunning;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: scrollController,
    thumbVisibility: true,
    child: SingleChildScrollView(
      controller: scrollController,
      key: const Key('pdf-page-body-pane'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (page?.crossPageFromPrev ?? false)
            const Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: '含承接上一页的跨页段落',
                child: Chip(
                  avatar: Icon(Icons.subdirectory_arrow_right, size: 16),
                  label: Text('承接上一页跨页段落'),
                ),
              ),
            ),
          if (page != null && page!.translatedMarkdown.trim().isNotEmpty)
            AcademicMarkdownRenderer(
              key: const Key('pdf-page-translation'),
              source: page!.translatedMarkdown,
              isFinal: true,
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text(
                  isRunning ? '本页正在翻译中…' : '开始翻译后将在此同步展示本页正文译文',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          if (page?.crossPageToNext ?? false) ...[
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: Chip(
                avatar: Icon(Icons.more_horiz, size: 16),
                label: Text('末段跨页 · 下一页同步完整显示'),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

final class _FigureCaptions extends StatelessWidget {
  const _FigureCaptions({
    required this.figures,
    required this.scrollController,
  });
  final List<FigureCaptionView> figures;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const Key('pdf-page-captions-card'),
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.image_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '本页图注（${figures.length}）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Scrollbar(
                controller: scrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: scrollController,
                  key: const Key('pdf-page-captions-scroll'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final figure in figures) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                figure.label,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(
                                      color: scheme.onPrimaryContainer,
                                    ),
                              ),
                            ),
                            if (figure.status != BlockState.completed)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  figure.status == BlockState.running
                                      ? '翻译中'
                                      : figure.status.name,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        AcademicMarkdownRenderer(
                          key: Key('pdf-figure-caption-${figure.label}'),
                          source:
                              figure.translatedMarkdown?.trim().isNotEmpty ??
                                  false
                              ? figure.translatedMarkdown!
                              : figure.sourceMarkdown,
                          isFinal: true,
                        ),
                        if (figure != figures.last) const Divider(height: 24),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
