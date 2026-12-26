import 'dart:io';

import 'package:ai_translator/platform/paths/platform_paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('platform-paths-test-');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Map<String, String> windowsEnvironment() => {
    'APPDATA': p.join(temp.path, 'Roaming'),
    'LOCALAPPDATA': p.join(temp.path, 'Local'),
    'USERPROFILE': temp.path,
  };

  test('portable.flag places client, cache, and logs under data', () {
    File(p.join(temp.path, 'portable.flag')).writeAsStringSync('');
    final paths = PlatformPaths.fromEnvironment(
      environment: windowsEnvironment(),
      isWindows: true,
      resolvedExecutable: p.join(temp.path, 'ai_translator.exe'),
    );
    final data = p.join(temp.path, 'data');
    expect(paths.clientBootstrapFile, p.join(data, 'client.json'));
    expect(paths.configDirectory, data);
    expect(paths.dataDirectory, data);
    expect(paths.cacheDirectory, p.join(data, 'cache'));
    expect(paths.logDirectory, p.join(data, 'logs'));
    expect(Directory(data).existsSync(), isTrue);
  });

  test('AI_TRANSLATOR_PORTABLE_DIR enables portable mode without a flag', () {
    final root = p.join(temp.path, 'portable-environment');
    final paths = PlatformPaths.fromEnvironment(
      environment: {
        ...windowsEnvironment(),
        'AI_TRANSLATOR_PORTABLE_DIR': root,
      },
      isWindows: true,
      resolvedExecutable: p.join(temp.path, 'ai_translator.exe'),
    );
    expect(paths.clientBootstrapFile, p.join(root, 'data', 'client.json'));
    expect(paths.cacheDirectory, p.join(root, 'data', 'cache'));
    expect(paths.logDirectory, p.join(root, 'data', 'logs'));
  });

  test('missing portable.flag preserves Windows APPDATA paths', () {
    final env = windowsEnvironment();
    final paths = PlatformPaths.fromEnvironment(
      environment: env,
      isWindows: true,
      resolvedExecutable: p.join(temp.path, 'ai_translator.exe'),
    );
    final config = p.join(env['APPDATA']!, 'AITranslator');
    final cache = p.join(env['LOCALAPPDATA']!, 'AITranslator');
    expect(paths.clientBootstrapFile, p.join(config, 'client.json'));
    expect(paths.dataDirectory, p.join(config, 'data'));
    expect(paths.cacheDirectory, p.join(cache, 'workspace'));
    expect(paths.logDirectory, p.join(cache, 'logs'));
  });

  test('an unusable portable root falls back to standard paths', () {
    final root = File(p.join(temp.path, 'not-a-directory'))
      ..writeAsStringSync('file');
    final env = windowsEnvironment();
    final paths = PlatformPaths.fromEnvironment(
      environment: {...env, 'AI_TRANSLATOR_PORTABLE_DIR': root.path},
      isWindows: true,
      resolvedExecutable: p.join(temp.path, 'ai_translator.exe'),
    );
    expect(
      paths.clientBootstrapFile,
      p.join(env['APPDATA']!, 'AITranslator', 'client.json'),
    );
  });

  test('standard macOS paths match the backend Library layout', () {
    final paths = PlatformPaths.fromEnvironment(
      environment: const {},
      isMacOS: true,
      homeDirectory: '/Users/alice',
      resolvedExecutable: p.join(
        temp.path,
        'Wenyao.app',
        'Contents',
        'MacOS',
        'Wenyao',
      ),
    );
    final library = p.join('/Users/alice', 'Library');
    final config = p.join(library, 'Application Support', 'AITranslator');
    expect(paths.configDirectory, config);
    expect(paths.dataDirectory, p.join(config, 'data'));
    expect(paths.clientBootstrapFile, p.join(config, 'client.json'));
    expect(
      paths.cacheDirectory,
      p.join(library, 'Caches', 'AITranslator', 'workspace'),
    );
    expect(paths.logDirectory, p.join(library, 'Logs', 'AITranslator'));
  });

  test('standard Linux XDG paths remain unchanged', () {
    final home = p.join(temp.path, 'home');
    final config = p.join(temp.path, 'config');
    final data = p.join(temp.path, 'data-home');
    final cache = p.join(temp.path, 'cache-home');
    final paths = PlatformPaths.fromEnvironment(
      environment: {
        'XDG_CONFIG_HOME': config,
        'XDG_DATA_HOME': data,
        'XDG_CACHE_HOME': cache,
      },
      isWindows: false,
      isMacOS: false,
      homeDirectory: home,
      resolvedExecutable: p.join(temp.path, 'ai_translator'),
    );
    expect(paths.configDirectory, p.join(config, 'ai-translator'));
    expect(paths.dataDirectory, p.join(data, 'ai-translator'));
    expect(paths.cacheDirectory, p.join(cache, 'ai-translator', 'workspace'));
    expect(paths.logDirectory, p.join(data, 'ai-translator', 'logs'));
  });
}
