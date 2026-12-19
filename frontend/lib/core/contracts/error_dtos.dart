import 'package:ai_translator/core/contracts/json_utils.dart';

enum ApiErrorCode {
  E_AUTH_SESSION_INVALID,
  E_AUTH_BEARER_INVALID,
  E_AUTH_FORBIDDEN,
  E_AUTH_API_KEY_MISSING,
  E_AUTH_API_KEY_INVALID,
  E_AUTH_STORE_UNAVAILABLE,
  E_NETWORK_TIMEOUT,
  E_NETWORK_PROXY_ERROR,
  E_NETWORK_UNREACHABLE,
  E_LLM_RATE_LIMITED,
  E_LLM_QUOTA_EXHAUSTED,
  E_LLM_CONTEXT_OVERFLOW,
  E_LLM_CONTENT_FILTERED,
  E_LLM_UPSTREAM_5XX,
  E_LLM_PROTOCOL_ERROR,
  E_LLM_REQUEST_REJECTED,
  E_DOC_UNSUPPORTED_FORMAT,
  E_DOC_FILE_TOO_LARGE,
  E_DOC_ENCRYPTED_PDF,
  E_DOC_NO_TEXT_LAYER,
  E_DOC_PARSE_FAILED,
  E_DOC_PARSE_TIMEOUT,
  E_EXPORT_TYPST_FAILED,
  E_EXPORT_TIMEOUT,
  E_EXPORT_FONT_MISSING,
  E_EXPORT_IO_DENIED,
  E_VALIDATION_EMPTY_INPUT,
  E_VALIDATION_SCHEMA_ERROR,
  E_VALIDATION_BODY_TOO_LARGE,
  E_VALIDATION_MEDIA_TYPE,
  E_VALIDATION_ACCEPT,
  E_SYSTEM_NOT_FOUND,
  E_SYSTEM_METHOD,
  E_SYSTEM_CONFLICT,
  E_SYSTEM_CURSOR_EXPIRED,
  E_SYSTEM_CANCELLED,
  E_SYSTEM_PAUSED,
  E_SYSTEM_DB_LOCKED,
  E_SYSTEM_UNAVAILABLE,
  E_SYSTEM_INTERNAL_ERROR,
  unknown;

  static ApiErrorCode fromWire(String value) {
    for (final code in values) {
      if (code != unknown && code.name == value) return code;
    }
    return unknown;
  }
}

enum QuotaScope { window, weekly, billing, account, unknown }

enum WarningCode {
  FORMAT_FENCE_STRIPPED,
  FORMAT_DEVIATION,
  LANGUAGE_UNCERTAIN,
  DETECTOR_FALLBACK,
  TARGET_CONFLICT,
  RATE_LIMIT_WAIT,
  MODEL_LIST_UNAVAILABLE,
  PLACEHOLDER_RETRY,
  ORIGINAL_PRESERVED,
  HISTORY_UNAVAILABLE,
  PARSE_UNCERTAIN;

  static WarningCode fromWire(String value) =>
      enumValue(value, values, 'warning code');
}

final class WarningDto extends JsonDto {
  const WarningDto(
    this.code,
    this.message, {
    this.retryAfterMs,
    this.chunkIndex,
  });
  final WarningCode code;
  final String message;
  final int? retryAfterMs;
  final int? chunkIndex;

  factory WarningDto.fromJson(Json json) {
    checkKeys(
      json,
      required: {'code', 'message'},
      optional: {'retry_after_ms', 'chunk_index'},
    );
    return WarningDto(
      enumValue(json['code'], WarningCode.values),
      stringValue(json['message']),
      retryAfterMs: nullableInt(json['retry_after_ms']),
      chunkIndex: nullableInt(json['chunk_index']),
    );
  }

  WarningDto copyWith({
    WarningCode? code,
    String? message,
    Object? retryAfterMs = undefined,
    Object? chunkIndex = undefined,
  }) => WarningDto(
    code ?? this.code,
    message ?? this.message,
    retryAfterMs: retryAfterMs == undefined
        ? this.retryAfterMs
        : retryAfterMs as int?,
    chunkIndex: chunkIndex == undefined ? this.chunkIndex : chunkIndex as int?,
  );

  @override
  Json toJson() => {
    'code': code.name,
    'message': message,
    if (retryAfterMs != null) 'retry_after_ms': retryAfterMs,
    if (chunkIndex != null) 'chunk_index': chunkIndex,
  };
}

final class ErrorDetails extends JsonDto {
  const ErrorDetails({
    this.field,
    this.line,
    this.chunkId,
    this.providerId,
    this.upstreamStatus,
    this.fallbackProviderId,
    this.fallbackModelId,
  });
  final String? field;
  final int? line;
  final String? chunkId;
  final String? providerId;
  final int? upstreamStatus;
  final String? fallbackProviderId;
  final String? fallbackModelId;

