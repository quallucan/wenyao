import 'package:ai_translator/core/network/request_context.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sidecar and remote authentication are mutually exclusive', () {
    final sidecar = RequestContext(
      baseUri: Uri.parse('http://127.0.0.1:1234/api/v1'),
      mode: BackendMode.sidecar,
      sessionToken: 'a' * 64,
    );
    expect(sidecar.authenticationHeaders(), {'X-Session-Token': 'a' * 64});
    final remote = RequestContext(
      baseUri: Uri.parse('https://lab.example/api/v1'),
      mode: BackendMode.remote,
      bearerToken: 'secret',
    );
    expect(remote.authenticationHeaders(), {'Authorization': 'Bearer secret'});
    expect(
      () => RequestContext(
        baseUri: Uri.parse('http://127.0.0.1/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'a' * 64,
        bearerToken: 'bad',
      ),
      throwsArgumentError,
    );
    expect(
      () => RequestContext(
        baseUri: Uri.parse('http://127.0.0.1/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'A' * 64,
      ),
      throwsArgumentError,
    );
  });

  test(
    'every call gets a fresh lowercase UUIDv4 and response echo is verified',
    () {
      final context = RequestContext(
        baseUri: Uri.parse('http://127.0.0.1:1234/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'b' * 64,
      );
      final first = context.newRequestId();
      final second = context.newRequestId();
      expect(first, isNot(second));
      expect(
        first,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      final options = context.options(requestId: first);
      final request = RequestOptions(
        path: '/health',
        headers: options.headers,
        extra: options.extra,
      );
      final valid = Response<void>(
        requestOptions: request,
        headers: Headers.fromMap({
          'x-request-id': [first],
        }),
      );
      context.verifyResponse(valid);
      final invalid = Response<void>(
        requestOptions: request,
        headers: Headers.fromMap({
          'x-request-id': [second],
        }),
      );
      expect(() => context.verifyResponse(invalid), throwsStateError);
    },
  );
}
