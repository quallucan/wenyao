import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/services/sidecar/sidecar_supervisor.dart';

/// Production Release Bundle E2E: launches Release\backend\ai-translator-backend.exe
/// directly (empty env, PyInstaller onedir + Win32 Job Object + ReadyBeacon + ApiClient).
Future<void> main() async {
  final root = Directory.current.path;
  final backendExe =
      '$root\\frontend\\build\\windows\\x64\\runner\\Release\\backend\\ai-translator-backend.exe';
  if (!File(backendExe).existsSync()) {
    throw StateError('Missing packaged sidecar: $backendExe');
  }
  stdout.writeln('Packaged sidecar: $backendExe');
  final supervisor = SidecarSupervisor(
    backend: WindowsSidecarProcessBackend(),
    executable: backendExe,
    additionalArguments: const [],
    autoRestart: false,
  );
  ApiClient? client;
  try {
    final swStart = Stopwatch()..start();
    final session = await supervisor.start();
    swStart.stop();
    stdout.writeln(
      'PASS 1/5 Frozen Sidecar ready in ${swStart.elapsedMilliseconds}ms: ${session.baseUri} pid=${session.pid}',
    );
    client = ApiClient(
      context: RequestContext(
        baseUri: session.baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: session.token,
      ),
    );
    final health = await client.health();
    if (health.status != 'ready' || health.db != 'ok' || !health.typstAvailable) {
      throw StateError('Unhealthy: ${health.toJson()}');
    }
    stdout.writeln(
      'PASS 2/5 Health: status=${health.status} db=${health.db} typst=${health.typstAvailable}',
    );
    final info = await client.systemInfo();
    final catalog = await client.languageCatalog();
    stdout.writeln(
      'PASS 3/5 Info+Catalog: formats=${info.formats.map((f) => f.name).toList()} langs=${catalog.items.length}',
    );
    final tempMd = File('${Directory.systemTemp.path}\\frozen_check_$pid.md')
      ..writeAsStringSync('# Test\n\nFormula \$E=mc^2\$.\n');
    try {
      final ov = await client.importDocument(
        localFile: LocalFileRequest(tempMd.path),
      );
      if (ov.status != JobState.ready || ov.protection.mathInline < 1) {
        throw StateError('Doc parse failed');
      }
      await client.deleteDocument(ov.docId);
      stdout.writeln('PASS 4/5 Frozen --parse-document LocalFile import + delete OK');
    } finally {
      if (tempMd.existsSync()) tempMd.deleteSync();
    }
    final swStop = Stopwatch()..start();
    await supervisor.shutdown();
    swStop.stop();
    stdout.writeln('PASS 5/5 Frozen graceful shutdown in ${swStop.elapsedMilliseconds}ms');
    stdout.writeln('ALL 5 PRODUCTION RELEASE BUNDLE CHECKS PASSED!');
  } finally {
    await client?.close();
    if (supervisor.status != SidecarStatus.stopped) await supervisor.shutdown();
  }
}
