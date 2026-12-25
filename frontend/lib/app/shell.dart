import 'dart:async';

import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/app/shortcuts.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/widgets/privacy_route_badge.dart';
import 'package:ai_translator/features/documents/presentation/document_preview_state.dart';
import 'package:ai_translator/features/documents/presentation/document_task_drawer.dart';
import 'package:ai_translator/features/history/presentation/history_drawer.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

final desktopIntegrationEnabledProvider = Provider<bool>((ref) => false);

final class OperationState {
  const OperationState({this.instant = 0, this.documents = 0});
  final int instant;
  final int documents;
  bool get active => instant > 0 || documents > 0;
}

final class OperationTracker extends Notifier<OperationState> {
  @override
  OperationState build() => const OperationState();
  void instant(bool active) => state = OperationState(
    instant: (state.instant + (active ? 1 : -1)).clamp(0, 1 << 30),
    documents: state.documents,
  );
  void document(bool active) => state = OperationState(
    instant: state.instant,
    documents: (state.documents + (active ? 1 : -1)).clamp(0, 1 << 30),
  );
}

final operationTrackerProvider =
    NotifierProvider<OperationTracker, OperationState>(OperationTracker.new);

final class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

final class _AppShellState extends ConsumerState<AppShell> with WindowListener {
  bool _drawerOpen = true;
  bool _desktopEnabled = false;
  bool _closing = false;
  VoidCallback? _unregister;
  @override
  void initState() {
    super.initState();
    _desktopEnabled = ref.read(desktopIntegrationEnabledProvider);
    if (_desktopEnabled) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unregister ??= ref
        .read(appActionRegistryProvider)
        .register(AppActions.drawer, _toggleDrawer, scope: 'global');
  }

  @override
  void dispose() {
    _unregister?.call();
    if (_desktopEnabled) windowManager.removeListener(this);
    super.dispose();
  }

  void _toggleDrawer() {
    setState(() => _drawerOpen = !_drawerOpen);
    if (!mounted) return;
    if (MediaQuery.sizeOf(context).width < 1280) {
      final scaffold = Scaffold.of(context);
      if (_drawerOpen)
        scaffold.openEndDrawer();
      else
        scaffold.closeEndDrawer();
    }
  }

