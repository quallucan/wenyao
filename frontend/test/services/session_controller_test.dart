import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/platform/secrets/client_secret_store.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:ai_translator/services/sidecar/sidecar_supervisor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

class MemorySecretStore implements ClientSecretStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String reference) async => values[reference];
  @override
  Future<void> write(String reference, String secret) async =>
      values[reference] = secret;
  @override
  Future<void> delete(String reference) async => values.remove(reference);
}

final class CrashProcess implements SidecarProcess {
  CrashProcess(this.pid, {bool emitReady = true}) {
    stdin = IOSink(input);
    input.stream.listen(inputBytes.addAll);
    if (emitReady) {
      stdoutController.add(
        utf8.encode(
          '${jsonEncode({'event': 'ready', 'status': 'ready', 'host': '127.0.0.1', 'port': 50000 + pid - 1000, 'pid': pid, 'api_version': 'v1', 'app_version': '1.0.0', 'version': '1.0.0'})}\n',
        ),
      );
    }
  }
  @override
  final int pid;
  final input = StreamController<List<int>>();
  final inputBytes = <int>[];
  final stdoutController = StreamController<List<int>>();
  final stderrController = StreamController<List<int>>();
  final exit = Completer<int>();
  @override
  late final IOSink stdin;
  @override
  Stream<List<int>> get stdout => stdoutController.stream;
  @override
  Stream<List<int>> get stderr => stderrController.stream;
  @override
  Future<int> get exitCode => exit.future;
}

final class CrashBackend implements SidecarProcessBackend {
  CrashBackend({this.successfulAttempt = 1});
  final int successfulAttempt;
  final processes = <CrashProcess>[];
  @override
  Future<SidecarProcess> start(
    String executable,
    List<String> arguments,
  ) async {
    final attempt = processes.length + 1;
    final process = CrashProcess(
      1000 + processes.length,
      emitReady: attempt >= successfulAttempt,
    );
    processes.add(process);
    return process;
  }

  @override
  Future<void> killTree(SidecarProcess process) async {
    final fake = process as CrashProcess;
    if (!fake.exit.isCompleted) fake.exit.complete(1);
  }
}

