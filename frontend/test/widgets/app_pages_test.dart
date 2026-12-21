import 'package:ai_translator/app/bootstrap.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

final class RecoverySessionController extends TestSessionController {
  RecoverySessionController()
    : super(
        const SessionState(
          status: SessionStatus.failed,
          diagnostic:
              'ProcessException: ai-translator-backend.exe was not found',
        ),
      );

  String? savedReference;
  String? savedSecret;
  ClientBootstrap? switchedBootstrap;

  @override
  Future<void> saveRemoteCredential(String reference, String secret) async {
    savedReference = reference;
    savedSecret = secret;
  }

  @override
  Future<void> switchMode(ClientBootstrap bootstrap) async {
    switchedBootstrap = bootstrap;
  }
}

void main() {
  testWidgets('recovery mode button opens dialog and submits remote settings', (
    tester,
  ) async {
    final controller = RecoverySessionController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sessionControllerProvider.overrideWith(() => controller)],
        child: const MaterialApp(
          home: BootstrapGate(autoStart: false, child: Text('ready')),
        ),
      ),
    );

    expect(
      find.text(
        '未找到本地后端程序（ai-translator-backend）。请确认它位于应用目录的 backend 子目录中，或改用远程后端。',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('切换模式 / 前往设置'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('切换运行模式'), findsOneWidget);
    await tester.tap(find.text('远程后端'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).at(0),
      'https://translate.example',
    );
    await tester.enterText(find.byType(TextField).at(1), 'new-secret');
    await tester.tap(find.text('应用并切换'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.savedReference, 'remote:https://translate.example');
    expect(controller.savedSecret, 'new-secret');
    expect(controller.switchedBootstrap?.mode, BackendModePreference.remote);
    expect(
      controller.switchedBootstrap?.remoteUrl,
      'https://translate.example',
    );
    expect(
      controller.switchedBootstrap?.credentialReference,
      'remote:https://translate.example',
    );
  });
}