  factory ErrorDetails.fromJson(Json json) {
    const keys = {
      'field',
      'line',
      'chunk_id',
      'provider_id',
      'upstream_status',
      'fallback_provider_id',
      'fallback_model_id',
    };
    checkKeys(json, required: const {}, optional: keys);
    return ErrorDetails(
      field: nullableString(json['field']),
      line: nullableInt(json['line']),
      chunkId: nullableString(json['chunk_id']),
      providerId: nullableString(json['provider_id']),
      upstreamStatus: nullableInt(json['upstream_status']),
      fallbackProviderId: nullableString(json['fallback_provider_id']),
      fallbackModelId: nullableString(json['fallback_model_id']),
    );
  }

  ErrorDetails copyWith({
    Object? field = undefined,
    Object? line = undefined,
    Object? chunkId = undefined,
    Object? providerId = undefined,
    Object? upstreamStatus = undefined,
    Object? fallbackProviderId = undefined,
    Object? fallbackModelId = undefined,
  }) => ErrorDetails(
    field: field == undefined ? this.field : field as String?,
    line: line == undefined ? this.line : line as int?,
    chunkId: chunkId == undefined ? this.chunkId : chunkId as String?,
    providerId: providerId == undefined
        ? this.providerId
        : providerId as String?,
    upstreamStatus: upstreamStatus == undefined
        ? this.upstreamStatus
        : upstreamStatus as int?,
    fallbackProviderId: fallbackProviderId == undefined
        ? this.fallbackProviderId
        : fallbackProviderId as String?,
    fallbackModelId: fallbackModelId == undefined
        ? this.fallbackModelId
        : fallbackModelId as String?,
  );

  @override
  Json toJson() => {
    if (field != null) 'field': field,
    if (line != null) 'line': line,
    if (chunkId != null) 'chunk_id': chunkId,
    if (providerId != null) 'provider_id': providerId,
    if (upstreamStatus != null) 'upstream_status': upstreamStatus,
    if (fallbackProviderId != null) 'fallback_provider_id': fallbackProviderId,
    if (fallbackModelId != null) 'fallback_model_id': fallbackModelId,
  };
}

final class ApiErrorDto extends JsonDto {
  const ApiErrorDto({
    required this.code,
    required this.message,
    required this.retryable,
    this.retryAfterMs,
    this.quotaScope,
    required this.requestId,
    this.details = const ErrorDetails(),
    this.rawCode,
  });
  final ApiErrorCode code;
  final String? rawCode;
  final String message;
  final bool retryable;
  final int? retryAfterMs;
  final QuotaScope? quotaScope;
  final String requestId;
  final ErrorDetails details;

  factory ApiErrorDto.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'code',
        'message',
        'retryable',
        'retry_after_ms',
        'quota_scope',
        'request_id',
        'details',
      },
    );
    final raw = stringValue(json['code']);
    final quota = json['quota_scope'];
    return ApiErrorDto(
      code: ApiErrorCode.fromWire(raw),
      rawCode: ApiErrorCode.fromWire(raw) == ApiErrorCode.unknown ? raw : null,
      message: stringValue(json['message']),
      retryable: boolValue(json['retryable']),
      retryAfterMs: nullableInt(json['retry_after_ms']),
      quotaScope: quota == null ? null : enumValue(quota, QuotaScope.values),
      requestId: stringValue(json['request_id']),
      details: ErrorDetails.fromJson(jsonMap(json['details'])),
    );
  }

  ApiErrorDto copyWith({
    ApiErrorCode? code,
    String? rawCode,
    String? message,
    bool? retryable,
    Object? retryAfterMs = undefined,
    Object? quotaScope = undefined,
    String? requestId,
    ErrorDetails? details,
  }) => ApiErrorDto(
    code: code ?? this.code,
    rawCode: rawCode ?? this.rawCode,
    message: message ?? this.message,
    retryable: retryable ?? this.retryable,
    retryAfterMs: retryAfterMs == undefined
        ? this.retryAfterMs
        : retryAfterMs as int?,
    quotaScope: quotaScope == undefined
        ? this.quotaScope
        : quotaScope as QuotaScope?,
    requestId: requestId ?? this.requestId,
    details: details ?? this.details,
  );

  @override
  Json toJson() => {
    'code': code == ApiErrorCode.unknown ? (rawCode ?? 'unknown') : code.name,
    'message': message,
    'retryable': retryable,
    'retry_after_ms': retryAfterMs,
    'quota_scope': quotaScope?.name,
    'request_id': requestId,
    'details': details.toJson(),
  };
}
