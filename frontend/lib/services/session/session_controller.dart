import 'dart:async';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/client_log_sink.dart';
import 'package:ai_translator/platform/graphics/renderer_fallback_notice.dart';
import 'package:ai_translator/platform/paths/platform_paths.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/platform/secrets/client_secret_store.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/sidecar/sidecar_supervisor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

enum SessionStatus { starting, ready, degraded, recovering, failed }

final class SessionState {
  const SessionState({
    this.status = SessionStatus.starting,
    this.client,
    this.health,
    this.info,
    this.settings = const SettingsDto(),
    this.providers = const [],
    this.catalog,
    this.documents = const [],
    this.supervisor,
    this.trustDomainKey = '',
    this.diagnostic = '',
    this.notices = const [],
    this.temporaryRoutes = const {},
    this.lastRoutes = const {},
    this.modelDisplayNames = const {},
    this.thinkingEnabled = false,
    this.textNewlineShortcut = TextNewlineShortcut.enter,
  });
  final SessionStatus status;
  final ApiClient? client;
  final Health? health;
  final Info? info;
  final SettingsDto settings;
  final List<ProviderDto> providers;
  final Catalog? catalog;
  final List<DocumentSummary> documents;
  final SidecarSupervisor? supervisor;
  final String trustDomainKey;
  final String diagnostic;
  final List<String> notices;
  final Map<TaskType, Route?> temporaryRoutes;
  final Map<TaskType, Route> lastRoutes;
  final Map<String, String> modelDisplayNames;
  final bool thinkingEnabled;
  final TextNewlineShortcut textNewlineShortcut;
  bool get isReady =>
      status == SessionStatus.ready || status == SessionStatus.degraded;
  bool get pdfEnabled => health?.typstAvailable ?? false;

  SessionState copyWith({
    SessionStatus? status,
    ApiClient? client,
    Health? health,
    Info? info,
    SettingsDto? settings,
    List<ProviderDto>? providers,
    Catalog? catalog,
    List<DocumentSummary>? documents,
    SidecarSupervisor? supervisor,
    String? trustDomainKey,
    String? diagnostic,
    List<String>? notices,
    Map<TaskType, Route?>? temporaryRoutes,
    Map<TaskType, Route>? lastRoutes,
    Map<String, String>? modelDisplayNames,
    bool? thinkingEnabled,
    TextNewlineShortcut? textNewlineShortcut,
  }) => SessionState(
    status: status ?? this.status,
    client: client ?? this.client,
    health: health ?? this.health,
    info: info ?? this.info,
    settings: settings ?? this.settings,
    providers: providers ?? this.providers,
    catalog: catalog ?? this.catalog,
    documents: documents ?? this.documents,
    supervisor: supervisor ?? this.supervisor,
    trustDomainKey: trustDomainKey ?? this.trustDomainKey,
    diagnostic: diagnostic ?? this.diagnostic,
    notices: notices ?? this.notices,
    temporaryRoutes: temporaryRoutes ?? this.temporaryRoutes,
    lastRoutes: lastRoutes ?? this.lastRoutes,
    modelDisplayNames: modelDisplayNames ?? this.modelDisplayNames,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
    textNewlineShortcut: textNewlineShortcut ?? this.textNewlineShortcut,
  );
}

typedef SupervisorFactory = SidecarSupervisor Function(
  String executable,
  List<String> arguments,
);
typedef ApiClientFactory = ApiClient Function({
  required RequestContext context,
});

final class SessionDependencies {
  const SessionDependencies({
    required this.bootstrapStore,
    required this.secretStore,
    required this.supervisorFactory,
    required this.clientFactory,
    this.sidecarBinaryResolver = SidecarBinaryResolver.resolve,
    this.environment = const {},
  });
  final ClientBootstrapStore bootstrapStore;
  final ClientSecretStore secretStore;
  final SupervisorFactory supervisorFactory;
  final ApiClientFactory clientFactory;
  final SidecarBinary Function() sidecarBinaryResolver;
  final Map<String, String> environment;

  static SessionDependencies production({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final paths = PlatformPaths.fromEnvironment(environment: env);
    return SessionDependencies(
      bootstrapStore: ClientBootstrapStore(File(paths.clientBootstrapFile)),
      secretStore: Platform.isWindows
          ? const WindowsClientSecretStore()
          : Platform.isMacOS
          ? const MacOsClientSecretStore()
          : const LinuxClientSecretStore(),
      supervisorFactory: (executable, arguments) => SidecarSupervisor(
        backend: Platform.isWindows
            ? WindowsSidecarProcessBackend()
            : LinuxSidecarProcessBackend(),
        executable: executable,
        additionalArguments: arguments,
      ),
      clientFactory: ApiClient.new,
      sidecarBinaryResolver: () =>
          SidecarBinaryResolver.resolve(environment: env),
      environment: env,
    );
  }
}

class SessionController extends Notifier<SessionState> {
  SessionController({SessionDependencies? dependencies})
    : _dependencies = dependencies ?? SessionDependencies.production();
  final SessionDependencies _dependencies;
  ApiClient? _client;
  SidecarSupervisor? _supervisor;
  bool _switching = false;

