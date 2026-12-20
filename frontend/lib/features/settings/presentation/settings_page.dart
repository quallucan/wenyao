import 'dart:async';

import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/features/settings/presentation/preference_panels.dart';
import 'package:ai_translator/features/settings/presentation/provider_panels.dart';
import 'package:ai_translator/features/settings/presentation/translation_settings_panel.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.section});
  final String? section;
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

final class _SettingsPageState extends ConsumerState<SettingsPage> {
  static const sections = [
    'providers',
    'routes',
    'translation',
    'ui',
    'runtime',
    'config',
  ];
  static const labels = ['模型提供商', '默认模型', '翻译', '界面', '运行', '配置'];
  late int _index = _sectionIndex(widget.section);
  VoidCallback? _unregister;
  VoidCallback? _renameUnregister;
  static int _sectionIndex(String? section) {
    final index = sections.indexOf(section ?? '');
    return index < 0 ? 0 : index;
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.section != oldWidget.section)
      setState(() => _index = _sectionIndex(widget.section));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unregister ??= ref
        .read(appActionRegistryProvider)
        .register(
          AppActions.save,
          () => ref.read(settingsControllerProvider.notifier).save(),
          scope: 'settings',
        );
    _renameUnregister ??= ref.read(appActionRegistryProvider).register(
      AppActions.rename,
      () {
        if (_index != 0) return;
        final providers = ref.read(sessionControllerProvider).providers;
        if (providers.isEmpty) return;
        unawaited(
          showDialog<void>(
            context: context,
            builder: (dialogContext) =>
                ProviderEditDialog(original: providers.first),
          ),
        );
      },
      scope: 'settings',
    );
  }

  @override
  void dispose() {
    _unregister?.call();
    _renameUnregister?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(settingsControllerProvider).status;
    final statusLabel = switch (status) {
      EditStatus.idle => '已同步',
      EditStatus.dirty => '有未保存修改',
      EditStatus.saving => '保存中…',
      EditStatus.saved => '已保存',
      EditStatus.error => '保存失败',
    };
    final panel = switch (_index) {
      0 => const ProvidersPanel(),
      1 => const ScenarioRoutesPanel(),
      2 => const TranslationSettingsPanel(),
      3 => const UiPreferencesPanel(),
      4 => const RuntimePrivacyPanel(),
      _ => const ConfigTransferPanel(),
    };
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '设置 · ${labels[_index]}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (status == EditStatus.saving)
                const CircularProgressIndicator(),
              Text(statusLabel),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 760;
              final navigation = SingleChildScrollView(
                child: SizedBox(
                  height: 1200,
                  child: NavigationRail(
                    extended: !narrow,
                    minWidth: 64,
                    minExtendedWidth: 208,
                    selectedIndex: _index,
                    onDestinationSelected: (value) =>
                        setState(() => _index = value),
                    labelType: narrow
                        ? NavigationRailLabelType.all
                        : NavigationRailLabelType.none,
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.cloud),
                        label: Text('模型提供商'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.alt_route),
                        label: Text('默认模型'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.translate),
                        label: Text('翻译'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.text_fields),
                        label: Text('界面'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.privacy_tip),
                        label: Text('运行'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.import_export),
                        label: Text('配置'),
                      ),
                    ],
                  ),
                ),
              );
              return Row(
                key: const Key('settings-layout-row'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: narrow ? 72 : 208, child: navigation),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Align(
                        key: const Key('settings-panel-align'),
                        alignment: Alignment.topLeft,
                        child: panel,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
