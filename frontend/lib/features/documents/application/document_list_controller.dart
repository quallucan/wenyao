import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class DocumentListController extends Notifier<List<DocumentSummary>> {
  @override
  List<DocumentSummary> build() =>
      ref.watch(sessionControllerProvider).documents;

  Future<List<DocumentSummary>> refresh() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return state;
    final page = await client.listDocuments(limit: 100);
    ref.read(sessionControllerProvider.notifier).state = ref
        .read(sessionControllerProvider)
        .copyWith(documents: page.items);
    return page.items;
  }

  Future<DocumentOverview> importSelected(
    LocalFileGrant grant, {
    PdfParserMode? pdfParser,
    Route? parserRoute,
  }) async {
    final session = ref.read(sessionControllerProvider);
    final client = session.client;
    if (client == null) throw StateError('后端尚未连接');
    final broker = LocalFileAccessBroker(
      apiClient: client,
      mode: session.info?.mode == 'remote'
          ? BackendMode.remote
          : BackendMode.sidecar,
    );
    final overview = await broker.importSelected(
      grant,
      pdfParser: pdfParser,
      parserRoute: parserRoute,
    );
    ref
        .read(documentJobControllerProvider(overview.docId).notifier)
        .setOverview(overview);
    await refresh();
    return overview;
  }
}

final documentListControllerProvider =
    NotifierProvider<DocumentListController, List<DocumentSummary>>(
      DocumentListController.new,
    );
