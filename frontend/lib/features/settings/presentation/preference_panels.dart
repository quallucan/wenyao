import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/features/settings/presentation/settings_row.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class UiPreferencesPanel extends ConsumerWidget {
  const UiPreferencesPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).settings;
    final ui = settings.ui;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader(title: '界面与 PDF 偏好'),
        SettingsItemRow(
          label: '主题',
          control: DropdownButtonFormField<String>(
            value: ui.theme,
            isExpanded: true,
            decoration: settingsControlDecoration(),
            items: const [
              DropdownMenuItem(value: 'system', child: Text('跟随系统')),
              DropdownMenuItem(value: 'light', child: Text('浅色模式')),
              DropdownMenuItem(value: 'dark', child: Text('深色模式')),
            ],
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(ui: ui.copyWith(theme: v))),
          ),
        ),
        SettingsItemRow(
          label: 'UI 字体',
          control: DropdownButtonFormField<String>(
            value: ui.uiFont,
            isExpanded: true,
            decoration: settingsControlDecoration(),
            items: const [
              DropdownMenuItem(value: 'system', child: Text('跟随系统')),
              DropdownMenuItem(
                value: 'Noto Sans CJK SC',
                child: Text('Noto Sans CJK SC'),
              ),
              DropdownMenuItem(
                value: 'Segoe UI Variable',
                child: Text('Segoe UI Variable'),
              ),
            ],
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(ui: ui.copyWith(uiFont: v))),
          ),
        ),
        SettingsItemRow(
          label: '阅读字体',
          control: DropdownButtonFormField<String>(
            value: ui.readingFont,
            isExpanded: true,
            decoration: settingsControlDecoration(),
            items: const [
              'Noto Serif CJK SC',
              'Georgia',
              'DejaVu Serif',
            ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(ui: ui.copyWith(readingFont: v))),
          ),
        ),
        SettingsItemRow(
          label: '全局缩放 ${ui.scalePercent}%',
          description: '85–150，与系统 TextScaler 共同生效',
          control: Slider(
            min: 85,
            max: 150,
            divisions: 65,
            value: ui.scalePercent.toDouble(),
            label: '${ui.scalePercent}%',
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(
                  settings.copyWith(ui: ui.copyWith(scalePercent: v.round())),
                ),
          ),
        ),
        SettingsItemRow(
          label: '布局密度',
          control: DropdownButtonFormField<String>(
            value: ui.density,
            isExpanded: true,
            decoration: settingsControlDecoration(),
            items: const [
              DropdownMenuItem(value: 'comfortable', child: Text('舒适')),
              DropdownMenuItem(value: 'compact', child: Text('紧凑')),
            ],
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(settings.copyWith(ui: ui.copyWith(density: v))),
          ),
        ),
        SettingsItemRow(
          label: '文档默认原文-译文双栏',
          control: Align(
            alignment: Alignment.centerRight,
            child: Switch(
              value: ui.dualPane,
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(ui: ui.copyWith(dualPane: v))),
            ),
          ),
        ),
        const Divider(height: 28),
        SettingsItemRow(
          label: 'PDF 纸张',
          control: DropdownButtonFormField<String>(
            value: settings.pdf.paper,
            isExpanded: true,
            decoration: settingsControlDecoration(),
            items: const [
              DropdownMenuItem(value: 'a4', child: Text('A4')),
              DropdownMenuItem(value: 'letter', child: Text('Letter')),
            ],
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(
                  settings.copyWith(pdf: settings.pdf.copyWith(paper: v)),
                ),
          ),
        ),
        SettingsItemRow(
          label: 'PDF 正文字号（pt）：${settings.pdf.fontPt}',
          control: Slider(
            min: 8,
            max: 16,
            divisions: 16,
            value: settings.pdf.fontPt,
            label: '${settings.pdf.fontPt} pt',
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(
                  settings.copyWith(pdf: settings.pdf.copyWith(fontPt: v)),
                ),
          ),
        ),
        SettingsItemRow(
          label: 'PDF 页边距（mm）：${settings.pdf.marginMm}',
          control: Slider(
            min: 10,
            max: 40,
            divisions: 30,
            value: settings.pdf.marginMm,
            label: '${settings.pdf.marginMm} mm',
            onChanged: (v) => ref
                .read(settingsControllerProvider.notifier)
                .updateDraft(
                  settings.copyWith(pdf: settings.pdf.copyWith(marginMm: v)),
                ),
          ),
        ),
        SettingsItemRow(
          label: '导出包含语言标签',
          control: Align(
            alignment: Alignment.centerRight,
            child: Switch(
              value: settings.includeLanguageTag,
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(includeLanguageTag: v)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () => ref
                .read(settingsControllerProvider.notifier)
                .updateUi(settings.ui)
                .then(
                  (_) => ref.read(settingsControllerProvider.notifier).save(),
                ),
            child: const Text('保存界面与 PDF 偏好'),
          ),
        ),
      ],
    );
  }
}

