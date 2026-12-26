import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter/foundation.dart';

enum TextNewlineShortcut {
  enter,
  ctrlOrShiftEnter;

  String get wireValue => switch (this) {
    TextNewlineShortcut.enter => 'enter',
    TextNewlineShortcut.ctrlOrShiftEnter => 'ctrl_shift_enter',
  };

  static String get _primaryModifierLabel =>
      defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Ctrl';

  String get displayLabel => switch (this) {
    TextNewlineShortcut.enter => 'Enter',
    TextNewlineShortcut.ctrlOrShiftEnter =>
      '$_primaryModifierLabel/Shift+Enter',
  };

  String get submitShortcutLabel => switch (this) {
    TextNewlineShortcut.enter => '$_primaryModifierLabel/Shift+Enter',
    TextNewlineShortcut.ctrlOrShiftEnter => 'Enter',
  };

  static TextNewlineShortcut fromWire(Object? value) =>
      value == 'ctrl_shift_enter'
      ? TextNewlineShortcut.ctrlOrShiftEnter
      : TextNewlineShortcut.enter;
}

final class ClientBootstrap {
  const ClientBootstrap({
    this.mode = BackendModePreference.sidecar,
    this.remoteUrl,
    this.credentialReference,
    this.saveDirectory,
    this.windowGeometry,
    this.lastRoutes = const {},
    this.modelDisplayNames = const {},
    this.thinkingEnabled = false,
    this.textNewlineShortcut = TextNewlineShortcut.enter,
  });
  final BackendModePreference mode;
  final String? remoteUrl;
  final String? credentialReference;
  final String? saveDirectory;
  final WindowGeometry? windowGeometry;
  final Map<TaskType, Route> lastRoutes;
  final Map<String, String> modelDisplayNames;
  final bool thinkingEnabled;
  final TextNewlineShortcut textNewlineShortcut;

  factory ClientBootstrap.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {
        'mode',
        'remote_url',
        'credential_reference',
        'save_directory',
        'window',
        'last_routes',
        'model_display_names',
        'thinking_enabled',
        'text_newline_shortcut',
      },
    );
    return ClientBootstrap(
      mode: json['mode'] == 'remote'
          ? BackendModePreference.remote
          : BackendModePreference.sidecar,
      remoteUrl: nullableString(json['remote_url']),
      credentialReference: nullableString(json['credential_reference']),
      saveDirectory: nullableString(json['save_directory']),
      windowGeometry: json['window'] == null
          ? null
          : WindowGeometry.fromJson(jsonMap(json['window'])),
      lastRoutes: _lastRoutesFromJson(json['last_routes']),
      modelDisplayNames: json['model_display_names'] == null
          ? const {}
          : jsonMap(json['model_display_names'])
                .map((key, value) => MapEntry(key, stringValue(value))),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
      textNewlineShortcut: TextNewlineShortcut.fromWire(
        json['text_newline_shortcut'],
      ),
    );
  }
  Json toJson() => {
    'mode': mode.name,
    'remote_url': remoteUrl,
    'credential_reference': credentialReference,
    'save_directory': saveDirectory,
    'window': windowGeometry?.toJson(),
    'last_routes': {
      for (final entry in lastRoutes.entries)
        entry.key.name: entry.value.toJson(),
    },
    'model_display_names': modelDisplayNames,
    'thinking_enabled': thinkingEnabled,
    'text_newline_shortcut': textNewlineShortcut.wireValue,
  };

  ClientBootstrap copyWith({
    BackendModePreference? mode,
    String? remoteUrl,
    String? credentialReference,
    String? saveDirectory,
    WindowGeometry? windowGeometry,
    Map<TaskType, Route>? lastRoutes,
    Map<String, String>? modelDisplayNames,
    bool? thinkingEnabled,
    TextNewlineShortcut? textNewlineShortcut,
  }) => ClientBootstrap(
    mode: mode ?? this.mode,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    credentialReference: credentialReference ?? this.credentialReference,
    saveDirectory: saveDirectory ?? this.saveDirectory,
    windowGeometry: windowGeometry ?? this.windowGeometry,
    lastRoutes: lastRoutes ?? this.lastRoutes,
    modelDisplayNames: modelDisplayNames ?? this.modelDisplayNames,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
    textNewlineShortcut: textNewlineShortcut ?? this.textNewlineShortcut,
  );

  static Map<TaskType, Route> _lastRoutesFromJson(Object? value) {
    if (value == null) return const {};
    final json = jsonMap(value);
    checkKeys(
      json,
      required: const {},
      optional: TaskType.values.map((task) => task.name).toSet(),
    );
    return {
      for (final entry in json.entries)
        if (entry.value != null)
          enumValue(entry.key, TaskType.values): Route.fromJson(
            jsonMap(entry.value),
          ),
    };
  }
}

enum BackendModePreference { sidecar, remote }

final class WindowGeometry {
  const WindowGeometry({
    required this.width,
    required this.height,
    required this.x,
    required this.y,
    this.maximized = false,
  });
  final double width;
  final double height;
  final double x;
  final double y;
  final bool maximized;
  factory WindowGeometry.fromJson(Json json) {
    checkKeys(json, required: {'width', 'height', 'x', 'y', 'maximized'});
    return WindowGeometry(
      width: doubleValue(json['width']),
      height: doubleValue(json['height']),
      x: doubleValue(json['x']),
      y: doubleValue(json['y']),
      maximized: boolValue(json['maximized']),
    );
  }
  Json toJson() => {
    'width': width,
    'height': height,
    'x': x,
    'y': y,
    'maximized': maximized,
  };
  WindowGeometry clampToWorkArea(double workWidth, double workHeight) {
    final clampedWidth = width.clamp(960, workWidth).toDouble();
    final clampedHeight = height.clamp(640, workHeight).toDouble();
    return WindowGeometry(
      width: clampedWidth,
      height: clampedHeight,
      x: x.clamp(0, (workWidth - clampedWidth).clamp(0, workWidth)).toDouble(),
      y: y
          .clamp(0, (workHeight - clampedHeight).clamp(0, workHeight))
          .toDouble(),
      maximized: maximized,
    );
  }
}

final class ClientBootstrapStore {
  const ClientBootstrapStore(this.file);
  final File file;
  Future<ClientBootstrap> load() async {
    if (!await file.exists()) return const ClientBootstrap();
    final decoded = jsonDecode(await file.readAsString());
    return ClientBootstrap.fromJson(jsonMap(decoded));
  }

  Future<void> save(ClientBootstrap bootstrap) async {
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    await part.writeAsString(jsonEncode(bootstrap.toJson()), flush: true);
    if (await file.exists()) await file.delete();
    await part.rename(file.path);
  }
}
