import 'package:ai_translator/core/contracts/document_dtos.dart';
import 'package:ai_translator/core/contracts/error_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';
import 'package:ai_translator/core/contracts/translation_dtos.dart';

sealed class SseEvent {
  const SseEvent({this.eventId, this.sequence});
  final String? eventId;
  final int? sequence;
  String get eventName;
  bool get isTerminal => this is DoneSseEvent || this is ErrorSseEvent;
}

final class MetaSseEvent extends SseEvent {
  const MetaSseEvent({
    required this.requestId,
    required this.taskType,
    required this.providerId,
    required this.modelId,
    required this.resolvedTargetLanguage,
    this.sourceLanguageHint,
    required this.translationMode,
    super.eventId,
    super.sequence,
  });
  final String requestId;
  final TaskType taskType;
  final String providerId;
  final String modelId;
  final String resolvedTargetLanguage;
  final String? sourceLanguageHint;
  final TranslationMode translationMode;
  factory MetaSseEvent.fromJson(Json json, {String? eventId, int? sequence}) {
    checkKeys(
      json,
      required: {
        'request_id',
        'task_type',
        'provider_id',
        'model_id',
        'resolved_target_language',
        'source_language_hint',
        'translation_mode',
      },
    );
    return MetaSseEvent(
      requestId: stringValue(json['request_id']),
      taskType: enumValue(json['task_type'], TaskType.values),
      providerId: stringValue(json['provider_id']),
      modelId: stringValue(json['model_id']),
      resolvedTargetLanguage: stringValue(json['resolved_target_language']),
      sourceLanguageHint: nullableString(json['source_language_hint']),
      translationMode: enumValue(
        json['translation_mode'],
        TranslationMode.values,
      ),
      eventId: eventId,
      sequence: sequence,
    );
  }
  @override
  String get eventName => 'meta';
}

final class DeltaSseEvent extends SseEvent {
  const DeltaSseEvent({
    required this.text,
    this.chunkIndex,
    required this.seq,
    super.eventId,
    super.sequence,
  });
  final String text;
  final int? chunkIndex;
  final int seq;
  factory DeltaSseEvent.fromJson(Json json, {String? eventId, int? sequence}) {
    checkKeys(json, required: {'text', 'seq'}, optional: {'chunk_index'});
    return DeltaSseEvent(
      text: stringValue(json['text']),
      chunkIndex: nullableInt(json['chunk_index']),
      seq: intValue(json['seq']),
      eventId: eventId,
      sequence: sequence,
    );
  }
  @override
  String get eventName => 'delta';
}

final class ChunkStatusSseEvent extends SseEvent {
  const ChunkStatusSseEvent({
    required this.docId,
    required this.chunkId,
    required this.chunkIndex,
    required this.status,
    required this.progressPercent,
    required this.completedChunks,
    required this.totalChunks,
    super.eventId,
    super.sequence,
  });
  final String docId;
  final String chunkId;
  final int chunkIndex;
  final BlockState status;
  final double progressPercent;
  final int completedChunks;
  final int totalChunks;
  factory ChunkStatusSseEvent.fromJson(
    Json json, {
    String? eventId,
    int? sequence,
  }) {
    checkKeys(
      json,
      required: {
        'doc_id',
        'chunk_id',
        'chunk_index',
        'status',
        'progress_percent',
        'completed_chunks',
        'total_chunks',
      },
    );
    return ChunkStatusSseEvent(
      docId: stringValue(json['doc_id']),
      chunkId: stringValue(json['chunk_id']),
      chunkIndex: intValue(json['chunk_index']),
      status: enumValue(json['status'], BlockState.values),
      progressPercent: doubleValue(json['progress_percent']),
      completedChunks: intValue(json['completed_chunks']),
      totalChunks: intValue(json['total_chunks']),
      eventId: eventId,
      sequence: sequence,
    );
  }
  @override
  String get eventName => 'chunk_status';
}

final class WarningSseEvent extends SseEvent {
  const WarningSseEvent(this.warning, {super.eventId, super.sequence});
  final WarningDto warning;
  factory WarningSseEvent.fromJson(
    Json json, {
    String? eventId,
    int? sequence,
  }) => WarningSseEvent(
    WarningDto.fromJson(json),
    eventId: eventId,
    sequence: sequence,
  );
  @override
  String get eventName => 'warning';
}

final class DoneSseEvent extends SseEvent {
  const DoneSseEvent(this.response, {super.eventId, super.sequence});
  final DoneResponse response;
  String get finalText => response.finalText;
  factory DoneSseEvent.fromJson(Json json, {String? eventId, int? sequence}) =>
      DoneSseEvent(
        DoneResponse.fromJson(json),
        eventId: eventId,
        sequence: sequence,
      );
  @override
  String get eventName => 'done';
}

final class ErrorSseEvent extends SseEvent {
  const ErrorSseEvent(this.error, {super.eventId, super.sequence});
  final ApiErrorDto error;
  factory ErrorSseEvent.fromJson(Json json, {String? eventId, int? sequence}) =>
      ErrorSseEvent(
        ApiErrorDto.fromJson(json),
        eventId: eventId,
        sequence: sequence,
      );
  @override
  String get eventName => 'error';
}