  bool get isBootstrapping => _switching;

  @override
  SessionState build() {
    ref.onDispose(() => unawaited(_disposeResources()));
    return const SessionState();
  }

  Future<void> bootstrap() async {
    if (_switching) return;
    _switching = true;
    await ref.read(subscriptionRegistryProvider.notifier).abortAll();
    await _supervisor?.shutdown();
    await _disposeResources();
    state = const SessionState(status: SessionStatus.starting);
    try {
      final bootstrap = await _dependencies.bootstrapStore.load();
      state = state.copyWith(
        lastRoutes: bootstrap.lastRoutes,
        modelDisplayNames: bootstrap.modelDisplayNames,
        thinkingEnabled: bootstrap.thinkingEnabled,
        textNewlineShortcut: bootstrap.textNewlineShortcut,
      );
      if (bootstrap.mode == BackendModePreference.remote) {
        await _startRemote(bootstrap);
      } else {
        await _startSidecar();
      }
    } catch (error) {
      state = SessionState(
        status: SessionStatus.failed,
        diagnostic: ClientLogSink.redact(error.toString()),
      );
    } finally {
      _switching = false;
    }
  }

  Future<void> _startSidecar() async {
    final resolved = _dependencies.sidecarBinaryResolver();
    final supervisor = _dependencies.supervisorFactory(
      resolved.executable,
      resolved.arguments,
    );
    _supervisor = supervisor;
    supervisor
      ..onSessionRestarted = _handleSidecarRestarted
      ..onRecoveryFailed = _handleSidecarRecoveryFailed;
    final session = await supervisor.startWithRecovery();
    final client = _dependencies.clientFactory(
      context: RequestContext(
        baseUri: session.baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: session.token,
      ),
    );
    _client = client;
    await _loadCritical(
      client,
      supervisor: supervisor,
      trustDomain: 'sidecar:local',
    );
  }

  Future<void> _handleSidecarRestarted(SidecarSession session) async {
    final supervisor = _supervisor;
    if (supervisor == null ||
        supervisor.session?.generation != session.generation)
      return;
    state = state.copyWith(status: SessionStatus.recovering);
    await ref.read(subscriptionRegistryProvider.notifier).abortAll();
    final oldClient = _client;
    final client = _dependencies.clientFactory(
      context: RequestContext(
        baseUri: session.baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: session.token,
      ),
    );
    _client = client;
    if (oldClient != null) await oldClient.close();
    try {
      await _loadCritical(
        client,
        supervisor: supervisor,
        trustDomain: 'sidecar:local',
      );
      final documents = await client.listDocuments(limit: 100);
      state = state.copyWith(
        documents: documents.items,
        notices: [...state.notices, 'Sidecar 已恢复，后端任务已转为 paused；请显式恢复。'],
      );
    } catch (error) {
      await _handleSidecarRecoveryFailed(error);
    }
  }

  Future<void> _handleSidecarRecoveryFailed(Object error) async {
    final client = _client;
    _client = null;
    if (client != null) await client.close();
    state = SessionState(
      status: SessionStatus.failed,
      diagnostic: ClientLogSink.redact(error.toString()),
      trustDomainKey: state.trustDomainKey,
    );
  }

  Future<void> _startRemote(ClientBootstrap bootstrap) async {
    final root = Uri.tryParse(bootstrap.remoteUrl ?? '');
    if (root == null || root.scheme != 'https' || root.host.isEmpty) {
      throw const FormatException('Remote backend requires an HTTPS base URL');
    }
    final reference = bootstrap.credentialReference ?? 'remote:${root.origin}';
    final token = await _dependencies.secretStore.read(reference);
    if (token == null || token.isEmpty)
      throw StateError('Remote Bearer credential is unavailable');
    final client = _dependencies.clientFactory(
      context: RequestContext(
        baseUri: remoteApiBase(root),
        mode: BackendMode.remote,
        bearerToken: token,
      ),
    );
    _client = client;
    await _loadCritical(
      client,
      trustDomain: 'remote:${root.origin}:$reference',
    );
  }

