import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/features/settings/presentation/preference_panels.dart';
import 'package:ai_translator/features/settings/presentation/provider_panels.dart';
import 'package:ai_translator/features/settings/presentation/settings_page.dart';
import 'package:ai_translator/features/settings/presentation/translation_settings_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

void main() {
  setUpAll(
    () => registerFallbackValue(
      SettingsPatch.fromJson(const {'translation_mode': 'general'}),
    ),
  );

  testWidgets('settings are top aligned and default model routing is Chinese', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testPage(const SettingsPage(), session: readySession()),
    );
    await tester.pump();
    expect(find.text('已同步'), findsOneWidget);
    expect(
      tester
          .widget<Row>(find.byKey(const Key('settings-layout-row')))
          .crossAxisAlignment,
      CrossAxisAlignment.start,
    );
    expect(
      tester
          .widget<Align>(find.byKey(const Key('settings-panel-align')))
          .alignment,
      Alignment.topLeft,
    );
    await tester.tap(find.text('默认模型'));
    await tester.pumpAndSettle();
    expect(find.text('设置 · 默认模型'), findsOneWidget);
    expect(find.text('默认模型设置'), findsOneWidget);
    expect(find.text('全局默认模型'), findsOneWidget);
    expect(find.text('词典查询默认模型'), findsOneWidget);
    expect(find.text('文本翻译默认模型'), findsOneWidget);
    expect(find.text('文档翻译默认模型'), findsOneWidget);
    expect(find.text('额度耗尽备用模型'), findsOneWidget);
    expect(find.text('保存默认模型'), findsOneWidget);
    expect(find.text('保存路由'), findsNothing);
  });

  testWidgets('custom prompt modal fills the academic template and saves', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.patchSettings(any())).thenAnswer((invocation) async {
      final patch = invocation.positionalArguments.single as SettingsPatch;
      return SettingsDto.fromJson(patch.toJson());
    });
    final container = ProviderContainer(
      overrides: testOverrides(readySession(client: api)),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SettingsPage(section: 'translation')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('学术科研（物理 / AI 标准）'), findsOneWidget);
    expect(find.text('当前已选提示词'), findsOneWidget);
    expect(find.textContaining('custom_prompt'), findsNothing);
    await tester.tap(find.byKey(const Key('custom-prompt-open')));
    await tester.pumpAndSettle();
    expect(find.text('物理 / AI 学术翻译参考模板'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fill-reference-prompt')));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('custom-prompt-dialog-editor')),
          )
          .controller!
          .text,
      physicsAiPromptTemplate,
    );
    await tester.tap(find.byKey(const Key('custom-prompt-dialog-save')));
    await tester.pumpAndSettle();
    final settings = container.read(settingsControllerProvider).settings;
    expect(settings.translationMode, TranslationMode.custom);
    expect(settings.customPrompt, physicsAiPromptTemplate);
    verify(() => api.patchSettings(any())).called(1);
  });

  testWidgets('default PDF parser is persisted with its dedicated patch', (
    tester,
  ) async {
    final api = _MockApiClient();
    SettingsPatch? sent;
    when(() => api.patchSettings(any())).thenAnswer((invocation) async {
      sent = invocation.positionalArguments.single as SettingsPatch;
      return SettingsDto.fromJson(sent!.toJson());
    });
    final container = ProviderContainer(
      overrides: testOverrides(readySession(client: api)),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SettingsPage(section: 'translation')),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('default-pdf-parser')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('default-pdf-parser')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('专用 OCR 模型（扫描件与复杂论文推荐）').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<PdfParserMode>>(
            find.byKey(const Key('default-pdf-parser')),
          )
          .initialValue,
      PdfParserMode.ocr,
    );
    final editState = container.read(settingsControllerProvider);
    expect(editState.error, isNull);
    expect(editState.settings.pdfParser, PdfParserMode.ocr);
    expect(sent?.toJson(), {'pdf_parser': 'ocr'});
  });

  testWidgets('active prompt edit is bottom-right and saves inline', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.patchSettings(any())).thenAnswer((invocation) async {
      final patch = invocation.positionalArguments.single as SettingsPatch;
      return SettingsDto.fromJson(patch.toJson());
    });
    final container = ProviderContainer(
      overrides: testOverrides(readySession(client: api)),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SettingsPage(section: 'translation')),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('active-prompt-edit')));
    await tester.pump();
    expect(
      container.read(settingsControllerProvider).settings.translationMode,
      TranslationMode.custom,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('active-prompt-editor')))
          .controller!
          .text,
      academicPromptSummary,
    );
    await tester.enterText(
      find.byKey(const Key('active-prompt-editor')),
      '保持量子场论术语一致。',
    );
    await tester.tap(find.byKey(const Key('active-prompt-save')));
    await tester.pumpAndSettle();
    expect(
      container.read(settingsControllerProvider).settings.customPrompt,
      '保持量子场论术语一致。',
    );
    final row = tester.widget<Row>(
      find
          .ancestor(
            of: find.byKey(const Key('active-prompt-edit')),
            matching: find.byType(Row),
          )
          .first,
    );
    expect(row.mainAxisAlignment, MainAxisAlignment.end);
  });

  testWidgets('UI and runtime settings expose Chinese enum labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      testPage(
        const SingleChildScrollView(child: UiPreferencesPanel()),
        session: readySession(),
      ),
    );
    expect(find.text('跟随系统'), findsNWidgets(2));
    expect(find.text('布局密度'), findsOneWidget);
    expect(find.text('PDF 正文字号（pt）：11.0'), findsOneWidget);
    expect(find.text('PDF 页边距（mm）：22.0'), findsOneWidget);
    await tester.pumpWidget(
      testPage(const RuntimePrivacyPanel(), session: readySession()),
    );
    await tester.pump();
    expect(find.text('本地 Sidecar 模式'), findsOneWidget);
    expect(find.textContaining('服务状态：正常'), findsOneWidget);
    expect(find.text('远程后端 HTTPS 地址'), findsOneWidget);
    expect(find.text('源语言检测器'), findsOneWidget);
    expect(find.text('由大模型自动判断（默认）'), findsOneWidget);
    expect(find.text('清空全部历史记录（需二次确认）'), findsOneWidget);
    expect(proxyModeDisplayLabel(ProxyMode.system), '跟随系统代理');
    expect(modelOriginDisplayLabel(ModelOrigin.both), '已配置（远端可用）');
  });
}
