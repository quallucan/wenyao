import 'package:ai_translator/core/contracts/error_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';

enum TranslationMode { academic_research, general, custom }

enum Strictness { strict, balanced }

enum TaskType { word, text, document }

final class Route extends JsonDto {
  const Route({required this.providerId, required this.modelId});
  final String providerId;
  final String modelId;
  factory Route.fromJson(Json json) {
    checkKeys(json, required: {'provider_id', 'model_id'});
    return Route(
      providerId: stringValue(json['provider_id']),
      modelId: stringValue(json['model_id']),
    );
  }
  Route copyWith({String? providerId, String? modelId}) => Route(
    providerId: providerId ?? this.providerId,
    modelId: modelId ?? this.modelId,
  );
  @override
  Json toJson() => {'provider_id': providerId, 'model_id': modelId};
}

abstract class TranslationRequest extends JsonDto {
  const TranslationRequest({
    this.sourceLanguage = 'auto',
    this.targetLanguage = 'auto',
    this.translationMode,
    this.glossaryIds = const [],
    this.providerId,
    this.modelId,
    this.stream = true,
    this.thinkingEnabled = false,
  });
  final String sourceLanguage;
  final String targetLanguage;
  final TranslationMode? translationMode;
  final List<String> glossaryIds;
  final String? providerId;
  final String? modelId;
  final bool stream;
  final bool thinkingEnabled;

  Json commonJson() => {
    'source_language': sourceLanguage,
    'target_language': targetLanguage,
    'translation_mode': translationMode?.name,
    'glossary_ids': glossaryIds,
    'provider_id': providerId,
    'model_id': modelId,
    'stream': stream,
    'thinking_enabled': thinkingEnabled,
  };

  static void validateRoute(String? providerId, String? modelId) {
    if ((providerId == null) != (modelId == null)) {
      throw const FormatException(
        'provider_id and model_id must be supplied together',
      );
    }
  }
}

final class WordRequest extends TranslationRequest {
  const WordRequest({
    required this.query,
    super.sourceLanguage,
    super.targetLanguage,
    super.translationMode,
    super.glossaryIds,
    super.providerId,
    super.modelId,
    super.stream,
    super.thinkingEnabled,
  });
  final String query;
  factory WordRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: {'query'},
      optional: {
        'source_language',
        'target_language',
        'translation_mode',
        'glossary_ids',
        'provider_id',
        'model_id',
        'stream',
        'thinking_enabled',
      },
    );
    final request = WordRequest(
      query: stringValue(json['query']),
      sourceLanguage: json['source_language'] == null
          ? 'auto'
          : stringValue(json['source_language']),
      targetLanguage: json['target_language'] == null
          ? 'auto'
          : stringValue(json['target_language']),
      translationMode: json['translation_mode'] == null
          ? null
          : enumValue(json['translation_mode'], TranslationMode.values),
      glossaryIds: json['glossary_ids'] == null
          ? const []
          : stringList(json['glossary_ids']),
      providerId: nullableString(json['provider_id']),
      modelId: nullableString(json['model_id']),
      stream: json['stream'] == null ? true : boolValue(json['stream']),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
    );
    TranslationRequest.validateRoute(request.providerId, request.modelId);
    return request;
  }
  WordRequest copyWith({
    String? query,
    String? sourceLanguage,
    String? targetLanguage,
    Object? translationMode = undefined,
    List<String>? glossaryIds,
    Object? providerId = undefined,
    Object? modelId = undefined,
    bool? stream,
    bool? thinkingEnabled,
  }) => WordRequest(
    query: query ?? this.query,
    sourceLanguage: sourceLanguage ?? this.sourceLanguage,
    targetLanguage: targetLanguage ?? this.targetLanguage,
    translationMode: translationMode == undefined
        ? this.translationMode
        : translationMode as TranslationMode?,
    glossaryIds: glossaryIds ?? this.glossaryIds,
    providerId: providerId == undefined
        ? this.providerId
        : providerId as String?,
    modelId: modelId == undefined ? this.modelId : modelId as String?,
    stream: stream ?? this.stream,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
  );
  @override
  Json toJson() => {'query': query, ...commonJson()};
}

