import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class ProvidersPanel extends ConsumerWidget {
  const ProvidersPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final state = ref.watch(providersControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            Text('模型提供商', style: Theme.of(context).textTheme.titleLarge),
            FilledButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const ProviderEditDialog(),
              ),
              icon: const Icon(Icons.add),
              label: const Text('新增 Provider'),
            ),
          ],
        ),
        if (state.error != null)
          ErrorFeedbackBanner(
            feedback: ErrorFeedback(
              message: state.error!,
              tier: FeedbackTier.banner,
              action: '修正后重试',
            ),
          ),
        for (final provider in session.providers)
          Card(
            child: ExpansionTile(
              title: Text('${provider.name} · ${provider.adapterType.name}'),
              subtitle: Text(
                '${Uri.tryParse(provider.baseUrl)?.host ?? provider.baseUrl} · '
                '${provider.isLocal ? '本机' : '云端'} · ${provider.models.length} 模型 · '
                '${provider.hasApiKey ? '已保存 …${provider.keyLast4 ?? ''}' : '无密钥'}',
              ),
              children: [
                if (provider.headerNames.isNotEmpty)
                  Text('秘密头：${provider.headerNames.join(', ')}（值不可读）'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => ProviderEditDialog(original: provider),
                      ),
                      child: const Text('编辑'),
                    ),
                    TextButton(
                      onPressed: () => _test(context, ref, provider),
                      child: const Text('连通性测试（可能计费）'),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(providersControllerProvider.notifier)
                          .fetchModels(provider),
                      child: const Text('拉取模型'),
                    ),
                    TextButton(
                      onPressed: () => _delete(context, ref, provider),
                      child: const Text('删除'),
                    ),
                  ],
                ),
                if (state.diagnosticsByProvider[provider.providerId] != null)
                  Text(
                    'ok=${state.diagnosticsByProvider[provider.providerId]!.ok} · ${state.diagnosticsByProvider[provider.providerId]!.latencyMs}ms · TTFT ${state.diagnosticsByProvider[provider.providerId]!.ttftMs ?? '-'}ms',
                  ),
                if (state.modelsByProvider[provider.providerId] != null) ...[
                  for (final model
                      in state.modelsByProvider[provider.providerId]!.items)
                    Text('${model.modelId} · ${model.origin.name}'),
                  for (final warning
                      in state.modelsByProvider[provider.providerId]!.warnings)
                    ErrorFeedbackBanner(
                      feedback: ErrorFeedbackMapper.fromWarning(warning.code),
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  static Future<void> _test(
    BuildContext context,
    WidgetRef ref,
    ProviderDto provider,
  ) async {
    final model = await showDialog<String>(
      context: context,
      builder: (_) {
        final controller = TextEditingController(
          text: provider.models.isEmpty ? '' : provider.models.first.modelId,
        );
        return AlertDialog(
          title: const Text('真实鉴权测试（固定短输入，可能计费）'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(labelText: 'model_id'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('确认测试'),
            ),
          ],
        );
      },
    );
    if (model != null && model.isNotEmpty) {
      await ref
          .read(providersControllerProvider.notifier)
          .testProvider(provider, model);
    }
  }

  static Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ProviderDto provider,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('删除 ${provider.name}'),
        content: const Text('仍被场景路由或未完成任务引用时，后端将返回 409，前端不会伪装删除成功。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true)
      await ref
          .read(providersControllerProvider.notifier)
          .deleteProvider(provider);
  }
}

final class ProviderEditDialog extends ConsumerStatefulWidget {
  const ProviderEditDialog({super.key, this.original});
  final ProviderDto? original;
  @override
  ConsumerState<ProviderEditDialog> createState() => _ProviderEditDialogState();
}

final class _ProviderEditDialogState extends ConsumerState<ProviderEditDialog> {
  late final TextEditingController name;
  late final TextEditingController baseUrl;
  late final TextEditingController apiKey;
  late final TextEditingController headers;
  late final TextEditingController models;
  late final TextEditingController proxyUrl;
  late AdapterType adapter;
  late bool isLocal;
  late bool enabled;
  ProxyMode proxyMode = ProxyMode.direct;
  bool clearKey = false;
  bool clearHeaders = false;
  bool reauthorized = false;
  @override
  void initState() {
    super.initState();
    final original = widget.original;
    name = TextEditingController(text: original?.name ?? '');
    baseUrl = TextEditingController(text: original?.baseUrl ?? 'https://');
    apiKey = TextEditingController();
    headers = TextEditingController();
    models = TextEditingController(
      text: original?.models.map((m) => m.modelId).join(', ') ?? '',
    );
    proxyUrl = TextEditingController(text: original?.proxy?.url ?? '');
    adapter = original?.adapterType ?? AdapterType.openai_compatible;
    isLocal = original?.isLocal ?? false;
    enabled = original?.enabled ?? true;
    proxyMode = original?.proxy?.mode ?? ProxyMode.direct;
  }

  @override
  void dispose() {
    for (final controller in [name, baseUrl, apiKey, headers, models, proxyUrl])
      controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.original == null ? '新增 Provider' : '编辑 ${widget.original!.name}',
    ),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            DropdownButtonFormField<AdapterType>(
              value: adapter,
              decoration: const InputDecoration(labelText: 'Adapter'),
              items: AdapterType.values
                  .map((v) => DropdownMenuItem(value: v, child: Text(v.name)))
                  .toList(),
              onChanged: (v) => setState(() => adapter = v ?? adapter),
            ),
            TextField(
              controller: baseUrl,
              decoration: const InputDecoration(labelText: 'Base URL（含版本根）'),
            ),
            SwitchListTile(
              value: isLocal,
              onChanged: (v) => setState(() => isLocal = v),
              title: const Text('本机回环模型'),
            ),
            SwitchListTile(
              value: enabled,
              onChanged: (v) => setState(() => enabled = v),
              title: const Text('启用'),
            ),
            DropdownButtonFormField<ProxyMode>(
              value: proxyMode,
              decoration: const InputDecoration(labelText: '代理'),
              items: ProxyMode.values
                  .map((v) => DropdownMenuItem(value: v, child: Text(v.name)))
                  .toList(),
              onChanged: (v) => setState(() => proxyMode = v ?? proxyMode),
            ),
            if (proxyMode == ProxyMode.manual)
              TextField(
                controller: proxyUrl,
                decoration: const InputDecoration(labelText: '无凭证代理 URL'),
              ),
            TextField(
              controller: apiKey,
              obscureText: true,
              maxLength: 4096,
              decoration: const InputDecoration(
                labelText: 'API Key（空白=省略保留；不会回填）',
              ),
            ),
            if (widget.original?.hasApiKey == true)
              CheckboxListTile(
                value: clearKey,
                onChanged: (v) => setState(() => clearKey = v ?? false),
                title: const Text('显式清除 API Key（api_key=null）'),
              ),
            TextField(
              controller: headers,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '自定义头 X-Name:secret（每行一个，完整替换）',
                helperText: '省略保留；清空全部传 {}；修改时需重输所有保留项，受保护头与 CR/LF 被拒绝',
              ),
            ),
            if (widget.original?.headerNames.isNotEmpty == true)
              CheckboxListTile(
                value: clearHeaders,
                onChanged: (v) => setState(() => clearHeaders = v ?? false),
                title: const Text('清空全部秘密头（headers={}）'),
              ),
            TextField(
              controller: models,
              decoration: const InputDecoration(labelText: '模型 ID（逗号分隔，可手动录入）'),
            ),
            if (widget.original != null &&
                (widget.original!.hasApiKey ||
                    widget.original!.headerNames.isNotEmpty))
              CheckboxListTile(
                value: reauthorized,
                onChanged: (v) => setState(() => reauthorized = v ?? false),
                title: const Text('连接变化时已重新提交或显式清除全部秘密'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('先保存')),
    ],
  );
  Future<void> _save() async {
    final headerMap = <String, String>{};
    for (final line in headers.text.split('\n')) {
      if (line.trim().isEmpty) continue;
      final colon = line.indexOf(':');
      if (colon <= 0) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('秘密头格式应为 Name:value')));
        return;
      }
      headerMap[line.substring(0, colon).trim()] = line
          .substring(colon + 1)
          .trim();
    }
    final profileList = models.text
        .split(',')
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty)
        .map((id) => ModelProfile(modelId: id, contextWindow: 8192))
        .toList();
    final write = ProviderWrite(
      name: name.text.trim(),
      adapterType: adapter,
      baseUrl: baseUrl.text.trim(),
      isLocal: isLocal,
      enabled: enabled,
      proxy: proxyMode == ProxyMode.direct && widget.original?.proxy == null
          ? null
          : ProxyConfig(
              mode: proxyMode,
              url: proxyMode == ProxyMode.manual ? proxyUrl.text.trim() : null,
            ),
      models: profileList,
      apiKey: clearKey
          ? null
          : apiKey.text.isEmpty
          ? undefined
          : apiKey.text,
      headers: clearHeaders
          ? <String, String>{}
          : headerMap.isEmpty
          ? undefined
          : headerMap,
    );
    await ref
        .read(providersControllerProvider.notifier)
        .saveProvider(
          write,
          original: widget.original,
          reauthorized: reauthorized,
        );
    if (mounted) Navigator.pop(context);
  }
}

