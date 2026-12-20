import 'dart:convert';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/documents/presentation/pdf_synced_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

const _docId = '00000000-0000-4000-8000-000000000003';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL9WQAAAABJRU5ErkJggg==',
);

FigureCaptionView _figure(int page) => FigureCaptionView(
  label: 'Fig. $page',
  page: page,
  chunkIndex: page - 1,
  sourceMarkdown: 'Original figure $page',
  translatedMarkdown: '图 $page 的独立翻译图注',
  status: BlockState.completed,
);

DocumentPageView _page(
  int page, {
  String? markdown,
  bool fromPrevious = false,
  bool toNext = false,
  List<FigureCaptionView>? figures,
}) => DocumentPageView(
  page: page,
  translatedMarkdown: markdown ?? '第 $page 页的正文译文。',
  figures: figures ?? [_figure(page)],
  crossPageFromPrev: fromPrevious,
  crossPageToNext: toNext,
);

DocumentDetail _detail(List<DocumentPageView> pages) =>
    DocumentDetail.fromJson({
      'doc_id': _docId,
      'file_name': 'paper.pdf',
      'file_format': 'pdf',
      'status': 'completed',
      'total_chunks': 1,
      'completed_chunks': 1,
      'progress_percent': 100,
      'target_language': 'auto',
      'detected_language_label': '英语',
      'run_id': null,
      'created_at': '2026-12-20T00:00:00.000Z',
      'updated_at': '2026-12-20T00:00:00.000Z',
      'sections': <Object?>[],
      'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
      'warnings': <Object?>[],
      'page_count': pages.length,
      'has_source_pdf': true,
      'chunks': [
        {
          'chunk_id': '00000000-0000-4000-8000-000000000004',
          'chunk_index': 0,
          'section_path': <String>[],
          'source_markdown': 'RAW PARSED MARKDOWN MUST NOT BE THE ORIGINAL PDF',
          'translated_markdown': '译文',
          'status': 'completed',
          'retry_count': 0,
          'error_code': null,
        },
      ],
      'snapshot': '',
      'last_event_id': null,
      'error': null,
      'pages': pages.map((page) => page.toJson()).toList(),
    });

