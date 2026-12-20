import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

final class DocumentChunkSlot {
  const DocumentChunkSlot({
    required this.chunkId,
    required this.chunkIndex,
    this.sourceMarkdown = '',
    this.translatedMarkdown,
    this.settledMarkdown,
    this.status = BlockState.pending,
    this.errorCode,
    this.revision = 0,
    this.lastSequence = 0,
    this.hasDelta = false,
  });
  final String chunkId;
  final int chunkIndex;
  final String sourceMarkdown;
  final String? translatedMarkdown;
  final String? settledMarkdown;
  final BlockState status;
  final ApiErrorCode? errorCode;
  final int revision;
  final int lastSequence;
  final bool hasDelta;
  bool get isPreserved => status == BlockState.preserved;
  String get displayText =>
      translatedMarkdown ?? (isPreserved ? sourceMarkdown : '');

  DocumentChunkSlot copyWith({
    String? chunkId,
    String? sourceMarkdown,
    Object? translatedMarkdown = undefined,
    Object? settledMarkdown = undefined,
    BlockState? status,
    Object? errorCode = undefined,
    int? revision,
    int? lastSequence,
    bool? hasDelta,
  }) => DocumentChunkSlot(
    chunkId: chunkId ?? this.chunkId,
    chunkIndex: chunkIndex,
    sourceMarkdown: sourceMarkdown ?? this.sourceMarkdown,
    translatedMarkdown: translatedMarkdown == undefined
        ? this.translatedMarkdown
        : translatedMarkdown as String?,
    settledMarkdown: settledMarkdown == undefined
        ? this.settledMarkdown
        : settledMarkdown as String?,
    status: status ?? this.status,
    errorCode: errorCode == undefined
        ? this.errorCode
        : errorCode as ApiErrorCode?,
    revision: revision ?? this.revision,
    lastSequence: lastSequence ?? this.lastSequence,
    hasDelta: hasDelta ?? this.hasDelta,
  );
}

final class DocumentSlotState {
  const DocumentSlotState({
    required this.docId,
    required this.runId,
    required this.slots,
    this.lastSequence = 0,
    this.finalText,
    this.retryPreview,
    this.retryChunkIndex,
  });
  final String docId;
  final String runId;
  final IMap<int, DocumentChunkSlot> slots;
  final int lastSequence;
  final String? finalText;
  final DocumentChunkSlot? retryPreview;
  final int? retryChunkIndex;
  List<int> get orderedIndices => slots.keys.toList()..sort();
  List<DocumentChunkSlot> get orderedSlots =>
      orderedIndices.map((index) => slots[index]!).toList();
  List<DocumentChunkSlot> get exceptionSlots => orderedSlots
      .where(
        (slot) =>
            slot.status == BlockState.preserved ||
            slot.status == BlockState.failed,
      )
      .toList();
  String get wholeSourceMarkdown => orderedSlots
      .map((slot) => slot.sourceMarkdown.trim())
      .where((text) => text.isNotEmpty)
      .join('\n\n');
  String get wholeTranslatedMarkdown {
    if (finalText != null && finalText!.isNotEmpty) return finalText!;
    return orderedSlots
        .where(
          (slot) =>
              slot.status == BlockState.completed ||
              slot.status == BlockState.preserved,
        )
        .map((slot) => slot.settledMarkdown?.trim() ?? '')
        .where((text) => text.isNotEmpty)
        .join('\n\n');
  }
}

final class DocumentSlotReducer {
  DocumentSlotReducer({required String docId, required String runId})
    : _state = DocumentSlotState(docId: docId, runId: runId, slots: IMap());
  DocumentSlotState _state;
  DocumentSlotState get state => _state;
  IMap<int, DocumentChunkSlot>? _retryBackup;

  DocumentSlotState alignDetail(DocumentDetail detail) {
    var slots = IMap<int, DocumentChunkSlot>();
    for (final chunk in detail.chunks) {
      slots = slots.add(
        chunk.chunkIndex,
        DocumentChunkSlot(
          chunkId: chunk.chunkId,
          chunkIndex: chunk.chunkIndex,
          sourceMarkdown: chunk.sourceMarkdown,
          translatedMarkdown: chunk.status == BlockState.preserved
              ? (chunk.translatedMarkdown ?? chunk.sourceMarkdown)
              : chunk.translatedMarkdown,
          settledMarkdown:
              chunk.status == BlockState.completed ||
                  chunk.status == BlockState.preserved
              ? (chunk.translatedMarkdown ?? chunk.sourceMarkdown)
              : null,
          status: chunk.status,
          errorCode: chunk.errorCode,
        ),
      );
    }
    _retryBackup = null;
    _state = DocumentSlotState(
      docId: detail.docId,
      runId: detail.runId ?? _state.runId,
      slots: slots,
      lastSequence: _sequence(detail.lastEventId) ?? _state.lastSequence,
      finalText: detail.snapshot,
    );
    return _state;
  }

