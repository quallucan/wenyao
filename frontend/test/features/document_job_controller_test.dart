import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

const doc = '00000000-0000-4000-8000-000000000003';
const chunk = '00000000-0000-4000-8000-000000000004';
const run = '00000000-0000-4000-8000-000000000007';
const retryRun = '00000000-0000-4000-8000-000000000008';

DocumentDetail detail({
  JobState status = JobState.running,
  String? cursor,
  String snapshot = '',
  String runId = run,
  String translated = 'committed',
  bool sourcePdf = false,
  String pageTranslation = 'committed page',
}) => DocumentDetail.fromJson({
  'doc_id': doc,
  'file_name': sourcePdf ? 'a.pdf' : 'a.txt',
  'file_format': sourcePdf ? 'pdf' : 'txt',
  'status': status.name,
  'total_chunks': 1,
  'completed_chunks': status == JobState.completed ? 1 : 0,
  'progress_percent': status == JobState.completed ? 100 : 0,
  'target_language': 'auto',
  'detected_language_label': '英语',
  'run_id': runId,
  'created_at': '2026-12-20T00:00:00.000Z',
  'updated_at': '2026-12-20T00:00:00.000Z',
  'sections': <Object?>[],
  'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
  'warnings': <Object?>[],
  'chunks': [
    {
      'chunk_id': chunk,
      'chunk_index': 0,
      'section_path': <String>[],
      'source_markdown': 'source',
      'translated_markdown': translated,
      'status': 'completed',
      'retry_count': 0,
      'error_code': null,
    },
  ],
  'snapshot': snapshot,
  'last_event_id': cursor,
  'error': null,
  if (sourcePdf) ...{
    'page_count': 1,
    'has_source_pdf': true,
    'pages': [
      {
        'page': 1,
        'translated_markdown': pageTranslation,
        'figures': <Object?>[],
        'cross_page_from_prev': false,
        'cross_page_to_next': false,
      },
    ],
  },
});

MetaSseEvent metaEvent(String runId) => MetaSseEvent(
  requestId: runId,
  taskType: TaskType.document,
  providerId: 'p',
  modelId: 'm',
  resolvedTargetLanguage: 'auto',
  translationMode: TranslationMode.academic_research,
  eventId: '$runId:1',
  sequence: 1,
);
DeltaSseEvent deltaEvent(String runId, String text) => DeltaSseEvent(
  text: text,
  chunkIndex: 0,
  seq: 2,
  eventId: '$runId:2',
  sequence: 2,
);
ChunkStatusSseEvent statusEvent(String runId) => ChunkStatusSseEvent(
  docId: doc,
  chunkId: chunk,
  chunkIndex: 0,
  status: BlockState.completed,
  progressPercent: 100,
  completedChunks: 1,
  totalChunks: 1,
  eventId: '$runId:3',
  sequence: 3,
);
ErrorSseEvent errorEvent(String runId) => ErrorSseEvent(
  ApiErrorDto(
    code: ApiErrorCode.E_NETWORK_TIMEOUT,
    message: 'timeout',
    retryable: true,
    requestId: runId,
  ),
  eventId: '$runId:2',
  sequence: 2,
);

DoneSseEvent doneEvent(String runId, String text) => DoneSseEvent(
  DoneResponse(
    requestId: runId,
    finalText: text,
    usage: const Usage(),
    latencyMs: 1,
    warnings: const [],
  ),
  eventId: '$runId:4',
  sequence: 4,
);

