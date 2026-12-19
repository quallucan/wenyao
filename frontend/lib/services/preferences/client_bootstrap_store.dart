import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';

final class ClientBootstrap {
  const ClientBootstrap({
    this.mode = BackendModePreference.sidecar,
    this.remoteUrl,
    this.credentialReference,
    this.saveDirectory,
    this.windowGeometry,
  });
  final BackendModePreference mode;
  final String? remoteUrl;
  final String? credentialReference;
  final String? saveDirectory;
  final WindowGeometry? windowGeometry;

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
    );
  }
  Json toJson() => {
    'mode': mode.name,
    'remote_url': remoteUrl,
    'credential_reference': credentialReference,
    'save_directory': saveDirectory,
    'window': windowGeometry?.toJson(),
  };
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
