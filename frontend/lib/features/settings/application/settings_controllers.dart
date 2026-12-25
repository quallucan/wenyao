import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum EditStatus { idle, dirty, saving, saved, error }

final class SettingsEditState {
  const SettingsEditState({
    required this.settings,
    this.status = EditStatus.idle,
    this.error,
  });
  final SettingsDto settings;
  final EditStatus status;
  final String? error;
  SettingsEditState copyWith({
    SettingsDto? settings,
    EditStatus? status,
    String? error,
  }) => SettingsEditState(
    settings: settings ?? this.settings,
    status: status ?? this.status,
    error: error,
  );
}

final class SettingsController extends Notifier<SettingsEditState> {
  @override
  SettingsEditState build() => SettingsEditState(
    settings: ref.watch(sessionControllerProvider).settings,
  );

  ApiClient get _client {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) throw StateError('Backend session is not ready');
    return client;
  }

  void updateDraft(SettingsDto settings) =>
      state = SettingsEditState(settings: settings, status: EditStatus.dirty);

  Future<bool> save() async {
    state = state.copyWith(status: EditStatus.saving);
    try {
      final saved = await _client.patchSettings(
        SettingsPatch.fromJson({
          ...state.settings.toJson(),
          'pdf_parser': state.settings.pdfParser.name,
        }),
      );
      ref.read(sessionControllerProvider.notifier).applySettings(saved);
      state = SettingsEditState(settings: saved, status: EditStatus.saved);
      return true;
    } catch (error) {
      state = state.copyWith(status: EditStatus.error, error: error.toString());
      return false;
    }
  }

  Future<bool> updateUi(UiPreferences ui) async {
    final previous = state.settings;
    final optimistic = previous.copyWith(ui: ui);
    state = SettingsEditState(settings: optimistic, status: EditStatus.saving);
    ref.read(sessionControllerProvider.notifier).applySettings(optimistic);
    try {
      final saved = await _client.patchSettings(
        SettingsPatch.fromJson({'ui': ui.toJson()}),
      );
      ref.read(sessionControllerProvider.notifier).applySettings(saved);
      state = SettingsEditState(settings: saved, status: EditStatus.saved);
      return true;
    } catch (error) {
      ref.read(sessionControllerProvider.notifier).applySettings(previous);
      state = SettingsEditState(
        settings: previous,
        status: EditStatus.error,
        error: error.toString(),
      );
      return false;
    }
  }

  Future<bool> updatePdfParser(PdfParserMode pdfParser) async {
    final client = _client;
    final previous = state.settings;
    final optimistic = previous.copyWith(pdfParser: pdfParser);
    state = SettingsEditState(settings: optimistic, status: EditStatus.saving);
    try {
      final saved = await client.patchSettings(
        SettingsPatch.fromJson({'pdf_parser': pdfParser.name}),
      );
      state = SettingsEditState(settings: saved, status: EditStatus.saved);
      ref.read(sessionControllerProvider.notifier).applySettings(saved);
      return true;
    } catch (error) {
      state = SettingsEditState(
        settings: previous,
        status: EditStatus.error,
        error: error.toString(),
      );
      return false;
    }
  }

  Future<void> cycleTheme() async {
    final next = switch (state.settings.ui.theme) {
      'light' => 'dark',
      'dark' => 'system',
      _ => 'light',
    };
    await updateUi(state.settings.ui.copyWith(theme: next));
  }

  void setRoute(String slot, Route? route) {
    final routes = state.settings.routes;
    final updated = switch (slot) {
      'default' => routes.copyWith(defaultRoute: route),
      'word' => routes.copyWith(word: route),
      'text' => routes.copyWith(text: route),
      'document' => routes.copyWith(document: route),
      'vlm' => routes.copyWith(vlm: route),
      'ocr' => routes.copyWith(ocr: route),
      'quota_fallback' => routes.copyWith(quotaFallback: route),
      _ => throw ArgumentError.value(slot, 'slot'),
    };
    updateDraft(state.settings.copyWith(routes: updated));
  }

  static void validateRoutes(RoutesConfig routes, List<ProviderDto> providers) {
    for (final route in [
      routes.defaultRoute,
      routes.word,
      routes.text,
      routes.document,
      routes.vlm,
      routes.ocr,
      routes.quotaFallback,
    ]) {
      if (route == null) continue;
      final provider = providers
          .where((item) => item.providerId == route.providerId)
          .firstOrNull;
      if (provider == null ||
          !provider.models.any((model) => model.modelId == route.modelId)) {
        throw const FormatException(
          '每个路由必须是 Provider 内完整的 provider_id/model_id 二元组',
        );
      }
    }
    final fallback = routes.quotaFallback;
    if (fallback != null && fallback == routes.defaultRoute) {
      throw const FormatException('备用路由必须不同于默认路由');
    }
  }
}

