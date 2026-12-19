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
  });

  test('five-slot route validation requires complete provider/model pairs and distinct fallback', () {
    final providers = [provider(), provider(id: 'p2', model: 'm2')];
    final routes = RoutesConfig(
      defaultRoute: const Route(providerId: 'p1', modelId: 'm1'),
      word: const Route(providerId: 'p1', modelId: 'm1'),
      text: const Route(providerId: 'p2', modelId: 'm2'),
      document: const Route(providerId: 'p2', modelId: 'm2'),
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
    'provider endpoint change requires reauthorization before update',
    () async {
      final api = MockApiClient();
      final original = provider();
      final write = ProviderWrite(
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
        controller.saveProvider(write, original: original),
        throwsStateError,
      );
      verifyNever(() => api.updateProvider(any(), any()));

      when(() => api.updateProvider(original.providerId, write))
          .thenAnswer((_) async => original);
      when(() => api.listProviders()).thenAnswer((_) async => [original]);
      await controller.saveProvider(
        write,
        original: original,
        reauthorized: true,
      );
      verify(() => api.updateProvider(original.providerId, write)).called(1);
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
    when(() => api.updateGlossary('g1', write)).thenAnswer((_) async => dto);
    when(() => api.deleteGlossary('g1')).thenAnswer((_) async {});
    when(() => api.glossaries()).thenAnswer((_) async => [dto]);
    final container = testContainer(readySession(client: api));
    final controller = container.read(glossaryControllerProvider.notifier);
    await controller.create(write);
    await controller.update('g1', write);
    await controller.delete('g1');
    verify(() => api.createGlossary(write: any(named: 'write'))).called(1);
    verify(() => api.updateGlossary('g1', write)).called(1);
    verify(() => api.deleteGlossary('g1')).called(1);
  });
}
