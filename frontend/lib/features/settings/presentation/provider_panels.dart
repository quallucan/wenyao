import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/routing/route_options.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/features/settings/presentation/settings_row.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

String adapterDisplayLabel(AdapterType adapter) => switch (adapter) {
  AdapterType.openai_compatible => 'OpenAI兼容',
  AdapterType.anthropic => 'Anthropic',
  AdapterType.gemini => 'Google Gemini',
  AdapterType.mistral_ocr => 'Mistral OCR（专用）',
  AdapterType.mineru_ocr => 'MinerU 本地 OCR（专用）',
  AdapterType.llama_cpp_local => '内置 llama.cpp（本地 GGUF）',
};

String localDeviceModeDisplayLabel(LocalDeviceMode mode) => switch (mode) {
  LocalDeviceMode.auto => '自动（优先独立 GPU，显存不足自动回退 CPU）',
  LocalDeviceMode.gpu => 'GPU 加速（CUDA / Vulkan / Metal）',
  LocalDeviceMode.cpu => '纯 CPU 运行',
};

String proxyModeDisplayLabel(ProxyMode mode) => switch (mode) {
  ProxyMode.direct => '直连',
  ProxyMode.system => '跟随系统代理',
  ProxyMode.manual => '手动代理',
};

String modelOriginDisplayLabel(ModelOrigin origin) => switch (origin) {
  ModelOrigin.remote => '远端',
  ModelOrigin.configured => '已配置',
  ModelOrigin.both => '已配置（远端可用）',
};

String _folderDisplayName(String directoryPath) => directoryPath
    .replaceAll('\\', '/')
    .replaceFirst(RegExp(r'/+$'), '')
    .split('/')
    .last;

String _formatTokenCount(int tokens) => tokens.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
  (match) => '${match[1]},',
);

int _derivedMaxTokens(int contextWindow) {
  if (contextWindow <= 1) return 1;
  final derived = (contextWindow ~/ 4).clamp(1024, 16384);
  return derived < contextWindow ? derived : contextWindow - 1;
}

int _clampMaxTokensBelowContext(int maxTokens, int contextWindow) {
  if (contextWindow <= 1) return 1;
  return maxTokens.clamp(1, contextWindow - 1);
}

final class ProviderPreset {
  const ProviderPreset({
    required this.name,
    required this.baseUrl,
    required this.adapter,
    required this.isLocal,
    this.models = const [],
    this.modelDisplayNames = const {},
  });
  final String name;
  final String baseUrl;
  final AdapterType adapter;
  final bool isLocal;
  final List<ModelProfile> models;
  final Map<String, String> modelDisplayNames;
}

const localGgufProviderPreset = ProviderPreset(
  name: '内置 llama.cpp 本地模型（GGUF 模型文件夹 / 单文件）',
  baseUrl: 'http://127.0.0.1/v1',
  adapter: AdapterType.llama_cpp_local,
  isLocal: true,
);

const providerPresets = <ProviderPreset>[
  ProviderPreset(
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'Kimi (Moonshot)',
    baseUrl: 'https://api.moonshot.cn/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'Anthropic (Claude)',
    baseUrl: 'https://api.anthropic.com/v1',
    adapter: AdapterType.anthropic,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    adapter: AdapterType.gemini,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'SiliconFlow 硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
  ),
  ProviderPreset(
    name: 'Ollama（本地）',
    baseUrl: 'http://127.0.0.1:11434/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: true,
  ),
  ProviderPreset(
    name: 'llama.cpp（本地）',
    baseUrl: 'http://127.0.0.1:8080/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: true,
  ),
];

const ocrProviderPresets = <ProviderPreset>[
  ProviderPreset(
    name: 'SiliconFlow DeepSeek-OCR（硅基流动）',
    baseUrl: 'https://api.siliconflow.cn/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
    models: [
      ModelProfile(modelId: 'deepseek-ai/DeepSeek-OCR', contextWindow: 128000),
      ModelProfile(
        modelId: 'Qwen/Qwen2.5-VL-72B-Instruct',
        contextWindow: 128000,
      ),
    ],
    modelDisplayNames: {
      'deepseek-ai/DeepSeek-OCR': 'DeepSeek-OCR',
      'Qwen/Qwen2.5-VL-72B-Instruct': 'Qwen2.5-VL 72B',
    },
  ),
  ProviderPreset(
    name: 'Mistral OCR（官方专用文档 OCR）',
    baseUrl: 'https://api.mistral.ai/v1',
    adapter: AdapterType.mistral_ocr,
    isLocal: false,
    models: [
      ModelProfile(modelId: 'mistral-ocr-latest', contextWindow: 128000),
    ],
    modelDisplayNames: {'mistral-ocr-latest': 'Mistral OCR Latest'},
  ),
  ProviderPreset(
    name: '阿里云百炼 Qwen-VL-OCR',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
    models: [
      ModelProfile(modelId: 'qwen-vl-ocr-latest', contextWindow: 128000),
      ModelProfile(modelId: 'qwen-vl-max-latest', contextWindow: 128000),
    ],
    modelDisplayNames: {
      'qwen-vl-ocr-latest': 'Qwen-VL-OCR',
      'qwen-vl-max-latest': 'Qwen-VL-Max',
    },
  ),
  ProviderPreset(
    name: '智谱 GLM-OCR / 视觉平台',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    adapter: AdapterType.openai_compatible,
    isLocal: false,
    models: [
      ModelProfile(modelId: 'glm-4v-flash', contextWindow: 128000),
      ModelProfile(modelId: 'glm-4v-plus', contextWindow: 128000),
    ],
    modelDisplayNames: {
      'glm-4v-flash': 'GLM-4V Flash',
      'glm-4v-plus': 'GLM-4V Plus',
    },
  ),
  ProviderPreset(
    name: 'Ollama 本地 OCR（隐私离线）',
    baseUrl: 'http://127.0.0.1:11434/v1',
    adapter: AdapterType.openai_compatible,
    isLocal: true,
    models: [
      ModelProfile(modelId: 'deepseek-ocr', contextWindow: 128000),
      ModelProfile(modelId: 'qwen2.5vl:7b', contextWindow: 128000),
    ],
    modelDisplayNames: {
      'deepseek-ocr': 'DeepSeek-OCR (本地)',
      'qwen2.5vl:7b': 'Qwen2.5-VL 7B (本地)',
    },
  ),
  ProviderPreset(
    name: 'MinerU 本地 PDF OCR（隐私离线）',
    baseUrl: 'http://127.0.0.1:8000',
    adapter: AdapterType.mineru_ocr,
    isLocal: true,
    models: [ModelProfile(modelId: 'mineru-pipeline', contextWindow: 128000)],
    modelDisplayNames: {'mineru-pipeline': 'MinerU Pipeline'},
  ),
];

const customProviderPreset = ProviderPreset(
  name: '',
  baseUrl: '',
  adapter: AdapterType.openai_compatible,
  isLocal: false,
);

final class ProvidersPanel extends ConsumerStatefulWidget {
  const ProvidersPanel({super.key});

  @override
  ConsumerState<ProvidersPanel> createState() => _ProvidersPanelState();
}

