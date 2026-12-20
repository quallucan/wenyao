import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('whole document output is one continuous, prefix-free renderer', (
    tester,
  ) async {
    final state = DocumentSlotState(
      docId: 'doc',
      runId: 'run',
      finalText: '【中文】\n\n# 全文标题\n\n第一块。\n\n第二块。',
      slots: IMap.fromEntries([
        MapEntry(
          0,
          const DocumentChunkSlot(
            chunkId: 'c0',
            chunkIndex: 0,
            sourceMarkdown: '# Source\n\nFirst.',
            translatedMarkdown: '第一块。',
            settledMarkdown: '第一块。',
            status: BlockState.completed,
          ),
        ),
        MapEntry(
          1,
          const DocumentChunkSlot(
            chunkId: 'c1',
            chunkIndex: 1,
            sourceMarkdown: 'Second.',
            translatedMarkdown: '第二块。',
            settledMarkdown: '第二块。',
            status: BlockState.completed,
          ),
        ),
      ]),
    );
    await tester.pumpWidget(
      testPage(WholeDocumentOutput(slotState: state), session: readySession()),
    );
    final renderer = tester.widget<AcademicMarkdownRenderer>(
      find.byKey(const Key('document-whole-translation')),
    );
    expect(renderer.source, '# 全文标题\n\n第一块。\n\n第二块。');
    expect(renderer.isFinal, isTrue);
    expect(find.byType(AcademicMarkdownRenderer), findsOneWidget);
    expect(find.byType(DocumentChunkCard), findsNothing);
    expect(state.finalText, startsWith('【中文】'));
    expect(documentDisplayMarkdown('【中文】\n\n正文'), '正文');
    expect(documentDisplayMarkdown('【中文】 正文'), '【中文】 正文');
  });

  testWidgets('whole output dual pane uses safe source/translation border', (
    tester,
  ) async {
    final state = DocumentSlotState(
      docId: 'doc',
      runId: 'run',
      slots: IMap.fromEntries([
        MapEntry(
          0,
          const DocumentChunkSlot(
            chunkId: 'c0',
            chunkIndex: 0,
            sourceMarkdown: 'Source',
            translatedMarkdown: '译文',
            settledMarkdown: '译文',
            status: BlockState.completed,
          ),
        ),
      ]),
    );
    await tester.pumpWidget(
      testPage(
        WholeDocumentOutput(slotState: state),
        session: readySession(),
        extra: [documentDualPaneProvider.overrideWith((ref) => true)],
      ),
    );
    expect(find.byType(AcademicMarkdownRenderer), findsNWidgets(2));
    expect(find.byType(VerticalDivider), findsNothing);
    expect(find.byType(Container), findsWidgets);
  });
}
