import 'dart:async';

import 'package:ai_translator/app/router.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/presentation/document_task_drawer.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

const _docId = '00000000-0000-4000-8000-000000000003';
const _runId = '00000000-0000-4000-8000-000000000007';

DocumentDetail _detail(JobState status) => DocumentDetail.fromJson({
  'doc_id': _docId,
  'file_name': 'science.aed4177.pdf',
  'file_format': 'pdf',
  'status': status.name,
  'total_chunks': 6,
  'completed_chunks': 0,
  'progress_percent': 0,
  'target_language': 'auto',
  'detected_language_label': '英语',
  'run_id': status == JobState.ready ? null : _runId,
  'created_at': '2026-12-20T00:00:00.000Z',
  'updated_at': '2026-12-20T00:00:00.000Z',
  'sections': [
    for (var index = 0; index < 7; index++)
      {
        'title': 'Section $index',
        'level': 1,
        'first_chunk': index,
        'children': <Object?>[],
      },
  ],
  'protection': {'math_inline': 2, 'math_block': 1, 'code': 0, 'other': 0},
  'warnings': <Object?>[],
  'chunks': <Object?>[],
  'snapshot': '',
  'last_event_id': null,
  'error': null,
});

void main() {
  setUpAll(() {
    registerFallbackValue(const DocumentStartRequest());
    registerFallbackValue(CancelToken());
  });

  testWidgets(
    'document confirmation never pops the tab and interrupt cancels startup/SSE',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = MockApiClient();
      final events = StreamController<SseEvent>();
      DocumentStartRequest? startRequest;
      CancelToken? streamToken;
      when(
        () => api.startDocument(
          _docId,
          any(),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) async {
        startRequest =
            invocation.positionalArguments[1] as DocumentStartRequest;
        return const DocumentControlResponse(
          docId: _docId,
          runId: _runId,
          status: JobState.running,
        );
      });
      when(
        () =>
            api.documentDetail(_docId, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async => _detail(JobState.running));
      when(
        () => api.streamDocument(
          _docId,
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) {
        streamToken = invocation.namedArguments[#cancelToken] as CancelToken?;
        streamToken?.whenCancel.then((_) {
          if (!events.isClosed) unawaited(events.close());
        });
        return events.stream;
      });
      when(() => api.cancelDocument(_docId)).thenAnswer(
        (_) async => const DocumentControlResponse(
          docId: _docId,
          runId: _runId,
          status: JobState.cancelled,
        ),
      );
      final provider = ProviderDto(
        name: 'OpenAI',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://api.openai.com/v1',
        models: const [ModelProfile(modelId: 'gpt-test', contextWindow: 8192)],
        providerId: 'p1',
        hasApiKey: false,
        headerNames: const [],
        createdAt: DateTime.utc(2026),
      );
      final container = ProviderContainer(
        overrides: testOverrides(
          readySession(
            client: api,
            providers: [provider],
            catalog: testCatalog,
            thinkingEnabled: true,
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        final token = streamToken;
        if (token != null && !token.isCancelled) token.cancel('test teardown');
        if (!events.isClosed) await events.close();
      });
      container.read(selectedDocumentIdProvider.notifier).state = _docId;
      container
          .read(documentJobControllerProvider(_docId).notifier)
          .setOverview(_detail(JobState.ready));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: ref.watch(appRouterProvider),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('文档').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('document-start')), findsOneWidget);
      expect(find.text('§ Section 0'), findsNothing);

      await tester.tap(find.byKey(const Key('document-start')));
      await tester.pumpAndSettle();
      expect(find.textContaining('文档翻译默认使用所选模型的全量上下文窗口'), findsOneWidget);
      expect(find.text('当前模型：gpt-test'), findsOneWidget);
      expect(find.text('深度思考：已开启'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('开始翻译'),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(DocumentTranslationPage), findsOneWidget);
      expect(
        tester.getSize(find.byType(DocumentTranslationPage)).height,
        greaterThan(0),
      );
      expect(find.text('翻译中…'), findsWidgets);
      expect(find.text('翻译中… 已完成 0 / 6 块'), findsOneWidget);
      expect(find.byKey(const Key('document-interrupt')), findsOneWidget);
      expect(
        find.byKey(const Key('document-interrupt-inline')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('document-unified-output')), findsNothing);
      expect(find.byKey(const Key('document-open-preview')), findsOneWidget);
      expect(startRequest?.fullContext, isTrue);
      expect(startRequest?.thinkingEnabled, isTrue);
      expect(startRequest?.modelOverride?.providerId, 'p1');
      expect(startRequest?.modelOverride?.modelId, 'gpt-test');

      await tester.tap(find.byKey(const Key('document-interrupt')));
      await tester.pump();
      await tester.pump();
      verify(() => api.cancelDocument(_docId)).called(1);
      expect(streamToken?.isCancelled, isTrue);
      expect(
        container.read(documentJobControllerProvider(_docId)).status,
        JobState.cancelled,
      );
      expect(find.byType(DocumentTranslationPage), findsOneWidget);
      expect(find.text('翻译中…'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'completion enters full preview and back or reopen keeps context',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = MockApiClient();
      when(
        () =>
            api.documentDetail(_docId, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async => _detail(JobState.completed));
      final container = ProviderContainer(
        overrides: testOverrides(
          readySession(client: api, catalog: testCatalog),
        ),
      );
      addTearDown(container.dispose);
      container.read(selectedDocumentIdProvider.notifier).state = _docId;
      container
          .read(documentJobControllerProvider(_docId).notifier)
          .setOverview(_detail(JobState.running));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: ref.watch(appRouterProvider),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('文档').first);
      await tester.pump();
      await tester.pump();
      expect(find.byType(DocumentTaskDrawer), findsOneWidget);
      expect(find.byKey(const Key('preview-back-button')), findsNothing);

      await container
          .read(documentJobControllerProvider(_docId).notifier)
          .loadDetail();
      await tester.pump();
      await tester.pump();

      expect(
        container.read(documentJobControllerProvider(_docId)).status,
        JobState.completed,
      );
      expect(find.byKey(const Key('preview-back-button')), findsOneWidget);
      expect(find.byType(DocumentTaskDrawer), findsNothing);
      expect(find.byKey(const Key('document-unified-output')), findsOneWidget);

      await tester.tap(find.byKey(const Key('preview-back-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('document-open-preview')), findsOneWidget);
      expect(find.byType(DocumentTaskDrawer), findsOneWidget);
      expect(find.byKey(const Key('preview-back-button')), findsNothing);

      await tester.tap(find.byKey(const Key('document-open-preview')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('preview-back-button')), findsOneWidget);
      expect(find.byType(DocumentTaskDrawer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