  Future<void> _loadCritical(
    ApiClient client, {
    SidecarSupervisor? supervisor,
    required String trustDomain,
  }) async {
    final health = await client.health();
    if (health.db == 'locked') throw StateError('Database is locked');
    final info = await client.systemInfo();
    final settings = await client.settings();
    final providers = await client.listProviders();
    final degraded =
        health.status == 'degraded' &&
        health.db == 'ok' &&
        !health.typstAvailable;
    final rendererNotice = rendererFallbackNotice(_dependencies.environment);
    state = SessionState(
      status: degraded ? SessionStatus.degraded : SessionStatus.ready,
      client: client,
      health: health,
      info: info,
      settings: settings,
      providers: providers,
      supervisor: supervisor,
      trustDomainKey: trustDomain,
      notices: [
        if (rendererNotice != null) rendererNotice,
        if (degraded) 'Typst 不可用：PDF 导出已禁用，Markdown 导出仍可使用。',
      ],
      lastRoutes: state.lastRoutes,
      modelDisplayNames: state.modelDisplayNames,
      thinkingEnabled: state.thinkingEnabled,
    );
    unawaited(_loadAuxiliary(client));
  }

  Future<void> _loadAuxiliary(ApiClient client) async {
    if (!identical(client, _client)) return;
    final notices = <String>[];
    final results = await Future.wait<Object?>([
      client.languageCatalog().then<Catalog?>(
        (value) => value,
        onError: (_, _) => null,
      ),
      client
          .listDocuments(limit: 100)
          .then<PageResponse<DocumentSummary>?>(
            (value) => value,
            onError: (_, _) => null,
          ),
    ]);
    if (!identical(client, _client)) return;
    if (results[0] == null) notices.add('语言目录不可用，可直接输入自定义语言。');
    if (results[1] == null) notices.add('文档任务列表暂不可用。');
    state = state.copyWith(
      catalog: results[0] as Catalog?,
      documents:
          (results[1] as PageResponse<DocumentSummary>?)?.items ??
          state.documents,
      notices: [...state.notices, ...notices],
    );
  }

  static Uri remoteApiBase(Uri root) {
    final normalized = root.path.endsWith('/')
        ? root.path.substring(0, root.path.length - 1)
        : root.path;
    if (normalized.endsWith('/api/v1')) {
      return root.replace(path: '$normalized/', query: null, fragment: null);
    }
    return root.replace(
      path: '$normalized/api/v1/',
      query: null,
      fragment: null,
    );
  }

  Future<void> saveRemoteCredential(String reference, String secret) async {
    await _dependencies.secretStore.write(reference, secret);
  }

  Future<void> switchMode(ClientBootstrap bootstrap) async {
    state = state.copyWith(status: SessionStatus.recovering);
    await ref.read(subscriptionRegistryProvider.notifier).abortAll();
    await _dependencies.bootstrapStore.save(
      bootstrap.copyWith(
        thinkingEnabled: state.thinkingEnabled,
        textNewlineShortcut: state.textNewlineShortcut,
      ),
    );
    await bootstrapSession();
  }

  Future<void> bootstrapSession() => bootstrap();
  Future<void> restart() => bootstrap();

  void applySettings(SettingsDto settings) =>
      state = state.copyWith(settings: settings);
  void applyProviders(List<ProviderDto> providers) =>
      state = state.copyWith(providers: providers);
  void setThinkingEnabled(bool value) {
    if (state.thinkingEnabled == value) return;
    state = state.copyWith(thinkingEnabled: value);
    unawaited(saveClientPreferences());
  }

  void setTextNewlineShortcut(TextNewlineShortcut value) {
    if (state.textNewlineShortcut == value) return;
    state = state.copyWith(textNewlineShortcut: value);
    unawaited(saveClientPreferences());
  }

  void setTemporaryRoute(TaskType task, Route? route) {
    final lastRoutes = {...state.lastRoutes};
    if (route == null) {
      lastRoutes.remove(task);
    } else {
      lastRoutes[task] = route;
    }
    state = state.copyWith(
      temporaryRoutes: {...state.temporaryRoutes, task: route},
      lastRoutes: lastRoutes,
    );
    unawaited(saveClientPreferences());
  }

  Route? firstConfiguredRoute([List<ProviderDto>? providers]) {
    for (final provider in providers ?? state.providers) {
      if (provider.enabled && provider.models.isNotEmpty) {
        return Route(
          providerId: provider.providerId,
          modelId: provider.models.first.modelId,
        );
      }
    }
    return null;
  }

  bool routeExists(Route? route, [List<ProviderDto>? providers]) {
    if (route == null) return false;
    for (final provider in providers ?? state.providers) {
      if (provider.enabled &&
          provider.providerId == route.providerId &&
          provider.models.any((model) => model.modelId == route.modelId)) {
        return true;
      }
    }
    return false;
  }

  Route? routeFor(TaskType task) {
    final temporary = state.temporaryRoutes[task];
    if (routeExists(temporary)) return temporary;
    final last = state.lastRoutes[task];
    if (routeExists(last)) return last;
    final routes = state.settings.routes;
    final configured = switch (task) {
      TaskType.word => routes.word,
      TaskType.text => routes.text,
      TaskType.document => routes.document,
    };
    if (routeExists(configured)) return configured;
    if (routeExists(routes.defaultRoute)) return routes.defaultRoute;
    return firstConfiguredRoute();
  }

