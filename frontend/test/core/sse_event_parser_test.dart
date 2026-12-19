import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/network/sse/sse_byte_decoder.dart';
import 'package:ai_translator/core/network/sse/sse_client.dart';
import 'package:ai_translator/core/network/sse/sse_event_parser.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const run = '00000000-0000-4000-8000-000000000007';
const provider = '00000000-0000-4000-8000-000000000002';

SseWireFrame frame(String event, Object data, int seq, [String runId = run]) =>
    SseWireFrame(id: '$runId:$seq', event: event, data: jsonEncode(data));

Map<String, Object?> meta([TaskType type = TaskType.document]) => {
  'request_id': run,
  'task_type': type.name,
  'provider_id': provider,
  'model_id': 'lab',
  'resolved_target_language': 'auto',
  'source_language_hint': null,
  'translation_mode': 'academic_research',
};

Map<String, Object?> done() => {
  'request_id': run,
  'final_text': '【英语】\n\n自旋守恒。',
  'detected_language_label': '英语',
  'usage': {'prompt_tokens': null, 'completion_tokens': 12},
  'latency_ms': 20,
  'history_id': null,
  'warnings': [],
};

void main() {
  test('dispatches all six DTOs strictly by event field and tracks cursor', () {
    final parser = SseEventParser();
    expect(parser.parse(frame('meta', meta(), 1)), isA<MetaSseEvent>());
    expect(
      parser.parse(
        frame('warning', {
          'code': 'RATE_LIMIT_WAIT',
          'message': 'wait',
          'retry_after_ms': 2,
          'chunk_index': 0,
        }, 2),
      ),
      isA<WarningSseEvent>(),
    );
    expect(
      parser.parse(
        frame('delta', {
          'text': '【英语】\n\n自旋守恒。',
          'chunk_index': 0,
          'seq': 3,
        }, 3),
      ),
      isA<DeltaSseEvent>(),
    );
    expect(
      parser.parse(
        frame('chunk_status', {
          'doc_id': '00000000-0000-4000-8000-000000000003',
          'chunk_id': '00000000-0000-4000-8000-000000000004',
          'chunk_index': 0,
          'status': 'completed',
          'progress_percent': 100,
          'completed_chunks': 1,
          'total_chunks': 1,
        }, 4),
      ),
      isA<ChunkStatusSseEvent>(),
    );
    expect(parser.parse(frame('done', done(), 5)), isA<DoneSseEvent>());
    expect(parser.lastCommittedEventId, '$run:5');
    expect(parser.isTerminal, isTrue);
  });

  test('error is the alternate terminal event with unknown-code safety', () {
    final parser = SseEventParser();
    parser.parse(frame('meta', meta(TaskType.word), 1));
    final event = parser.parse(
      frame('error', {
        'code': 'E_FUTURE',
        'message': 'safe',
        'retryable': false,
        'retry_after_ms': null,
        'quota_scope': 'unknown',
        'request_id': run,
        'details': <String, Object?>{},
      }, 2),
    );
    expect(event, isA<ErrorSseEvent>());
    expect((event! as ErrorSseEvent).error.code, ApiErrorCode.unknown);
    expect(event.isTerminal, isTrue);
    expect(
      () => parser.parse(frame('done', {...done(), 'request_id': run}, 3)),
      throwsA(isA<SseProtocolException>()),
    );
  });

  test('duplicates drop, cross-number deltas pass, and malformed frames never commit cursor', () {
    final parser = SseEventParser();
    parser.parse(frame('meta', meta(TaskType.word), 1));
    expect(parser.parse(frame('meta', meta(TaskType.word), 1)), isNull);
    parser.parse(frame('delta', {'text': 'a', 'seq': 2}, 2));
    parser.parse(
      frame('warning', {'code': 'FORMAT_FENCE_STRIPPED', 'message': 'x'}, 3),
    );
    parser.parse(frame('delta', {'text': 'b', 'seq': 5}, 5));
    expect(parser.lastSequence, 5);
    expect(
      () =>
          parser.parse(SseWireFrame(id: '$run:6', event: 'done', data: '{bad')),
      throwsA(isA<SseProtocolException>()),
    );
    expect(parser.lastCommittedEventId, '$run:5');
  });

  test('protocol validation rejects bad IDs, seq mismatch, missing chunk, and non-meta first frame', () {
    expect(
      () => SseEventParser().parse(frame('delta', {'text': 'x', 'seq': 1}, 1)),
      throwsA(isA<SseProtocolException>()),
    );
    final parser = SseEventParser();
    parser.parse(frame('meta', meta(), 1));
    expect(
      () => parser.parse(
        frame('delta', {'text': 'x', 'chunk_index': 0, 'seq': 3}, 2),
      ),
      throwsA(isA<SseProtocolException>()),
    );
    expect(
      () => parser.parse(frame('delta', {'text': 'x', 'seq': 2}, 2)),
      throwsA(isA<SseProtocolException>()),
    );
    expect(
      () => parser.parse(
        SseWireFrame(
          id: '$run:02',
          event: 'warning',
          data: '{"code":"FORMAT_DEVIATION","message":"x"}',
        ),
      ),
      throwsA(isA<SseProtocolException>()),
    );
    expect(
      () => parser.parse(
        SseWireFrame(
          id: '$run:9007199254740992',
          event: 'warning',
          data: '{"code":"FORMAT_DEVIATION","message":"x"}',
        ),
      ),
      throwsA(isA<SseProtocolException>()),
    );
    expect(parser.lastSequence, 1);
  });

  test('unknown extension events are ignored with a version diagnostic', () {
    String? unknown;
    final parser = SseEventParser(onUnknownEvent: (event) => unknown = event);
    expect(
      parser.parse(const SseWireFrame(event: 'future', data: '{}')),
      isNull,
    );
    expect(unknown, 'future');
    expect(
      parser.parse(frame('meta', meta(TaskType.text), 1)),
      isA<MetaSseEvent>(),
    );
  });

  test(
    'SseClient enforces idle timeout and CancelToken abort wakes the stream',
    () async {
      final idleController = StreamController<Uint8List>();
      final client = SseClient(
        dio: Dio()..httpClientAdapter = _StreamAdapter(idleController),
        context: RequestContext(
          baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
          mode: BackendMode.sidecar,
          sessionToken: 'a' * 64,
        ),
        idleTimeout: const Duration(milliseconds: 10),
      );
      final idleFuture = expectLater(
        client.post('/translate/word', {
          'query': 'spin',
        }, cancelToken: CancelToken()).toList(),
        throwsA(isA<SseProtocolException>()),
      );
      await idleFuture.timeout(const Duration(seconds: 2));
      await idleController.close();

      final abortController = StreamController<Uint8List>();
      final abortClient = SseClient(
        dio: Dio()..httpClientAdapter = _StreamAdapter(abortController),
        context: RequestContext(
          baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
          mode: BackendMode.sidecar,
          sessionToken: 'b' * 64,
        ),
      );
      final token = CancelToken();
      final result = abortClient
          .post('/translate/word', {'query': 'spin'}, cancelToken: token)
          .toList()
          .then((_) => 'done', onError: (_) => 'aborted');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel('test abort');
      expect(await result.timeout(const Duration(seconds: 2)), 'aborted');
      await abortController.close();
    },
  );
}

final class _StreamAdapter implements HttpClientAdapter {
  _StreamAdapter(this.controller);
  final StreamController<Uint8List> controller;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<dynamic>? cancelFuture,
  ) async {
    if (cancelFuture != null)
      unawaited(cancelFuture.whenComplete(() => controller.close()));
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/event-stream; charset=utf-8'],
        'x-request-id': [options.headers['X-Request-Id']! as String],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
