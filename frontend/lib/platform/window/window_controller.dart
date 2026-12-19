import 'dart:async';

import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

final class WindowController with WindowListener {
  WindowController({this.onCloseRequested, this.onGeometryChanged});
  final Future<void> Function()? onCloseRequested;
  final void Function(WindowGeometry geometry)? onGeometryChanged;

  Future<void> initialize({WindowGeometry? restore}) async {
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(960, 640));
    final geometry =
        restore ?? const WindowGeometry(width: 1440, height: 900, x: -1, y: -1);
    await windowManager.setSize(Size(geometry.width, geometry.height));
    if (geometry.x >= 0 && geometry.y >= 0) {
      await windowManager.setPosition(Offset(geometry.x, geometry.y));
    } else {
      await windowManager.center();
    }
    if (geometry.maximized) await windowManager.maximize();
    windowManager.addListener(this);
  }

  Future<WindowGeometry> currentGeometry() async {
    final size = await windowManager.getSize();
    final position = await windowManager.getPosition();
    return WindowGeometry(
      width: size.width,
      height: size.height,
      x: position.dx,
      y: position.dy,
      maximized: await windowManager.isMaximized(),
    );
  }

  Future<void> close() async => windowManager.close();
  Future<void> dispose() async => windowManager.removeListener(this);

  @override
  void onWindowClose() {
    if (onCloseRequested != null) {
      unawaited(onCloseRequested!());
    } else {
      unawaited(windowManager.destroy());
    }
  }

  @override
  void onWindowResize() => _report();
  @override
  void onWindowMove() => _report();
  @override
  void onWindowMaximize() => _report();
  @override
  void onWindowUnmaximize() => _report();

  void _report() {
    final callback = onGeometryChanged;
    if (callback == null) return;
    unawaited(currentGeometry().then((geometry) => callback(geometry)));
  }
}