final settingsControllerProvider =
    NotifierProvider<SettingsController, SettingsEditState>(
      SettingsController.new,
    );

final class ProvidersEditState {
  const ProvidersEditState({
    this.status = EditStatus.idle,
    this.error,
    this.diagnosticsByProvider = const {},
    this.modelsByProvider = const {},
    this.localRuntime,
    this.localBusy = false,
  });
  final EditStatus status;
  final String? error;
  final Map<String, DiagnosticResponse> diagnosticsByProvider;
  final Map<String, ModelsResponse> modelsByProvider;
  final LocalRuntimeStatus? localRuntime;
  final bool localBusy;
  ProvidersEditState copyWith({
    EditStatus? status,
    String? error,
    Map<String, DiagnosticResponse>? diagnosticsByProvider,
    Map<String, ModelsResponse>? modelsByProvider,
    Object? localRuntime = undefined,
    bool? localBusy,
  }) => ProvidersEditState(
    status: status ?? this.status,
    error: error,
    diagnosticsByProvider: diagnosticsByProvider ?? this.diagnosticsByProvider,
    modelsByProvider: modelsByProvider ?? this.modelsByProvider,
    localRuntime: localRuntime == undefined
        ? this.localRuntime
        : localRuntime as LocalRuntimeStatus?,
    localBusy: localBusy ?? this.localBusy,
  );
}

final class ProvidersController extends Notifier<ProvidersEditState> {
  @override
  ProvidersEditState build() => const ProvidersEditState();
  ApiClient get _client => ref.read(sessionControllerProvider).client!;

  static String _friendlyError(Object error) => switch (error) {
    final ApiException e => e.message,
    final FormatException e => e.message,
    final StateError e => e.message,
    _ => error.toString(),
  };

  static String _normalizedPath(Uri? uri) =>
      (uri?.path ?? '').replaceFirst(RegExp(r'/+$'), '');

  static bool connectionChanged(ProviderDto original, ProviderWrite next) {
    final oldUri = Uri.tryParse(original.baseUrl.trim());
    final newUri = Uri.tryParse(next.baseUrl.trim());
    final oldProxy = original.proxy ?? const ProxyConfig();
    final newProxy = next.proxy ?? const ProxyConfig();
    return original.adapterType != next.adapterType ||
        original.isLocal != next.isLocal ||
        oldProxy.mode != newProxy.mode ||
        (oldProxy.url ?? '').trim() != (newProxy.url ?? '').trim() ||
        oldUri?.origin != newUri?.origin ||
        _normalizedPath(oldUri) != _normalizedPath(newUri);
  }

  static ({bool keyRequired, bool headersRequired}) pendingSecretResubmission(
    ProviderDto original,
    ProviderWrite next,
  ) {
    if (!connectionChanged(original, next)) {
      return (keyRequired: false, headersRequired: false);
    }
    return (
      keyRequired: original.hasApiKey && next.apiKey == undefined,
      headersRequired:
          original.headerNames.isNotEmpty && next.headers == undefined,
    );
  }

  Future<ProviderDto> saveProvider(
    ProviderWrite write, {
    ProviderDto? original,
  }) async {
    if (original != null) {
      final pending = pendingSecretResubmission(original, write);
      if (pending.keyRequired && pending.headersRequired) {
        throw const FormatException(
          '已修改接口地址、协议或代理。为防止旧凭证发送到新地址，请重新输入新 API Key（或清除）并重新提交或清空自定义请求头后再保存。',
        );
      }
      if (pending.keyRequired) {
        throw const FormatException(
          '已修改接口地址、协议或代理。为防止旧密钥发送到新地址，请重新输入新的 API Key，或勾选“清除已保存的 API Key”后再保存。',
        );
      }
      if (pending.headersRequired) {
        throw const FormatException(
          '已修改接口地址、协议或代理。为防止旧请求头发送到新地址，请重新提交或清空自定义请求头后再保存。',
        );
      }
    }
    state = state.copyWith(status: EditStatus.saving);
    try {
      final saved = original == null
          ? await _client.createProvider(write)
          : await _client.updateProvider(original.providerId, write);
      final providers = await _client.listProviders();
      ref.read(sessionControllerProvider.notifier).applyProviders(providers);
      state = state.copyWith(status: EditStatus.saved);
      return saved;
    } catch (error) {
      state = state.copyWith(
        status: EditStatus.error,
        error: _friendlyError(error),
      );
      rethrow;
    }
  }

