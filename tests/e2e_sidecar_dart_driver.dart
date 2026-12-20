import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/services/sidecar/sidecar_supervisor.dart';
import 'package:dio/dio.dart';

/// Cross-process E2E: Real Dart SidecarSupervisor + REAL WindowsSidecarProcessBackend
/// (Win32 Job Object + 64-hex stdin token + dual-field ready beacon) <-> Real Python FastAPI Sidecar.
/// Consumes 0 live LLM calls.
Future<void> main() async {
  final root = Directory.current.path;
  final pythonExe =
      Platform.environment['E2E_PYTHON_EXE'] ??
      '$root\\backend\\.venv\\Scripts\\python.exe';
  if (!File(pythonExe).existsSync()) {
    stderr.writeln('Missing backend venv python: $pythonExe');
    exit(2);
  }

  final supervisor = SidecarSupervisor(
    backend: WindowsSidecarProcessBackend(),
    executable: pythonExe,
    additionalArguments: const ['-m', 'app.main'],
    autoRestart: false,
  );

  final tempDir = await Directory.systemTemp.createTemp('aitrans_dart_e2e_doc_');
  ApiClient? client;
  try {
    final session = await supervisor.start();
    stdout.writeln('PASS 1/8 Sidecar ready (Win32 Job Object): ${session.baseUri} pid=${session.pid} v=${session.appVersion}');

    client = ApiClient(
      context: RequestContext(
        baseUri: session.baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: session.token,
      ),
    );

    final health = await client.health();
    _expect(health.status == 'ready', 'Expected health.status=ready, got ${health.status}');
    _expect(health.db == 'ok', 'Expected health.db=ok, got ${health.db}');
    _expect(health.typstAvailable, 'Expected typstAvailable=true');
    stdout.writeln('PASS 2/8 Health: status=${health.status} db=${health.db} typst=${health.typstAvailable}');

    final info = await client.systemInfo();
    _expect(info.mode == 'sidecar', 'Expected mode=sidecar');
    _expect(info.formats.contains(DocumentFormat.pdf), 'Expected pdf format');
    _expect(info.formats.contains(DocumentFormat.latex), 'Expected latex format');
    _expect(info.exportEngines.contains('typst'), 'Expected typst export engine');
    stdout.writeln('PASS 3/8 SystemInfo: platform=${info.platform} formats=${info.formats.map((e) => e.name).toList()}');

    final catalog = await client.languageCatalog();
    _expect(catalog.items.length >= 100, 'Expected >=100 languages, got ${catalog.items.length}');
    final de = await client.languageCatalog(q: 'Deutsch');
    _expect(de.items.any((l) => l.code == 'de'), 'Expected Deutsch -> de');
    stdout.writeln('PASS 4/8 LanguageCatalog: total=${catalog.items.length} search(Deutsch)=${de.items.length}');

    final settings = await client.settings();
    _expect(settings.translationMode == TranslationMode.academic_research, 'Default mode academic_research');
    final patched = await client.patchSettings(const SettingsPatch({'doc_concurrency': 3}));
    _expect(patched.docConcurrency == 3, 'Patched docConcurrency=3');
    final bundle = await client.exportSettings();
    _expect(bundle.schemaVersion == 1, 'Bundle schemaVersion=1');
    stdout.writeln('PASS 5/8 Settings GET/PATCH/export OK');

    final createdGlossary = await client.createGlossary(
      write: const GlossaryWrite(
        name: 'Quantum',
        terms: [GlossaryTerm(source: 'spin', target: '自旋', note: 'QM')],
      ),
    );
    final updatedGlossary = await client.updateGlossary(
      createdGlossary.glossaryId,
      csv: FormData.fromMap({
        'name': 'Quantum',
        'file': MultipartFile.fromBytes(
          utf8.encode('\uFEFFsource,target,note\nspin,自旋,QM\nhamiltonian,哈密顿量,QM\n'),
          filename: 'terms.csv',
        ),
      }),
    );
    _expect(updatedGlossary.terms.length == 2, 'Updated glossary via CSV has 2 terms');
    await client.deleteGlossary(createdGlossary.glossaryId);
    stdout.writeln('PASS 6/8 Glossary JSON create + CSV PUT update + DELETE OK');

    final sampleDoc = File('${tempDir.path}\\sample.md')
      ..writeAsStringSync('# Hamiltonian\n\nEnergy is \$E = mc^2\$.\n');
    final overview = await client.importDocument(
      localFile: LocalFileRequest(sampleDoc.path),
    );
    _expect(overview.status == JobState.ready, 'Expected doc ready');
    _expect(overview.protection.mathInline >= 1, 'Expected inline math protected');
    final detail = await client.documentDetail(overview.docId);
    _expect(detail.chunks.isNotEmpty, 'Expected >=1 chunk');
    await client.deleteDocument(overview.docId);

    var rejected403 = false;
    try {
      await client.importDocument(
        localFile: const LocalFileRequest(r'\\server\share\evil.txt'),
      );
    } on ApiException catch (e) {
      rejected403 = e.statusCode == 403 && e.error?.code == ApiErrorCode.E_AUTH_FORBIDDEN;
    }
    _expect(rejected403, 'Expected UNC path to be rejected with 403 E_AUTH_FORBIDDEN');
    stdout.writeln('PASS 7/8 Document LocalFile import + Detail + Delete + UNC 403 rejection OK');

    final sw = Stopwatch()..start();
    await supervisor.shutdown();
    sw.stop();
    _expect(supervisor.status == SidecarStatus.stopped, 'Expected sidecar stopped');
    _expect(sw.elapsedMilliseconds < 3500, 'Expected shutdown <3.5s, got ${sw.elapsedMilliseconds}ms');
    stdout.writeln('PASS 8/8 Graceful Sidecar shutdown in ${sw.elapsedMilliseconds}ms');
    stdout.writeln('ALL 8 CROSS-PROCESS DART<->PYTHON SIDECAR E2E CHECKS PASSED!');
  } finally {
    await client?.close();
    if (supervisor.status != SidecarStatus.stopped) {
      await supervisor.shutdown();
    }
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  }
}

void _expect(bool condition, String message) {
  if (!condition) throw StateError('ASSERTION FAILED: $message');
}