  @override
  void onWindowClose() => unawaited(_handleClose());
  Future<void> _handleClose() async {
    if (!mounted || _closing) return;
    final active = ref.read(operationTrackerProvider).active;
    final close = active
        ? await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('关闭 文鳐？'),
              content: const Text('即时翻译将取消，文档将保存断点并暂停。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('继续使用'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('关闭应用'),
                ),
              ],
            ),
          )
        : true;
    if (close == true) {
      _closing = true;
      try {
        await windowManager.hide();
      } on Object {
        // Continue teardown even if the native window is already unavailable.
      }
      try {
        await ref
            .read(sessionControllerProvider.notifier)
            .shutdown()
            .timeout(const Duration(seconds: 3));
      } on Object {
        // The process backend has a bounded kill fallback; exit must not stall.
      }
      try {
        await windowManager.setPreventClose(false);
      } on Object {
        // destroy is still required when preventClose cannot be updated.
      }
      await windowManager.destroy();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    final index = widget.navigationShell.currentIndex;
    final width = MediaQuery.sizeOf(context).width;
    final expanded = width >= 1440;
    final fullDocumentPreview =
        index == 2 && ref.watch(documentFullPreviewProvider);
    final pinnedDrawer =
        width >= 1280 && index != 3 && _drawerOpen && !fullDocumentPreview;
    return AppShortcuts(
      child: Scaffold(
        endDrawer: index == 3 || fullDocumentPreview
            ? null
            : Drawer(width: 360, child: _DrawerContents(index: index)),
        body: Row(
          children: [
            SizedBox(
              width: expanded ? 208 : 72,
              child: SingleChildScrollView(
                child: SizedBox(
                  height: 1200,
                  child: NavigationRail(
                    extended: expanded,
                    minWidth: 72,
                    minExtendedWidth: 208,
                    leading: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      child: expanded
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Image.asset(
                                  'assets/icons/app_icon.png',
                                  width: 34,
                                  height: 34,
                                  filterQuality: FilterQuality.high,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '文鳐',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      Text(
                                        session.health?.appVersion ??
                                            '0.1.0-alpha3',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : Tooltip(
                              message:
                                  '文鳐 ${session.health?.appVersion ?? '0.1.0-alpha3'}',
                              child: Image.asset(
                                'assets/icons/app_icon.png',
                                width: 36,
                                height: 36,
                                filterQuality: FilterQuality.high,
                              ),
                            ),
                    ),
                    selectedIndex: index,
                    onDestinationSelected: widget.navigationShell.goBranch,
                    labelType: expanded
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.book_outlined),
                        label: Text('词典'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.translate),
                        label: Text('文本'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.description_outlined),
                        label: Text('文档'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined),
                        label: Text('设置'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  TopStatusBar(
                    task: switch (index) {
                      0 => TaskType.word,
                      1 => TaskType.text,
                      2 => TaskType.document,
                      _ => null,
                    },
                  ),
                  Expanded(child: widget.navigationShell),
                  if (session.notices.isNotEmpty)
                    Material(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Wrap(
                          spacing: 16,
                          children: session.notices
                              .map((notice) => Text('• $notice'))
                              .toList(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (pinnedDrawer)
              SizedBox(
                width: width >= 1600 ? 400 : 340,
                child: _DrawerContents(index: index),
              ),
          ],
        ),
      ),
    );
  }
}

final class TopStatusBar extends ConsumerStatefulWidget {
  const TopStatusBar({super.key, this.task});
  final TaskType? task;

  @override
  ConsumerState<TopStatusBar> createState() => _TopStatusBarState();
}

final class _TopStatusBarState extends ConsumerState<TopStatusBar> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref
            .read(providersControllerProvider.notifier)
            .refreshLocalRuntimeSilently(),
      );
    });
  }

  static String _localProviderKey(SessionState session) {
    final ids =
        session.providers
            .where(
              (provider) => provider.adapterType == AdapterType.llama_cpp_local,
            )
            .map((provider) => provider.providerId)
            .toList()
          ..sort();
    return ids.join(',');
  }

  void _handleSessionChanged(SessionState? previous, SessionState next) {
    if (!next.isReady || next.client == null) return;
    final localProviderKey = _localProviderKey(next);
    if (localProviderKey.isEmpty) return;
    if (previous != null &&
        previous.isReady &&
        identical(previous.client, next.client) &&
        _localProviderKey(previous) == localProviderKey) {
      return;
    }
    unawaited(
      ref
          .read(providersControllerProvider.notifier)
          .refreshLocalRuntimeSilently(),
    );
  }

  void _selectModel(TaskType task, Route route) {
    ref.read(sessionControllerProvider.notifier).setTemporaryRoute(task, route);
    for (final provider in ref.read(sessionControllerProvider).providers) {
      if (provider.providerId != route.providerId ||
          provider.adapterType != AdapterType.llama_cpp_local) {
        continue;
      }
      unawaited(
        ref
            .read(providersControllerProvider.notifier)
            .loadLocalProvider(provider, modelId: route.modelId),
      );
      return;
    }
  }

  Future<void> _unloadLocalRuntime() async {
    final returned = await ref
        .read(providersControllerProvider.notifier)
        .unloadLocalRuntime();
    if (!mounted) return;
    final unloaded =
        returned != null &&
        (returned.status == 'unloaded' || returned.status == 'idle');
    final message = unloaded
        ? '已卸载本地模型，显存与内存已释放'
        : ref.read(providersControllerProvider).error ?? '本地模型卸载失败，请稍后重试';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _localUnloadButton(ProvidersEditState providersState) {
    const buttonKey = Key('topbar-unload-local-model');
    const spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
    final runtime = providersState.localRuntime;
    if (runtime?.status == 'loading') {
      return Tooltip(
        message: '本地模型正在加载，请等待加载完成后卸载',
        child: FilledButton.tonalIcon(
          key: buttonKey,
          onPressed: null,
          icon: spinner,
          label: const Text('本地加载中…'),
        ),
      );
    }
    if (runtime != null && runtime.status == 'ready') {
      return Tooltip(
        message:
            '已加载：${runtime.loadedModelName ?? runtime.loadedModelId ?? '本地模型'}'
            '（${runtime.activeDevice ?? 'CPU'}）· 点击一键释放显存与内存',
        child: FilledButton.tonalIcon(
          key: buttonKey,
          onPressed: providersState.localBusy ? null : _unloadLocalRuntime,
          icon: providersState.localBusy
              ? spinner
              : const Icon(Icons.eject_rounded),
          label: Text(providersState.localBusy ? '卸载中…' : '卸载本地模型'),
        ),
      );
    }
    return Tooltip(
      message: '当前暂无已加载的本地模型，开始翻译后将自动加载；加载后可在此一键卸载释放显存',
      child: OutlinedButton.icon(
        key: buttonKey,
        onPressed: null,
        icon: const Icon(Icons.memory_outlined),
        label: const Text('本地未加载'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SessionState>(sessionControllerProvider, _handleSessionChanged);
    final task = widget.task;
    final session = ref.watch(sessionControllerProvider);
    final sessionController = ref.read(sessionControllerProvider.notifier);
    final route = task == null ? null : sessionController.routeFor(task);
    ProviderDto? provider;
    for (final item in session.providers) {
      if (item.providerId == route?.providerId) provider = item;
    }
    final providersState = ref.watch(providersControllerProvider);
    final localRuntime = providersState.localRuntime;
    final showLocalUnload =
        localRuntime?.status == 'ready' ||
        localRuntime?.status == 'loading' ||
        provider?.adapterType == AdapterType.llama_cpp_local;
    final privacy = RoutePrivacyResolver.resolve(
      backendMode: session.info?.mode == 'remote'
          ? BackendMode.remote
          : BackendMode.sidecar,
      isLocal: provider?.isLocal ?? false,
      baseUrl: provider?.baseUrl,
      proxy: provider?.proxy,
      detectorProvider: session.settings.detectorProvider,
    );
    final (healthColor, healthLabel) = switch (session.status) {
      SessionStatus.ready => (Colors.green, '已连接'),
      SessionStatus.degraded => (Colors.orange, '降级'),
      SessionStatus.recovering ||
      SessionStatus.starting => (Colors.orange, '恢复中'),
      SessionStatus.failed => (Colors.red, '不可用'),
    };
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Text(session.info?.mode == 'remote' ? '远程后端' : '选择模型'),
              const SizedBox(width: 12),
              PopupMenuButton<Route>(
                enabled: session.providers.isNotEmpty && task != null,
                onSelected: (value) => _selectModel(task!, value),
                itemBuilder: (_) => [
                  for (final item in session.providers)
                    for (final model in item.models)
                      PopupMenuItem(
                        value: Route(
                          providerId: item.providerId,
                          modelId: model.modelId,
                        ),
                        child: Text(
                          '${item.name} · ${sessionController.modelDisplayName(item.providerId, model.modelId)}',
                        ),
                      ),
                ],
                child: Chip(
                  label: Text(
                    route == null
                        ? '场景模型：未配置'
                        : '${provider?.name ?? 'Provider'} · ${sessionController.modelDisplayName(route.providerId, route.modelId)}',
                  ),
                ),
              ),
              if (task != null) ...[
                const SizedBox(width: 12),
                Tooltip(
                  message: '关闭：更快响应；开启：更强推理与准确度',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.psychology_outlined, size: 18),
                      const SizedBox(width: 4),
                      const Text('深度思考'),
                      Switch(
                        key: const Key('thinking-switch'),
                        value: session.thinkingEnabled,
                        onChanged: ref
                            .read(sessionControllerProvider.notifier)
                            .setThinkingEnabled,
                      ),
                    ],
                  ),
                ),
              ],
              if (showLocalUnload) ...[
                const SizedBox(width: 12),
                _localUnloadButton(providersState),
              ],
              const SizedBox(width: 12),
              PrivacyRouteBadge(route: privacy),
              const SizedBox(width: 12),
              IconButton(
                tooltip: '健康诊断：$healthLabel',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: Text('文鳐 · 后端诊断（$healthLabel）'),
                    content: SelectableText(
                      '版本 ${session.health?.appVersion ?? '0.1.0-alpha3'}\n'
                      'API ${session.health?.apiVersion ?? '-'}\n'
                      'DB ${session.health?.db ?? '-'}\nTypst ${session.health?.typstAvailable ?? false}\n'
                      '信任域 ${session.trustDomainKey}',
                    ),
                  ),
                ),
                icon: Icon(Icons.circle, color: healthColor, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _DrawerContents extends StatelessWidget {
  const _DrawerContents({required this.index});
  final int index;
  @override
  Widget build(BuildContext context) => index == 2
      ? const DocumentTaskDrawer()
      : HistoryDrawer(taskType: index == 0 ? TaskType.word : TaskType.text);
}
