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
    bool? isMacOS,
    String? homeDirectory,
    String? resolvedExecutable,
  }) {
    final env = environment ?? Platform.environment;
    final windows = isWindows ?? (isMacOS == true ? false : Platform.isWindows);
    final macos = !windows && (isMacOS ?? Platform.isMacOS);
    final home =
        homeDirectory ??
        env['HOME'] ??
        env['USERPROFILE'] ??
        Directory.current.path;
    final portableRoot = _portableRoot(env, resolvedExecutable);
    if (portableRoot != null) {
      final portableData = p.join(portableRoot, 'data');
      if (_isWritableDirectory(portableData)) {
        return PlatformPaths(
          configDirectory: portableData,
          dataDirectory: portableData,
          cacheDirectory: p.join(portableData, 'cache'),
          logDirectory: p.join(portableData, 'logs'),
        );
      }
    }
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
    if (macos) {
      final library = p.join(home, 'Library');
      final config = p.join(library, 'Application Support', 'AITranslator');
      return PlatformPaths(
        configDirectory: config,
        dataDirectory: p.join(config, 'data'),
        cacheDirectory: p.join(library, 'Caches', 'AITranslator', 'workspace'),
        logDirectory: p.join(library, 'Logs', 'AITranslator'),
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

  static String? _portableRoot(
    Map<String, String> environment,
    String? resolvedExecutable,
  ) {
    final override = environment['AI_TRANSLATOR_PORTABLE_DIR']?.trim();
    if (override != null && override.isNotEmpty) {
      return p.normalize(p.absolute(override));
    }
    final executable = File(resolvedExecutable ?? Platform.resolvedExecutable);
    final root = executable.parent.path;
    return File(p.join(root, 'portable.flag')).existsSync()
        ? p.normalize(p.absolute(root))
        : null;
  }

  static bool _isWritableDirectory(String path) {
    File? probe;
    try {
      Directory(path).createSync(recursive: true);
      probe = File(
        p.join(
          path,
          '.write-test-$pid-${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      probe.writeAsBytesSync(const [], flush: true);
      return true;
    } on Object {
      return false;
    } finally {
      try {
        probe?.deleteSync();
      } on Object {
        // A stale probe is harmless; startup still uses the verified paths.
      }
    }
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
