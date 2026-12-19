import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/request_context.dart';

enum RouteFact { localOffline, cloudExternal, remoteBackend }

final class RoutePrivacy {
  const RoutePrivacy({required this.fact, required this.externalDetector});
  final RouteFact fact;
  final bool externalDetector;
  String get label => switch (fact) {
    RouteFact.localOffline => '本机模型 · 纯本地路由',
    RouteFact.cloudExternal => '云端模型 · 外部发送',
    RouteFact.remoteBackend => '远程后端 · 数据离开本机',
  };
}

abstract final class RoutePrivacyResolver {
  static RoutePrivacy resolve({
    required BackendMode backendMode,
    required bool isLocal,
    String? baseUrl,
    ProxyConfig? proxy,
    String detectorProvider = 'llm_auto',
    bool otherExternalEgress = false,
  }) {
    final externalDetector =
        detectorProvider == 'http_external' ||
        detectorProvider.startsWith('external_');
    if (backendMode == BackendMode.remote) {
      return RoutePrivacy(
        fact: RouteFact.remoteBackend,
        externalDetector: externalDetector,
      );
    }
    final direct = proxy == null || proxy.mode == ProxyMode.direct;
    final loopback = _isLoopback(baseUrl);
    final local =
        isLocal &&
        direct &&
        loopback &&
        !externalDetector &&
        !otherExternalEgress;
    return RoutePrivacy(
      fact: local ? RouteFact.localOffline : RouteFact.cloudExternal,
      externalDetector: externalDetector,
    );
  }

  static bool _isLoopback(String? value) {
    final uri = value == null ? null : Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) return false;
    return uri.host == '127.0.0.1' ||
        uri.host == '::1' ||
        uri.host.toLowerCase() == 'localhost';
  }
}
