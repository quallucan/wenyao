import 'dart:convert';

final class ReadyBeacon {
  const ReadyBeacon({
    required this.host,
    required this.port,
    required this.pid,
    required this.apiVersion,
    required this.appVersion,
  });
  final String host;
  final int port;
  final int pid;
  final String apiVersion;
  final String appVersion;
}

abstract final class ReadyBeaconParser {
  static ReadyBeacon parse(
    String line, {
    required int expectedPid,
    String? expectedVersion,
  }) {
    if (line.length > 65536 || line.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('Ready beacon must be one bounded line');
    }
    final value = jsonDecode(line);
    if (value is! Map<String, Object?>)
      throw const FormatException('Ready beacon must be an object');
    const keys = {
      'event',
      'status',
      'host',
      'port',
      'pid',
      'api_version',
      'app_version',
      'version',
    };
    if (value.length != keys.length || !value.keys.toSet().containsAll(keys)) {
      throw const FormatException('Ready beacon keys mismatch');
    }
    final port = value['port'];
    if (value['event'] != 'ready' ||
        value['status'] != 'ready' ||
        value['host'] != '127.0.0.1' ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        value['pid'] != expectedPid ||
        value['api_version'] != 'v1' ||
        value['app_version'] is! String ||
        value['app_version'] != value['version'] ||
        (expectedVersion != null && value['app_version'] != expectedVersion)) {
      throw const FormatException('Ready beacon validation failed');
    }
    return ReadyBeacon(
      host: '127.0.0.1',
      port: port,
      pid: expectedPid,
      apiVersion: 'v1',
      appVersion: value['app_version']! as String,
    );
  }
}
