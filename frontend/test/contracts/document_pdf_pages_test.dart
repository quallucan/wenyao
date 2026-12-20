import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter_test/flutter_test.dart';

Json _overviewJson() => {
  'doc_id': '00000000-0000-4000-8000-000000000003',
  'file_name': 'paper.pdf',
  'file_format': 'pdf',
  'status': 'ready',
  'total_chunks': 2,
  'completed_chunks': 0,
  'progress_percent': 0,
  'target_language': 'auto',
  'detected_language_label': '英语',
  'run_id': null,
  'created_at': '2026-12-20T00:00:00.000Z',
  'updated_at': '2026-12-20T00:00:00.000Z',
  'sections': <Object?>[],
  'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
  'warnings': <Object?>[],
};

Json _figureJson({String label = 'Fig. 1', int page = 1}) => {
  'label': label,
  'page': page,
  'chunk_index': page - 1,
  'source_markdown': '$label source caption',
  'translated_markdown': '$label 独立图注译文',
  'status': 'completed',
};

Json _pageJson(int page) => {
  'page': page,
  'translated_markdown': '第 $page 页译文',
  'figures': [_figureJson(label: 'Fig. $page', page: page)],
  'cross_page_from_prev': page > 1,
  'cross_page_to_next': page < 2,
};

void main() {
  test('FigureCaptionView round trips every caption field', () {
    final figure = FigureCaptionView.fromJson(_figureJson());

    expect(figure.label, 'Fig. 1');
    expect(figure.page, 1);
    expect(figure.chunkIndex, 0);
    expect(figure.sourceMarkdown, 'Fig. 1 source caption');
    expect(figure.translatedMarkdown, 'Fig. 1 独立图注译文');
    expect(figure.status, BlockState.completed);
    expect(figure.toJson(), _figureJson());
    expect(FigureCaptionView.fromJson(figure.toJson()), figure);
  });

  test('DocumentPageView parses captions and defaults continuity flags', () {
    final page = DocumentPageView.fromJson(_pageJson(2));
    expect(page.page, 2);
    expect(page.translatedMarkdown, '第 2 页译文');
    expect(page.figures.single.label, 'Fig. 2');
    expect(page.crossPageFromPrev, isTrue);
    expect(page.crossPageToNext, isFalse);
    expect(DocumentPageView.fromJson(page.toJson()), page);

    final compatible = DocumentPageView.fromJson({
      'page': 1,
      'translated_markdown': '',
      'figures': <Object?>[],
    });
    expect(compatible.crossPageFromPrev, isFalse);
    expect(compatible.crossPageToNext, isFalse);
    expect(compatible.figures, isEmpty);
  });

  test('DocumentOverview supports PDF metadata and legacy omission', () {
    final json = _overviewJson();
    final legacy = DocumentOverview.fromJson(json);
    expect(legacy.pageCount, isNull);
    expect(legacy.hasSourcePdf, isFalse);
    expect(legacy.toJson(), json);

    final pdf = DocumentOverview.fromJson({
      ...json,
      'page_count': 12,
      'has_source_pdf': true,
    });
    expect(pdf.pageCount, 12);
    expect(pdf.hasSourcePdf, isTrue);
    expect(pdf.toJson()['page_count'], 12);
    expect(pdf.toJson()['has_source_pdf'], isTrue);
    expect(pdf.copyWith().pageCount, 12);
    expect(pdf.copyWith().hasSourcePdf, isTrue);
  });

  test(
    'DocumentDetail parses synchronized pages and remains legacy compatible',
    () {
      final json = _overviewJson();
      final detailJson = <String, Object?>{
        ...json,
        'page_count': 2,
        'has_source_pdf': true,
        'chunks': <Object?>[],
        'snapshot': '',
        'last_event_id': null,
        'error': null,
        'pages': [_pageJson(1), _pageJson(2)],
      };
      final detail = DocumentDetail.fromJson(detailJson);
      expect(detail.pageCount, 2);
      expect(detail.hasSourcePdf, isTrue);
      expect(detail.pages, hasLength(2));
      expect(
        detail.pages[1].figures.single.translatedMarkdown,
        'Fig. 2 独立图注译文',
      );
      expect(detail.copyWithDetail().pages, detail.pages);
      expect(DocumentDetail.fromJson(detail.toJson()), detail);

      final legacy = DocumentDetail.fromJson({
        ...json,
        'chunks': <Object?>[],
        'snapshot': '',
        'last_event_id': null,
        'error': null,
      });
      expect(legacy.pageCount, isNull);
      expect(legacy.hasSourcePdf, isFalse);
      expect(legacy.pages, isEmpty);
      expect(legacy.toJson().containsKey('pages'), isFalse);
    },
  );
}