  String modelDisplayName(String providerId, String modelId) =>
      state.modelDisplayNames['$providerId::$modelId'] ?? modelId;

  Future<void> saveModelDisplayNames(
    String providerId,
    Map<String, String> names,
  ) async {
    final updated = {...state.modelDisplayNames}
      ..removeWhere((key, _) => key.startsWith('$providerId::'));
    for (final entry in names.entries) {
      if (entry.key.isNotEmpty && entry.value.trim().isNotEmpty) {
        updated['$providerId::${entry.key}'] = entry.value.trim();
      }
    }
    state = state.copyWith(modelDisplayNames: updated);
    await saveClientPreferences();
  }

  Future<void> saveClientPreferences() async {
    final current = await _dependencies.bootstrapStore.load();
    await _dependencies.bootstrapStore.save(
      current.copyWith(
        lastRoutes: state.lastRoutes,
        modelDisplayNames: state.modelDisplayNames,
        thinkingEnabled: state.thinkingEnabled,
        textNewlineShortcut: state.textNewlineShortcut,
      ),
    );
  }

  Future<void> shutdown() async {
    await ref.read(subscriptionRegistryProvider.notifier).abortAll();
    final client = _client;
    _client = null;
    if (client != null) {
      try {
        await client.close();
      } on Object {
        // Closing the local UI must continue even if transport cleanup fails.
      }
    }
    final supervisor = _supervisor;
    _supervisor = null;
    if (supervisor != null) {
      try {
        await supervisor.shutdown();
      } on Object {
        // The supervisor applies its own bounded kill fallback.
      }
    }
  }

  Future<void> _disposeResources() async {
    final client = _client;
    _client = null;
    _supervisor = null;
    if (client != null) await client.close();
  }
}

final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

final class SubscriptionRegistry extends Notifier<Set<CancelToken>> {
  @override
  Set<CancelToken> build() => <CancelToken>{};
  void register(CancelToken token) => state = {...state, token};
  void remove(CancelToken token) => state = {...state}..remove(token);
  Future<void> abortAll() async {
    for (final token in state) {
      if (!token.isCancelled) token.cancel('session trust-domain switch');
    }
    state = <CancelToken>{};
  }
}

final subscriptionRegistryProvider =
    NotifierProvider<SubscriptionRegistry, Set<CancelToken>>(
      SubscriptionRegistry.new,
    );

final class SidecarBinary {
  const SidecarBinary(this.executable, this.arguments);
  final String executable;
  final List<String> arguments;
}

abstract final class SidecarBinaryResolver {
  static SidecarBinary resolve({
    Map<String, String>? environment,
    String? resolvedExecutable,
    bool? isWindows,
    bool? isMacOS,
  }) {
    final env = environment ?? Platform.environment;
    final windows = isWindows ?? (isMacOS == true ? false : Platform.isWindows);
    final macos = !windows && (isMacOS ?? Platform.isMacOS);
    final override = env['AI_TRANSLATOR_BACKEND_EXE'];
    late final String executable;
    if (override != null) {
      executable = override;
    } else {
      final executableDirectory = File(
        resolvedExecutable ?? Platform.resolvedExecutable,
      ).parent.path;
      final binaryName = windows
          ? 'ai-translator-backend.exe'
          : 'ai-translator-backend';
      final bundled = macos
          ? p.normalize(
              p.join(
                executableDirectory,
                '..',
                'Resources',
                'backend',
                binaryName,
              ),
            )
          : null;
      executable = bundled != null && File(bundled).existsSync()
          ? bundled
          : p.join(executableDirectory, 'backend', binaryName);
    }
    if (!File(executable).existsSync()) {
      final location = macos
          ? 'Contents/Resources/backend 或应用目录的 backend 子目录中'
          : '应用目录的 backend 子目录中';
      throw StateError(
        '未找到本地 Sidecar 后端可执行文件：${p.basename(executable)}。'
        '请确认它位于$location，或设置有效的 AI_TRANSLATOR_BACKEND_EXE。',
      );
    }
    return SidecarBinary(
      executable,
      _splitArguments(env['AI_TRANSLATOR_BACKEND_ARGS'] ?? ''),
    );
  }

  static List<String> _splitArguments(String input) {
    return RegExp(r'''(?:"([^"]*)"|'([^']*)'|([^\s]+))''')
        .allMatches(input)
        .map(
          (match) => match.group(1) ?? match.group(2) ?? match.group(3) ?? '',
        )
        .where((value) => value.isNotEmpty)
        .toList();
  }
}
