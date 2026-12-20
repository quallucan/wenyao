import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/client_log_sink.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only sidecar direct loopback without external egress is local offline',
    () {
      final local = RoutePrivacyResolver.resolve(
        backendMode: BackendMode.sidecar,
        isLocal: true,
        baseUrl: 'http://127.0.0.1:11434/v1',
      );
      expect(local.fact, RouteFact.localOffline);
      expect(
        RoutePrivacyResolver.resolve(
          backendMode: BackendMode.sidecar,
          isLocal: true,
          baseUrl: 'http://127.0.0.1:11434',
          detectorProvider: 'http_external',
        ).fact,
        RouteFact.cloudExternal,
      );
      expect(
        RoutePrivacyResolver.resolve(
          backendMode: BackendMode.sidecar,
          isLocal: true,
          baseUrl: 'http://127.0.0.1:11434',
          proxy: const ProxyConfig(mode: ProxyMode.system, url: 'http://proxy'),
        ).fact,
        RouteFact.cloudExternal,
      );
      expect(
        RoutePrivacyResolver.resolve(
          backendMode: BackendMode.sidecar,
          isLocal: false,
          baseUrl: 'https://api.example',
        ).fact,
        RouteFact.cloudExternal,
      );
    },
  );

  test(
    'remote loopback is still remote backend and external detector is badged',
    () {
      final route = RoutePrivacyResolver.resolve(
        backendMode: BackendMode.remote,
        isLocal: true,
        baseUrl: 'http://127.0.0.1:11434',
        detectorProvider: 'http_external',
      );
      expect(route.fact, RouteFact.remoteBackend);
      expect(route.externalDetector, isTrue);
    },
  );

  test('redaction scrubs Bearer, keys, tokens, paths, URLs and content', () {
    const token =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final output = ClientLogSink.redact(
      'Authorization: Bearer secret-value '
      'api_key=sk-live_123456 token=$token query=private physics '
      r'path=C:\Papers\secret.pdf url=https://example.test/v1?q=manuscript',
    );
    expect(output, isNot(contains('secret-value')));
    expect(output, isNot(contains('sk-live')));
    expect(output, isNot(contains(token)));
    expect(output, isNot(contains('private physics')));
    expect(output, isNot(contains('secret.pdf')));
    expect(output, isNot(contains('manuscript')));
    expect(output, contains('[REDACTED]'));
  });

  test('redaction scrubs quoted Windows paths containing spaces', () {
    const command =
        r'Command: "E:\Working\Developement\AI Translator\frontend\build\backend\ai-translator-backend.exe" --mode sidecar';

    final output = ClientLogSink.redact(command);

    expect(output, 'Command: "[REDACTED_PATH]" --mode sidecar');
    expect(output, isNot(contains('Translator')));
    expect(output, isNot(contains('ai-translator-backend.exe')));
  });
}
