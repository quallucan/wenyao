import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:ai_translator/core/privacy/route_privacy.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/core/widgets/quota_exhausted_dialog.dart';
import 'package:ai_translator/core/widgets/rate_limit_banner.dart';
import 'package:ai_translator/core/widgets/target_language_picker.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'TargetLanguagePicker searches pinned catalog and selects a language',
    (tester) async {
      LanguageSelection? selected;
      await tester.pumpWidget(
        testPage(
          TargetLanguagePicker(
            target: LanguageSelection.auto,
            source: LanguageSelection.auto,
            catalog: testCatalog,
            onChanged: (target, _) => selected = target,
          ),
          session: readySession(catalog: testCatalog),
        ),
      );
      await tester.tap(find.byKey(const Key('target-language-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Deutsch');
      await tester.pump();
      await tester.tap(find.byKey(const Key('pinned-de')));
      await tester.pumpAndSettle();
      expect(selected, LanguageSelection.custom('德语'));
    },
  );

  testWidgets(
    'TargetLanguagePicker supports unrestricted custom language without catalog',
    (tester) async {
      LanguageSelection? selected;
      LanguageSelection? source;
      await tester.pumpWidget(
        testPage(
          TargetLanguagePicker(
            target: LanguageSelection.auto,
            source: LanguageSelection.auto,
            onChanged: (target, value) {
              selected = target;
              source = value;
            },
          ),
          session: readySession(),
        ),
      );
      await tester.tap(find.byKey(const Key('target-language-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Ancient Greek');
      await tester.pump();
      expect(find.text('目录不可用，可直接输入自定义语言。'), findsOneWidget);
      await tester.tap(find.text('使用“Ancient Greek”作为自定义自然语言'));
      await tester.pumpAndSettle();
      expect(selected?.value, 'Ancient Greek');
      expect(source, LanguageSelection.auto);
    },
  );

  testWidgets(
    'RateLimitBanner uses monotonic countdown and keeps cancel enabled',
    (tester) async {
      var cancelled = false;
      await tester.pumpWidget(
        testPage(
          RateLimitBanner(
            retryAfterMs: 50,
            providerName: 'Lab',
            onCancel: () => cancelled = true,
          ),
          session: readySession(),
        ),
      );
      expect(find.textContaining('Lab 限流等待中'), findsOneWidget);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('0s'), findsOneWidget);
      await tester.tap(find.text('取消'));
      expect(cancelled, isTrue);
    },
  );

  testWidgets(
    'QuotaExhaustedDialog requires confirmation and refuses route loops',
    (tester) async {
      const current = Route(providerId: 'p1', modelId: 'm1');
      const fallback = Route(providerId: 'p2', modelId: 'm2');
      final error = ApiErrorDto(
        code: ApiErrorCode.E_LLM_QUOTA_EXHAUSTED,
        message: 'quota',
        retryable: false,
        quotaScope: QuotaScope.weekly,
        requestId: 'r1',
      );
      await tester.pumpWidget(
        testPage(
          QuotaExhaustedDialog(
            error: error,
            currentRoute: current,
            fallbackRoute: fallback,
            fallbackPrivacy: RoutePrivacy(
              fact: RouteFact.cloudExternal,
              externalDetector: false,
            ),
          ),
          session: readySession(),
        ),
      );
      expect(find.text('确认使用备用模型'), findsOneWidget);
      expect(find.textContaining('weekly'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '确认使用备用模型'),
      );
      expect(button.onPressed, isNotNull);
      await tester.pumpWidget(
        testPage(
          QuotaExhaustedDialog(
            error: error,
            currentRoute: current,
            fallbackRoute: fallback,
            attemptedRoutes: {'p2/m2'},
          ),
          session: readySession(),
        ),
      );
      final attempted = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '确认使用备用模型'),
      );
      expect(attempted.onPressed, isNull);
      expect(find.textContaining('禁止循环回退'), findsOneWidget);
    },
  );

  test('ErrorFeedbackMapper covers all 40 errors and 11 warnings with concrete actions', () {
    final errors = ApiErrorCode.values.where(
      (code) => code != ApiErrorCode.unknown,
    );
    expect(errors.length, 40);
    for (final code in [...errors, ApiErrorCode.unknown]) {
      final feedback = ErrorFeedbackMapper.fromError(code);
      expect(feedback.message, isNotEmpty);
      expect(feedback.action, isNotEmpty);
      expect(feedback.tier, isNotNull);
    }
    expect(
      ErrorFeedbackMapper.fromError(ApiErrorCode.E_LLM_QUOTA_EXHAUSTED).tier,
      FeedbackTier.modal,
    );
    expect(
      ErrorFeedbackMapper.fromError(ApiErrorCode.E_SYSTEM_DB_LOCKED).tier,
      FeedbackTier.recovery,
    );
    expect(WarningCode.values.length, 11);
    for (final code in WarningCode.values) {
      expect(ErrorFeedbackMapper.fromWarning(code).action, isNotEmpty);
    }
  });
}