final class ScenarioRoutesPanel extends ConsumerWidget {
  const ScenarioRoutesPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final providers = ref.watch(sessionControllerProvider).providers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('场景模型路由', style: Theme.of(context).textTheme.titleLarge),
        const Text('优先级：请求临时覆盖 → 场景绑定 → 全局默认；备用换模仍需每次确认。'),
        for (final slot in [
          'default',
          'word',
          'text',
          'document',
          'quota_fallback',
        ])
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(child: Text(slot)),
                  Expanded(
                    flex: 2,
                    child: DropdownButton<Route?>(
                      isExpanded: true,
                      value: switch (slot) {
                        'default' => settings.routes.defaultRoute,
                        'word' => settings.routes.word,
                        'text' => settings.routes.text,
                        'document' => settings.routes.document,
                        _ => settings.routes.quotaFallback,
                      },
                      items: [
                        const DropdownMenuItem<Route?>(
                          value: null,
                          child: Text('未绑定'),
                        ),
                        for (final provider in providers)
                          for (final model in provider.models)
                            DropdownMenuItem<Route?>(
                              value: Route(
                                providerId: provider.providerId,
                                modelId: model.modelId,
                              ),
                              child: Text(
                                '${provider.name} / ${model.modelId} · ${provider.isLocal ? '本机' : '外部'}',
                              ),
                            ),
                      ],
                      onChanged: (route) => ref
                          .read(settingsControllerProvider.notifier)
                          .setRoute(slot, route),
                    ),
                  ),
                ],
              ),
            ),
          ),
        FilledButton(
          onPressed: () {
            try {
              SettingsController.validateRoutes(settings.routes, providers);
              ref.read(settingsControllerProvider.notifier).save();
            } on FormatException catch (error) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(error.message)));
            }
          },
          child: const Text('保存路由'),
        ),
      ],
    );
  }
}