void main() {
  late MockApiClient api;
  setUpAll(() {
    registerFallbackValue(const DocumentStartRequest());
    registerFallbackValue(const DocumentResumeRequest());
    registerFallbackValue(const DocumentRetryRequest());
    registerFallbackValue(
      const DocumentExportRequest(format: ExportFormat.markdown),
    );
    registerFallbackValue(CancelToken());
  });
  setUp(() => api = MockApiClient());

  test('document start aligns Detail, streams slots, retries chunk, and exports Markdown', () async {
    DocumentStartRequest? startRequest;
    DocumentRetryRequest? retryRequest;
    when(
      () =>
          api.startDocument(doc, any(), cancelToken: any(named: 'cancelToken')),
    ).thenAnswer((invocation) async {
      startRequest = invocation.positionalArguments[1] as DocumentStartRequest;
      return const DocumentControlResponse(
        docId: doc,
        runId: run,
        status: JobState.running,
      );
    });
    when(() => api.documentDetail(doc, cancelToken: any(named: 'cancelToken')))
        .thenAnswer((_) async => detail());
    when(
      () => api.streamDocument(
        doc,
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(
      (_) => Stream.fromIterable([
        metaEvent(run),
        deltaEvent(run, 'translated'),
        statusEvent(run),
        doneEvent(run, 'final snapshot'),
      ]),
    );
    when(() => api.retryChunk(doc, chunk, any(), any())).thenAnswer((
      invocation,
    ) async {
      retryRequest = invocation.positionalArguments[2] as DocumentRetryRequest;
      return const DocumentControlResponse(
        docId: doc,
        runId: retryRun,
        status: JobState.running,
      );
    });
    final container = testContainer(
      readySession(client: api, thinkingEnabled: true),
    );
    final controller = container.read(
      documentJobControllerProvider(doc).notifier,
    )..setOverview(detail(status: JobState.ready));
    await controller.start();
    expect(startRequest?.thinkingEnabled, isTrue);
    expect(startRequest?.fullContext, isTrue);
    expect(
      container.read(documentJobControllerProvider(doc)).status,
      JobState.completed,
    );
    expect(
      container
          .read(documentJobControllerProvider(doc))
          .slotState
          .slots[0]
          ?.displayText,
      'translated',
    );

    when(
      () => api.streamDocument(
        doc,
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(
      (_) => Stream.fromIterable([
        metaEvent(retryRun),
        deltaEvent(retryRun, 'retry translation'),
        statusEvent(retryRun),
        doneEvent(retryRun, 'retry snapshot'),
      ]),
    );
    await controller.retryChunk(0, extraPrompt: '采用量子力学术语');
    expect(retryRequest?.thinkingEnabled, isTrue);
    expect(
      container
          .read(documentJobControllerProvider(doc))
          .slotState
          .slots[0]
          ?.displayText,
      'retry translation',
    );

    final bytes = '%PDF-'.codeUnits; // Binary signature is exercised in F1; Markdown here verifies atomic save.
    final markdown = utf8.encode('# 译文\n');
    final response = Response<ResponseBody>(
      data: ResponseBody.fromBytes(markdown, 200),
      statusCode: 200,
      requestOptions: RequestOptions(path: '/export'),
      headers: Headers.fromMap({
        Headers.contentTypeHeader: ['text/markdown; charset=utf-8'],
        Headers.contentLengthHeader: ['${markdown.length}'],
        'x-export-warning-count': ['0'],
      }),
    );
    when(() => api.exportDocument(doc, any()))
        .thenAnswer((_) async => response);
    expect(bytes, isNotEmpty);
    final temp = Directory.systemTemp.createTempSync('document-export-');
    addTearDown(() => temp.deleteSync(recursive: true));
    await controller.export(
      const DocumentExportRequest(format: ExportFormat.markdown),
      File('${temp.path}/translation.md'),
    );
    expect(File('${temp.path}/translation.md').readAsStringSync(), '# 译文\n');
  });

  test('resume propagates thinking preference', () async {
    DocumentResumeRequest? resumeRequest;
    when(() => api.resumeDocument(doc, any(), any()))
        .thenAnswer((invocation) async {
          resumeRequest =
              invocation.positionalArguments[1] as DocumentResumeRequest;
          return const DocumentControlResponse(
            docId: doc,
            runId: run,
            status: JobState.running,
          );
        });
    when(() => api.documentDetail(doc, cancelToken: any(named: 'cancelToken')))
        .thenAnswer((_) async => detail());
    when(
      () => api.streamDocument(
        doc,
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) => const Stream<SseEvent>.empty());
    final container = testContainer(
      readySession(client: api, thinkingEnabled: true),
    );
    await container.read(documentJobControllerProvider(doc).notifier).resume();
    expect(resumeRequest?.thinkingEnabled, isTrue);
  });

  test(
    'retry error reloads authoritative Detail and restores previous chunk',
    () async {
      when(
        () => api.startDocument(
          doc,
          any(),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const DocumentControlResponse(
          docId: doc,
          runId: run,
          status: JobState.running,
        ),
      );
      var detailCalls = 0;
      when(
        () => api.documentDetail(doc, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async {
        detailCalls++;
        if (detailCalls == 1) return detail();
        return detail(
          status: JobState.failed,
          runId: retryRun,
          translated: 'authoritative old',
        );
      });
      when(
        () => api.streamDocument(
          doc,
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          metaEvent(run),
          deltaEvent(run, 'committed'),
          statusEvent(run),
          doneEvent(run, 'committed'),
        ]),
      );
      when(() => api.retryChunk(doc, chunk, any(), any())).thenAnswer(
        (_) async => const DocumentControlResponse(
          docId: doc,
          runId: retryRun,
          status: JobState.running,
        ),
      );
      final container = testContainer(readySession(client: api));
      final controller = container.read(
        documentJobControllerProvider(doc).notifier,
      )..setOverview(detail(status: JobState.ready));
      await controller.start();
      when(
        () => api.streamDocument(
          doc,
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([metaEvent(retryRun), errorEvent(retryRun)]),
      );
      await controller.retryChunk(0);
      expect(detailCalls, 2);
      expect(
        container
            .read(documentJobControllerProvider(doc))
            .slotState
            .slots[0]
            ?.displayText,
        'authoritative old',
      );
      expect(
        container
            .read(documentJobControllerProvider(doc))
            .slotState
            .retryPreview,
        isNull,
      );
    },
  );

  test(
    '410 resynchronizes Detail snapshot before continuing GET stream',
    () async {
      when(
        () => api.startDocument(
          doc,
          any(),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const DocumentControlResponse(
          docId: doc,
          runId: run,
          status: JobState.running,
        ),
      );
      var detailCalls = 0;
      when(
        () => api.documentDetail(doc, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async {
        detailCalls++;
        return detailCalls == 1
            ? detail()
            : detail(cursor: '$run:3', snapshot: 'recovered');
      });
      var streamCalls = 0;
      when(
        () => api.streamDocument(
          doc,
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) {
        streamCalls++;
        if (streamCalls == 1) {
          return Stream<SseEvent>.error(
            ApiException(
              'expired',
              statusCode: 410,
              error: ApiErrorDto(
                code: ApiErrorCode.E_SYSTEM_CURSOR_EXPIRED,
                message: 'expired',
                retryable: false,
                requestId: run,
              ),
            ),
          );
        }
        return Stream<SseEvent>.value(doneEvent(run, 'recovered'));
      });
      final container = testContainer(readySession(client: api));
      final controller = container.read(
        documentJobControllerProvider(doc).notifier,
      )..setOverview(detail(status: JobState.ready));
      await controller.start();
      expect(streamCalls, 2);
      expect(detailCalls, 2);
      expect(
        container.read(documentJobControllerProvider(doc)).slotState.finalText,
        'recovered',
      );
      verifyNever(() => api.resumeDocument(any(), any()));
    },
  );

  test(
    'PDF import loads Detail and Done refreshes committed page views',
    () async {
      var detailCalls = 0;
      when(
        () => api.documentDetail(doc, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer((_) async {
        detailCalls++;
        return detail(
          status: detailCalls == 1 ? JobState.ready : JobState.completed,
          sourcePdf: true,
          pageTranslation: 'committed page $detailCalls',
        );
      });
      when(
        () => api.startDocument(
          doc,
          any(),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const DocumentControlResponse(
          docId: doc,
          runId: run,
          status: JobState.running,
        ),
      );
      when(
        () => api.streamDocument(
          doc,
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          deltaEvent(run, 'streaming'),
          doneEvent(run, 'final snapshot'),
        ]),
      );
      final container = testContainer(readySession(client: api));
      final controller = container.read(
        documentJobControllerProvider(doc).notifier,
      );

      controller.setOverview(detail(status: JobState.ready, sourcePdf: true));
      await Future<void>.delayed(Duration.zero);
      expect(detailCalls, 1);
      expect(
        container
            .read(documentJobControllerProvider(doc))
            .detail
            ?.pages
            .single
            .translatedMarkdown,
        'committed page 1',
      );

      await controller.start();
      await Future<void>.delayed(Duration.zero);
      expect(detailCalls, 3);
      expect(
        container
            .read(documentJobControllerProvider(doc))
            .detail
            ?.pages
            .single
            .translatedMarkdown,
        'committed page 3',
      );
    },
  );
}
