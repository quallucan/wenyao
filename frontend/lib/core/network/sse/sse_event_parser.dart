import 'dart:convert';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/sse/sse_byte_decoder.dart';

final class SseEventParser {
  // ignore: prefer_initializing_formals
  SseEventParser({
    TaskType? resumedTaskType,
    String? expectedRunId,
    void Function(String event)? onUnknownEvent,
  }) : _taskType = resumedTaskType,
       _expectedRunId = expectedRunId,
       _requireMeta = resumedTaskType == null,
       _onUnknownEvent = onUnknownEvent;

  TaskType? _taskType;
  final String? _expectedRunId;
  final bool _requireMeta;
  final void Function(String event)? _onUnknownEvent;
  String? _runId;
  String? _lastEventId;
  int _lastSequence = 0;
  bool _sawMeta = false;
  bool _terminal = false;

  String? get lastCommittedEventId => _lastEventId;
  int get lastSequence => _lastSequence;
  bool get isTerminal => _terminal;

  SseEvent? parse(SseWireFrame frame) {
    final event = frame.event;
    if (event == null ||
        !const {
          'meta',
          'delta',
          'chunk_status',
          'warning',
          'done',
          'error',
        }.contains(event)) {
      if (event != null) _onUnknownEvent?.call(event);
      return null;
    }
    if (_terminal)
      throw const SseProtocolException('Event received after terminal frame');
    final cursor = _parseId(frame.id);
    if (cursor.$2 <= _lastSequence) return null;
    if ((_expectedRunId != null && cursor.$1 != _expectedRunId) ||
        (_runId != null && cursor.$1 != _runId)) {
      throw const SseProtocolException(
        'Event run generation changed mid-stream',
      );
    }
    if (_requireMeta && !_sawMeta && event != 'meta') {
      throw const SseProtocolException('First event must be meta');
    }
    final Json data;
    try {
      data = jsonMap(jsonDecode(frame.data ?? ''));
    } on Object catch (error) {
      throw SseProtocolException('Invalid $event JSON payload', error);
    }

    try {
      final parsed = switch (event) {
        'meta' => _meta(data, frame.id!, cursor.$2),
        'delta' => _delta(data, frame.id!, cursor.$2),
        'chunk_status' => _chunkStatus(data, frame.id!, cursor.$2),
        'warning' => WarningSseEvent.fromJson(
          data,
          eventId: frame.id,
          sequence: cursor.$2,
        ),
        'done' => _done(data, frame.id!, cursor.$2),
        'error' => _error(data, frame.id!, cursor.$2),
        _ => throw StateError('unreachable'),
      };
      _runId = cursor.$1;
      _lastSequence = cursor.$2;
      _lastEventId = frame.id;
      if (parsed is DoneSseEvent || parsed is ErrorSseEvent) _terminal = true;
      return parsed;
    } on SseProtocolException {
      rethrow;
    } on Object catch (error) {
      throw SseProtocolException('Invalid $event DTO', error);
    }
  }

  (String, int) _parseId(String? id) {
    if (id == null ||
        id.length < 38 ||
        id.length > 53 ||
        !RegExp(r'^[\x00-\x7F]+$').hasMatch(id)) {
      throw const SseProtocolException(
        'Invalid SSE event ID length or encoding',
      );
    }
    final match = RegExp(
      r'^([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}):([1-9][0-9]*)$',
    ).firstMatch(id);
    if (match == null)
      throw const SseProtocolException('Invalid SSE event ID syntax');
    final sequence = int.parse(match.group(2)!);
    if (sequence > 9007199254740991)
      throw const SseProtocolException('SSE sequence exceeds safe integer');
    return (match.group(1)!, sequence);
  }

  MetaSseEvent _meta(Json data, String id, int sequence) {
    if (_sawMeta) throw const SseProtocolException('Duplicate meta frame');
    final meta = MetaSseEvent.fromJson(data, eventId: id, sequence: sequence);
    final run = id.substring(0, 36);
    if (meta.requestId != run)
      throw const SseProtocolException('Meta request ID differs from run ID');
    if (_taskType != null && meta.taskType != _taskType) {
      throw const SseProtocolException(
        'Meta task type differs from resumed stream',
      );
    }
    _sawMeta = true;
    _taskType = meta.taskType;
    return meta;
  }

  DeltaSseEvent _delta(Json data, String id, int sequence) {
    final delta = DeltaSseEvent.fromJson(data, eventId: id, sequence: sequence);
    if (delta.seq != sequence)
      throw const SseProtocolException('delta.seq differs from event sequence');
    if (_taskType == TaskType.document && delta.chunkIndex == null) {
      throw const SseProtocolException('Document delta requires chunk_index');
    }
    if (_taskType != null &&
        _taskType != TaskType.document &&
        delta.chunkIndex != null) {
      throw const SseProtocolException('Instant delta forbids chunk_index');
    }
    return delta;
  }

  ChunkStatusSseEvent _chunkStatus(Json data, String id, int sequence) {
    if (_taskType != TaskType.document)
      throw const SseProtocolException('chunk_status is document-only');
    return ChunkStatusSseEvent.fromJson(data, eventId: id, sequence: sequence);
  }

  DoneSseEvent _done(Json data, String id, int sequence) {
    final done = DoneSseEvent.fromJson(data, eventId: id, sequence: sequence);
    if (done.response.requestId != id.substring(0, 36)) {
      throw const SseProtocolException('Done request ID differs from run ID');
    }
    return done;
  }

  ErrorSseEvent _error(Json data, String id, int sequence) {
    final error = ErrorSseEvent.fromJson(data, eventId: id, sequence: sequence);
    if (error.error.requestId != id.substring(0, 36)) {
      throw const SseProtocolException('Error request ID differs from run ID');
    }
    return error;
  }
}
