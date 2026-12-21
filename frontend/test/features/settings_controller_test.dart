import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/glossary/application/glossary_controller.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

ProviderDto provider({
  String id = 'p1',
  String model = 'm1',
  String url = 'https://old.example',
  bool key = true,
}) => ProviderDto(
  name: 'Lab',
  adapterType: AdapterType.openai_compatible,
  baseUrl: url,
  models: [ModelProfile(modelId: model, contextWindow: 8192)],
  providerId: id,
  hasApiKey: key,
  headerNames: const [],
  createdAt: DateTime.utc(2026),
);

void main() {
  setUpAll(() {
    registerFallbackValue(
      const ProviderWrite(
        name: 'fallback',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example',
      ),
    );
    registerFallbackValue(const GlossaryWrite(name: 'fallback', terms: []));
    registerFallbackValue(const ProviderTestRequest('fallback'));
  });

  test('seven-slot route validation requires complete provider/model pairs and distinct fallback', () {
    final providers = [provider(), provider(id: 'p2', model: 'm2')];
    final routes = RoutesConfig(
      defaultRoute: const Route(providerId: 'p1', modelId: 'm1'),
      word: const Route(providerId: 'p1', modelId: 'm1'),
      text: const Route(providerId: 'p2', modelId: 'm2'),
      document: const Route(providerId: 'p2', modelId: 'm2'),
      vlm: const Route(providerId: 'p2', modelId: 'm2'),
      ocr: const Route(providerId: 'p2', modelId: 'm2'),
      quotaFallback: const Route(providerId: 'p2', modelId: 'm2'),
    );
    expect(
      () => SettingsController.validateRoutes(routes, providers),
      returnsNormally,
    );
    expect(
      () => SettingsController.validateRoutes(
        RoutesConfig(
          defaultRoute: const Route(providerId: 'p1', modelId: 'missing'),
        ),
        providers,
      ),
      throwsFormatException,
    );
    expect(
      () => SettingsController.validateRoutes(
        RoutesConfig(
          defaultRoute: const Route(providerId: 'p1', modelId: 'm1'),
          quotaFallback: const Route(providerId: 'p1', modelId: 'm1'),
        ),
        providers,
      ),
      throwsFormatException,
    );
  });

  test(
    'provider endpoint change automatically allows new or cleared API key and blocks silent retention',
    () async {
      final api = MockApiClient();
      final original = provider();
      final retainedWrite = ProviderWrite(
        name: original.name,
        adapterType: original.adapterType,
        baseUrl: 'https://new.example',
        models: original.models,
      );
      final container = testContainer(
        readySession(client: api, providers: [original]),
      );
      final controller = container.read(providersControllerProvider.notifier);
      await expectLater(
        controller.saveProvider(retainedWrite, original: original),
        throwsFormatException,
      );
      verifyNever(() => api.updateProvider(any(), any()));

      // Trailing slash and equivalent direct proxy are not treated as changes.
      final equivalentWrite = ProviderWrite(
        name: original.name,
        adapterType: original.adapterType,
        baseUrl: 'https://old.example/',
        proxy: const ProxyConfig(),
        models: original.models,
      );
      when(() => api.updateProvider(original.providerId, equivalentWrite))
          .thenAnswer((_) async => original);
      when(() => api.listProviders()).thenAnswer((_) async => [original]);
      await controller.saveProvider(equivalentWrite, original: original);
      verify(
        () => api.updateProvider(original.providerId, equivalentWrite),
      ).called(1);

      // Submitting a new API key on endpoint change overwrites automatically.
      final overwriteWrite = ProviderWrite(
        name: original.name,
        adapterType: original.adapterType,
        baseUrl: 'https://new.example',
        models: original.models,
        apiKey: 'sk-fresh-key',
      );
      when(() => api.updateProvider(original.providerId, overwriteWrite))
          .thenAnswer((_) async => original);
      await controller.saveProvider(overwriteWrite, original: original);
      verify(
        () => api.updateProvider(original.providerId, overwriteWrite),
      ).called(1);

      // Explicitly clearing API key on endpoint change also succeeds.
      final clearWrite = ProviderWrite(
        name: original.name,
        adapterType: original.adapterType,
        baseUrl: 'https://new.example',
        models: original.models,
        apiKey: null,
      );
      when(() => api.updateProvider(original.providerId, clearWrite))
          .thenAnswer((_) async => original);
      await controller.saveProvider(clearWrite, original: original);
      verify(
        () => api.updateProvider(original.providerId, clearWrite),
      ).called(1);
    },
  );

  test(
    'write-only API key semantics remain omission, null clear, and new value',
    () {
      const base = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example',
      );
      expect(base.toJson().containsKey('api_key'), isFalse);
      const clear = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example',
        apiKey: null,
        headers: <String, String>{},
      );
      expect(clear.toJson()['api_key'], isNull);
      expect(clear.toJson()['headers'], isEmpty);
      const replace = ProviderWrite(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example',
        apiKey: 'new',
        headers: {'X-Lab': 'secret'},
      );
      expect(replace.toJson()['api_key'], 'new');
      expect(replace.toJson()['headers'], {'X-Lab': 'secret'});
    },
  );

  test('glossary CRUD uses collection query update/delete methods', () async {
    final api = MockApiClient();
    final write = const GlossaryWrite(
      name: '物理',
      terms: [GlossaryTerm(source: 'spin', target: '自旋')],
    );
    final dto = GlossaryDto(
      name: write.name,
      terms: write.terms,
      glossaryId: 'g1',
      createdAt: DateTime.utc(2026),
    );
    when(() => api.createGlossary(write: any(named: 'write')))
        .thenAnswer((_) async => dto);
    when(() => api.updateGlossary('g1', write: write))
        .thenAnswer((_) async => dto);
    when(() => api.deleteGlossary('g1')).thenAnswer((_) async {});
    when(() => api.glossaries()).thenAnswer((_) async => [dto]);
    final container = testContainer(readySession(client: api));
    final controller = container.read(glossaryControllerProvider.notifier);
    await controller.create(write);
    await controller.update('g1', write);
    await controller.delete('g1');
    verify(() => api.createGlossary(write: any(named: 'write'))).called(1);
    verify(() => api.updateGlossary('g1', write: write)).called(1);
    verify(() => api.deleteGlossary('g1')).called(1);
  });

  test(
    'provider diagnostics and discovered models are isolated by provider id',
    () async {
      final api = MockApiClient();
      final p1 = provider(id: 'p1', model: 'm1');
      final p2 = provider(id: 'p2', model: 'm2');
      for (final item in [p1, p2]) {
        when(() => api.testProvider(item.providerId, any())).thenAnswer(
          (_) async => DiagnosticResponse(
            ok: true,
            modelId: item.models.single.modelId,
            latencyMs: item.providerId == 'p1' ? 101 : 202,
            ttftMs: 50,
            stream: true,
          ),
        );
        when(() => api.providerModels(item.providerId)).thenAnswer(
          (_) async => ModelsResponse(
            items: [
              ModelItem(
                modelId: item.models.single.modelId,
                origin: ModelOrigin.both,
              ),
            ],
            warnings: const [],
          ),
        );
      }
      final container = testContainer(
        readySession(client: api, providers: [p1, p2]),
      );
      final controller = container.read(providersControllerProvider.notifier);
      await controller.testProvider(p1, 'm1');
      await controller.testProvider(p2, 'm2');
      await controller.fetchModels(p1);
      await controller.fetchModels(p2);
      final state = container.read(providersControllerProvider);
      expect(state.diagnosticsByProvider['p1']?.latencyMs, 101);
      expect(state.diagnosticsByProvider['p2']?.latencyMs, 202);
      expect(state.modelsByProvider['p1']?.items.single.modelId, 'm1');
      expect(state.modelsByProvider['p2']?.items.single.modelId, 'm2');
    },
  );
}