Future<MockApiClient> _pumpViewer(
  WidgetTester tester,
  DocumentDetail detail,
) async {
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = MockApiClient();
  final requested = <int>[];
  when(() => api.fetchDocumentPageImage(_docId, any(), dpi: any(named: 'dpi')))
      .thenAnswer((invocation) async {
        requested.add(invocation.positionalArguments[1] as int);
        return _png;
      });
  await tester.pumpWidget(
    testPage(
      SingleChildScrollView(
        child: PdfSyncedViewer(
          docId: _docId,
          detail: detail,
          isRunning: false,
          apiClient: api,
        ),
      ),
      session: readySession(client: api),
      media: const MediaQueryData(size: Size(1280, 1000)),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

AcademicMarkdownRenderer _pageRenderer(WidgetTester tester) =>
    tester.widget(find.byKey(const Key('pdf-page-translation')));

void main() {
  setUpAll(() => registerFallbackValue(0));

  testWidgets('left pane renders real PDF image bytes, never parsed Markdown', (
    tester,
  ) async {
    final api = await _pumpViewer(tester, _detail([_page(1), _page(2)]));

    final image = tester.widget<Image>(
      find.byKey(const Key('pdf-original-page-image')),
    );
    expect(image.image, isA<MemoryImage>());
    expect((image.image as MemoryImage).bytes, same(_png));
    expect(image.semanticLabel, '原 PDF 第 1 页');
    expect(
      find.text('RAW PARSED MARKDOWN MUST NOT BE THE ORIGINAL PDF'),
      findsNothing,
    );
    expect(_pageRenderer(tester).source, '第 1 页的正文译文。');
    expect(find.text('本页图注（1）'), findsOneWidget);
    expect(find.text('Fig. 1'), findsOneWidget);
    verify(() => api.fetchDocumentPageImage(_docId, 1, dpi: 160)).called(1);
    verify(() => api.fetchDocumentPageImage(_docId, 2, dpi: 160))
        .called(1); // Adjacent-page prefetch.
  });

  testWidgets(
    'pagination synchronizes PDF page, prose, and separated captions',
    (tester) async {
      final api = await _pumpViewer(tester, _detail([_page(1), _page(2)]));

      await tester.tap(find.byKey(const Key('pdf-next-page')));
      await tester.pumpAndSettle();
      expect(find.text('第 2 页正文译文'), findsOneWidget);
      expect(
        tester
            .widget<Image>(find.byKey(const Key('pdf-original-page-image')))
            .semanticLabel,
        '原 PDF 第 2 页',
      );
      expect(_pageRenderer(tester).source, '第 2 页的正文译文。');
      expect(find.text('Fig. 2'), findsOneWidget);
      expect(find.text('Fig. 1'), findsNothing);
      expect(
        tester
            .widget<AcademicMarkdownRenderer>(
              find.byKey(const Key('pdf-figure-caption-Fig. 2')),
            )
            .source,
        '图 2 的独立翻译图注',
      );

      await tester.tap(find.byKey(const Key('pdf-previous-page')));
      await tester.pumpAndSettle();
      expect(find.text('第 1 页正文译文'), findsOneWidget);
      expect(_pageRenderer(tester).source, '第 1 页的正文译文。');
      expect(find.text('Fig. 1'), findsOneWidget);
      verify(() => api.fetchDocumentPageImage(_docId, 2, dpi: 160)).called(1);
    },
  );

  testWidgets('page selector jumps both panes directly', (tester) async {
    await _pumpViewer(tester, _detail([_page(1), _page(2), _page(3)]));

    await tester.tap(find.byKey(const Key('pdf-page-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 3 / 3 页').last);
    await tester.pumpAndSettle();

    expect(find.text('第 3 页正文译文'), findsOneWidget);
    expect(_pageRenderer(tester).source, '第 3 页的正文译文。');
    expect(find.text('Fig. 3'), findsOneWidget);
    expect(
      tester
          .widget<Image>(find.byKey(const Key('pdf-original-page-image')))
          .semanticLabel,
      '原 PDF 第 3 页',
    );
  });

  testWidgets('caption card and body pane use an independent 1 to 2 split', (
    tester,
  ) async {
    await _pumpViewer(tester, _detail([_page(1)]));

    final captions = find.byKey(const Key('pdf-page-captions-card'));
    final body = find.byKey(const Key('pdf-page-body-pane'));
    expect(captions, findsOneWidget);
    expect(body, findsOneWidget);
    expect(find.byKey(const Key('pdf-page-captions-scroll')), findsOneWidget);
    final captionExpanded = tester
        .widgetList<Expanded>(
          find.ancestor(of: captions, matching: find.byType(Expanded)),
        )
        .last;
    final bodyExpanded = tester
        .widgetList<Expanded>(
          find.ancestor(of: body, matching: find.byType(Expanded)),
        )
        .first;
    expect(captionExpanded.flex, 1);
    expect(bodyExpanded.flex, 2);
    expect(
      tester.getTopLeft(body).dy,
      greaterThan(tester.getTopLeft(captions).dy),
    );
  });

  testWidgets('page without figures gives body prose the full pane', (
    tester,
  ) async {
    await _pumpViewer(
      tester,
      _detail([_page(1, figures: const <FigureCaptionView>[])]),
    );

    expect(find.byKey(const Key('pdf-page-captions-card')), findsNothing);
    expect(find.byKey(const Key('pdf-page-body-pane')), findsOneWidget);
    expect(_pageRenderer(tester).source, '第 1 页的正文译文。');
  });

  testWidgets('untranslated caption falls back to its source preview', (
    tester,
  ) async {
    final figure = FigureCaptionView(
      label: 'Table 1',
      page: 1,
      chunkIndex: 0,
      sourceMarkdown: 'Source table caption',
      status: BlockState.running,
    );
    await _pumpViewer(
      tester,
      _detail([
        _page(1, figures: [figure]),
      ]),
    );

    expect(find.text('翻译中'), findsOneWidget);
    expect(
      tester
          .widget<AcademicMarkdownRenderer>(
            find.byKey(const Key('pdf-figure-caption-Table 1')),
          )
          .source,
      'Source table caption',
    );
  });

  testWidgets('cross-page prose and continuity chips appear on both pages', (
    tester,
  ) async {
    const shared = '跨页段落在相邻两页均完整镜像显示。';
    await _pumpViewer(
      tester,
      _detail([
        _page(1, markdown: '$shared\n\n第一页起始内容。', toNext: true),
        _page(2, markdown: '$shared\n\n第二页后续内容。', fromPrevious: true),
      ]),
    );

    expect(_pageRenderer(tester).source, contains(shared));
    expect(find.text('末段跨页 · 下一页同步完整显示'), findsOneWidget);
    expect(find.text('承接上一页跨页段落'), findsNothing);

    await tester.tap(find.byKey(const Key('pdf-next-page')));
    await tester.pumpAndSettle();
    expect(_pageRenderer(tester).source, contains(shared));
    expect(find.text('承接上一页跨页段落'), findsOneWidget);
    expect(find.text('末段跨页 · 下一页同步完整显示'), findsNothing);
  });
}
