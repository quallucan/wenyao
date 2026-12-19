import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/documents/application/document_stream_recovery.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockApiClient extends Mock implements ApiClient {}

const doc = '00000000-0000-4000-8000-000000000003';
const run = '00000000-0000-4000-8000-000000000007';
final terminal = DoneSseEvent(
  DoneResponse(
    requestId: run,
    finalText: 'final',
    usage: const Usage(),
    latencyMs: 1,
    warnings: const [],
  ),
  eventId: '$run:9',
  sequence: 9,
);

DocumentDetail detail(JobState state, String? cursor) =>
    DocumentDetail.fromJson({
      'doc_id': doc,
      'file_name': 'a.txt',
      'file_format': 'txt',
      'status': state.name,
      'total_chunks': 1,
      'completed_chunks': 0,
      'progress_percent': 0,
      'target_language': 'auto',
      'detected_language_label': null,
      'run_id': run,
      'created_at': '2026-12-20T00:00:00.000Z',
      'updated_at': '2026-12-20T00:00:00.000Z',
      'sections': [],
      'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
      'warnings': [],
      'chunks': [],
      'snapshot': 'snapshot',
      'last_event_id': cursor,
      'error': null,
    });

void main() {
  late MockApiClient api;
  late List<DocumentDetail> snapshots;
  late List<Duration> delays;
  late DocumentStreamRecovery recovery;

  setUpAll(() {
    registerFallbackValue(CancelToken());
    registerFallbackValue(const DocumentStartRequest());
    registerFallbackValue(const DocumentResumeRequest());
    registerFallbackValue(const DocumentRetryRequest());
  });
  setUp(() {
    api = MockApiClient();
    snapshots = [];
    delays = [];
    recovery = DocumentStreamRecovery(
      apiClient: api,
      onSnapshot: (value) async {
        snapshots.add(value);
      },
      delay: (value) async {
        delays.add(value);
      },
    );
  });

  void streamAnswer(List<Stream<SseEvent>> streams) {
    var call = 0;
    when(
      () => api.streamDocument(
        any(),
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) => streams[call++]);
  }

  test('GET reconnect uses 1s/2s/4s and committed event cursor only', () async {
    streamAnswer([
      Stream<SseEvent>.error(const ApiException('lost', statusCode: 502)),
      Stream<SseEvent>.error(const ApiException('lost', statusCode: 502)),
      Stream<SseEvent>.error(const ApiException('lost', statusCode: 502)),
      Stream<SseEvent>.value(terminal),
    ]);
    final events = await recovery.subscribe(docId: doc, runId: run).toList();
    expect(events, [terminal]);
    expect(delays, const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ]);
    verifyNever(() => api.startDocument(any(), any()));
    verifyNever(() => api.resumeDocument(any(), any()));
    verifyNever(() => api.retryChunk(any(), any(), any()));
  });

  test(
    '410 reads Detail, aligns snapshot cursor, and resumes only active GET',
    () async {
      final cursors = <String?>[];
      var call = 0;
      when(
        () => api.streamDocument(
          any(),
          runId: any(named: 'runId'),
          lastEventId: any(named: 'lastEventId'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) {
        cursors.add(invocation.namedArguments[#lastEventId] as String?);
        return call++ == 0
            ? Stream<SseEvent>.error(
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
              )
            : Stream<SseEvent>.value(terminal);
      });
      when(() => api.documentDetail(doc))
          .thenAnswer((_) async => detail(JobState.running, '$run:8'));
      final events = await recovery.subscribe(docId: doc, runId: run).toList();
      expect(events, [terminal]);
      expect(cursors, [null, '$run:8']);
      expect(snapshots.single.snapshot, 'snapshot');
      expect(delays, isEmpty);
    },
  );

  test('410 paused snapshot waits for explicit user resume', () async {
    streamAnswer([
      Stream<SseEvent>.error(const ApiException('expired', statusCode: 410)),
    ]);
    when(() => api.documentDetail(doc))
        .thenAnswer((_) async => detail(JobState.paused, '$run:8'));
    expect(await recovery.subscribe(docId: doc, runId: run).toList(), isEmpty);
    expect(snapshots.single.status, JobState.paused);
    verify(
      () => api.streamDocument(
        any(),
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).called(1);
  });

  test('409 resynchronizes Detail and stops reconnect loop', () async {
    streamAnswer([
      Stream<SseEvent>.error(const ApiException('conflict', statusCode: 409)),
    ]);
    when(() => api.documentDetail(doc))
        .thenAnswer((_) async => detail(JobState.failed, null));
    expect(await recovery.subscribe(docId: doc, runId: run).toList(), isEmpty);
    expect(snapshots.single.status, JobState.failed);
    expect(delays, isEmpty);
  });

  test('terminal frame prevents further subscription', () async {
    streamAnswer([Stream<SseEvent>.value(terminal)]);
    expect(await recovery.subscribe(docId: doc, runId: run).toList(), [
      terminal,
    ]);
    verify(
      () => api.streamDocument(
        any(),
        runId: any(named: 'runId'),
        lastEventId: any(named: 'lastEventId'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).called(1);
  });
}
