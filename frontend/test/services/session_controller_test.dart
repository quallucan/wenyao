import 'dart:io';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/platform/secrets/client_secret_store.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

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

void main() {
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

  test('sidecar resolver supports bundled relative path and dev environment override', () {
    final bundled = SidecarBinaryResolver.resolve(
      environment: const {},
      resolvedExecutable: r'C:\AI Translator\ai_translator.exe',
    );
    expect(bundled.executable, contains('backend'));
    final custom = SidecarBinaryResolver.resolve(
      environment: const {
        'AI_TRANSLATOR_BACKEND_EXE': r'C:\venv\Scripts\python.exe',
        'AI_TRANSLATOR_BACKEND_ARGS': '-m uvicorn app.main:app --mode sidecar',
      },
    );
    expect(custom.executable, endsWith('python.exe'));
    expect(custom.arguments, [
      '-m',
      'uvicorn',
      'app.main:app',
      '--mode',
      'sidecar',
    ]);
  });
}
