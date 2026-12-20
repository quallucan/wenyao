import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

ProviderDto _provider(String id, List<String> models, {bool enabled = true}) =>
    ProviderDto(
      name: id.toUpperCase(),
      adapterType: AdapterType.openai_compatible,
      baseUrl: 'https://$id.example',
      enabled: enabled,
      models: [
        for (final model in models)
          ModelProfile(modelId: model, contextWindow: 8192),
      ],
      providerId: id,
      hasApiKey: false,
      headerNames: const [],
      createdAt: DateTime.utc(2026),
    );

final class _PersistingSessionController extends TestSessionController {
  _PersistingSessionController(super.initial, this.store);
  final ClientBootstrapStore store;

  @override
  Future<void> saveClientPreferences() async {
    final current = await store.load();
    await store.save(
      current.copyWith(
        lastRoutes: state.lastRoutes,
        modelDisplayNames: state.modelDisplayNames,
      ),
    );
  }
}

void main() {
  test(
    'routeFor uses valid priority and automatically selects the first model',
    () async {
      final p1 = _provider('p1', ['m1']);
      final p2 = _provider('p2', ['m2', 'm3']);
      final disabled = _provider('disabled', ['off'], enabled: false);
      late final TestSessionController controller;
      final container = ProviderContainer(
        overrides: [
          sessionControllerProvider.overrideWith(
            () => controller = TestSessionController(
              SessionState(
                status: SessionStatus.ready,
                providers: [disabled, p1, p2],
                settings: const SettingsDto(
                  routes: RoutesConfig(
                    defaultRoute: Route(providerId: 'p1', modelId: 'm1'),
                    word: Route(providerId: 'p2', modelId: 'm2'),
                    text: Route(providerId: 'missing', modelId: 'old'),
                  ),
                ),
                lastRoutes: const {
                  TaskType.word: Route(providerId: 'p2', modelId: 'm3'),
                  TaskType.document: Route(
                    providerId: 'deleted',
                    modelId: 'old',
                  ),
                },
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sessionControllerProvider);

      expect(controller.routeFor(TaskType.word)?.modelId, 'm3');
      expect(controller.routeFor(TaskType.text)?.modelId, 'm1');
      expect(controller.routeFor(TaskType.document)?.modelId, 'm1');

      controller.setTemporaryRoute(
        TaskType.text,
        const Route(providerId: 'p2', modelId: 'm3'),
      );
      expect(controller.routeFor(TaskType.text)?.modelId, 'm3');
      expect(controller.state.lastRoutes[TaskType.text]?.modelId, 'm3');

      controller.applyProviders([p1]);
      expect(
        controller.routeExists(controller.state.lastRoutes[TaskType.text]),
        isFalse,
      );
      expect(controller.routeFor(TaskType.text)?.modelId, 'm1');
      expect(controller.routeFor(TaskType.document)?.modelId, 'm1');
      expect(controller.firstConfiguredRoute([disabled]), isNull);
    },
  );

  test('client.json remains backward compatible and round-trips routes and aliases', () async {
    final legacy = ClientBootstrap.fromJson(const {'mode': 'sidecar'});
    expect(legacy.lastRoutes, isEmpty);
    expect(legacy.modelDisplayNames, isEmpty);

    final temp = Directory.systemTemp.createTempSync('client-preferences-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final store = ClientBootstrapStore(File('${temp.path}/client.json'));
    const bootstrap = ClientBootstrap(
      lastRoutes: {
        TaskType.word: Route(providerId: 'p1', modelId: 'm1'),
        TaskType.document: Route(providerId: 'p2', modelId: 'm2'),
      },
      modelDisplayNames: {'p1::m1': '快速模型'},
    );
    await store.save(bootstrap);
    final loaded = await store.load();
    expect(
      loaded.lastRoutes[TaskType.word],
      bootstrap.lastRoutes[TaskType.word],
    );
    expect(loaded.lastRoutes[TaskType.document]?.modelId, 'm2');
    expect(loaded.modelDisplayNames['p1::m1'], '快速模型');
  });

  test('display aliases persist locally and fall back to model id', () async {
    final temp = Directory.systemTemp.createTempSync('model-aliases-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final store = ClientBootstrapStore(File('${temp.path}/client.json'));
    late final _PersistingSessionController controller;
    final container = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => controller = _PersistingSessionController(
            readySession(
              providers: [
                _provider('p1', ['m1', 'm2']),
              ],
            ),
            store,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(sessionControllerProvider);
    await controller.saveModelDisplayNames('p1', {'m1': '科研快速模型', 'm2': '  '});
    expect(controller.modelDisplayName('p1', 'm1'), '科研快速模型');
    expect(controller.modelDisplayName('p1', 'm2'), 'm2');
    expect((await store.load()).modelDisplayNames, {'p1::m1': '科研快速模型'});

    await controller.saveModelDisplayNames('p1', {'m2': '备用模型'});
    expect(controller.modelDisplayName('p1', 'm1'), 'm1');
    expect((await store.load()).modelDisplayNames['p1::m1'], isNull);
  });
}
