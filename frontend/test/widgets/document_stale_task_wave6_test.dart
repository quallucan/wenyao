import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/presentation/document_task_drawer.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

const _docId = '00000000-0000-4000-8000-000000000603';

DocumentSummary _summary({JobState status = JobState.ready}) =>
    DocumentSummary.fromJson({
      'doc_id': _docId,
      'file_name': 'stale-paper.pdf',
      'file_format': 'pdf',
      'status': status.name,
      'total_chunks': 2,
      'completed_chunks': 0,
      'progress_percent': 0,
      'target_language': 'auto',
      'detected_language_label': '英语',
      'run_id': null,
      'created_at': '2026-12-20T00:00:00.000Z',
      'updated_at': '2026-12-20T00:00:00.000Z',
    });

DocumentDetail _detail({JobState status = JobState.ready}) =>
    DocumentDetail.fromJson({
      'doc_id': _docId,
      'file_name': 'stale-paper.pdf',
      'file_format': 'pdf',
      'status': status.name,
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
      'chunks': <Object?>[],
      'snapshot': '',
      'last_event_id': null,
      'error': null,
    });

PageResponse<DocumentSummary> _documents(List<DocumentSummary> items) =>
    PageResponse(
      items: items,
      total: items.length,
      offset: 0,
      limit: 100,
      itemToJson: (item) => item.toJson(),
    );

ApiException _notFound() => ApiException(
  'document missing',
  statusCode: 404,
  error: const ApiErrorDto(
    code: ApiErrorCode.E_SYSTEM_NOT_FOUND,
    message: 'document missing',
    retryable: false,
    requestId: 'wave6-document-missing',
  ),
);

