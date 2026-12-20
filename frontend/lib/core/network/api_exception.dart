import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:dio/dio.dart';

final class ApiException implements Exception {
  const ApiException(
    this.message, {
    this.statusCode,
    this.error,
    this.requestId,
    this.cause,
  });
  final String message;
  final int? statusCode;
  final ApiErrorDto? error;
  final String? requestId;
  final Object? cause;

  factory ApiException.fromResponse(Response<dynamic> response) {
    final data = response.data;
    if (data is Map) {
      try {
        final error = ApiErrorDto.fromJson(jsonMap(data));
        return ApiException(
          error.message,
          statusCode: response.statusCode,
          error: error,
          requestId: error.requestId,
        );
      } on FormatException {
        // Fall through to a safe protocol error without echoing the body.
      }
    }
    return ApiException(
      'HTTP ${response.statusCode} returned a non-contract error',
      statusCode: response.statusCode,
    );
  }

  @override
  String toString() =>
      'ApiException($statusCode, ${error?.code.name ?? 'protocol'}): $message';
}

bool isApiNotFound(Object error) => switch (error) {
  final ApiException exception =>
    exception.statusCode == 404 ||
        exception.error?.code == ApiErrorCode.E_SYSTEM_NOT_FOUND,
  final ApiErrorDto dto => dto.code == ApiErrorCode.E_SYSTEM_NOT_FOUND,
  _ => false,
};

final class SseProtocolException implements Exception {
  const SseProtocolException(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => 'SseProtocolException: $message';
}
