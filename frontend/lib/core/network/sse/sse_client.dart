import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/network/sse/sse_byte_decoder.dart';
import 'package:ai_translator/core/network/sse/sse_event_parser.dart';
import 'package:dio/dio.dart';

final class SseClient {
  const SseClient({
    required this.dio,
    required this.context,
    this.idleTimeout = const Duration(seconds: 45),
  });
  final Dio dio;
  final RequestContext context;
  final Duration idleTimeout;

  Stream<SseEvent> post(
    String path,
    Json body, {
    CancelToken? cancelToken,
    String? requestId,
  }) async* {
    final response = await _open(
      'POST',
      path,
      body: body,
      cancelToken: cancelToken,
      requestId: requestId,
    );
    yield* _consume(
      response,
      SseEventParser(
        expectedRunId: requestId ?? RequestContext.traceId(response),
      ),
    );
  }

  Stream<SseEvent> document(
    String docId, {
    String? runId,
    String? lastEventId,
    CancelToken? cancelToken,
  }) async* {
    final resumed = lastEventId != null;
    final response = await _open(
      'GET',
      '/documents/$docId/stream',
      query: {if (runId != null) 'run_id': runId},
      headers: {if (lastEventId != null) 'Last-Event-ID': lastEventId},
      cancelToken: cancelToken,
    );
    yield* _consume(
      response,
      SseEventParser(
        resumedTaskType: resumed ? TaskType.document : null,
        expectedRunId: runId,
      ),
    );
  }

  Future<Response<ResponseBody>> _open(
    String method,
    String path, {
    Json? body,
    Map<String, dynamic>? query,
    Map<String, Object?>? headers,
    CancelToken? cancelToken,
    String? requestId,
  }) async {
    final response = await dio.request<ResponseBody>(
      path,
      data: body,
      queryParameters: query,
      cancelToken: cancelToken,
      options: context
          .options(
            responseType: ResponseType.stream,
            receiveTimeout: Duration.zero,
            requestId: requestId,
            headers: {'Accept': 'text/event-stream', ...?headers},
          )
          .copyWith(method: method),
    );
    context.verifyResponse(response);
    if (response.statusCode != 200) {
      final bytes = await response.data!.stream.fold<BytesBuilder>(
        BytesBuilder(),
        (b, v) => b..add(v),
      );
      Object? data;
      try {
        data = jsonDecode(utf8.decode(bytes.takeBytes()));
      } on Object {
        data = null;
      }
      throw ApiException.fromResponse(
        Response<dynamic>(
          requestOptions: response.requestOptions,
          statusCode: response.statusCode,
          data: data,
        ),
      );
    }
    final contentType =
        response.headers.value('content-type')?.toLowerCase() ?? '';
    if (!contentType.startsWith('text/event-stream')) {
      throw const SseProtocolException('Expected text/event-stream response');
    }
    return response;
  }

  Stream<SseEvent> _consume(
    Response<ResponseBody> response,
    SseEventParser parser,
  ) async* {
    final decoder = SseByteDecoder();
    final stopwatch = Stopwatch()..start();
    final controller = StreamController<SseEvent>();
    StreamSubscription<Uint8List>? subscription;
    Timer? timer;

    Future<void> cleanup() async {
      timer?.cancel();
      await subscription?.cancel();
      if (!controller.isClosed) await controller.close();
    }

    controller.onCancel = () async {
      timer?.cancel();
      await subscription?.cancel();
    };
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (stopwatch.elapsed >= idleTimeout && !controller.isClosed) {
        controller.addError(
          const SseProtocolException('SSE idle timeout exceeded'),
        );
        unawaited(cleanup());
      }
    });
    subscription = response.data!.stream.listen(
      (bytes) {
        if (controller.isClosed) return;
        stopwatch.reset();
        try {
          for (final frame in decoder.add(bytes)) {
            final event = parser.parse(frame);
            if (event != null) controller.add(event);
            if (parser.isTerminal) {
              unawaited(cleanup());
              break;
            }
          }
        } on Object catch (error) {
          controller.addError(error);
          unawaited(cleanup());
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!controller.isClosed) {
          controller.addError(error, stack);
          unawaited(cleanup());
        }
      },
      onDone: () {
        if (controller.isClosed) return;
        try {
          decoder.end();
          if (!parser.isTerminal) {
            controller.addError(
              const SseProtocolException(
                'Stream ended without a terminal event',
              ),
            );
          }
        } on Object catch (error) {
          controller.addError(error);
        }
        unawaited(cleanup());
      },
    );

    try {
      yield* controller.stream;
    } finally {
      await cleanup();
    }
  }
}