final class RuntimePrivacyPanel extends ConsumerStatefulWidget {
  const RuntimePrivacyPanel({super.key});
  @override
  ConsumerState<RuntimePrivacyPanel> createState() =>
      _RuntimePrivacyPanelState();
}

final class _RuntimePrivacyPanelState
    extends ConsumerState<RuntimePrivacyPanel> {
  late final TextEditingController _url;
  final _bearer = TextEditingController();
  @override
  void initState() {
    super.initState();
    final client = ref.read(sessionControllerProvider).client;
    _url = TextEditingController(
      text: client?.context.mode == BackendMode.remote
          ? client!.context.baseUri.origin
          : 'https://',
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _bearer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);
    final settings = ref.watch(settingsControllerProvider).settings;
    final detectors = session.info?.detectors ?? ['llm_auto'];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsSectionHeader(title: '运行模式、检测器与隐私'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.info?.mode == 'remote' ? '远程后端模式' : '本地 Sidecar 模式',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '服务状态：${switch (session.health?.status) {
                      'ready' => '正常',
                      'degraded' => '降级',
                      _ => '未知',
                    }} · 数据库：${switch (session.health?.db) {
                      'ok' => '正常',
                      'locked' => '锁定',
                      _ => '未知',
                    }} · Typst PDF：${session.health?.typstAvailable == true ? '可用' : '不可用'}',
                  ),
                  Text('信任域 ${session.trustDomainKey}'),
                  if (session.info?.mode == 'remote')
                    const Text('远程模式不启动 Sidecar、不调用关闭接口、不发送本地文件路径。'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          SettingsItemRow(
            label: '远程后端 HTTPS 地址',
            control: TextField(
              controller: _url,
              decoration: settingsControlDecoration(hintText: 'https://'),
            ),
          ),
          SettingsItemRow(
            label: '远程访问 Bearer 令牌',
            description: '只写，存入系统凭证库',
            control: TextField(
              controller: _bearer,
              obscureText: true,
              decoration: settingsControlDecoration(hintText: '输入新 Bearer 令牌'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () async {
                  final uri = Uri.tryParse(_url.text.trim());
                  if (uri == null ||
                      uri.scheme != 'https' ||
                      _bearer.text.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('需要 HTTPS URL 与新 Bearer')),
                    );
                    return;
                  }
                  final reference = 'remote:${uri.origin}';
                  await ref
                      .read(sessionControllerProvider.notifier)
                      .saveRemoteCredential(reference, _bearer.text);
                  _bearer.clear();
                  await ref
                      .read(sessionControllerProvider.notifier)
                      .switchMode(
                        ClientBootstrap(
                          mode: BackendModePreference.remote,
                          remoteUrl: uri.origin,
                          credentialReference: reference,
                        ),
                      );
                },
                child: const Text('保存凭证并切换远程（清空信任域缓存）'),
              ),
              TextButton(
                onPressed: () => ref
                    .read(sessionControllerProvider.notifier)
                    .switchMode(
                      const ClientBootstrap(mode: BackendModePreference.sidecar),
                    ),
                child: const Text('切换本机 Sidecar'),
              ),
            ],
          ),
          const Divider(height: 28),
          SettingsItemRow(
            label: '源语言检测器',
            description: settings.detectorProvider != 'llm_auto'
                ? '外部检测器启用前需要独立外送同意，显式源语言优先。'
                : null,
            control: DropdownButtonFormField<String>(
              value: settings.detectorProvider,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: detectors
                  .map(
                    (v) => DropdownMenuItem(
                      value: v,
                      child: Text(v == 'llm_auto' ? '由大模型自动判断（默认）' : v),
                    ),
                  )
                  .toList(),
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(detectorProvider: v)),
            ),
          ),
          SettingsItemRow(
            label: '置信阈值 ${settings.confidenceThreshold.toStringAsFixed(2)}',
            control: Slider(
              min: 0,
              max: 1,
              value: settings.confidenceThreshold,
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(confidenceThreshold: v)),
            ),
          ),
          SettingsItemRow(
            label: '检测超时（毫秒）',
            control: DropdownButtonFormField<int>(
              value: settings.detectorTimeoutMs,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: const [10, 50, 100, 150, 250, 500]
                  .map((v) => DropdownMenuItem(value: v, child: Text('$v')))
                  .toList(),
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(detectorTimeoutMs: v)),
            ),
          ),
          SettingsItemRow(
            label: '历史保留天数（0 禁写）',
            control: DropdownButtonFormField<int>(
              value: settings.historyDays,
              isExpanded: true,
              decoration: settingsControlDecoration(),
              items: const [0, 7, 30, 90, 365, 3650]
                  .map((v) => DropdownMenuItem(value: v, child: Text('$v')))
                  .toList(),
              onChanged: (v) => ref
                  .read(settingsControllerProvider.notifier)
                  .updateDraft(settings.copyWith(historyDays: v)),
            ),
          ),
          SettingsItemRow(
            label: '尽早清理临时上传副本',
            description: '不等于删除任务',
            control: Align(
              alignment: Alignment.centerRight,
              child: Switch(
                value: settings.purgeUpload,
                onChanged: (v) => ref
                    .read(settingsControllerProvider.notifier)
                    .updateDraft(settings.copyWith(purgeUpload: v)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: ref.read(settingsControllerProvider.notifier).save,
                child: const Text('保存运行与隐私设置'),
              ),
              TextButton(
                onPressed: () => _deleteHistory(context, ref),
                child: const Text('清空全部历史记录（需二次确认）'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Future<void> _deleteHistory(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除全部历史'),
        content: const Text('此操作使用 confirm_all=true，收藏以外的筛选不会保护本次明确批删。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认全部删除'),
          ),
        ],
      ),
    );
    if (confirmed == true)
      await ref
          .read(sessionControllerProvider)
          .client
          ?.deleteHistory(confirmAll: true);
  }
}