final class _ProvidersPanelState extends ConsumerState<ProvidersPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(providersControllerProvider.notifier)
          .refreshLocalRuntimeSilently();
    });
  }

  Future<void> _addProvider(BuildContext context) async {
    final preset = await showDialog<ProviderPreset>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('选择模型提供商'),
        content: SizedBox(
          width: 420,
          height: 560,
          child: ListView(
            children: [
              ListTile(
                key: const Key('preset-local-gguf'),
                leading: const Icon(Icons.memory),
                title: Text(localGgufProviderPreset.name),
                subtitle: const Text(
                  '设置本地模型文件夹自动解析全部 .gguf（也兼容单文件），推荐 Qwen3.5 / MiniCPM 5 系列',
                ),
                onTap: () =>
                    Navigator.of(dialogContext).pop(localGgufProviderPreset),
              ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text('通用与视觉大模型提供商'),
              ),
              for (final preset in providerPresets)
                ListTile(
                  title: Text(preset.name),
                  subtitle: Text(preset.baseUrl),
                  onTap: () => Navigator.of(dialogContext).pop(preset),
                ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('预配置 OCR 专用模型提供商（一键填入官方地址与预置 OCR 模型）'),
              ),
              for (final preset in ocrProviderPresets)
                ListTile(
                  leading: const Icon(Icons.document_scanner_outlined),
                  title: Text(preset.name),
                  subtitle: Text(preset.baseUrl),
                  onTap: () => Navigator.of(dialogContext).pop(preset),
                ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('自定义提供商（手动填写）'),
              ),
              ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('自定义提供商'),
                onTap: () =>
                    Navigator.of(dialogContext).pop(customProviderPreset),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (preset == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ProviderEditDialog(preset: preset),
    );
  }

  @override
  Widget build(BuildContext context) {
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
              onPressed: () => _addProvider(context),
              icon: const Icon(Icons.add),
              label: const Text('新增 Provider'),
            ),
            if (state.localRuntime?.status == 'ready')
              OutlinedButton.icon(
                key: const Key('settings-quick-unload-local-model'),
                onPressed: state.localBusy
                    ? null
                    : () => ref
                          .read(providersControllerProvider.notifier)
                          .unloadLocalRuntime(),
                icon: state.localBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.eject_rounded),
                label: Text(state.localBusy ? '卸载中…' : '一键卸载本地模型'),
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
              onExpansionChanged: (expanded) {
                if (expanded &&
                    provider.adapterType == AdapterType.llama_cpp_local) {
                  ref
                      .read(providersControllerProvider.notifier)
                      .refreshLocalRuntime();
                }
              },
              title: Text(
                '${provider.name} · ${adapterDisplayLabel(provider.adapterType)}',
              ),
              subtitle: Text(
                '${Uri.tryParse(provider.baseUrl)?.host ?? provider.baseUrl} · '
                '${provider.isLocal ? '本地模型' : '云端'} · ${provider.models.length} 模型 · '
                '${provider.hasApiKey ? '已保存 …${provider.keyLast4 ?? ''}' : '无密钥'}',
              ),
              children: [
                if (provider.adapterType == AdapterType.llama_cpp_local)
                  _LocalProviderRuntimeDetails(provider: provider),
                if (provider.headerNames.isNotEmpty)
                  Text('秘密头：${provider.headerNames.join(', ')}（值不可读）'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (dialogContext) =>
                            ProviderEditDialog(original: provider),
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
                      child: Text(
                        provider.adapterType == AdapterType.llama_cpp_local &&
                                provider.localEngine != null &&
                                !provider.localEngine!.modelPath
                                    .toLowerCase()
                                    .endsWith('.gguf')
                            ? '扫描新模型 / 拉取模型'
                            : '拉取模型',
                      ),
                    ),
                    TextButton(
                      onPressed: () => _delete(context, ref, provider),
                      child: const Text('删除'),
                    ),
                  ],
                ),
                if (state.diagnosticsByProvider[provider.providerId] != null)
                  Text(
                    state.diagnosticsByProvider[provider.providerId]!.ok
                        ? '连接正常 · 延迟 ${state.diagnosticsByProvider[provider.providerId]!.latencyMs}ms · 首字 TTFT ${state.diagnosticsByProvider[provider.providerId]!.ttftMs ?? '-'}ms'
                        : '连接失败 · 延迟 ${state.diagnosticsByProvider[provider.providerId]!.latencyMs}ms · 首字 TTFT ${state.diagnosticsByProvider[provider.providerId]!.ttftMs ?? '-'}ms',
                  ),
                if (state.modelsByProvider[provider.providerId] != null) ...[
                  for (final model
                      in state.modelsByProvider[provider.providerId]!.items)
                    Text(
                      '${model.modelId} · ${modelOriginDisplayLabel(model.origin)}',
                    ),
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
      builder: (dialogContext) {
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
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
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
      builder: (dialogContext) => AlertDialog(
        title: Text('删除 ${provider.name}'),
        content: const Text('仍被场景路由或未完成任务引用时，后端将返回 409，前端不会伪装删除成功。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(providersControllerProvider.notifier)
          .deleteProvider(provider);
    }
  }
}

final class _LocalProviderRuntimeDetails extends ConsumerStatefulWidget {
  const _LocalProviderRuntimeDetails({required this.provider});
  final ProviderDto provider;

  @override
  ConsumerState<_LocalProviderRuntimeDetails> createState() =>
      _LocalProviderRuntimeDetailsState();
}

final class _LocalProviderRuntimeDetailsState
    extends ConsumerState<_LocalProviderRuntimeDetails> {
  String? selectedModelId;

  @override
  void initState() {
    super.initState();
    selectedModelId = widget.provider.models.isEmpty
        ? null
        : widget.provider.models.first.modelId;
  }

  @override
  void didUpdateWidget(covariant _LocalProviderRuntimeDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.provider.models.any(
      (model) => model.modelId == selectedModelId,
    )) {
      selectedModelId = widget.provider.models.isEmpty
          ? null
          : widget.provider.models.first.modelId;
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final state = ref.watch(providersControllerProvider);
    final engine = provider.localEngine;
    final runtime = state.localRuntime;
    final loaded = runtime?.isLoadedFor(provider.providerId) ?? false;
    final activeDescription = [
      if (runtime?.activeBackend != null) runtime!.activeBackend!,
      if (runtime?.activeDevice != null) runtime!.activeDevice!,
      if (runtime?.activeCtxSize != null)
        '上下文 ${_formatTokenCount(runtime!.activeCtxSize!)}',
    ].join(' · ');
    final isSingleFile =
        engine != null && engine.modelPath.toLowerCase().endsWith('.gguf');
    final modelPathLabel = engine == null
        ? 'GGUF：未配置'
        : isSingleFile
        ? 'GGUF 文件：${path.basename(engine.modelPath)}'
        : '模型文件夹：${engine.modelPath}（已配置 ${provider.models.length} 个模型）';
    final loadedModel =
        runtime?.loadedModelName ?? runtime?.loadedModelId ?? '本地模型';
    final loadedDevice =
        runtime?.activeDevice ?? runtime?.activeBackend ?? 'CPU';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(modelPathLabel),
          if (engine != null)
            Text(
              '设备：${localDeviceModeDisplayLabel(engine.deviceMode)} · '
              '上下文 ${_formatTokenCount(engine.ctxSize)} · '
              'GPU 层数 ${engine.nGpuLayers}',
            ),
          Text(
            loaded
                ? provider.models.length > 1
                      ? '已加载：$loadedModel（$loadedDevice）'
                      : '已加载（${activeDescription.isEmpty ? loadedModel : activeDescription}）'
                : '未加载（按需自动启动）',
            key: Key('local-runtime-status-${provider.providerId}'),
          ),
          if (runtime?.errorMessage != null)
            Text(
              runtime!.errorMessage!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (provider.models.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('预热模型：'),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: Key('local-preload-model-${provider.providerId}'),
                      value: selectedModelId,
                      isDense: true,
                      items: [
                        for (final model in provider.models)
                          DropdownMenuItem(
                            value: model.modelId,
                            child: Text(
                              ref
                                  .read(sessionControllerProvider.notifier)
                                  .modelDisplayName(
                                    provider.providerId,
                                    model.modelId,
                                  ),
                            ),
                          ),
                      ],
                      onChanged: state.localBusy
                          ? null
                          : (value) => setState(() => selectedModelId = value),
                    ),
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: state.localBusy
                    ? null
                    : () => ref
                          .read(providersControllerProvider.notifier)
                          .loadLocalProvider(
                            provider,
                            modelId: selectedModelId,
                          ),
                icon: const Icon(Icons.play_arrow),
                label: const Text('预热加载模型'),
              ),
              OutlinedButton.icon(
                onPressed: state.localBusy || runtime?.status != 'ready'
                    ? null
                    : () => ref
                          .read(providersControllerProvider.notifier)
                          .unloadLocalRuntime(),
                icon: const Icon(Icons.stop),
                label: const Text('释放显存（卸载）'),
              ),
              IconButton(
                tooltip: '刷新本地运行状态',
                onPressed: state.localBusy
                    ? null
                    : () => ref
                          .read(providersControllerProvider.notifier)
                          .refreshLocalRuntime(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class ProviderEditDialog extends ConsumerStatefulWidget {
  const ProviderEditDialog({super.key, this.original, this.preset});
  final ProviderDto? original;
  final ProviderPreset? preset;
  @override
  ConsumerState<ProviderEditDialog> createState() => _ProviderEditDialogState();
}

final class _CustomHeadersResult {
  const _CustomHeadersResult(this.headers);
  final Map<String, String> headers;
}

final class _ProviderEditDialogState extends ConsumerState<ProviderEditDialog> {
  late final TextEditingController name;
  late final TextEditingController baseUrl;
  late final TextEditingController apiKey;
  late final TextEditingController proxyUrl;
  late final TextEditingController ggufPath;
  late final TextEditingController localCtxSize;
  late final TextEditingController localGpuLayers;
  late final TextEditingController localIdleUnload;
  late AdapterType adapter;
  late bool isLocal;
  late bool enabled;
  late ProviderDto? savedProvider;
  late List<ModelProfile> modelProfiles;
  late Map<String, String> displayNames;
  ProxyMode proxyMode = ProxyMode.direct;
  LocalDeviceMode localDeviceMode = LocalDeviceMode.auto;
  String? localDeviceId;
  String? localMmprojPath;
  int? localThreads;
  GgufInspectResponse? ggufInspection;
  GgufScanDirectoryResponse? folderScan;
  bool clearKey = false;
  bool saving = false;
  bool fetchingModels = false;
  bool inspectingGguf = false;
  bool ggufDragHover = false;
  String? formMessage;
  _CustomHeadersResult? pendingHeaders;

  bool get isLocalGguf => adapter == AdapterType.llama_cpp_local;

  @override
  void initState() {
    super.initState();
    savedProvider = widget.original;
    final preset = widget.preset;
    name = TextEditingController(
      text: widget.original?.name ?? preset?.name ?? '',
    );
    baseUrl = TextEditingController(
      text: widget.original?.baseUrl ?? preset?.baseUrl ?? '',
    );
    apiKey = TextEditingController();
    proxyUrl = TextEditingController(text: widget.original?.proxy?.url ?? '');
    adapter =
        widget.original?.adapterType ??
        preset?.adapter ??
        AdapterType.openai_compatible;
    isLocal = widget.original?.isLocal ?? preset?.isLocal ?? false;
    enabled = widget.original?.enabled ?? true;
    proxyMode = widget.original?.proxy?.mode ?? ProxyMode.direct;
    modelProfiles = [...?widget.original?.models, ...?preset?.models];
    displayNames = {...?preset?.modelDisplayNames};
    final localEngine = widget.original?.localEngine;
    ggufPath = TextEditingController(text: localEngine?.modelPath ?? '');
    localCtxSize = TextEditingController(
      text: '${localEngine?.ctxSize ?? 8192}',
    );
    localGpuLayers = TextEditingController(
      text: '${localEngine?.nGpuLayers ?? -1}',
    );
    localIdleUnload = TextEditingController(
      text: '${localEngine?.idleUnloadMinutes ?? 15}',
    );
    localDeviceMode = localEngine?.deviceMode ?? LocalDeviceMode.auto;
    localDeviceId = localEngine?.deviceId;
    localMmprojPath = localEngine?.mmprojPath;
    localThreads = localEngine?.threads;
    if (isLocalGguf) {
      isLocal = true;
      baseUrl.text = 'http://127.0.0.1/v1';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(providersControllerProvider.notifier).refreshLocalRuntime();
        }
      });
    }
    if (widget.original != null) {
      for (final model in modelProfiles) {
        final displayName = ref
            .read(sessionControllerProvider.notifier)
            .modelDisplayName(savedProvider!.providerId, model.modelId);
        if (displayName != model.modelId) {
          displayNames[model.modelId] = displayName;
        }
      }
    }
  }

  @override
  void dispose() {
    for (final controller in [
      name,
      baseUrl,
      apiKey,
      proxyUrl,
      ggufPath,
      localCtxSize,
      localGpuLayers,
      localIdleUnload,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String get baseUrlHint {
    if (isLocalGguf) return 'http://127.0.0.1/v1';
    if (adapter == AdapterType.mistral_ocr) {
      return 'https://api.mistral.ai/v1';
    }
    if (adapter == AdapterType.mineru_ocr) {
      return 'http://127.0.0.1:8000';
    }
    if (isLocal) return 'http://127.0.0.1:11434/v1';
    return switch (adapter) {
      AdapterType.openai_compatible => 'https://api.openai.com/v1',
      AdapterType.anthropic => 'https://api.anthropic.com/v1',
      AdapterType.gemini => 'https://generativelanguage.googleapis.com/v1beta',
      AdapterType.mistral_ocr => 'https://api.mistral.ai/v1',
      AdapterType.mineru_ocr => 'http://127.0.0.1:8000',
      AdapterType.llama_cpp_local => 'http://127.0.0.1/v1',
    };
  }

  String get _apiKeyHint {
    if (savedProvider?.hasApiKey == true) {
      if (clearKey) return '保存后将清除已保存的 API Key';
      final last4 = savedProvider?.keyLast4;
      final suffix = last4 != null && last4.isNotEmpty ? '（尾号 ****$last4）' : '';
      return '已保存$suffix，留空保持不变，输入新 Key 自动覆盖';
    }
    return isLocal ? '本机服务可留空' : '输入 API Key（保存后不回显，再次输入自动覆盖）';
  }

  String? get _apiKeyHelper {
    if (clearKey) return '保存后将清除已保存的 API Key';
    if (isLocal) return '本机服务可留空';
    return null;
  }

  String? get _connectionChangeWarning {
    final original = savedProvider;
    if (original == null) return null;
    final pending = ProvidersController.pendingSecretResubmission(
      original,
      _buildWrite(),
    );
    if (pending.keyRequired && pending.headersRequired) {
      return '接口地址、协议或代理已变更：为防旧凭证误发至新地址，请输入新 API Key（或勾选清除）并更新/清空自定义请求头。';
    }
    if (pending.keyRequired) {
      return '接口地址、协议或代理已变更：为防旧密钥误发至新地址，请输入新 API Key 或勾选“清除已保存的 API Key”。';
    }
    if (pending.headersRequired) {
      return '接口地址、协议或代理已变更：为防旧请求头误发至新地址，请重新提交或清空自定义请求头。';
    }
    return null;
  }

  String get headersStatus {
    final pending = pendingHeaders;
    if (pending != null) {
      return pending.headers.isEmpty
          ? '将清空'
          : '待提交 ${pending.headers.length} 项';
    }
    final count = savedProvider?.headerNames.length ?? 0;
    return count == 0 ? '未设置' : '已保存 $count 项';
  }

  Future<void> _editHeaders() async {
    final result = await showDialog<_CustomHeadersResult>(
      context: context,
      builder: (dialogContext) => _CustomHeadersDialog(
        savedNames: savedProvider?.headerNames ?? const [],
        pending: pendingHeaders?.headers,
      ),
    );
    if (result != null && mounted) {
      setState(() => pendingHeaders = result);
    }
  }

  Future<void> _editModel([int? index]) async {
    final original = index == null ? null : modelProfiles[index];
    ModelItem? discoveredModel;
    final providerId = savedProvider?.providerId;
    if (providerId != null) {
      final discovered = ref
          .read(providersControllerProvider)
          .modelsByProvider[providerId]
          ?.items;
      for (final item in discovered ?? const <ModelItem>[]) {
        if (item.modelId == original?.modelId) {
          discoveredModel = item;
          break;
        }
      }
    }
    final result =
        await showDialog<
          ({
            String modelId,
            String displayName,
            int contextWindow,
            int maxTokens,
          })
        >(
          context: context,
          builder: (dialogContext) => _ModelEditDialog(
            modelId: original?.modelId ?? '',
            displayName: original == null
                ? ''
                : displayNames[original.modelId] ?? '',
            contextWindow: original?.contextWindow ?? 256000,
            maxTokens: original?.maxTokens ?? 16384,
            providerContextWindow: discoveredModel?.contextWindow,
          ),
        );
    if (result == null || !mounted) return;
    final duplicate = modelProfiles.asMap().entries.any(
      (entry) => entry.key != index && entry.value.modelId == result.modelId,
    );
    if (duplicate) {
      setState(() => formMessage = '模型 ID 已存在，请勿重复添加。');
      return;
    }
    setState(() {
      if (index == null) {
        modelProfiles.add(
          ModelProfile(
            modelId: result.modelId,
            contextWindow: result.contextWindow,
            maxTokens: result.maxTokens,
          ),
        );
      } else {
        final oldId = modelProfiles[index].modelId;
        modelProfiles[index] = modelProfiles[index].copyWith(
          modelId: result.modelId,
          contextWindow: result.contextWindow,
          maxTokens: result.maxTokens,
        );
        displayNames.remove(oldId);
      }
      if (result.displayName.trim().isEmpty) {
        displayNames.remove(result.modelId);
      } else {
        displayNames[result.modelId] = result.displayName.trim();
      }
      formMessage = null;
    });
  }

  String _formatError(Object error) => switch (error) {
    final ApiException e => e.message,
    final FormatException e => e.message,
    final StateError e => e.message,
    _ => error.toString(),
  };

  LocalEngineConfig _buildLocalEngine() => LocalEngineConfig(
    modelPath: ggufPath.text.trim(),
    mmprojPath: localMmprojPath,
    deviceMode: localDeviceMode,
    deviceId: localDeviceId,
    nGpuLayers: int.tryParse(localGpuLayers.text.trim()) ?? -1,
    ctxSize: int.tryParse(localCtxSize.text.trim()) ?? 8192,
    threads: localThreads,
    idleUnloadMinutes: int.tryParse(localIdleUnload.text.trim()) ?? 15,
  );

  ProviderWrite _buildWrite() {
    final keyText = apiKey.text.trim();
    return ProviderWrite(
      name: name.text.trim(),
      adapterType: adapter,
      baseUrl: isLocalGguf ? 'http://127.0.0.1/v1' : baseUrl.text.trim(),
      isLocal: isLocalGguf ? true : isLocal,
      enabled: enabled,
      proxy: isLocalGguf
          ? null
          : proxyMode == ProxyMode.direct && savedProvider?.proxy == null
          ? null
          : ProxyConfig(
              mode: proxyMode,
              url: proxyMode == ProxyMode.manual ? proxyUrl.text.trim() : null,
            ),
      models: modelProfiles,
      apiKey: isLocalGguf
          ? undefined
          : clearKey
          ? null
          : keyText.isEmpty
          ? undefined
          : keyText,
      headers: isLocalGguf
          ? undefined
          : pendingHeaders == null
          ? undefined
          : pendingHeaders!.headers,
      localEngine: isLocalGguf
          ? _buildLocalEngine()
          : savedProvider?.localEngine != null
          ? null
          : undefined,
    );
  }

  Future<ProviderDto?> _saveProvider({required bool close}) async {
    if (name.text.trim().isEmpty || baseUrl.text.trim().isEmpty) {
      setState(() => formMessage = '请填写名称与 Base URL。');
      return null;
    }
    if (isLocalGguf) {
      final contextSize = int.tryParse(localCtxSize.text.trim());
      final gpuLayers = int.tryParse(localGpuLayers.text.trim());
      final idleMinutes = int.tryParse(localIdleUnload.text.trim());
      if (ggufPath.text.trim().isEmpty) {
        setState(() => formMessage = '请选择 GGUF 模型文件夹或 .gguf 模型文件。');
        return null;
      }
      if (contextSize == null ||
          contextSize <= 0 ||
          gpuLayers == null ||
          gpuLayers < -1 ||
          idleMinutes == null ||
          idleMinutes < 0) {
        setState(
          () => formMessage = '本地运行参数无效：上下文需大于 0，GPU 层数需为 -1 或非负整数，卸载时间不能为负数。',
        );
        return null;
      }
    }
    setState(() {
      saving = true;
      formMessage = null;
    });
    try {
      final write = _buildWrite();
      final saved = await ref
          .read(providersControllerProvider.notifier)
          .saveProvider(write, original: savedProvider);
      savedProvider = saved;
      baseUrl.text = saved.baseUrl;
      apiKey.clear();
      clearKey = false;
      pendingHeaders = null;
      await ref
          .read(sessionControllerProvider.notifier)
          .saveModelDisplayNames(saved.providerId, displayNames);
      if (close && mounted) Navigator.of(context).pop(saved);
      return saved;
    } catch (error) {
      if (mounted) setState(() => formMessage = '保存失败：${_formatError(error)}');
      return null;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _fetchOfficialModels() async {
    if (fetchingModels || saving) return;
    setState(() {
      fetchingModels = true;
      formMessage = null;
    });
    try {
      final original = savedProvider;
      final needsSave =
          original == null ||
          apiKey.text.trim().isNotEmpty ||
          clearKey ||
          pendingHeaders != null ||
          name.text.trim() != original.name ||
          ProvidersController.connectionChanged(original, _buildWrite());
      final provider = needsSave ? await _saveProvider(close: false) : original;
      if (provider == null || !mounted) return;
      await ref
          .read(providersControllerProvider.notifier)
          .fetchModels(provider);
      if (!mounted) return;
      final editState = ref.read(providersControllerProvider);
      final response = editState.modelsByProvider[provider.providerId];
      if (response == null) {
        setState(
          () => formMessage = '获取官方模型列表失败：${editState.error ?? '请稍后重试'}',
        );
        return;
      }
      final unavailable = response.warnings.any(
        (warning) => warning.code == WarningCode.MODEL_LIST_UNAVAILABLE,
      );
      if (unavailable && response.items.isEmpty) {
        setState(() => formMessage = '该提供商不支持获取官方模型列表，请使用“添加模型”手动录入。');
        return;
      }
      final itemsById = {for (final item in response.items) item.modelId: item};
      setState(() {
        for (var index = 0; index < modelProfiles.length; index++) {
          final model = modelProfiles[index];
          final item = itemsById[model.modelId];
          final reportedContext = item?.contextWindow;
          if (item == null || reportedContext == null) continue;
          final reportedMax = item.maxTokens;
          final maxTokens = reportedMax != null
              ? reportedMax >= 1 && reportedMax < reportedContext
                    ? reportedMax
                    : _derivedMaxTokens(reportedContext)
              : _clampMaxTokensBelowContext(model.maxTokens, reportedContext);
          modelProfiles[index] = model.copyWith(
            contextWindow: reportedContext,
            maxTokens: maxTokens,
          );
        }
      });
      final selected = await showDialog<List<String>>(
        context: context,
        builder: (dialogContext) =>
            _OfficialModelsDialog(items: response.items),
      );
      if (selected == null || !mounted) return;
      setState(() {
        var added = 0;
        final manualContextModels = <String>[];
        for (final id in selected) {
          if (modelProfiles.any((model) => model.modelId == id)) continue;
          final item = itemsById[id];
          if (item == null) continue;
          final reportedContext = item.contextWindow;
          if (reportedContext == null) {
            modelProfiles.add(
              ModelProfile(
                modelId: id,
                contextWindow: 256000,
                maxTokens: 16384,
              ),
            );
            manualContextModels.add(id);
          } else {
            final reportedMax = item.maxTokens;
            modelProfiles.add(
              ModelProfile(
                modelId: id,
                contextWindow: reportedContext,
                maxTokens:
                    reportedMax != null &&
                        reportedMax >= 1 &&
                        reportedMax < reportedContext
                    ? reportedMax
                    : _derivedMaxTokens(reportedContext),
              ),
            );
          }
          added++;
        }
        formMessage = [
          unavailable
              ? '官方模型列表可能不完整；所选模型已添加，请保存。'
              : '已添加 $added 个模型，请点击“保存”提交。',
          if (manualContextModels.isNotEmpty)
            '提供商未返回以下模型的上下文长度，已使用可手动调整的默认值：${manualContextModels.join('、')}。请通过模型“编辑”按钮按需调整。',
        ].join('\n');
      });
    } catch (error) {
      if (mounted) {
        setState(() => formMessage = '获取官方模型列表失败：${_formatError(error)}');
      }
    } finally {
      if (mounted) setState(() => fetchingModels = false);
    }
  }

  void _setGgufPath(String value) {
    setState(() {
      ggufPath.text = value;
      ggufInspection = null;
      folderScan = null;
      formMessage = null;
    });
  }

  Future<void> _browseGgufFolder() async {
    final directory = await getDirectoryPath();
    if (directory == null || !mounted) return;
    _setGgufPath(directory);
    await _scanOrInspectLocalPath();
  }

  Future<void> _browseGguf() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'GGUF 模型', extensions: ['gguf']),
      ],
    );
    if (file != null && mounted) _setGgufPath(file.path);
  }

  ModelProfile _profileForScanItem(GgufScanDirectoryItem item) => ModelProfile(
    modelId: item.modelId,
    contextWindow: item.recommendedCtxSize,
    maxTokens: (item.recommendedCtxSize ~/ 2).clamp(1024, 4096),
    timeoutSeconds: 300,
  );

  void _setFolderModelSelected(GgufScanDirectoryItem item, bool selected) {
    setState(() {
      final index = modelProfiles.indexWhere(
        (model) => model.modelId == item.modelId,
      );
      if (selected) {
        if (index < 0) modelProfiles.add(_profileForScanItem(item));
        displayNames[item.modelId] = item.modelName ?? item.modelId;
      } else {
        if (index >= 0) modelProfiles.removeAt(index);
        displayNames.remove(item.modelId);
      }
      formMessage = null;
    });
  }

  void _selectAllFolderModels() {
    final scan = folderScan;
    if (scan == null) return;
    setState(() {
      for (final item in scan.items) {
        if (!modelProfiles.any((model) => model.modelId == item.modelId)) {
          modelProfiles.add(_profileForScanItem(item));
        }
        displayNames[item.modelId] = item.modelName ?? item.modelId;
      }
      formMessage = null;
    });
  }

  void _clearFolderModels() {
    final scan = folderScan;
    if (scan == null) return;
    final scannedIds = scan.items.map((item) => item.modelId).toSet();
    setState(() {
      modelProfiles.removeWhere((model) => scannedIds.contains(model.modelId));
      for (final id in scannedIds) {
        displayNames.remove(id);
      }
      formMessage = null;
    });
  }

  Future<void> _scanGgufDirectory(String directoryPath) async {
    if (inspectingGguf || saving) return;
    setState(() {
      inspectingGguf = true;
      formMessage = null;
    });
    try {
      final result = await ref
          .read(providersControllerProvider.notifier)
          .scanGgufDirectory(directoryPath);
      if (!mounted) return;
      if (result == null) {
        setState(
          () => formMessage =
              '模型文件夹扫描失败：${ref.read(providersControllerProvider).error ?? '请检查文件夹路径'}',
        );
        return;
      }
      final recommendedDeviceId = ref
          .read(providersControllerProvider)
          .localRuntime
          ?.recommendedDeviceId;
      setState(() {
        folderScan = result;
        ggufInspection = null;
        if (result.directoryPath.isNotEmpty) {
          ggufPath.text = result.directoryPath;
        }
        for (final item in result.items) {
          if (!modelProfiles.any((model) => model.modelId == item.modelId)) {
            modelProfiles.add(_profileForScanItem(item));
          }
          displayNames[item.modelId] = item.modelName ?? item.modelId;
        }
        final currentName = name.text.trim();
        if (currentName.isEmpty ||
            currentName == localGgufProviderPreset.name ||
            currentName == widget.preset?.name) {
          final folderName = _folderDisplayName(result.directoryPath);
          name.text = folderName.isEmpty ? '本地模型' : '本地模型（$folderName）';
        }
        if (widget.original == null && result.items.isNotEmpty) {
          final first = result.items.first;
          localCtxSize.text = '${first.recommendedCtxSize}';
          localDeviceMode = first.recommendedDeviceMode;
          localGpuLayers.text = '${first.recommendedGpuLayers}';
          localDeviceId ??= recommendedDeviceId;
        }
        formMessage = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => formMessage = '模型文件夹扫描失败：${_formatError(error)}');
      }
    } finally {
      if (mounted) setState(() => inspectingGguf = false);
    }
  }

  Future<void> _inspectGguf(String modelPath) async {
    if (inspectingGguf || saving) return;
    setState(() {
      inspectingGguf = true;
      folderScan = null;
      formMessage = null;
    });
    try {
      final result = await ref
          .read(providersControllerProvider.notifier)
          .inspectGguf(modelPath);
      if (!mounted) return;
      if (result == null) {
        setState(
          () => formMessage =
              '模型解析失败：${ref.read(providersControllerProvider).error ?? '请检查文件路径'}',
        );
        return;
      }
      setState(() {
        ggufInspection = result;
        if (result.filePath.isNotEmpty) ggufPath.text = result.filePath;
        final modelId = path.basenameWithoutExtension(result.fileName);
        final inspectedName = result.modelName?.trim();
        final currentName = name.text.trim();
        if (currentName.isEmpty ||
            currentName == localGgufProviderPreset.name ||
            currentName == widget.preset?.name) {
          name.text = inspectedName == null || inspectedName.isEmpty
              ? modelId
              : inspectedName;
        }
        final profile = ModelProfile(
          modelId: modelId,
          contextWindow: result.recommendedCtxSize,
          maxTokens: (result.recommendedCtxSize ~/ 2).clamp(1024, 4096),
          timeoutSeconds: 300,
        );
        if (modelProfiles.isEmpty) {
          modelProfiles.add(profile);
        } else {
          modelProfiles[0] = modelProfiles[0].copyWith(
            modelId: modelId,
            contextWindow: profile.contextWindow,
            maxTokens: profile.maxTokens,
            timeoutSeconds: 300,
          );
        }
        localCtxSize.text = '${result.recommendedCtxSize}';
        localDeviceMode = result.recommendedDeviceMode;
        localGpuLayers.text = '${result.recommendedGpuLayers}';
        localDeviceId ??= ref
            .read(providersControllerProvider)
            .localRuntime
            ?.recommendedDeviceId;
      });
    } catch (error) {
      if (mounted) {
        setState(() => formMessage = '模型解析失败：${_formatError(error)}');
      }
    } finally {
      if (mounted) setState(() => inspectingGguf = false);
    }
  }

  Future<void> _scanOrInspectLocalPath() async {
    final localPath = ggufPath.text.trim();
    if (localPath.isEmpty) {
      setState(() => formMessage = '请先选择或拖入 GGUF 模型文件夹或 .gguf 文件。');
      return;
    }
    if (localPath.toLowerCase().endsWith('.gguf')) {
      await _inspectGguf(localPath);
    } else {
      await _scanGgufDirectory(localPath);
    }
  }

  Widget _buildLocalGgufControls(LocalRuntimeStatus? runtime) {
    final devices = runtime?.devices ?? const <ComputeDeviceDto>[];
    final inspection = ggufInspection;
    final scannedFolder = folderScan;
    final selectedDevice = localDeviceId ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropTarget(
          onDragDone: (details) async {
            setState(() => ggufDragHover = false);
            for (final item in details.files) {
              final isDirectory = FileSystemEntity.isDirectorySync(item.path);
              if (isDirectory || !item.path.toLowerCase().endsWith('.gguf')) {
                _setGgufPath(item.path);
                await _scanOrInspectLocalPath();
                return;
              }
              _setGgufPath(item.path);
              await _scanOrInspectLocalPath();
              return;
            }
            setState(() => formMessage = '请拖入 GGUF 模型文件夹或 .gguf 文件。');
          },
          onDragEntered: (_) => setState(() => ggufDragHover = true),
          onDragExited: (_) => setState(() => ggufDragHover = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ggufDragHover
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: ggufDragHover
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.outline,
                width: ggufDragHover ? 1.6 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('local-gguf-path-input'),
                  controller: ggufPath,
                  onChanged: (_) => setState(() {
                    ggufInspection = null;
                    folderScan = null;
                  }),
                  decoration: const InputDecoration(
                    labelText: 'GGUF 模型文件夹路径（也兼容单个 .gguf 文件）',
                    hintText: r'E:\Models\llama（将自动扫描文件夹内全部 .gguf 模型）',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const Key('local-gguf-browse-folder-button'),
                      onPressed: inspectingGguf || saving
                          ? null
                          : _browseGgufFolder,
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('选择模型文件夹'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('local-gguf-browse-button'),
                      onPressed: saving ? null : _browseGguf,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('选择单个 .gguf'),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('local-gguf-inspect-button'),
                      onPressed: inspectingGguf || saving
                          ? null
                          : _scanOrInspectLocalPath,
                      icon: inspectingGguf
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.analytics_outlined),
                      label: const Text('扫描 / 解析模型'),
                    ),
                    const Text('或将 .gguf 文件 / 模型文件夹拖到此区域'),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (scannedFolder != null)
          Card(
            key: const Key('local-gguf-folder-results'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('已扫描发现 ${scannedFolder.items.length} 个模型'),
                      TextButton(
                        key: const Key('local-gguf-select-all'),
                        onPressed: inspectingGguf || saving
                            ? null
                            : _selectAllFolderModels,
                        child: const Text('全选'),
                      ),
                      TextButton(
                        key: const Key('local-gguf-clear-all'),
                        onPressed: inspectingGguf || saving
                            ? null
                            : _clearFolderModels,
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                  if (scannedFolder.items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '该文件夹下未找到可用的 .gguf 模型文件（已自动跳过 mmproj 与分片副文件）',
                      ),
                    ),
                  if (scannedFolder.skippedFiles.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '已跳过 ${scannedFolder.skippedFiles.length} 个损坏或无效文件：${scannedFolder.skippedFiles.join('、')}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (scannedFolder.items.isNotEmpty)
                    SizedBox(
                      height: 280,
                      child: ListView(
                        children: [
                          for (final item in scannedFolder.items)
                            CheckboxListTile(
                              key: Key('local-gguf-item-${item.modelId}'),
                              value: modelProfiles.any(
                                (model) => model.modelId == item.modelId,
                              ),
                              onChanged: inspectingGguf || saving
                                  ? null
                                  : (checked) => _setFolderModelSelected(
                                      item,
                                      checked ?? false,
                                    ),
                              title: Text(
                                '${item.modelName ?? item.fileName}（${item.modelId}）',
                              ),
                              subtitle: Text(
                                '${item.architecture ?? '未知'} · ${item.quantization ?? '未知'} · ${(item.fileSizeBytes / 1073741824).toStringAsFixed(2)} GiB · 预计显存 ${(item.estimatedVramMb / 1024).toStringAsFixed(2)} GiB · ${item.supportsThinking ? '支持思考' : '标准'}',
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (inspection != null)
          Card(
            key: const Key('local-gguf-metadata-card'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    inspection.modelName ?? inspection.fileName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '架构：${inspection.architecture ?? '未知'} · 量化：${inspection.quantization ?? '未知'}',
                  ),
                  Text(
                    '文件大小：${(inspection.fileSizeBytes / 1073741824).toStringAsFixed(2)} GiB · '
                    '预计显存：${(inspection.estimatedVramMb / 1024).toStringAsFixed(2)} GiB',
                  ),
                  Text(
                    'Thinking：${inspection.supportsThinking ? '支持' : '不支持'} · '
                    '对话模板：${inspection.hasChatTemplate ? '有' : '无'}',
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        DropdownButtonFormField<LocalDeviceMode>(
          key: const Key('local-device-mode-dropdown'),
          initialValue: localDeviceMode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '运行设备'),
          items: LocalDeviceMode.values
              .map(
                (mode) => DropdownMenuItem(
                  value: mode,
                  child: Text(
                    localDeviceModeDisplayLabel(mode),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: (value) =>
              setState(() => localDeviceMode = value ?? localDeviceMode),
        ),
        if (devices.isNotEmpty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('local-device-id-dropdown'),
            initialValue: selectedDevice,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '目标 GPU 设备'),
            items: [
              const DropdownMenuItem(value: '', child: Text('自动选择')),
              if (selectedDevice.isNotEmpty &&
                  devices.every((device) => device.deviceId != selectedDevice))
                DropdownMenuItem(
                  value: selectedDevice,
                  child: Text(selectedDevice),
                ),
              for (final device in devices)
                DropdownMenuItem(
                  value: device.deviceId,
                  child: Text(
                    '${device.name} · ${device.backend} · 可用 ${(device.freeVramMb / 1024).toStringAsFixed(1)} GiB',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(
              () =>
                  localDeviceId = value == null || value.isEmpty ? null : value,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 180,
              child: TextField(
                key: const Key('local-ctx-size-input'),
                controller: localCtxSize,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'ctx_size'),
              ),
            ),
            SizedBox(
              width: 180,
              child: TextField(
                key: const Key('local-gpu-layers-input'),
                controller: localGpuLayers,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'n_gpu_layers'),
              ),
            ),
            SizedBox(
              width: 180,
              child: TextField(
                key: const Key('local-idle-unload-input'),
                controller: localIdleUnload,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'idle_unload_minutes',
                ),
              ),
            ),
          ],
        ),
        if (runtime?.runtimeAvailable == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              runtime?.errorMessage ?? '当前版本未内置 llama.cpp 本地推理运行时（轻量便携版 / macOS Intel 版不含内置引擎）；如需内置本地模型请使用安装版或 macOS Apple Silicon 版，也可通过 Ollama / llama.cpp 外部服务接入。',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      savedProvider == null ? '新增 Provider' : '编辑 ${savedProvider!.name}',
    ),
    content: SizedBox(
      width: 640,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            DropdownButtonFormField<AdapterType>(
              initialValue: adapter,
              decoration: const InputDecoration(labelText: '协议类型'),
              items: AdapterType.values
                  .map(
                    (value) => DropdownMenuItem(
                      value: value,
                      child: Text(adapterDisplayLabel(value)),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                setState(() {
                  adapter = value ?? adapter;
                  if (isLocalGguf) {
                    isLocal = true;
                    baseUrl.text = 'http://127.0.0.1/v1';
                  }
                });
                if (isLocalGguf) {
                  ref
                      .read(providersControllerProvider.notifier)
                      .refreshLocalRuntime();
                }
              },
            ),
            if (!isLocalGguf)
              TextField(
                controller: baseUrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Base URL（含版本根）',
                  hintText: baseUrlHint,
                ),
              ),
            if (!isLocalGguf)
              SwitchListTile(
                value: isLocal,
                onChanged: (value) => setState(() => isLocal = value),
                title: const Text('本地模型'),
              ),
            SwitchListTile(
              value: enabled,
              onChanged: (value) => setState(() => enabled = value),
              title: const Text('启用'),
            ),
            if (!isLocalGguf)
              DropdownButtonFormField<ProxyMode>(
                initialValue: proxyMode,
                decoration: const InputDecoration(labelText: '代理'),
                items: ProxyMode.values
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(proxyModeDisplayLabel(value)),
                      ),
                    )
                    .toList(),
                onChanged: (value) =>
                    setState(() => proxyMode = value ?? proxyMode),
              ),
            if (!isLocalGguf && proxyMode == ProxyMode.manual)
              TextField(
                controller: proxyUrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: '无凭证代理 URL'),
              ),
            if (!isLocalGguf)
              TextField(
                controller: apiKey,
                obscureText: true,
                maxLength: 4096,
                onChanged: (value) {
                  setState(() {
                    if (value.trim().isNotEmpty && clearKey) {
                      clearKey = false;
                    }
                  });
                },
                decoration: InputDecoration(
                  labelText: 'API Key',
                  hintText: _apiKeyHint,
                  helperText: _apiKeyHelper,
                ),
              ),
            if (!isLocalGguf && savedProvider?.hasApiKey == true)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: clearKey,
                onChanged: (value) => setState(() {
                  clearKey = value ?? false;
                  if (clearKey) apiKey.clear();
                }),
                title: const Text('清除已保存的 API Key'),
              ),
            if (!isLocalGguf && _connectionChangeWarning != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _connectionChangeWarning!,
                  key: const Key('provider-connection-secret-hint'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (!isLocalGguf)
              OutlinedButton.icon(
                onPressed: saving ? null : _editHeaders,
                icon: const Icon(Icons.http),
                label: Text('自定义请求头（可选） · $headersStatus'),
              ),
            if (isLocalGguf)
              _buildLocalGgufControls(
                ref.watch(providersControllerProvider).localRuntime,
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '模型列表',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: saving ? null : () => _editModel(),
                  icon: const Icon(Icons.add),
                  label: const Text('添加模型'),
                ),
                if (!isLocalGguf)
                  TextButton.icon(
                    onPressed: fetchingModels || saving
                        ? null
                        : _fetchOfficialModels,
                    icon: fetchingModels
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download),
                    label: const Text('获取官方模型列表'),
                  ),
              ],
            ),
            if (modelProfiles.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('尚未添加模型。'),
              ),
            for (final entry in modelProfiles.asMap().entries)
              ListTile(
                dense: true,
                title: Text(
                  displayNames[entry.value.modelId] ?? entry.value.modelId,
                ),
                subtitle: Text(
                  '上下文 ${_formatTokenCount(entry.value.contextWindow)} · 最大输出 ${_formatTokenCount(entry.value.maxTokens)}',
                ),
                trailing: Wrap(
                  children: [
                    TextButton(
                      onPressed: saving ? null : () => _editModel(entry.key),
                      child: const Text('编辑'),
                    ),
                    TextButton(
                      onPressed: saving
                          ? null
                          : () => setState(() {
                              displayNames.remove(entry.value.modelId);
                              modelProfiles.removeAt(entry.key);
                            }),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              ),
            if (formMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  formMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (saving)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: saving ? null : () => _saveProvider(close: true),
        child: const Text('保存'),
      ),
    ],
  );
}

final class _HeaderRow {
  _HeaderRow(String name, String value)
    : name = TextEditingController(text: name),
      value = TextEditingController(text: value);
  final TextEditingController name;
  final TextEditingController value;
  void dispose() {
    name.dispose();
    value.dispose();
  }
}

final class _CustomHeadersDialog extends StatefulWidget {
  const _CustomHeadersDialog({required this.savedNames, this.pending});
  final List<String> savedNames;
  final Map<String, String>? pending;
  @override
  State<_CustomHeadersDialog> createState() => _CustomHeadersDialogState();
}

final class _CustomHeadersDialogState extends State<_CustomHeadersDialog> {
  late final List<_HeaderRow> rows;
  bool clearAll = false;
  String? error;
  @override
  void initState() {
    super.initState();
    rows = widget.pending == null
        ? widget.savedNames.map((name) => _HeaderRow(name, '')).toList()
        : widget.pending!.entries
              .map((entry) => _HeaderRow(entry.key, entry.value))
              .toList();
  }

  @override
  void dispose() {
    for (final row in rows) {
      row.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (clearAll) {
      Navigator.of(context).pop(const _CustomHeadersResult({}));
      return;
    }
    final headers = <String, String>{};
    for (final row in rows) {
      final name = row.name.text.trim();
      final value = row.value.text;
      if (name.isEmpty || value.isEmpty || name.contains(RegExp(r'[\r\n]'))) {
        setState(() => error = '每项均需填写 Header Name 与 Secret Value，且名称不能换行。');
        return;
      }
      if (headers.containsKey(name)) {
        setState(() => error = 'Header Name 不能重复。');
        return;
      }
      headers[name] = value;
    }
    Navigator.of(context).pop(_CustomHeadersResult(headers));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('自定义请求头（可选）'),
    content: SizedBox(
      width: 600,
      height: 420,
      child: Column(
        children: [
          const Text('修改时会完整替换全部请求头；已有秘密值不可读，请重新输入保留项。'),
          CheckboxListTile(
            value: clearAll,
            onChanged: (value) => setState(() => clearAll = value ?? false),
            title: const Text('清空全部请求头'),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final entry in rows.asMap().entries)
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: entry.value.name,
                          enabled: !clearAll,
                          decoration: const InputDecoration(
                            labelText: 'Header Name',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: entry.value.value,
                          enabled: !clearAll,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Secret Value',
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: clearAll
                            ? null
                            : () => setState(() => rows.removeAt(entry.key)),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: clearAll
                  ? null
                  : () => setState(() => rows.add(_HeaderRow('', ''))),
              icon: const Icon(Icons.add),
              label: const Text('添加请求头'),
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('确定')),
    ],
  );
}

final class _ModelEditDialog extends StatefulWidget {
  const _ModelEditDialog({
    required this.modelId,
    required this.displayName,
    required this.contextWindow,
    required this.maxTokens,
    this.providerContextWindow,
  });
  final String modelId;
  final String displayName;
  final int contextWindow;
  final int maxTokens;
  final int? providerContextWindow;
  @override
  State<_ModelEditDialog> createState() => _ModelEditDialogState();
}

final class _ModelEditDialogState extends State<_ModelEditDialog> {
  late final TextEditingController modelId;
  late final TextEditingController displayName;
  late final TextEditingController contextWindow;
  late final TextEditingController maxTokens;
  String? error;
  @override
  void initState() {
    super.initState();
    modelId = TextEditingController(text: widget.modelId);
    displayName = TextEditingController(text: widget.displayName);
    contextWindow = TextEditingController(text: '${widget.contextWindow}');
    maxTokens = TextEditingController(text: '${widget.maxTokens}');
  }

  @override
  void dispose() {
    modelId.dispose();
    displayName.dispose();
    contextWindow.dispose();
    maxTokens.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.modelId.isEmpty ? '添加模型' : '编辑模型'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.providerContextWindow == null
                ? '提供商未返回上下文长度，请按需自行调整'
                : '提供商返回上下文：${_formatTokenCount(widget.providerContextWindow!)} tokens（已自动同步，仍可按需调整）',
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: modelId,
                  decoration: const InputDecoration(labelText: '调用模型 ID'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: displayName,
                  decoration: const InputDecoration(
                    labelText: '显示模型名',
                    hintText: '留空则使用模型 ID',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: contextWindow,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '上下文窗口'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: maxTokens,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '最大输出 Token'),
                ),
              ),
            ],
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (modelId.text.trim().isEmpty) {
            setState(() => error = '调用模型 ID 为必填项。');
            return;
          }
          final contextSize = int.tryParse(contextWindow.text.trim());
          final outputSize = int.tryParse(maxTokens.text.trim());
          if (contextSize == null ||
              contextSize <= 0 ||
              outputSize == null ||
              outputSize <= 0) {
            setState(() => error = '上下文窗口与最大输出 Token 必须为正整数。');
            return;
          }
          Navigator.of(context).pop((
            modelId: modelId.text.trim(),
            displayName: displayName.text.trim(),
            contextWindow: contextSize,
            maxTokens: outputSize,
          ));
        },
        child: const Text('确定'),
      ),
    ],
  );
}

final class _OfficialModelsDialog extends StatefulWidget {
  const _OfficialModelsDialog({required this.items});
  final List<ModelItem> items;
  @override
  State<_OfficialModelsDialog> createState() => _OfficialModelsDialogState();
}

final class _OfficialModelsDialogState extends State<_OfficialModelsDialog> {
  final search = TextEditingController();
  final selected = <String>{};
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final items = widget.items
        .where((item) => item.modelId.toLowerCase().contains(query))
        .toList();
    return AlertDialog(
      title: const Text('选择官方模型'),
      content: SizedBox(
        width: 520,
        height: 480,
        child: Column(
          children: [
            TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: '搜索模型',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final item in items)
                    CheckboxListTile(
                      value: selected.contains(item.modelId),
                      onChanged: (checked) => setState(() {
                        if (checked ?? false) {
                          selected.add(item.modelId);
                        } else {
                          selected.remove(item.modelId);
                        }
                      }),
                      title: Text(item.modelId),
                      subtitle: Text(
                        item.contextWindow == null
                            ? '提供商未返回上下文长度（可手动调整）'
                            : '上下文 ${_formatTokenCount(item.contextWindow!)} tokens（自动设置）',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(selected.toList()),
          child: Text('添加已选（${selected.length}）'),
        ),
      ],
    );
  }
}

final class ScenarioRoutesPanel extends ConsumerWidget {
  const ScenarioRoutesPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final providers = ref.watch(sessionControllerProvider).providers;
    const slotLabels = {
      'default': '全局默认模型',
      'word': '词典查询默认模型',
      'text': '文本翻译默认模型',
      'document': '文档翻译默认模型',
      'vlm': 'PDF 视觉解析默认模型（VLM）',
      'ocr': 'PDF 专用 OCR 默认模型',
      'quota_fallback': '额度耗尽备用模型',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader(
          title: '默认模型设置',
          subtitle: '优先级：当前翻译页临时选择 → 各场景默认模型 → 全局默认模型；未单独绑定时自动使用首个已配置模型；额度耗尽切换备用模型仍需每次确认。',
        ),
        for (final slot in [
          'default',
          'word',
          'text',
          'document',
          'vlm',
          'ocr',
          'quota_fallback',
        ])
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: SettingsItemRow(
                label: slotLabels[slot]!,
                control: InputDecorator(
                  decoration: settingsControlDecoration(),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<Route?>(
                      key: Key('route-$slot'),
                      isDense: true,
                      isExpanded: true,
                      value: switch (slot) {
                        'default' => settings.routes.defaultRoute,
                        'word' => settings.routes.word,
                        'text' => settings.routes.text,
                        'document' => settings.routes.document,
                        'vlm' => settings.routes.vlm,
                        'ocr' => settings.routes.ocr,
                        _ => settings.routes.quotaFallback,
                      },
                      items: [
                        const DropdownMenuItem<Route?>(
                          value: null,
                          child: Text('未绑定'),
                        ),
                        for (final option in routeModelOptions(
                          providers,
                          includePureOcr: slot == 'ocr',
                          prioritizeOcr: slot == 'ocr',
                        ))
                          DropdownMenuItem<Route?>(
                            value: option.route,
                            child: Text(
                              '${option.provider.name} / ${ref.read(sessionControllerProvider.notifier).modelDisplayName(option.provider.providerId, option.model.modelId)} · ${option.provider.isLocal ? '本地模型' : '外部'}',
                            ),
                          ),
                      ],
                      onChanged: (route) => ref
                          .read(settingsControllerProvider.notifier)
                          .setRoute(slot, route),
                    ),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () {
              try {
                SettingsController.validateRoutes(settings.routes, providers);
                ref.read(settingsControllerProvider.notifier).save();
              } on FormatException catch (error) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(error.message)));
              }
            },
            child: const Text('保存默认模型'),
          ),
        ),
      ],
    );
  }
}
