import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/glossary/presentation/glossary_picker.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class GlossaryController extends Notifier<List<GlossaryDto>> {
  @override
  List<GlossaryDto> build() => const [];
  ApiClient get _client => ref.read(sessionControllerProvider).client!;
  Future<void> load() async {
    state = await _client.glossaries();
    ref.invalidate(glossaryListProvider);
  }

  Future<GlossaryDto> create(GlossaryWrite write) async {
    final result = await _client.createGlossary(write: write);
    await load();
    return result;
  }

  Future<GlossaryDto> importCsv(String name, MultipartFile file) async {
    final result = await _client.createGlossary(
      csv: FormData.fromMap({'name': name, 'file': file}),
    );
    await load();
    return result;
  }

  Future<GlossaryDto> update(String id, GlossaryWrite write) async {
    final result = await _client.updateGlossary(id, write: write);
    await load();
    return result;
  }

  Future<void> delete(String id) async {
    await _client.deleteGlossary(id);
    await load();
  }
}

final glossaryControllerProvider =
    NotifierProvider<GlossaryController, List<GlossaryDto>>(
      GlossaryController.new,
    );
