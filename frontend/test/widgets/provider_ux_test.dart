import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/settings/presentation/provider_panels.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

ProviderDto _savedProvider(ProviderWrite write, String id) => ProviderDto(
  name: write.name,
  adapterType: write.adapterType,
  baseUrl: write.baseUrl,
  isLocal: write.isLocal,
  enabled: write.enabled,
  proxy: write.proxy,
  models: write.models,
  providerId: id,
  hasApiKey: write.apiKeyValue?.isNotEmpty ?? false,
  headerNames: write.headersValue?.keys.toList() ?? const [],
  createdAt: DateTime.utc(2026),
);

Future<void> _openCustomProvider(WidgetTester tester) async {
  await tester.tap(find.text('新增 Provider'));
  await tester.pumpAndSettle();
  expect(find.text('选择模型提供商'), findsOneWidget);
  await tester.dragUntilVisible(
    find.text('自定义提供商'),
    find.byType(ListView).last,
    const Offset(0, -300),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('自定义提供商'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      const ProviderWrite(
        name: 'fallback',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example.com/v1',
      ),
    );
  });

  test('adapter labels are friendly without changing wire values', () {
    expect(adapterDisplayLabel(AdapterType.openai_compatible), 'OpenAI兼容');
    expect(adapterDisplayLabel(AdapterType.anthropic), 'Anthropic');
    expect(adapterDisplayLabel(AdapterType.gemini), 'Google Gemini');
    expect(adapterDisplayLabel(AdapterType.mistral_ocr), 'Mistral OCR（专用）');
    expect(adapterDisplayLabel(AdapterType.mineru_ocr), 'MinerU 本地 OCR（专用）');
    expect(AdapterType.openai_compatible.name, 'openai_compatible');
  });

  test('ModelItem roundtrips optional provider-reported limits', () {
    const item = ModelItem(
      modelId: 'reported',
      origin: ModelOrigin.both,
      contextWindow: 128000,
      maxTokens: 16384,
    );
    final decoded = ModelItem.fromJson(item.toJson());
    expect(decoded.modelId, 'reported');
    expect(decoded.origin, ModelOrigin.both);
    expect(decoded.contextWindow, 128000);
    expect(decoded.maxTokens, 16384);
    expect(item.copyWith(maxTokens: null).maxTokens, isNull);
    expect(item.copyWith(contextWindow: 65536).contextWindow, 65536);

    final withoutLimits = ModelItem.fromJson(const {
      'model_id': 'manual',
      'origin': 'remote',
    });
    expect(withoutLimits.contextWindow, isNull);
    expect(withoutLimits.maxTokens, isNull);
    expect(withoutLimits.toJson(), {
      'model_id': 'manual',
      'origin': 'remote',
    });
  });

  testWidgets(
    'custom provider has official hints and structured model/header editors',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        testPage(
          const ProvidersPanel(),
          session: readySession(client: MockApiClient()),
        ),
      );
      await _openCustomProvider(tester);

      expect(find.text('OpenAI兼容'), findsOneWidget);
      expect(find.text('本地模型'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('先保存'), findsNothing);
      var fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(fields.at(1)).controller!.text, isEmpty);
      expect(
        tester.widget<TextField>(fields.at(1)).decoration!.hintText,
        'https://api.openai.com/v1',
      );
      await tester.tap(find.text('本地模型'));
      await tester.pump();
      expect(
        tester.widget<TextField>(fields.at(1)).decoration!.hintText,
        'http://127.0.0.1:11434/v1',
      );

      await tester.ensureVisible(find.text('添加模型'));
      await tester.tap(find.text('添加模型'));
      await tester.pumpAndSettle();
      fields = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(TextField),
      );
      expect(fields, findsNWidgets(4));
      expect(find.text('调用模型 ID'), findsOneWidget);
      expect(find.text('显示模型名'), findsOneWidget);
      expect(find.text('上下文窗口'), findsOneWidget);
      expect(find.text('最大输出 Token'), findsOneWidget);
      expect(find.text('提供商未返回上下文长度，请按需自行调整'), findsOneWidget);
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, '256000');
      expect(tester.widget<TextField>(fields.at(3)).controller!.text, '16384');
      await tester.enterText(fields.at(0), 'gpt-4o-mini');
      await tester.enterText(fields.at(1), '快速科研模型');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('快速科研模型'), findsOneWidget);
      expect(find.text('gpt-4o-mini'), findsNothing);

      await tester.ensureVisible(find.text('自定义请求头（可选） · 未设置'));
      await tester.tap(find.text('自定义请求头（可选） · 未设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加请求头'));
      await tester.pump();
      fields = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'X-Research');
      await tester.enterText(fields.at(1), 'secret');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('自定义请求头（可选） · 待提交 1 项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preset picker opens OpenAI with its official URL', (
    tester,
  ) async {
    await tester.pumpWidget(
      testPage(
        const ProvidersPanel(),
        session: readySession(client: MockApiClient()),
      ),
    );
    await tester.tap(find.text('新增 Provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, 'OpenAI');
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      'https://api.openai.com/v1',
    );
  });

  testWidgets('OCR preset pre-fills official adapter, URL, and named models', (
    tester,
  ) async {
    await tester.pumpWidget(
      testPage(
        const ProvidersPanel(),
        session: readySession(client: MockApiClient()),
      ),
    );
    await tester.tap(find.text('新增 Provider'));
    await tester.pumpAndSettle();
    expect(find.text('通用与视觉大模型提供商'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('Mistral OCR（官方专用文档 OCR）'),
      find.byType(ListView).last,
      const Offset(0, -300),
    );
    await tester.tap(find.text('Mistral OCR（官方专用文档 OCR）'));
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      'https://api.mistral.ai/v1',
    );
    expect(
      tester.widget<TextField>(fields.at(1)).decoration!.hintText,
      'https://api.mistral.ai/v1',
    );
    expect(find.text('Mistral OCR（专用）'), findsOneWidget);
    expect(find.text('Mistral OCR Latest'), findsOneWidget);
  });

  testWidgets('pure OCR routes are exclusive to OCR and prioritized there', (
    tester,
  ) async {
    ProviderDto routeProvider(String id, AdapterType adapter, String modelId) =>
        _savedProvider(
          ProviderWrite(
            name: id,
            adapterType: adapter,
            baseUrl: 'https://$id.example/v1',
            models: [ModelProfile(modelId: modelId, contextWindow: 128000)],
          ),
          id,
        );
    final providers = [
      routeProvider('text', AdapterType.openai_compatible, 'gpt-4o-mini'),
      routeProvider(
        'vision',
        AdapterType.openai_compatible,
        'qwen-vl-ocr-latest',
      ),
      routeProvider('pure-ocr', AdapterType.mistral_ocr, 'mistral-ocr-latest'),
    ];
    await tester.pumpWidget(
      testPage(
        const SingleChildScrollView(child: ScenarioRoutesPanel()),
        session: readySession(providers: providers),
      ),
    );
    List<Route?> values(String slot) => tester
        .widget<DropdownButton<Route?>>(find.byKey(Key('route-$slot')))
        .items!
        .map((item) => item.value)
        .toList();
    for (final slot in ['default', 'word', 'text', 'document', 'vlm']) {
      expect(
        values(slot).any((route) => route?.providerId == 'pure-ocr'),
        isFalse,
        reason: slot,
      );
    }
    final ocrValues = values('ocr');
    expect(ocrValues[1]?.providerId, 'pure-ocr');
    expect(ocrValues[2]?.providerId, 'vision');
    expect(ocrValues.any((route) => route?.providerId == 'text'), isTrue);
    expect(find.text('PDF 视觉解析默认模型（VLM）'), findsOneWidget);
    expect(find.text('PDF 专用 OCR 默认模型'), findsOneWidget);
  });

  testWidgets(
    'official model fetch saves a new provider once then updates it',
    (tester) async {
      final api = MockApiClient();
      ProviderDto? saved;
      when(() => api.createProvider(any())).thenAnswer((invocation) async {
        saved = _savedProvider(
          invocation.positionalArguments.single as ProviderWrite,
          'p1',
        );
        return saved!;
      });
      when(() => api.updateProvider('p1', any()))
          .thenAnswer((invocation) async {
            saved = _savedProvider(
              invocation.positionalArguments.last as ProviderWrite,
              'p1',
            );
            return saved!;
          });
      when(() => api.listProviders())
          .thenAnswer((_) async => [if (saved != null) saved!]);
      when(() => api.providerModels('p1')).thenAnswer(
        (_) async => const ModelsResponse(
          items: [
            ModelItem(modelId: 'official-a', origin: ModelOrigin.remote),
            ModelItem(modelId: 'official-b', origin: ModelOrigin.remote),
          ],
          warnings: [],
        ),
      );
      await tester.pumpWidget(
        testPage(const ProvidersPanel(), session: readySession(client: api)),
      );
      await tester.tap(find.text('新增 Provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('获取官方模型列表'));
      await tester.tap(find.text('获取官方模型列表'));
      for (var attempt = 0; attempt < 20; attempt++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('选择官方模型').evaluate().isNotEmpty) break;
      }

      expect(find.text('选择官方模型'), findsOneWidget);
      expect(
        find.text('提供商未返回上下文长度（可手动调整）'),
        findsNWidgets(2),
      );
      await tester.tap(find.text('official-a'));
      await tester.pump();
      await tester.tap(find.text('添加已选（1）'));
      await tester.pumpAndSettle();
      expect(find.text('official-a'), findsOneWidget);
      expect(
        find.textContaining('提供商未返回以下模型的上下文长度'),
        findsOneWidget,
      );
      expect(find.text('上下文 256,000 · 最大输出 16,384'), findsOneWidget);
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      verify(() => api.createProvider(any())).called(1);
      verify(() => api.updateProvider('p1', any())).called(1);
      expect(saved!.models.map((model) => model.modelId), ['official-a']);
      expect(saved!.models.single.contextWindow, 256000);
      expect(saved!.models.single.maxTokens, 16384);
      expect(find.byType(ProviderEditDialog), findsNothing);
    },
  );

  testWidgets('reported limits synchronize existing and newly added models', (
    tester,
  ) async {
    final api = MockApiClient();
    final original = _savedProvider(
      const ProviderWrite(
        name: 'Existing',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example.com/v1',
        models: [
          ModelProfile(
            modelId: 'official-a',
            contextWindow: 64000,
            maxTokens: 12000,
          ),
        ],
      ),
      'p1',
    );
    ProviderDto saved = original;
    when(() => api.updateProvider('p1', any())).thenAnswer((invocation) async {
      saved = _savedProvider(
        invocation.positionalArguments.last as ProviderWrite,
        'p1',
      );
      return saved;
    });
    when(() => api.listProviders()).thenAnswer((_) async => [saved]);
    when(() => api.providerModels('p1')).thenAnswer(
      (_) async => const ModelsResponse(
        items: [
          ModelItem(
            modelId: 'official-a',
            origin: ModelOrigin.both,
            contextWindow: 8192,
          ),
          ModelItem(
            modelId: 'official-b',
            origin: ModelOrigin.remote,
            contextWindow: 131072,
            maxTokens: 8192,
          ),
          ModelItem(
            modelId: 'official-c',
            origin: ModelOrigin.remote,
            contextWindow: 65536,
          ),
        ],
        warnings: [],
      ),
    );
    await tester.pumpWidget(
      testPage(
        const ProvidersPanel(),
        session: readySession(client: api, providers: [original]),
      ),
    );
    await tester.tap(find.text('Existing · OpenAI兼容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('获取官方模型列表'));
    await tester.tap(find.text('获取官方模型列表'));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('选择官方模型').evaluate().isNotEmpty) break;
    }

    expect(find.text('上下文 8,192 tokens（自动设置）'), findsOneWidget);
    expect(find.text('上下文 131,072 tokens（自动设置）'), findsOneWidget);
    await tester.tap(find.text('official-b'));
    await tester.pump();
    await tester.tap(find.text('official-c'));
    await tester.pump();
    await tester.tap(find.text('添加已选（2）'));
    await tester.pumpAndSettle();

    expect(find.text('上下文 8,192 · 最大输出 8,191'), findsOneWidget);
    expect(find.text('上下文 131,072 · 最大输出 8,192'), findsOneWidget);
    expect(find.text('上下文 65,536 · 最大输出 16,384'), findsOneWidget);
    final editButtons = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('编辑'),
    );
    await tester.ensureVisible(editButtons.first);
    await tester.tap(editButtons.first);
    await tester.pumpAndSettle();
    expect(
      find.text('提供商返回上下文：8,192 tokens（已自动同步，仍可按需调整）'),
      findsOneWidget,
    );
    final fields = find.descendant(
      of: find.byType(AlertDialog).last,
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, '8192');
    expect(tester.widget<TextField>(fields.at(3)).controller!.text, '8191');
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    verify(() => api.updateProvider('p1', any())).called(1);
    expect(saved.models.map((model) => model.modelId), [
      'official-a',
      'official-b',
      'official-c',
    ]);
    expect(saved.models[0].contextWindow, 8192);
    expect(saved.models[0].maxTokens, 8191);
    expect(saved.models[1].contextWindow, 131072);
    expect(saved.models[1].maxTokens, 8192);
    expect(saved.models[2].contextWindow, 65536);
    expect(saved.models[2].maxTokens, 16384);
  });

  testWidgets(
    'saved API key stays hidden, overwrites automatically on new input, and requires no reauth checkbox',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = MockApiClient();
      final original = ProviderDto(
        name: 'DeepSeek',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://api.deepseek.com/v1',
        models: const [
          ModelProfile(modelId: 'deepseek-chat', contextWindow: 128000),
        ],
        providerId: 'p-key',
        hasApiKey: true,
        keyLast4: '9876',
        headerNames: const [],
        createdAt: DateTime.utc(2026),
      );
      ProviderWrite? submitted;
      when(() => api.updateProvider('p-key', any())).thenAnswer((inv) async {
        submitted = inv.positionalArguments.last as ProviderWrite;
        return _savedProvider(submitted!, 'p-key');
      });
      when(() => api.listProviders()).thenAnswer((_) async => [original]);

      await tester.pumpWidget(
        testPage(
          const ProvidersPanel(),
          session: readySession(client: api, providers: [original]),
        ),
      );
      await tester.tap(find.text('DeepSeek · OpenAI兼容'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();

      // Never shows old reauthorization checkbox or saved key plaintext.
      expect(find.textContaining('全部秘密'), findsNothing);
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      final baseUrlField = tester.widget<TextField>(fields.at(1));
      final apiKeyField = tester.widget<TextField>(fields.at(2));
      expect(apiKeyField.controller!.text, isEmpty);
      expect(
        apiKeyField.decoration!.hintText,
        '已保存（尾号 ****9876），留空保持不变，输入新 Key 自动覆盖',
      );
      expect(find.byKey(const Key('provider-connection-secret-hint')), findsNothing);

      // Changing Base URL with empty API key shows friendly warning and blocks save.
      await tester.enterText(fields.at(1), 'https://new.deepseek.example/v1');
      await tester.pump();
      expect(
        find.byKey(const Key('provider-connection-secret-hint')),
        findsOneWidget,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bad state'), findsNothing);
      expect(find.textContaining('请重新输入新的 API Key'), findsOneWidget);
      verifyNever(() => api.updateProvider(any(), any()));

      // Entering a new API key clears the warning and automatically overwrites on save.
      expect(baseUrlField.controller!.text, 'https://new.deepseek.example/v1');
      await tester.enterText(fields.at(2), 'sk-brand-new-secret');
      await tester.pump();
      expect(
        find.byKey(const Key('provider-connection-secret-hint')),
        findsNothing,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      verify(() => api.updateProvider('p-key', any())).called(1);
      expect(submitted?.baseUrl, 'https://new.deepseek.example/v1');
      expect(submitted?.apiKeyValue, 'sk-brand-new-secret');
      expect(find.byType(ProviderEditDialog), findsNothing);
    },
  );
}