void main() {
  test('shutdown force-closes ApiClient before supervisor shutdown', () async {
    final temp = Directory.systemTemp.createTempSync('session-shutdown-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final events = <String>[];
    final api = MockApiClient();
    when(() => api.health()).thenAnswer((_) async => testHealth);
    when(() => api.systemInfo()).thenAnswer((_) async => testInfo);
    when(() => api.settings()).thenAnswer((_) async => const SettingsDto());
    when(() => api.listProviders()).thenAnswer((_) async => []);
    when(() => api.languageCatalog()).thenAnswer((_) async => testCatalog);
    when(() => api.listDocuments(limit: 100)).thenAnswer(
      (_) async => PageResponse(
        items: const [],
        total: 0,
        offset: 0,
        limit: 100,
        itemToJson: (v) => v.toJson(),
      ),
    );
    when(() => api.close()).thenAnswer((_) async {
      events.add('client.close');
    });
    final dependencies = SessionDependencies(
      bootstrapStore: ClientBootstrapStore(File('${temp.path}/client.json')),
      secretStore: MemorySecretStore(),
      supervisorFactory: (_, _) {
        final backend = CrashBackend();
        return SidecarSupervisor(
          backend: backend,
          executable: 'backend',
          autoRestart: false,
          healthCheck: (_, _) async => testHealth,
          shutdown: (_, _) async {
            events.add('supervisor.shutdown');
            backend.processes.last.exit.complete(0);
          },
        );
      },
      clientFactory: ({required context}) => api,
      sidecarBinaryResolver: () => const SidecarBinary('backend', []),
    );
    final container = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => SessionController(dependencies: dependencies),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.notifier).bootstrap();
    await container.read(sessionControllerProvider.notifier).shutdown();
    expect(events, ['client.close', 'supervisor.shutdown']);
  });

  test('remote degraded bootstrap preserves Markdown, disables PDF, and never spawns Sidecar', () async {
    final temp = Directory.systemTemp.createTempSync('session-test-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final store = ClientBootstrapStore(File('${temp.path}/client.json'));
    await store.save(
      const ClientBootstrap(
        mode: BackendModePreference.remote,
        remoteUrl: 'https://lab.example',
        credentialReference: 'remote:lab',
      ),
    );
    final secrets = MemorySecretStore()..values['remote:lab'] = 'bearer';
    final api = MockApiClient();
    when(() => api.health()).thenAnswer(
      (_) async => const Health(
        status: 'degraded',
        apiVersion: 'v1',
        appVersion: '1.0.0',
        db: 'ok',
        typstAvailable: false,
      ),
    );
    when(() => api.systemInfo()).thenAnswer(
      (_) async => const Info(
        mode: 'remote',
        platform: 'linux',
        arch: 'x64',
        detectors: ['llm_auto'],
        exportEngines: ['markdown'],
        formats: [DocumentFormat.markdown],
        maxUploadBytes: 1024,
      ),
    );
    when(() => api.settings()).thenAnswer((_) async => const SettingsDto());
    when(() => api.listProviders()).thenAnswer((_) async => []);
    when(() => api.languageCatalog()).thenAnswer((_) async => testCatalog);
    when(() => api.listDocuments(limit: 100)).thenAnswer(
      (_) async => PageResponse(
        items: const [],
        total: 0,
        offset: 0,
        limit: 100,
        itemToJson: (v) => v.toJson(),
      ),
    );
    when(() => api.close()).thenAnswer((_) async {});
    final dependencies = SessionDependencies(
      bootstrapStore: store,
      secretStore: secrets,
      supervisorFactory: (_, _) => throw StateError('remote must not spawn'),
      clientFactory: ({required context}) => api,
    );
    final container = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => SessionController(dependencies: dependencies),
        ),
        desktopIntegrationEnabledProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);
    await container.read(sessionControllerProvider.notifier).bootstrap();
    await Future<void>.delayed(Duration.zero);
    final session = container.read(sessionControllerProvider);
    expect(session.status, SessionStatus.degraded);
    expect(session.pdfEnabled, isFalse);
    expect(session.info?.exportEngines, contains('markdown'));
    expect(session.catalog, testCatalog);
    verifyInOrder([
      () => api.health(),
      () => api.systemInfo(),
      () => api.settings(),
      () => api.listProviders(),
    ]);
    verifyNever(() => api.shutdown());
  });

  test(
    'crash auto-restart swaps SessionController to the new port and token',
    () async {
      final temp = Directory.systemTemp.createTempSync('session-crash-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final backend = CrashBackend();
      final contexts = <RequestContext>[];
      final clients = <MockApiClient>[];
      final paused = DocumentSummary(
        docId: '00000000-0000-4000-8000-000000000003',
        fileName: 'a.txt',
        fileFormat: DocumentFormat.txt,
        status: JobState.paused,
        totalChunks: 1,
        completedChunks: 0,
        progressPercent: 0,
        targetLanguage: 'auto',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      ApiClient clientFactory({required RequestContext context}) {
        final api = MockApiClient();
        contexts.add(context);
        clients.add(api);
        when(() => api.health()).thenAnswer((_) async => testHealth);
        when(() => api.systemInfo()).thenAnswer((_) async => testInfo);
        when(() => api.settings()).thenAnswer((_) async => const SettingsDto());
        when(() => api.listProviders()).thenAnswer((_) async => []);
        when(() => api.languageCatalog()).thenAnswer((_) async => testCatalog);
        when(() => api.listDocuments(limit: 100)).thenAnswer(
          (_) async => PageResponse<DocumentSummary>(
            items: [paused],
            total: 1,
            offset: 0,
            limit: 100,
            itemToJson: (value) => value.toJson(),
          ),
        );
        when(() => api.close()).thenAnswer((_) async {});
        return api;
      }

      final dependencies = SessionDependencies(
        bootstrapStore: ClientBootstrapStore(File('${temp.path}/client.json')),
        secretStore: MemorySecretStore(),
        supervisorFactory: (_, _) => SidecarSupervisor(
          backend: backend,
          executable: 'backend',
          healthCheck: (_, _) async => testHealth,
          delay: (_) async {},
        ),
        clientFactory: clientFactory,
        sidecarBinaryResolver: () => const SidecarBinary('backend', []),
      );
      final container = ProviderContainer(
        overrides: [
          sessionControllerProvider.overrideWith(
            () => SessionController(dependencies: dependencies),
          ),
          desktopIntegrationEnabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.notifier).bootstrap();
      expect(contexts.single.baseUri.port, 50000);
      backend.processes.first.exit.complete(1);
      for (var i = 0; i < 200 && contexts.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(contexts.length, 2);
      for (
        var i = 0;
        i < 200 &&
            container.read(sessionControllerProvider).status !=
                SessionStatus.ready;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final session = container.read(sessionControllerProvider);
      expect(contexts[1].baseUri.port, 50001);
      expect(contexts[1].sessionToken, isNot(contexts[0].sessionToken));
      expect(session.client, same(clients[1]));
      expect(session.documents.single.status, JobState.paused);
      verify(() => clients[0].close()).called(1);
    },
  );

  test(
    'cold start recovers when the first Sidecar attempt times out',
    () async {
      final temp = Directory.systemTemp.createTempSync('session-cold-start-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final backend = CrashBackend(successfulAttempt: 2);
      final api = MockApiClient();
      when(() => api.health()).thenAnswer((_) async => testHealth);
      when(() => api.systemInfo()).thenAnswer((_) async => testInfo);
      when(() => api.settings()).thenAnswer((_) async => const SettingsDto());
      when(() => api.listProviders()).thenAnswer((_) async => []);
      when(() => api.languageCatalog()).thenAnswer((_) async => testCatalog);
      when(() => api.listDocuments(limit: 100)).thenAnswer(
        (_) async => PageResponse<DocumentSummary>(
          items: const [],
          total: 0,
          offset: 0,
          limit: 100,
          itemToJson: (value) => value.toJson(),
        ),
      );
      when(() => api.close()).thenAnswer((_) async {});
      final dependencies = SessionDependencies(
        bootstrapStore: ClientBootstrapStore(File('${temp.path}/client.json')),
        secretStore: MemorySecretStore(),
        supervisorFactory: (_, _) => SidecarSupervisor(
          backend: backend,
          executable: 'backend',
          startupTimeout: const Duration(milliseconds: 30),
          healthCheck: (_, _) async => testHealth,
          delay: (_) async {},
        ),
        clientFactory: ({required context}) => api,
        sidecarBinaryResolver: () => const SidecarBinary('backend', []),
      );
      final container = ProviderContainer(
        overrides: [
          sessionControllerProvider.overrideWith(
            () => SessionController(dependencies: dependencies),
          ),
          desktopIntegrationEnabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.notifier).bootstrap();
      await Future<void>.delayed(Duration.zero);
      expect(backend.processes, hasLength(2));
      expect(backend.processes.first.exit.isCompleted, isTrue);
      expect(
        container.read(sessionControllerProvider).status,
        SessionStatus.ready,
      );
    },
  );

  test('remote API base preserves root and reverse-proxy subpaths', () {
    expect(
      SessionController.remoteApiBase(Uri.parse('https://lab.example.com'))
          .toString(),
      'https://lab.example.com/api/v1/',
    );
    expect(
      SessionController.remoteApiBase(
        Uri.parse('https://lab.example.com/translator/'),
      ).toString(),
      'https://lab.example.com/translator/api/v1/',
    );
    expect(
      SessionController.remoteApiBase(
        Uri.parse('https://lab.example.com/translator/api/v1/'),
      ).toString(),
      'https://lab.example.com/translator/api/v1/',
    );
  });

  test(
    'sidecar resolver supports bundled path and dev environment override',
    () {
      final temp = Directory.systemTemp.createTempSync('sidecar-resolver-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final bundledName = Platform.isWindows
          ? 'ai-translator-backend.exe'
          : 'ai-translator-backend';
      final bundledFile = File(p.join(temp.path, 'backend', bundledName))
        ..createSync(recursive: true);
      final bundled = SidecarBinaryResolver.resolve(
        environment: const {},
        resolvedExecutable: '${temp.path}/ai_translator.exe',
      );
      expect(bundled.executable, bundledFile.path);
      final customFile = File('${temp.path}/python.exe')..createSync();
      final custom = SidecarBinaryResolver.resolve(
        environment: {
          'AI_TRANSLATOR_BACKEND_EXE': customFile.path,
          'AI_TRANSLATOR_BACKEND_ARGS':
              '-m uvicorn app.main:app --mode sidecar',
        },
      );
      expect(custom.executable, customFile.path);
      expect(custom.arguments, [
        '-m',
        'uvicorn',
        'app.main:app',
        '--mode',
        'sidecar',
      ]);
    },
  );

  test('macOS sidecar resolver prefers the app bundle Resources directory', () {
    final temp = Directory.systemTemp.createTempSync('sidecar-macos-bundle-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final contents = p.join(temp.path, 'Wenyao.app', 'Contents');
    final appExecutable = p.join(contents, 'MacOS', 'Wenyao');
    final bundled = File(
      p.join(contents, 'Resources', 'backend', 'ai-translator-backend'),
    )..createSync(recursive: true);
    final resolved = SidecarBinaryResolver.resolve(
      environment: const {},
      resolvedExecutable: appExecutable,
      isMacOS: true,
    );
    expect(resolved.executable, bundled.path);
  });

  test('macOS sidecar resolver falls back beside the app executable', () {
    final temp = Directory.systemTemp.createTempSync('sidecar-macos-dev-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final contents = p.join(temp.path, 'Wenyao.app', 'Contents');
    final appExecutable = p.join(contents, 'MacOS', 'Wenyao');
    final fallback = File(
      p.join(contents, 'MacOS', 'backend', 'ai-translator-backend'),
    )..createSync(recursive: true);
    final resolved = SidecarBinaryResolver.resolve(
      environment: const {},
      resolvedExecutable: appExecutable,
      isWindows: false,
      isMacOS: true,
    );
    expect(resolved.executable, fallback.path);
  });

  test('macOS missing-sidecar diagnostic names the bundle Resources path', () {
    final temp = Directory.systemTemp.createTempSync('sidecar-macos-missing-');
    addTearDown(() => temp.deleteSync(recursive: true));
    expect(
      () => SidecarBinaryResolver.resolve(
        environment: const {},
        resolvedExecutable: p.join(
          temp.path,
          'Wenyao.app',
          'Contents',
          'MacOS',
          'Wenyao',
        ),
        isMacOS: true,
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('Contents/Resources/backend'),
        ),
      ),
    );
  });

  test(
    'sidecar resolver fails fast with a Chinese missing-binary diagnostic',
    () {
      final temp = Directory.systemTemp.createTempSync('sidecar-missing-');
      addTearDown(() => temp.deleteSync(recursive: true));
      expect(
        () => SidecarBinaryResolver.resolve(
          environment: const {},
          resolvedExecutable: '${temp.path}/ai_translator.exe',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            allOf(contains('未找到本地 Sidecar 后端'), contains('backend')),
          ),
        ),
      );
    },
  );
}
