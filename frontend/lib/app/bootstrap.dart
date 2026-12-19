import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final class BootstrapGate extends ConsumerStatefulWidget {
  const BootstrapGate({super.key, required this.child, this.autoStart = true});
  final Widget child;
  final bool autoStart;
  @override
  ConsumerState<BootstrapGate> createState() => _BootstrapGateState();
}

final class _BootstrapGateState extends ConsumerState<BootstrapGate> {
  bool _started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.autoStart && !_started) {
      _started = true;
      Future.microtask(
        () => ref.read(sessionControllerProvider.notifier).bootstrap(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    return switch (session.status) {
      SessionStatus.starting ||
      SessionStatus.recovering => const _StartupView(),
      SessionStatus.failed => _RecoveryView(diagnostic: session.diagnostic),
      SessionStatus.ready || SessionStatus.degraded => widget.child,
    };
  }
}

final class _StartupView extends StatelessWidget {
  const _StartupView();
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Semantics(
        liveRegion: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在连接 AI Translator 后端…'),
          ],
        ),
      ),
    ),
  );
}

final class _RecoveryView extends ConsumerWidget {
  const _RecoveryView({required this.diagnostic});
  final String diagnostic;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.cloud_off,
                size: 56,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                '后端连接需要恢复',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const Text('Sidecar 多次启动失败、数据库锁定或远程鉴权失败时，不会自动重发任何翻译请求。'),
              const SizedBox(height: 12),
              SelectableText(diagnostic.isEmpty ? '暂无脱敏诊断。' : diagnostic),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () =>
                    ref.read(sessionControllerProvider.notifier).restart(),
                icon: const Icon(Icons.restart_alt),
                label: const Text('重新启动'),
              ),
              TextButton(
                onPressed: () => context.go('/settings/runtime'),
                child: const Text('切换模式 / 前往设置'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: diagnostic));
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('已复制脱敏诊断')));
                },
                icon: const Icon(Icons.copy),
                label: const Text('复制脱敏诊断'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
