import 'dart:io';

import 'package:path/path.dart' as p;

final class PlatformPaths {
  const PlatformPaths({
    required this.configDirectory,
    required this.dataDirectory,
    required this.cacheDirectory,
    required this.logDirectory,
  });
  final String configDirectory;
  final String dataDirectory;
  final String cacheDirectory;
  final String logDirectory;
  String get clientBootstrapFile => p.join(configDirectory, 'client.json');

  factory PlatformPaths.fromEnvironment({
    Map<String, String>? environment,
    bool? isWindows,
    String? homeDirectory,
  }) {
    final env = environment ?? Platform.environment;
    final windows = isWindows ?? Platform.isWindows;
    final home =
        homeDirectory ??
        env['HOME'] ??
        env['USERPROFILE'] ??
        Directory.current.path;
    if (windows) {
      final roaming = env['APPDATA'] ?? p.join(home, 'AppData', 'Roaming');
      final local = env['LOCALAPPDATA'] ?? p.join(home, 'AppData', 'Local');
      final config = p.join(roaming, 'AITranslator');
      final cache = p.join(local, 'AITranslator');
      return PlatformPaths(
        configDirectory: config,
        dataDirectory: p.join(config, 'data'),
        cacheDirectory: p.join(cache, 'workspace'),
        logDirectory: p.join(cache, 'logs'),
      );
    }
    String xdg(String key, String fallback) {
      final value = env[key];
      return value != null && p.isAbsolute(value)
          ? value
          : p.join(home, fallback);
    }

    final config = p.join(xdg('XDG_CONFIG_HOME', '.config'), 'ai-translator');
    final data = p.join(
      xdg('XDG_DATA_HOME', p.join('.local', 'share')),
      'ai-translator',
    );
    final cache = p.join(xdg('XDG_CACHE_HOME', '.cache'), 'ai-translator');
    return PlatformPaths(
      configDirectory: config,
      dataDirectory: data,
      cacheDirectory: p.join(cache, 'workspace'),
      logDirectory: p.join(data, 'logs'),
    );
  }

  Future<void> ensureDirectories() async {
    for (final path in {
      configDirectory,
      dataDirectory,
      cacheDirectory,
      logDirectory,
    }) {
      await Directory(path).create(recursive: true);
    }
  }

  String workspace(String docId) {
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    ).hasMatch(docId)) {
      throw ArgumentError.value(docId, 'docId', 'Must be a lowercase UUIDv4');
    }
    return p.join(cacheDirectory, docId);
  }
}