  Future<void> testProvider(ProviderDto provider, String modelId) async {
    state = state.copyWith(status: EditStatus.saving);
    try {
      final diagnostic = await _client.testProvider(
        provider.providerId,
        ProviderTestRequest(modelId),
      );
      state = state.copyWith(
        status: EditStatus.saved,
        diagnosticsByProvider: {
          ...state.diagnosticsByProvider,
          provider.providerId: diagnostic,
        },
      );
    } catch (error) {
      state = state.copyWith(
        status: EditStatus.error,
        error: _friendlyError(error),
      );
    }
  }

  Future<void> fetchModels(ProviderDto provider) async {
    try {
      final models = await _client.providerModels(provider.providerId);
      state = state.copyWith(
        status: EditStatus.saved,
        modelsByProvider: {
          ...state.modelsByProvider,
          provider.providerId: models,
        },
      );
    } catch (error) {
      state = state.copyWith(
        status: EditStatus.error,
        error: _friendlyError(error),
      );
    }
  }

  Future<void> deleteProvider(ProviderDto provider) async {
    try {
      await _client.deleteProvider(provider.providerId);
      ref
          .read(sessionControllerProvider.notifier)
          .applyProviders(await _client.listProviders());
      state = state.copyWith(status: EditStatus.saved);
    } on ApiException catch (error) {
      state = state.copyWith(status: EditStatus.error, error: error.message);
      rethrow;
    }
  }

  Future<LocalRuntimeStatus?> refreshLocalRuntime() async {
    try {
      final runtime = await _client.localRuntimeStatus();
      state = state.copyWith(localRuntime: runtime);
      return runtime;
    } catch (error) {
      state = state.copyWith(error: _friendlyError(error));
      return null;
    }
  }

  Future<void> refreshLocalRuntimeSilently() async {
    final session = ref.read(sessionControllerProvider);
    final client = session.client;
    if (client == null ||
        !session.providers.any(
          (provider) => provider.adapterType == AdapterType.llama_cpp_local,
        )) {
      return;
    }
    try {
      final runtime = await client.localRuntimeStatus();
      state = state.copyWith(localRuntime: runtime, error: state.error);
    } catch (_) {
      // Background synchronization must never surface errors in unrelated UI.
    }
  }

  Future<void> refreshLocalRuntimeForRoute(Route? route) async {
    if (route == null) return;
    final session = ref.read(sessionControllerProvider);
    final usesLocalRuntime = session.providers.any(
      (provider) =>
          provider.providerId == route.providerId &&
          provider.adapterType == AdapterType.llama_cpp_local,
    );
    if (!usesLocalRuntime) return;
    await refreshLocalRuntimeSilently();
  }

  Future<GgufInspectResponse?> inspectGguf(String modelPath) async {
    state = state.copyWith(localBusy: true);
    try {
      return await _client.inspectGguf(modelPath);
    } catch (error) {
      state = state.copyWith(error: _friendlyError(error));
      return null;
    } finally {
      state = state.copyWith(localBusy: false, error: state.error);
    }
  }

  Future<GgufScanDirectoryResponse?> scanGgufDirectory(
    String directoryPath,
  ) async {
    state = state.copyWith(localBusy: true, error: null);
    try {
      return await _client.scanGgufDirectory(directoryPath);
    } catch (error) {
      state = state.copyWith(error: _friendlyError(error));
      return null;
    } finally {
      state = state.copyWith(localBusy: false, error: state.error);
    }
  }

  Future<LocalRuntimeStatus?> loadLocalProvider(
    ProviderDto provider, {
    String? modelId,
  }) async {
    state = state.copyWith(localBusy: true);
    try {
      final runtime = await _client.loadLocalModel(
        provider.providerId,
        modelId:
            modelId ??
            (provider.models.isEmpty ? null : provider.models.first.modelId),
      );
      state = state.copyWith(localRuntime: runtime);
      return runtime;
    } catch (error) {
      state = state.copyWith(error: _friendlyError(error));
      return null;
    } finally {
      state = state.copyWith(localBusy: false, error: state.error);
    }
  }

  Future<LocalRuntimeStatus?> unloadLocalRuntime() async {
    state = state.copyWith(localBusy: true, error: null);
    try {
      final runtime = await _client.unloadLocalModel();
      state = state.copyWith(
        localRuntime: runtime,
        localBusy: false,
        error: null,
      );
      return runtime;
    } catch (error) {
      state = state.copyWith(localBusy: false, error: _friendlyError(error));
      return null;
    }
  }
}

final providersControllerProvider =
    NotifierProvider<ProvidersController, ProvidersEditState>(
      ProvidersController.new,
    );

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