final class ConfigTransferPanel extends ConsumerWidget {
  const ConfigTransferPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('脱敏配置导入 / 导出', style: Theme.of(context).textTheme.titleLarge),
      const Text('配置包不包含 API Key、秘密请求头、远程 Token、本机路径、窗口位置或保存目录。'),
      FilledButton.icon(
        onPressed: () => _export(context, ref),
        icon: const Icon(Icons.upload),
        label: const Text('导出脱敏 JSON'),
      ),
      OutlinedButton.icon(
        onPressed: () => _import(context, ref),
        icon: const Icon(Icons.download),
        label: const Text('预览并导入 JSON'),
      ),
    ],
  );
  static Future<void> _export(BuildContext context, WidgetRef ref) async {
    final bundle = await ref
        .read(sessionControllerProvider)
        .client
        ?.exportSettings();
    if (bundle == null) return;
    final path = await const DesktopIntegration().chooseSavePath(
      'ai-translator-settings.json',
    );
    if (path != null)
      await File(path).writeAsString(
        const JsonEncoder.withIndent('  ').convert(bundle.toJson()),
        flush: true,
      );
  }

  static Future<void> _import(BuildContext context, WidgetRef ref) async {
    final grant = await const DesktopIntegration().pickDocument();
    if (grant == null) return;
    final bundle = SettingsBundle.fromJson(
      jsonMap(jsonDecode(await File(grant.absolutePath).readAsString())),
    );
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('预览配置导入影响'),
        content: Text(
          '配置版本 v${bundle.schemaVersion}，将合并 ${bundle.providers.length} 个模型提供商并替换全部设置。\n'
          '新增或缺少密钥的模型提供商在导入后需重新录入凭证；连接变化冲突将原样报错。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认导入'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final client = ref.read(sessionControllerProvider).client!;
      final settings = await client.importSettings(bundle);
      ref.read(sessionControllerProvider.notifier).applySettings(settings);
      ref
          .read(sessionControllerProvider.notifier)
          .applyProviders(await client.listProviders());
    }
  }
}
