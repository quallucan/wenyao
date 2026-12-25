import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/core/theme/color_tokens.dart';
import 'package:ai_translator/features/settings/presentation/provider_panels.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

final class _LocalRuntimeAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<dynamic>? cancelFuture,
  ) async {
    requests.add(options);
    final payload = switch (options.path) {
      '/local-runtime/inspect-gguf' => _ggufPayload,
      '/local-runtime/scan-directory' => _directoryPayload(),
      _ => _runtimePayload(),
    };
    return ResponseBody.fromBytes(
      utf8.encode(jsonEncode(payload)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        'x-request-id': [options.headers['X-Request-Id']! as String],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _engine = LocalEngineConfig(
  modelPath: '/models/qwen3.5-7b.gguf',
  deviceMode: LocalDeviceMode.gpu,
  deviceId: 'cuda:0',
  nGpuLayers: 28,
  ctxSize: 16384,
  idleUnloadMinutes: 30,
);

Map<String, Object?> _runtimePayload({bool loaded = false}) => {
  'runtime_available': true,
  'runtime_variant': 'cuda',
  'llama_version': 'b7000',
  'cpu_physical_cores': 8,
  'cpu_logical_cores': 16,
  'total_ram_mb': 32768,
  'available_ram_mb': 16384,
  'devices': const [
    {
      'device_id': 'cuda:0',
      'backend': 'CUDA',
      'name': 'Test Discrete GPU',
      'total_vram_mb': 16384,
      'free_vram_mb': 12288,
      'is_discrete': true,
    },
  ],
  'recommended_device_id': 'cuda:0',
  'status': loaded ? 'ready' : 'idle',
  'loaded_provider_id': loaded ? 'p-local' : null,
  'loaded_model_id': loaded ? 'qwen3.5-7b' : null,
  'loaded_model_name': loaded ? 'Qwen3.5 7B' : null,
  'active_device': loaded ? 'cuda:0' : null,
  'active_backend': loaded ? 'CUDA' : null,
  'active_ctx_size': loaded ? 16384 : null,
  'pid': loaded ? 1234 : null,
  'error_message': null,
};

const _ggufPayload = <String, Object?>{
  'file_name': 'qwen3.5-7b.gguf',
  'file_path': '/models/qwen3.5-7b.gguf',
  'file_size_bytes': 8589934592,
  'gguf_version': 3,
  'architecture': 'qwen3',
  'model_name': 'Qwen3.5 7B',
  'size_label': '7B',
  'quantization': 'F16',
  'block_count': 32,
  'training_context_length': 32768,
  'has_chat_template': true,
  'supports_thinking': true,
  'estimated_vram_mb': 10240,
  'recommended_ctx_size': 16384,
  'recommended_device_mode': 'gpu',
  'recommended_gpu_layers': 28,
};

Map<String, Object?> _directoryPayload({
  bool empty = false,
  List<String> skippedFiles = const [],
}) => {
  'directory_path': r'C:\Models\llama',
  'items': empty
      ? const <Object?>[]
      : const <Object?>[
          {
            'model_id': 'MiniCPM5-2B-F16',
            'relative_path': 'MiniCPM5-2B-F16.gguf',
            'file_name': 'MiniCPM5-2B-F16.gguf',
            'file_path': r'C:\Models\llama\MiniCPM5-2B-F16.gguf',
            'file_size_bytes': 5039006688,
            'gguf_version': 3,
            'architecture': 'llama',
            'model_name': 'MiniCPM5 2.6B',
            'size_label': null,
            'quantization': 'F16',
            'block_count': 42,
            'training_context_length': 131072,
            'has_chat_template': true,
            'supports_thinking': true,
            'estimated_vram_mb': 5230,
            'recommended_ctx_size': 8192,
            'recommended_device_mode': 'gpu',
            'recommended_gpu_layers': -1,
          },
          {
            'model_id': 'Qwen3-8B-Q4_K_M',
            'relative_path': 'Qwen3-8B-Q4_K_M.gguf',
            'file_name': 'Qwen3-8B-Q4_K_M.gguf',
            'file_path': r'C:\Models\llama\Qwen3-8B-Q4_K_M.gguf',
            'file_size_bytes': 5368709120,
            'gguf_version': 3,
            'architecture': 'qwen3',
            'model_name': 'Qwen3 8B',
            'size_label': '8B',
            'quantization': 'Q4_K_M',
            'block_count': 36,
            'training_context_length': 32768,
            'has_chat_template': true,
            'supports_thinking': false,
            'estimated_vram_mb': 6144,
            'recommended_ctx_size': 16384,
            'recommended_device_mode': 'gpu',
            'recommended_gpu_layers': 24,
          },
        ],
  'skipped_files': skippedFiles,
};

GgufScanDirectoryResponse _directoryScan({
  bool empty = false,
  List<String> skippedFiles = const [],
}) => GgufScanDirectoryResponse.fromJson(
  _directoryPayload(empty: empty, skippedFiles: skippedFiles),
);

LocalRuntimeStatus _runtime({bool loaded = false}) =>
    LocalRuntimeStatus.fromJson(_runtimePayload(loaded: loaded));

GgufInspectResponse _inspection() => GgufInspectResponse.fromJson(_ggufPayload);

ProviderDto _localProviderFixture() => _savedProvider(
  const ProviderWrite(
    name: 'Qwen Local',
    adapterType: AdapterType.llama_cpp_local,
    baseUrl: 'http://127.0.0.1/v1',
    isLocal: true,
    models: [ModelProfile(modelId: 'qwen3.5-7b', contextWindow: 16384)],
    localEngine: _engine,
  ),
  'p-local',
);

ProviderDto _cloudProviderFixture() => _savedProvider(
  const ProviderWrite(
    name: 'Cloud',
    adapterType: AdapterType.openai_compatible,
    baseUrl: 'https://example.com/v1',
    models: [ModelProfile(modelId: 'gpt-4o-mini', contextWindow: 128000)],
  ),
  'p-cloud',
);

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
  keyLast4: write.apiKeyValue == null || write.apiKeyValue!.length < 4
      ? null
      : write.apiKeyValue!.substring(write.apiKeyValue!.length - 4),
  headerNames: write.headersValue?.keys.toList() ?? const [],
  createdAt: DateTime.utc(2026),
  localEngine: write.localEngine == undefined
      ? null
      : write.localEngine as LocalEngineConfig?,
);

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

  test('light and dark menus have distinct surfaces and sharp borders', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      final tokens = theme.extension<ColorTokens>()!;
      expect(theme.canvasColor, tokens.menuSurface);
      expect(theme.canvasColor, isNot(theme.scaffoldBackgroundColor));
      expect(theme.canvasColor, isNot(theme.colorScheme.surface));
      expect(theme.popupMenuTheme.color, tokens.menuSurface);
      expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
      expect(theme.popupMenuTheme.elevation, 8);
      final popupShape = theme.popupMenuTheme.shape! as RoundedRectangleBorder;
      expect(popupShape.side.color, tokens.menuBorder);
      expect(popupShape.side.width, greaterThan(0));

      final menuStyle = theme.menuTheme.style!;
      expect(
        menuStyle.backgroundColor!.resolve(const <WidgetState>{}),
        tokens.menuSurface,
      );
      final menuShape =
          menuStyle.shape!.resolve(const <WidgetState>{})!
              as RoundedRectangleBorder;
      expect(menuShape.side.width, greaterThan(0));
      final dropdownShape =
          theme.dropdownMenuTheme.menuStyle!.shape!.resolve(
                const <WidgetState>{},
              )!
              as RoundedRectangleBorder;
      expect(dropdownShape.side.color, tokens.menuBorder);
      expect(dropdownShape.side.width, greaterThan(0));

      expect(theme.inputDecorationTheme.filled, isTrue);
      expect(theme.inputDecorationTheme.fillColor, tokens.subtle);
      final enabledBorder =
          theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
      expect(enabledBorder.borderSide.color, tokens.borderStrong);
      final focusedBorder =
          theme.inputDecorationTheme.focusedBorder! as OutlineInputBorder;
      expect(focusedBorder.borderSide.width, 1.6);
    }
  });

  test('local engine, runtime status, device, and GGUF DTOs round trip', () {
    final engine = LocalEngineConfig.fromJson(_engine.toJson());
    expect(engine, _engine);
    expect(engine.deviceMode, LocalDeviceMode.gpu);
    expect(engine.nGpuLayers, 28);
    final defaults = LocalEngineConfig.fromJson(const {
      'model_path': '/models/default.gguf',
    });
    expect(defaults.deviceMode, LocalDeviceMode.auto);
    expect(defaults.nGpuLayers, -1);
    expect(defaults.ctxSize, 8192);
    expect(defaults.idleUnloadMinutes, 15);
    expect(defaults.copyWith(deviceId: null, threads: 4).deviceId, isNull);
    expect(defaults.copyWith(deviceId: null, threads: 4).threads, 4);

    final runtime = _runtime(loaded: true);
    expect(LocalRuntimeStatus.fromJson(runtime.toJson()), runtime);
    expect(runtime.devices.single.name, 'Test Discrete GPU');
    expect(runtime.isLoadedFor('p-local'), isTrue);
    expect(runtime.isLoadedFor('another'), isFalse);
    expect(_runtime().isLoadedFor('p-local'), isFalse);

    final inspection = _inspection();
    expect(GgufInspectResponse.fromJson(inspection.toJson()), inspection);
    expect(inspection.recommendedDeviceMode, LocalDeviceMode.gpu);
    expect(inspection.recommendedGpuLayers, 28);
    expect(inspection.supportsThinking, isTrue);
    final sparse = GgufInspectResponse.fromJson(<String, Object?>{
      ..._ggufPayload,
      'architecture': null,
      'model_name': null,
      'size_label': null,
      'quantization': null,
      'block_count': null,
      'training_context_length': null,
    });
    expect(sparse.modelName, isNull);
    expect(GgufInspectResponse.fromJson(sparse.toJson()), sparse);

    final scan = _directoryScan(skippedFiles: const ['broken.gguf']);
    expect(scan.items, hasLength(2));
    expect(scan.items.first.modelId, 'MiniCPM5-2B-F16');
    expect(scan.items.first.relativePath, 'MiniCPM5-2B-F16.gguf');
    expect(scan.items.first.recommendedGpuLayers, -1);
    expect(scan.items.last.supportsThinking, isFalse);
    expect(GgufScanDirectoryResponse.fromJson(scan.toJson()), scan);
    expect(scan.toJson()['skipped_files'], ['broken.gguf']);
  });

  test(
    'provider local_engine JSON round trips without changing old samples',
    () {
      const localWrite = ProviderWrite(
        name: 'Local',
        adapterType: AdapterType.llama_cpp_local,
        baseUrl: 'http://127.0.0.1/v1',
        isLocal: true,
        models: [ModelProfile(modelId: 'qwen', contextWindow: 16384)],
        localEngine: _engine,
      );
      expect(ProviderWrite.fromJson(localWrite.toJson()), localWrite);
      expect(localWrite.toJson()['local_engine'], _engine.toJson());
      final localDto = _savedProvider(localWrite, 'p-local');
      expect(ProviderDto.fromJson(localDto.toJson()), localDto);
      expect(localDto.localEngine, _engine);

      const plainWrite = ProviderWrite(
        name: 'Cloud',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://example.com/v1',
      );
      final plainWriteJson = plainWrite.toJson();
      expect(plainWriteJson.containsKey('local_engine'), isFalse);
      expect(ProviderWrite.fromJson(plainWriteJson).toJson(), plainWriteJson);
      final plainDto = _savedProvider(plainWrite, 'p-cloud');
      final plainDtoJson = plainDto.toJson();
      expect(plainDtoJson.containsKey('local_engine'), isFalse);
      expect(ProviderDto.fromJson(plainDtoJson).toJson(), plainDtoJson);

      final preserved = plainWrite.copyWith();
      expect(preserved.localEngine, same(undefined));
      final cleared = localWrite.copyWith(localEngine: null);
      expect(cleared.toJson()['local_engine'], isNull);
    },
  );

  test(
    'local runtime API methods use frozen paths, bodies, and timeout',
    () async {
      final adapter = _LocalRuntimeAdapter();
      final client = ApiClient(
        context: RequestContext(
          baseUri: Uri.parse('http://127.0.0.1:1234/api/v1'),
          mode: BackendMode.sidecar,
          sessionToken: 'a' * 64,
        ),
        dio: Dio()..httpClientAdapter = adapter,
      );

      await client.localRuntimeStatus();
      await client.inspectGguf('/models/qwen3.5-7b.gguf');
      final scan = await client.scanGgufDirectory(r'C:\Models\llama');
      expect(scan.items, hasLength(2));
      await client.loadLocalModel('p-local', modelId: 'qwen3.5-7b');
      await client.unloadLocalModel();

      RequestOptions request(String path) =>
          adapter.requests.singleWhere((item) => item.path == path);
      expect(request('/local-runtime/status').method, 'GET');
      final inspect = request('/local-runtime/inspect-gguf');
      expect(inspect.method, 'POST');
      expect(inspect.data, {'model_path': '/models/qwen3.5-7b.gguf'});
      final scanRequest = request('/local-runtime/scan-directory');
      expect(scanRequest.method, 'POST');
      expect(scanRequest.data, {'directory_path': r'C:\Models\llama'});
      final load = request('/local-runtime/load');
      expect(load.method, 'POST');
      expect(load.data, {'provider_id': 'p-local', 'model_id': 'qwen3.5-7b'});
      expect(load.receiveTimeout, const Duration(seconds: 150));
      final unload = request('/local-runtime/unload');
      expect(unload.method, 'POST');
      expect(unload.data, isNull);
    },
  );

  testWidgets('GGUF wizard inspects metadata and creates a local provider', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _MockApiClient();
    ProviderWrite? submitted;
    ProviderDto? saved;
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
    when(() => api.inspectGguf(any())).thenAnswer((_) async => _inspection());
    when(() => api.scanGgufDirectory(any()))
        .thenAnswer((_) async => _directoryScan());
    when(() => api.createProvider(any())).thenAnswer((invocation) async {
      submitted = invocation.positionalArguments.single as ProviderWrite;
      saved = _savedProvider(submitted!, 'p-local');
      return saved!;
    });
    when(() => api.listProviders())
        .thenAnswer((_) async => [if (saved != null) saved!]);

    await tester.pumpWidget(
      testPage(const ProvidersPanel(), session: readySession(client: api)),
    );
    await tester.tap(find.text('新增 Provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preset-local-gguf')));
    await tester.pumpAndSettle();

    expect(find.text('Base URL（含版本根）'), findsNothing);
    expect(find.text('API Key'), findsNothing);
    expect(find.text('代理'), findsNothing);
    expect(find.textContaining('自定义请求头'), findsNothing);
    expect(find.text('获取官方模型列表'), findsNothing);
    expect(find.byKey(const Key('local-gguf-browse-button')), findsOneWidget);
    expect(find.byType(DropTarget), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('local-gguf-path-input')),
      '/models/qwen3.5-7b.gguf',
    );
    await tester.tap(find.byKey(const Key('local-gguf-inspect-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('local-gguf-metadata-card')), findsOneWidget);
    expect(find.text('Qwen3.5 7B'), findsWidgets);
    expect(find.textContaining('量化：F16'), findsOneWidget);
    expect(find.textContaining('8.00 GiB'), findsOneWidget);
    expect(find.textContaining('Thinking：支持'), findsOneWidget);
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(fields.first).controller!.text,
      'Qwen3.5 7B',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('local-ctx-size-input')))
          .controller!
          .text,
      '16384',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('local-gpu-layers-input')))
          .controller!
          .text,
      '28',
    );
    expect(
      tester
          .widget<DropdownButtonFormField<LocalDeviceMode>>(
            find.byKey(const Key('local-device-mode-dropdown')),
          )
          .initialValue,
      LocalDeviceMode.gpu,
    );
    expect(find.textContaining('上下文 16,384 · 最大输出 4,096'), findsOneWidget);

    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(submitted, isNotNull);
    expect(submitted!.adapterType, AdapterType.llama_cpp_local);
    expect(submitted!.baseUrl, 'http://127.0.0.1/v1');
    expect(submitted!.isLocal, isTrue);
    expect(submitted!.name, 'Qwen3.5 7B');
    final engine = submitted!.localEngine! as LocalEngineConfig;
    expect(engine.modelPath, '/models/qwen3.5-7b.gguf');
    expect(engine.deviceMode, LocalDeviceMode.gpu);
    expect(engine.ctxSize, 16384);
    expect(engine.nGpuLayers, 28);
    expect(submitted!.models.single.modelId, 'qwen3.5-7b');
    expect(submitted!.models.single.contextWindow, 16384);
    expect(submitted!.models.single.maxTokens, 4096);
    expect(submitted!.models.single.timeoutSeconds, 300);
    expect(submitted!.apiKey, same(undefined));
    expect(submitted!.headers, same(undefined));
    verify(() => api.inspectGguf('/models/qwen3.5-7b.gguf')).called(1);
    verifyNever(() => api.scanGgufDirectory(any()));
    verify(() => api.createProvider(any())).called(1);
    verifyNever(() => api.providerModels(any()));
    expect(find.byType(ProviderEditDialog), findsNothing);
  });

  testWidgets('GGUF folder scan selects models and saves the folder provider', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _MockApiClient();
    ProviderWrite? submitted;
    ProviderDto? saved;
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
    when(() => api.scanGgufDirectory(any()))
        .thenAnswer((_) async => _directoryScan());
    when(() => api.inspectGguf(any())).thenAnswer((_) async => _inspection());
    when(() => api.createProvider(any())).thenAnswer((invocation) async {
      submitted = invocation.positionalArguments.single as ProviderWrite;
      saved = _savedProvider(submitted!, 'p-local');
      return saved!;
    });
    when(() => api.listProviders())
        .thenAnswer((_) async => [if (saved != null) saved!]);

    await tester.pumpWidget(
      testPage(const ProvidersPanel(), session: readySession(client: api)),
    );
    await tester.tap(find.text('新增 Provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('preset-local-gguf')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('local-gguf-path-input')),
      r'C:\Models\llama',
    );
    await tester.tap(find.byKey(const Key('local-gguf-inspect-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('local-gguf-folder-results')), findsOneWidget);
    expect(find.byKey(const Key('local-gguf-metadata-card')), findsNothing);
    expect(find.text('已扫描发现 2 个模型'), findsOneWidget);
    for (final modelId in ['MiniCPM5-2B-F16', 'Qwen3-8B-Q4_K_M']) {
      expect(find.byKey(Key('local-gguf-item-$modelId')), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(Key('local-gguf-item-$modelId')),
            )
            .value,
        isTrue,
      );
    }
    expect(find.textContaining('MiniCPM5 2.6B（MiniCPM5-2B-F16）'), findsWidgets);
    expect(find.textContaining('Qwen3 8B（Qwen3-8B-Q4_K_M）'), findsWidgets);

    await tester.tap(find.byKey(const Key('local-gguf-item-Qwen3-8B-Q4_K_M')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const Key('local-gguf-item-Qwen3-8B-Q4_K_M')),
          )
          .value,
      isFalse,
    );

    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(submitted, isNotNull);
    expect(submitted!.name, '本地模型（llama）');
    expect(submitted!.models.map((model) => model.modelId), [
      'MiniCPM5-2B-F16',
    ]);
    expect(submitted!.models.single.contextWindow, 8192);
    expect(submitted!.models.single.maxTokens, 4096);
    expect(submitted!.models.single.timeoutSeconds, 300);
    final engine = submitted!.localEngine! as LocalEngineConfig;
    expect(engine.modelPath, r'C:\Models\llama');
    expect(engine.deviceMode, LocalDeviceMode.gpu);
    expect(engine.ctxSize, 8192);
    expect(engine.nGpuLayers, -1);
    verify(() => api.scanGgufDirectory(r'C:\Models\llama')).called(1);
    verifyNever(() => api.inspectGguf(any()));
    verify(() => api.createProvider(any())).called(1);
  });

  testWidgets(
    'GGUF folder scan shows skipped files and an empty-folder notice',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _MockApiClient();
      when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
      when(() => api.scanGgufDirectory(any())).thenAnswer(
        (_) async => _directoryScan(
          empty: true,
          skippedFiles: const ['broken.gguf', 'corrupt.gguf'],
        ),
      );

      await tester.pumpWidget(
        testPage(const ProvidersPanel(), session: readySession(client: api)),
      );
      await tester.tap(find.text('新增 Provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('preset-local-gguf')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('local-gguf-path-input')),
        r'C:\Models\llama',
      );
      await tester.tap(find.byKey(const Key('local-gguf-inspect-button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('local-gguf-folder-results')),
        findsOneWidget,
      );
      expect(find.text('已扫描发现 0 个模型'), findsOneWidget);
      expect(
        find.text('该文件夹下未找到可用的 .gguf 模型文件（已自动跳过 mmproj 与分片副文件）'),
        findsOneWidget,
      );
      expect(
        find.text('已跳过 2 个损坏或无效文件：broken.gguf、corrupt.gguf'),
        findsOneWidget,
      );
      expect(find.text('尚未添加模型。'), findsOneWidget);
      verify(() => api.scanGgufDirectory(r'C:\Models\llama')).called(1);
    },
  );

  testWidgets('official model fetch saves an entered API key before fetching', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _MockApiClient();
    final original = ProviderDto(
      name: 'Existing',
      adapterType: AdapterType.openai_compatible,
      baseUrl: 'https://example.com/v1',
      models: const [ModelProfile(modelId: 'old', contextWindow: 8192)],
      providerId: 'p-key',
      hasApiKey: true,
      keyLast4: '1234',
      headerNames: const [],
      createdAt: DateTime.utc(2026),
    );
    ProviderWrite? submitted;
    final events = <String>[];
    when(() => api.updateProvider('p-key', any()))
        .thenAnswer((invocation) async {
          events.add('update');
          submitted = invocation.positionalArguments.last as ProviderWrite;
          return _savedProvider(submitted!, 'p-key');
        });
    when(() => api.listProviders()).thenAnswer((_) async {
      events.add('list');
      return [_savedProvider(submitted!, 'p-key')];
    });
    when(() => api.providerModels('p-key')).thenAnswer((_) async {
      events.add('models');
      return const ModelsResponse(items: [], warnings: []);
    });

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
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(2), 'sk-new-alpha3-fixture');
    await tester.ensureVisible(find.text('获取官方模型列表'));
    await tester.tap(find.text('获取官方模型列表'));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('选择官方模型').evaluate().isNotEmpty) break;
    }

    verify(() => api.updateProvider('p-key', any())).called(1);
    verify(() => api.providerModels('p-key')).called(1);
    expect(submitted!.apiKeyValue, 'sk-new-alpha3-fixture');
    expect(events.indexOf('update'), lessThan(events.indexOf('models')));
    expect(find.text('选择官方模型'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
  });

  testWidgets('local provider card loads and unloads the GGUF runtime', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _MockApiClient();
    const write = ProviderWrite(
      name: 'Qwen Local',
      adapterType: AdapterType.llama_cpp_local,
      baseUrl: 'http://127.0.0.1/v1',
      isLocal: true,
      models: [ModelProfile(modelId: 'qwen3.5-7b', contextWindow: 16384)],
      localEngine: _engine,
    );
    final provider = _savedProvider(write, 'p-local');
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
    when(() => api.loadLocalModel('p-local', modelId: 'qwen3.5-7b'))
        .thenAnswer((_) async => _runtime(loaded: true));
    when(() => api.unloadLocalModel()).thenAnswer((_) async => _runtime());

    await tester.pumpWidget(
      testPage(
        const ProvidersPanel(),
        session: readySession(client: api, providers: [provider]),
      ),
    );
    await tester.tap(find.text('Qwen Local · 内置 llama.cpp（本地 GGUF）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('qwen3.5-7b.gguf'), findsOneWidget);
    expect(find.text('未加载（按需自动启动）'), findsOneWidget);

    await tester.tap(find.text('预热加载模型'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已加载（CUDA · cuda:0'), findsOneWidget);
    await tester.tap(find.text('释放显存（卸载）'));
    await tester.pumpAndSettle();
    expect(find.text('未加载（按需自动启动）'), findsOneWidget);
    verify(() => api.loadLocalModel('p-local', modelId: 'qwen3.5-7b'))
        .called(1);
    verify(() => api.unloadLocalModel()).called(1);
  });

  testWidgets('multi-model local card preloads the selected folder model', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _MockApiClient();
    final provider = ProviderDto(
      name: 'Local Folder',
      adapterType: AdapterType.llama_cpp_local,
      baseUrl: 'http://127.0.0.1/v1',
      isLocal: true,
      models: [
        ModelProfile(modelId: 'MiniCPM5-2B-F16', contextWindow: 8192),
        ModelProfile(modelId: 'Qwen3-8B-Q4_K_M', contextWindow: 16384),
      ],
      providerId: 'p-local',
      hasApiKey: false,
      headerNames: const [],
      createdAt: DateTime.utc(2026),
      localEngine: const LocalEngineConfig(
        modelPath: r'C:\Models\llama',
        deviceMode: LocalDeviceMode.gpu,
        deviceId: 'cuda:0',
        ctxSize: 8192,
      ),
    );
    final loadedRuntime = LocalRuntimeStatus.fromJson({
      ..._runtimePayload(loaded: true),
      'loaded_model_id': 'Qwen3-8B-Q4_K_M',
      'loaded_model_name': 'Qwen3 8B',
    });
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
    when(() => api.loadLocalModel('p-local', modelId: 'Qwen3-8B-Q4_K_M'))
        .thenAnswer((_) async => loadedRuntime);

    await tester.pumpWidget(
      testPage(
        const ProvidersPanel(),
        session: readySession(client: api, providers: [provider]),
      ),
    );
    await tester.tap(find.text('Local Folder · 内置 llama.cpp（本地 GGUF）'));
    await tester.pumpAndSettle();

    expect(find.text(r'模型文件夹：C:\Models\llama（已配置 2 个模型）'), findsOneWidget);
    expect(find.text('扫描新模型 / 拉取模型'), findsOneWidget);
    final dropdownKey = const Key('local-preload-model-p-local');
    expect(
      tester.widget<DropdownButton<String>>(find.byKey(dropdownKey)).value,
      'MiniCPM5-2B-F16',
    );
    await tester.tap(find.byKey(dropdownKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Qwen3-8B-Q4_K_M').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButton<String>>(find.byKey(dropdownKey)).value,
      'Qwen3-8B-Q4_K_M',
    );

    await tester.tap(find.text('预热加载模型'));
    await tester.pumpAndSettle();

    verify(() => api.loadLocalModel('p-local', modelId: 'Qwen3-8B-Q4_K_M'))
        .called(1);
    expect(find.text('已加载：Qwen3 8B（cuda:0）'), findsOneWidget);
  });

  testWidgets('top bar lists folder models and hot-swaps the selected model', (
    tester,
  ) async {
    final api = _MockApiClient();
    final provider = _savedProvider(
      const ProviderWrite(
        name: 'Folder Top',
        adapterType: AdapterType.llama_cpp_local,
        baseUrl: 'http://127.0.0.1/v1',
        isLocal: true,
        models: [
          ModelProfile(modelId: 'MiniCPM5-2B-F16', contextWindow: 8192),
          ModelProfile(modelId: 'Qwen3-8B-Q4_K_M', contextWindow: 16384),
        ],
        localEngine: LocalEngineConfig(modelPath: r'C:\Models\llama'),
      ),
      'p-local',
    );
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());
    when(() => api.loadLocalModel('p-local', modelId: 'Qwen3-8B-Q4_K_M'))
        .thenAnswer((_) async => _runtime(loaded: true));

    await tester.pumpWidget(
      testPage(
        const TopStatusBar(task: TaskType.word),
        session: readySession(client: api, providers: [provider]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Folder Top · MiniCPM5-2B-F16'));
    await tester.pumpAndSettle();

    expect(find.text('Folder Top · MiniCPM5-2B-F16'), findsWidgets);
    expect(find.text('Folder Top · Qwen3-8B-Q4_K_M'), findsOneWidget);
    await tester.tap(find.text('Folder Top · Qwen3-8B-Q4_K_M'));
    await tester.pumpAndSettle();

    verify(() => api.loadLocalModel('p-local', modelId: 'Qwen3-8B-Q4_K_M'))
        .called(1);
    expect(find.text('Folder Top · Qwen3-8B-Q4_K_M'), findsOneWidget);
  });

  testWidgets(
    'top bar unloads a ready local model on cloud and settings routes',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final task in <TaskType?>[TaskType.word, null]) {
        final api = _MockApiClient();
        when(() => api.localRuntimeStatus())
            .thenAnswer((_) async => _runtime(loaded: true));
        when(() => api.unloadLocalModel()).thenAnswer((_) async => _runtime());

        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey<TaskType?>(task),
            child: testPage(
              TopStatusBar(task: task),
              session: readySession(
                client: api,
                providers: [_cloudProviderFixture(), _localProviderFixture()],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('topbar-unload-local-model')),
          findsOneWidget,
        );
        expect(find.text('卸载本地模型'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('topbar-unload-local-model')),
              )
              .onPressed,
          isNotNull,
        );
        if (task != null) {
          expect(find.textContaining('Cloud · gpt-4o-mini'), findsOneWidget);
        }

        await tester.tap(find.byKey(const Key('topbar-unload-local-model')));
        await tester.pumpAndSettle();

        verify(() => api.unloadLocalModel()).called(1);
        expect(find.text('已卸载本地模型，显存与内存已释放'), findsOneWidget);
        expect(
          find.byKey(const Key('topbar-unload-local-model')),
          findsNothing,
        );
      }
    },
  );

  testWidgets('top bar shows a disabled unloaded control for a local route', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.localRuntimeStatus()).thenAnswer((_) async => _runtime());

    await tester.pumpWidget(
      testPage(
        const TopStatusBar(task: TaskType.word),
        session: readySession(
          client: api,
          providers: [_localProviderFixture()],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本地未加载'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const Key('topbar-unload-local-model')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('topbar-unload-local-model')));
    await tester.pumpAndSettle();
    verifyNever(() => api.unloadLocalModel());
  });

  testWidgets('top bar stays clean and performs no status request for cloud', (
    tester,
  ) async {
    final api = _MockApiClient();

    await tester.pumpWidget(
      testPage(
        const TopStatusBar(task: TaskType.word),
        session: readySession(
          client: api,
          providers: [_cloudProviderFixture()],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('topbar-unload-local-model')), findsNothing);
    verifyNever(() => api.localRuntimeStatus());
    verifyNever(() => api.unloadLocalModel());
  });

  testWidgets(
    'settings header quick-unloads without expanding local provider',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _MockApiClient();
      when(() => api.localRuntimeStatus())
          .thenAnswer((_) async => _runtime(loaded: true));
      when(() => api.unloadLocalModel()).thenAnswer((_) async => _runtime());

      await tester.pumpWidget(
        testPage(
          const ProvidersPanel(),
          session: readySession(
            client: api,
            providers: [_localProviderFixture()],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-quick-unload-local-model')),
        findsOneWidget,
      );
      expect(find.text('一键卸载本地模型'), findsOneWidget);
      expect(find.text('预热加载模型'), findsNothing);

      await tester.tap(
        find.byKey(const Key('settings-quick-unload-local-model')),
      );
      await tester.pumpAndSettle();

      verify(() => api.unloadLocalModel()).called(1);
      expect(
        find.byKey(const Key('settings-quick-unload-local-model')),
        findsNothing,
      );
    },
  );

  testWidgets('top bar surfaces unload conflicts without throwing', (
    tester,
  ) async {
    final api = _MockApiClient();
    const conflictMessage = '本地模型正被活动翻译任务占用，请稍后重试';
    when(() => api.localRuntimeStatus())
        .thenAnswer((_) async => _runtime(loaded: true));
    when(() => api.unloadLocalModel()).thenAnswer(
      (_) async => throw const ApiException(conflictMessage, statusCode: 409),
    );

    await tester.pumpWidget(
      testPage(
        const TopStatusBar(task: TaskType.word),
        session: readySession(
          client: api,
          providers: [_localProviderFixture()],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('topbar-unload-local-model')));
    await tester.pumpAndSettle();

    verify(() => api.unloadLocalModel()).called(1);
    expect(find.text(conflictMessage), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.text('卸载本地模型'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('topbar-unload-local-model')),
          )
          .onPressed,
      isNotNull,
    );
  });
}
