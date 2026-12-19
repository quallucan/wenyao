import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

enum BackendMode { sidecar, remote }

final class RequestContext {
  RequestContext({
    required Uri baseUri,
    required this.mode,
    this.sessionToken,
    this.bearerToken,
  }) : baseUri = Uri.parse(
         '${baseUri.toString().replaceFirst(RegExp(r'/$'), '')}/',
       ) {
    if (!this.baseUri.path.endsWith('/api/v1/')) {
      throw ArgumentError.value(baseUri, 'baseUri', 'Must end in /api/v1');
    }
    if (mode == BackendMode.sidecar) {
      if (sessionToken == null ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(sessionToken!)) {
        throw ArgumentError(
          'Sidecar requires a 64-character lowercase hex token',
        );
      }
      if (bearerToken != null)
        throw ArgumentError('Authentication modes are mutually exclusive');
    } else {
      if (bearerToken == null || bearerToken!.isEmpty || sessionToken != null) {
        throw ArgumentError('Remote mode requires only a Bearer token');
      }
    }
  }

  final Uri baseUri;
  final BackendMode mode;
  final String? sessionToken;
  final String? bearerToken;
  static const _uuid = Uuid();

  String newRequestId() => _uuid.v4().toLowerCase();

  Map<String, String> authenticationHeaders() => switch (mode) {
    BackendMode.sidecar => {'X-Session-Token': sessionToken!},
    BackendMode.remote => {'Authorization': 'Bearer $bearerToken'},
  };

  Options options({
    String? requestId,
    ResponseType? responseType,
    Map<String, Object?>? headers,
    Duration? receiveTimeout,
  }) {
    final id = requestId ?? newRequestId();
    return Options(
      responseType: responseType,
      receiveTimeout: receiveTimeout,
      headers: <String, Object?>{
        ...authenticationHeaders(),
        'X-Request-Id': id,
        'Cache-Control': 'no-store',
        ...?headers,
      },
      extra: {'trace_request_id': id},
      validateStatus: (_) => true,
      followRedirects: false,
    );
  }

  static String traceId(Response<dynamic> response) =>
      response.requestOptions.extra['trace_request_id']! as String;

  void verifyResponse(Response<dynamic> response) {
    final expected = traceId(response);
    final echoed = response.headers.value('x-request-id');
    if (echoed != expected) {
      throw StateError('Missing or mismatched X-Request-Id response header');
    }
  }
}