  DocumentSlotState applyChunkStatus(
    ChunkStatusSseEvent event, {
    String? runId,
  }) {
    if (!_accept(runId, event.sequence)) return _state;
    final old = _state.slots[event.chunkIndex];
    if (_state.retryChunkIndex == event.chunkIndex &&
        _state.retryPreview != null) {
      final preview = _state.retryPreview!;
      final updated = preview.copyWith(
        chunkId: event.chunkId,
        status: event.status,
        settledMarkdown:
            event.status == BlockState.completed ||
                event.status == BlockState.preserved
            ? preview.displayText
            : null,
        lastSequence: event.sequence,
        revision: preview.revision + 1,
      );
      if (event.status == BlockState.completed ||
          event.status == BlockState.preserved) {
        _commitRetry(updated);
        _state = _copy(lastSequence: event.sequence);
      } else {
        _state = _copy(
          slots: _state.slots,
          retryPreview: updated,
          lastSequence: event.sequence,
        );
      }
      return _state;
    }
    final slot =
        (old ??
                DocumentChunkSlot(
                  chunkId: event.chunkId,
                  chunkIndex: event.chunkIndex,
                ))
            .copyWith(
              chunkId: event.chunkId,
              status: event.status,
              settledMarkdown:
                  event.status == BlockState.completed ||
                      event.status == BlockState.preserved
                  ? (old?.translatedMarkdown ??
                        (event.status == BlockState.preserved
                            ? old?.sourceMarkdown
                            : null))
                  : old?.settledMarkdown,
              lastSequence: event.sequence,
              revision: (old?.revision ?? 0) + 1,
            );
    _state = _copy(
      slots: _state.slots.add(event.chunkIndex, slot),
      lastSequence: event.sequence,
    );
    return _state;
  }

  DocumentSlotState applyDelta(DeltaSseEvent event, {String? runId}) {
    if (event.chunkIndex == null || !_accept(runId, event.sequence))
      return _state;
    final index = event.chunkIndex!;
    final retrying =
        _state.retryChunkIndex == index && _state.retryPreview != null;
    final old = retrying ? _state.retryPreview : _state.slots[index];
    final slot = old ?? DocumentChunkSlot(chunkId: '', chunkIndex: index);
    final text = (old?.hasDelta == true)
        ? old!.translatedMarkdown! + event.text
        : event.text;
    final updated = slot.copyWith(
      translatedMarkdown: text,
      lastSequence: event.sequence,
      revision: slot.revision + 1,
      hasDelta: true,
    );
    if (retrying) {
      _state = _copy(
        slots: _state.slots,
        retryPreview: updated,
        lastSequence: event.sequence,
      );
    } else {
      _state = _copy(
        slots: _state.slots.add(index, updated),
        lastSequence: event.sequence,
      );
    }
    return _state;
  }

  DocumentSlotState applyDone(DoneSseEvent event, {String? runId}) {
    if (!_accept(runId, event.sequence)) return _state;
    if (_state.retryPreview != null) _commitRetry(_state.retryPreview!);
    _state = _copy(
      slots: _state.slots,
      finalText: event.finalText,
      lastSequence: event.sequence,
    );
    return _state;
  }

  DocumentSlotState applyError(ErrorSseEvent event, {String? runId}) {
    if (!_accept(runId, event.sequence)) return _state;
    if (_state.retryPreview != null) rollbackRetry();
    _state = _copy(slots: _state.slots, lastSequence: event.sequence);
    return _state;
  }

  DocumentSlotState beginRetry(String newRunId, int chunkIndex) {
    final old = _state.slots[chunkIndex];
    if (old == null) throw StateError('Cannot retry an unknown chunk');
    _retryBackup = _state.slots;
    final preview = old.copyWith(
      translatedMarkdown: null,
      status: BlockState.running,
      revision: old.revision + 1,
      hasDelta: false,
    );
    _state = DocumentSlotState(
      docId: _state.docId,
      runId: newRunId,
      slots: _state.slots,
      lastSequence: 0,
      finalText: _state.finalText,
      retryPreview: preview,
      retryChunkIndex: chunkIndex,
    );
    return _state;
  }

  DocumentSlotState rollbackRetry() {
    if (_retryBackup != null) {
      _state = DocumentSlotState(
        docId: _state.docId,
        runId: _state.runId,
        slots: _retryBackup!,
        lastSequence: _state.lastSequence,
        finalText: _state.finalText,
      );
    }
    _retryBackup = null;
    return _state;
  }

  void _commitRetry(DocumentChunkSlot slot) {
    final index = _state.retryChunkIndex!;
    _state = DocumentSlotState(
      docId: _state.docId,
      runId: _state.runId,
      slots: _state.slots.add(index, slot.copyWith(status: slot.status)),
      lastSequence: _state.lastSequence,
      finalText: _state.finalText,
    );
    _retryBackup = null;
  }

  bool _accept(String? runId, int? sequence) {
    if ((runId != null && runId != _state.runId) ||
        sequence == null ||
        sequence <= _state.lastSequence)
      return false;
    return true;
  }

  DocumentSlotState _copy({
    IMap<int, DocumentChunkSlot>? slots,
    Object? finalText = undefined,
    int? lastSequence,
    DocumentChunkSlot? retryPreview,
  }) => DocumentSlotState(
    docId: _state.docId,
    runId: _state.runId,
    slots: slots ?? _state.slots,
    lastSequence: lastSequence ?? _state.lastSequence,
    finalText: finalText == undefined ? _state.finalText : finalText as String?,
    retryPreview: retryPreview ?? _state.retryPreview,
    retryChunkIndex: _state.retryChunkIndex,
  );

  static int? _sequence(String? id) {
    if (id == null) return null;
    final colon = id.lastIndexOf(':');
    return colon < 0 ? null : int.tryParse(id.substring(colon + 1));
  }
}
