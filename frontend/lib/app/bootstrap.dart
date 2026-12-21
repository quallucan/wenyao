import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
      Future.microtask(() {
        final controller = ref.read(sessionControllerProvider.notifier);
        if (controller.isBootstrapping ||
            ref.read(sessionControllerProvider).isReady) {
          return;
        }
        controller.bootstrap();
      });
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
        label: '文鳐 正在启动',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/icons/app_icon.png',
              width: 84,
              height: 84,
              filterQuality: FilterQuality.high,
            ),
            const SizedBox(height: 12),
            Text('文鳐', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              '0.1.0-alpha1',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            const CircularProgressIndicator(),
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
  Widget build(BuildContext context, WidgetRef ref) {
    final missingSidecar =
        diagnostic.contains('ai-translator-backend') ||
        diagnostic.contains('系统找不到指定的文件') ||
        diagnostic.contains('No such file or directory');
    return Scaffold(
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
                if (missingSidecar) ...[
                  const SizedBox(height: 12),
                  const Text(
                    '未找到本地后端程序（ai-translator-backend）。请确认它位于应用目录的 backend 子目录中，或改用远程后端。',
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () =>
                      ref.read(sessionControllerProvider.notifier).restart(),
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('重新启动'),
                ),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => const _RecoveryModeDialog(),
                  ),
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
}

final class _RecoveryModeDialog extends ConsumerStatefulWidget {
  const _RecoveryModeDialog();

  @override
  ConsumerState<_RecoveryModeDialog> createState() =>
      _RecoveryModeDialogState();
}

final class _RecoveryModeDialogState
    extends ConsumerState<_RecoveryModeDialog> {
  final _url = TextEditingController(text: 'https://');
  final _bearer = TextEditingController();
  BackendModePreference _mode = BackendModePreference.sidecar;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _bearer.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final uri = Uri.tryParse(_url.text.trim());
    if (_mode == BackendModePreference.remote &&
        (uri == null || uri.scheme != 'https' || _bearer.text.isEmpty)) {
      setState(() => _error = '需要 HTTPS URL 与新 Bearer');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final sessions = ref.read(sessionControllerProvider.notifier);
    try {
      if (_mode == BackendModePreference.remote) {
        final reference = 'remote:${uri!.origin}';
        await sessions.saveRemoteCredential(reference, _bearer.text);
        _bearer.clear();
        await sessions.switchMode(
          ClientBootstrap(
            mode: BackendModePreference.remote,
            remoteUrl: uri.origin,
            credentialReference: reference,
          ),
        );
      } else {
        await sessions.switchMode(
          const ClientBootstrap(mode: BackendModePreference.sidecar),
        );
      }
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = '凭证保存或模式切换失败，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('切换运行模式'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RadioListTile<BackendModePreference>(
              value: BackendModePreference.sidecar,
              groupValue: _mode,
              onChanged: _submitting
                  ? null
                  : (value) => setState(() => _mode = value!),
              title: const Text('本地 Sidecar'),
              subtitle: const Text('启动随应用提供的本地后端'),
            ),
            RadioListTile<BackendModePreference>(
              value: BackendModePreference.remote,
              groupValue: _mode,
              onChanged: _submitting
                  ? null
                  : (value) => setState(() => _mode = value!),
              title: const Text('远程后端'),
              subtitle: const Text('HTTPS URL + 只写 Bearer Token'),
            ),
            if (_mode == BackendModePreference.remote) ...[
              TextField(
                controller: _url,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Remote HTTPS Base URL',
                ),
              ),
              TextField(
                controller: _bearer,
                enabled: !_submitting,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Remote Bearer（只写，存入系统凭证库）',
                ),
              ),
              const SizedBox(height: 8),
              const Text('Bearer 仅用于写入系统凭证库，不会回显或保存到界面配置。'),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_submitting) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _submitting ? null : _apply,
        child: const Text('应用并切换'),
      ),
    ],
  );
}
