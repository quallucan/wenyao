import 'dart:async';
import 'dart:io';

import 'package:ai_translator/app/app.dart';
import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/platform/paths/platform_paths.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

export 'package:ai_translator/app/app.dart' show AiTranslatorApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final container = ProviderContainer(
    overrides: [desktopIntegrationEnabledProvider.overrideWithValue(desktop)],
  );
  unawaited(container.read(sessionControllerProvider.notifier).bootstrap());
  try {
    if (desktop) await _initializeWindow();
    runApp(
      UncontrolledProviderScope(
        container: container,
        child: const AiTranslatorApp(),
      ),
    );
  } on Object {
    container.dispose();
    rethrow;
  }
}

Future<void> _initializeWindow() async {
  await windowManager.ensureInitialized();
  var geometry = const WindowGeometry(width: 1440, height: 900, x: -1, y: -1);
  try {
    final paths = PlatformPaths.fromEnvironment();
    geometry =
        (await ClientBootstrapStore(
          File(paths.clientBootstrapFile),
        ).load()).windowGeometry ??
        geometry;
  } on Object {
    // Corrupt client bootstrap data falls back to safe window defaults.
  }
  final display = await screenRetriever.getPrimaryDisplay();
  final workArea = display.visibleSize ?? display.size;
  final clamped = geometry.clampToWorkArea(workArea.width, workArea.height);
  final origin = display.visiblePosition ?? Offset.zero;
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: Size(clamped.width, clamped.height),
      minimumSize: const Size(960, 640),
      center: geometry.x < 0,
      title: '文鳐',
    ),
    () async {
      if (geometry.x >= 0) {
        await windowManager.setPosition(
          Offset(origin.dx + clamped.x, origin.dy + clamped.y),
        );
      }
      if (clamped.maximized) await windowManager.maximize();
      await windowManager.show();
      await windowManager.focus();
    },
  );
}