Future<ProviderContainer> _pumpWorkspace(
  WidgetTester tester,
  _MockApiClient api, {
  List<DocumentSummary> documents = const [],
  bool selectDocument = false,
  JobState status = JobState.ready,
  bool withOverview = true,
}) async {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = testContainer(
    readySession(
      client: api,
      catalog: testCatalog,
    ).copyWith(documents: documents),
  );
  if (selectDocument) {
    container.read(selectedDocumentIdProvider.notifier).state = _docId;
    if (withOverview) {
      container
          .read(documentJobControllerProvider(_docId).notifier)
          .setOverview(_detail(status: status));
    }
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: testTheme(),
        home: const Scaffold(
          body: Row(
            children: [
              Expanded(child: DocumentTranslationPage()),
              SizedBox(width: 340, child: DocumentTaskDrawer()),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets(
    'deleting a document refreshes the drawer and returns to new task',
    (tester) async {
      final api = _MockApiClient();
      when(() => api.deleteDocument(_docId)).thenAnswer((_) async {});
      when(() => api.listDocuments(limit: 100))
          .thenAnswer((_) async => _documents(const []));
      final container = await _pumpWorkspace(
        tester,
        api,
        documents: [_summary()],
        selectDocument: true,
      );

      expect(find.byKey(const Key('document-import')), findsNothing);
      expect(find.text('stale-paper.pdf'), findsWidgets);
      await tester.tap(find.byKey(const Key('document-delete-task')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除'));
      await tester.pumpAndSettle();

      verify(() => api.deleteDocument(_docId)).called(1);
      verify(() => api.listDocuments(limit: 100)).called(1);
      expect(container.read(selectedDocumentIdProvider), isNull);
      expect(container.read(documentFullPreviewProvider), isFalse);
      expect(
        container.read(documentJobControllerProvider(_docId)).overview,
        isNull,
      );
      expect(find.text('stale-paper.pdf'), findsNothing);
      expect(find.byKey(const Key('document-new-task-view')), findsOneWidget);
      expect(find.byKey(const Key('document-import')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('deleting an already absent document is graceful', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.deleteDocument(_docId)).thenThrow(_notFound());
    when(() => api.listDocuments(limit: 100))
        .thenAnswer((_) async => _documents(const []));
    final container = await _pumpWorkspace(
      tester,
      api,
      documents: [_summary()],
      selectDocument: true,
    );

    await tester.tap(find.byKey(const Key('document-delete-task')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('永久删除'));
    await tester.pumpAndSettle();

    verify(() => api.listDocuments(limit: 100)).called(1);
    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(find.byKey(const Key('document-import')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clicking a stale document refreshes and reports not found', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.listDocuments(limit: 100))
        .thenAnswer((_) async => _documents(const []));
    final container = await _pumpWorkspace(
      tester,
      api,
      documents: [_summary()],
    );

    await tester.tap(find.text('stale-paper.pdf'));
    await tester.pumpAndSettle();

    verify(() => api.listDocuments(limit: 100)).called(1);
    verifyNever(() => api.documentDetail(any()));
    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(find.text('该文档任务不存在或已被删除，列表已刷新'), findsOneWidget);
    expect(find.byKey(const Key('document-new-task-view')), findsOneWidget);
    expect(find.byKey(const Key('document-active-task-view')), findsNothing);
  });

  testWidgets('detail 404 after a successful list refresh stays on new task', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.listDocuments(limit: 100))
        .thenAnswer((_) async => _documents([_summary()]));
    when(() => api.documentDetail(_docId)).thenThrow(_notFound());
    final container = await _pumpWorkspace(
      tester,
      api,
      documents: [_summary()],
    );

    await tester.tap(find.text('stale-paper.pdf'));
    await tester.pumpAndSettle();

    verify(() => api.listDocuments(limit: 100)).called(2);
    verify(() => api.documentDetail(_docId)).called(1);
    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(find.text('该文档任务不存在或已被删除，列表已刷新'), findsOneWidget);
    expect(find.byKey(const Key('document-new-task-view')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active task hides import controls and close restores them', (
    tester,
  ) async {
    final api = _MockApiClient();
    final container = await _pumpWorkspace(tester, api, selectDocument: true);

    expect(find.byKey(const Key('document-active-task-view')), findsOneWidget);
    expect(find.byKey(const Key('document-import')), findsNothing);
    expect(find.byKey(const Key('document-pdf-parser')), findsNothing);
    expect(find.text('选择文件'), findsNothing);
    expect(find.byKey(const Key('document-close-task')), findsOneWidget);

    await tester.tap(find.byKey(const Key('document-close-task')));
    await tester.pumpAndSettle();

    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(container.read(documentFullPreviewProvider), isFalse);
    expect(find.byKey(const Key('document-new-task-view')), findsOneWidget);
    expect(find.byKey(const Key('document-import')), findsOneWidget);
    expect(find.byKey(const Key('document-pdf-parser')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('closing a running task requires confirmation', (tester) async {
    final api = _MockApiClient();
    final container = await _pumpWorkspace(
      tester,
      api,
      selectDocument: true,
      status: JobState.running,
    );

    await tester.tap(find.byKey(const Key('document-close-task')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('当前任务仍在后台翻译，关闭界面不会删除任务或中断已保存进度，可随时从右侧文档任务列表重新打开。是否返回新建任务？'),
      findsOneWidget,
    );
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(selectedDocumentIdProvider), _docId);

    await tester.tap(find.byKey(const Key('document-close-task')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('关闭并返回'));
    await tester.pumpAndSettle();
    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(find.byKey(const Key('document-import')), findsOneWidget);
  });

  testWidgets('a task with no overview still has a close escape', (
    tester,
  ) async {
    final api = _MockApiClient();
    final container = await _pumpWorkspace(
      tester,
      api,
      selectDocument: true,
      withOverview: false,
    );

    expect(find.text('正在加载文档任务…'), findsOneWidget);
    expect(find.byKey(const Key('document-close-task')), findsOneWidget);
    await tester.tap(find.byKey(const Key('document-close-task')));
    await tester.pumpAndSettle();
    expect(container.read(selectedDocumentIdProvider), isNull);
    expect(find.byKey(const Key('document-import')), findsOneWidget);
  });
}