final class TextRequest extends TranslationRequest {
  const TextRequest({
    required this.query,
    super.sourceLanguage,
    super.targetLanguage,
    super.translationMode,
    super.glossaryIds,
    super.providerId,
    super.modelId,
    super.stream,
    super.thinkingEnabled,
  });
  final String query;
  factory TextRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: {'query'},
      optional: {
        'source_language',
        'target_language',
        'translation_mode',
        'glossary_ids',
        'provider_id',
        'model_id',
        'stream',
        'thinking_enabled',
      },
    );
    final request = TextRequest(
      query: stringValue(json['query']),
      sourceLanguage: json['source_language'] == null
          ? 'auto'
          : stringValue(json['source_language']),
      targetLanguage: json['target_language'] == null
          ? 'auto'
          : stringValue(json['target_language']),
      translationMode: json['translation_mode'] == null
          ? null
          : enumValue(json['translation_mode'], TranslationMode.values),
      glossaryIds: json['glossary_ids'] == null
          ? const []
          : stringList(json['glossary_ids']),
      providerId: nullableString(json['provider_id']),
      modelId: nullableString(json['model_id']),
      stream: json['stream'] == null ? true : boolValue(json['stream']),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
    );
    TranslationRequest.validateRoute(request.providerId, request.modelId);
    return request;
  }
  TextRequest copyWith({
    String? query,
    String? sourceLanguage,
    String? targetLanguage,
    Object? translationMode = undefined,
    List<String>? glossaryIds,
    Object? providerId = undefined,
    Object? modelId = undefined,
    bool? stream,
    bool? thinkingEnabled,
  }) => TextRequest(
    query: query ?? this.query,
    sourceLanguage: sourceLanguage ?? this.sourceLanguage,
    targetLanguage: targetLanguage ?? this.targetLanguage,
    translationMode: translationMode == undefined
        ? this.translationMode
        : translationMode as TranslationMode?,
    glossaryIds: glossaryIds ?? this.glossaryIds,
    providerId: providerId == undefined
        ? this.providerId
        : providerId as String?,
    modelId: modelId == undefined ? this.modelId : modelId as String?,
    stream: stream ?? this.stream,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
  );
  @override
  Json toJson() => {'query': query, ...commonJson()};
}

final class Usage extends JsonDto {
  const Usage({this.promptTokens, this.completionTokens});
  final int? promptTokens;
  final int? completionTokens;
  factory Usage.fromJson(Json json) {
    checkKeys(json, required: {'prompt_tokens', 'completion_tokens'});
    return Usage(
      promptTokens: nullableInt(json['prompt_tokens']),
      completionTokens: nullableInt(json['completion_tokens']),
    );
  }
  Usage copyWith({
    Object? promptTokens = undefined,
    Object? completionTokens = undefined,
  }) => Usage(
    promptTokens: promptTokens == undefined
        ? this.promptTokens
        : promptTokens as int?,
    completionTokens: completionTokens == undefined
        ? this.completionTokens
        : completionTokens as int?,
  );
  @override
  Json toJson() => {
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
  };
}

final class DoneResponse extends JsonDto {
  const DoneResponse({
    required this.requestId,
    required this.finalText,
    this.detectedLanguageLabel,
    required this.usage,
    required this.latencyMs,
    this.historyId,
    required this.warnings,
  });
  final String requestId;
  final String finalText;
  final String? detectedLanguageLabel;
  final Usage usage;
  final int latencyMs;
  final String? historyId;
  final List<WarningDto> warnings;
  factory DoneResponse.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'request_id',
        'final_text',
        'detected_language_label',
        'usage',
        'latency_ms',
        'history_id',
        'warnings',
      },
    );
    return DoneResponse(
      requestId: stringValue(json['request_id']),
      finalText: stringValue(json['final_text']),
      detectedLanguageLabel: nullableString(json['detected_language_label']),
      usage: Usage.fromJson(jsonMap(json['usage'])),
      latencyMs: intValue(json['latency_ms']),
      historyId: nullableString(json['history_id']),
      warnings: dtoList(json['warnings'], WarningDto.fromJson),
    );
  }
  DoneResponse copyWith({
    String? requestId,
    String? finalText,
    Object? detectedLanguageLabel = undefined,
    Usage? usage,
    int? latencyMs,
    Object? historyId = undefined,
    List<WarningDto>? warnings,
  }) => DoneResponse(
    requestId: requestId ?? this.requestId,
    finalText: finalText ?? this.finalText,
    detectedLanguageLabel: detectedLanguageLabel == undefined
        ? this.detectedLanguageLabel
        : detectedLanguageLabel as String?,
    usage: usage ?? this.usage,
    latencyMs: latencyMs ?? this.latencyMs,
    historyId: historyId == undefined ? this.historyId : historyId as String?,
    warnings: warnings ?? this.warnings,
  );
  @override
  Json toJson() => {
    'request_id': requestId,
    'final_text': finalText,
    'detected_language_label': detectedLanguageLabel,
    'usage': usage.toJson(),
    'latency_ms': latencyMs,
    'history_id': historyId,
    'warnings': warnings.map((v) => v.toJson()).toList(),
  };
}

final class AcceptedResponse extends JsonDto {
  const AcceptedResponse({this.accepted = true});
  final bool accepted;
  factory AcceptedResponse.fromJson(Json json) {
    checkKeys(json, required: {'accepted'});
    final accepted = boolValue(json['accepted']);
    if (!accepted) throw const FormatException('accepted must be true');
    return const AcceptedResponse();
  }
  AcceptedResponse copyWith({bool? accepted}) =>
      AcceptedResponse(accepted: accepted ?? this.accepted);
  @override
  Json toJson() => {'accepted': accepted};
}
