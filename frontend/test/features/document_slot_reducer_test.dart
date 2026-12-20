import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
import 'package:flutter_test/flutter_test.dart';

const doc = '00000000-0000-4000-8000-000000000003';
const chunk = '00000000-0000-4000-8000-000000000004';
const run = '00000000-0000-4000-8000-000000000007';
const newRun = '00000000-0000-4000-8000-000000000008';

ChunkStatusSseEvent status(
  int index,
  int seq,
  BlockState state, [
  String id = chunk,
]) => ChunkStatusSseEvent(
  docId: doc,
  chunkId: id,
  chunkIndex: index,
  status: state,
  progressPercent: 50,
  completedChunks: 1,
  totalChunks: 2,
  eventId: '$run:$seq',
  sequence: seq,
);
DeltaSseEvent delta(int index, int seq, String text) => DeltaSseEvent(
  text: text,
  chunkIndex: index,
  seq: seq,
  eventId: '$run:$seq',
  sequence: seq,
);
DoneSseEvent done(int seq, String text) => DoneSseEvent(
  DoneResponse(
    requestId: run,
    finalText: text,
    usage: const Usage(),
    latencyMs: 1,
    warnings: const [],
  ),
  eventId: '$run:$seq',
  sequence: seq,
);

DocumentDetail detail({
  String? eventId,
  String snapshot = 'snapshot',
  BlockState state = BlockState.completed,
}) => DocumentDetail.fromJson(<String, Object?>{
  'doc_id': doc,
  'file_name': 'a.txt',
  'file_format': 'txt',
  'status': 'paused',
  'total_chunks': 1,
  'completed_chunks': 1,
  'progress_percent': 100,
  'target_language': 'auto',
  'detected_language_label': null,
  'run_id': run,
  'created_at': '2026-12-20T00:00:00.000Z',
  'updated_at': '2026-12-20T00:00:00.000Z',
  'sections': [],
  'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
  'warnings': [],
  'chunks': [
    {
      'chunk_id': chunk,
      'chunk_index': 0,
      'section_path': <String>[],
      'source_markdown': 'source',
      'translated_markdown': state == BlockState.preserved
          ? 'source'
          : 'committed',
      'status': state.name,
      'retry_count': 0,
      'error_code': null,
    },
  ],
  'snapshot': snapshot,
  'last_event_id': eventId,
  'error': null,
});

void main() {
  test('status may precede body and out-of-order completion never changes reading order', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run);
    reducer.applyChunkStatus(status(1, 1, BlockState.running));
    reducer.applyChunkStatus(status(0, 2, BlockState.completed));
    reducer.applyDelta(delta(1, 3, 'second'));
    reducer.applyDelta(delta(0, 4, 'first'));
    expect(reducer.state.orderedIndices, [0, 1]);
    expect(reducer.state.orderedSlots.map((s) => s.displayText), [
      'first',
      'second',
    ]);
  });

  test('first delta replaces a slot and optional fragments append; duplicate seq is dropped', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run);
    reducer.applyDelta(delta(0, 1, 'full markdown\n'));
    reducer.applyDelta(delta(0, 2, 'fragment'));
    reducer.applyDelta(delta(0, 2, 'duplicate'));
    expect(reducer.state.slots[0]?.displayText, 'full markdown\nfragment');
    expect(reducer.state.lastSequence, 2);
  });

  test('stale run generations cannot overwrite committed slots', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run);
    reducer.applyDelta(delta(0, 1, 'current'));
    reducer.applyDelta(delta(0, 2, 'stale'), runId: newRun);
    expect(reducer.state.slots[0]?.displayText, 'current');
    expect(reducer.state.lastSequence, 1);
  });

  test('whole document output publishes only settled chunks, never deltas', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run);
    reducer.applyChunkStatus(status(0, 1, BlockState.running));
    reducer.applyDelta(delta(0, 2, '# 第一部分\n\n正在'));
    expect(reducer.state.wholeTranslatedMarkdown, isEmpty);
    reducer.applyDelta(delta(0, 3, '# 第一部分\n\n正在'));
    reducer.applyChunkStatus(status(0, 4, BlockState.completed));
    expect(reducer.state.wholeTranslatedMarkdown, '# 第一部分\n\n正在# 第一部分\n\n正在');
    final settled = reducer.state.wholeTranslatedMarkdown;
    reducer.applyDelta(delta(0, 5, '迟到的增量'));
    expect(reducer.state.wholeTranslatedMarkdown, settled);
    reducer.applyDone(done(6, '【中文】\n\n# 权威全文'));
    expect(reducer.state.wholeTranslatedMarkdown, '【中文】\n\n# 权威全文');
    expect(reducer.state.finalText, '【中文】\n\n# 权威全文');
  });

  test('Done final_text is authoritative', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run);
    reducer.applyDelta(delta(0, 1, 'preview'));
    reducer.applyDone(done(2, 'authoritative full text'));
    expect(reducer.state.finalText, 'authoritative full text');
  });

  test('retry preview commits only on success and rolls back on error', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: run)
      ..alignDetail(detail());
    reducer.beginRetry(newRun, 0);
    reducer.applyDelta(
      DeltaSseEvent(
        text: 'temporary',
        chunkIndex: 0,
        seq: 1,
        eventId: '$newRun:1',
        sequence: 1,
      ),
      runId: newRun,
    );
    expect(reducer.state.retryPreview?.displayText, 'temporary');
    expect(reducer.state.slots[0]?.displayText, 'committed');
    reducer.applyError(
      ErrorSseEvent(
        ApiErrorDto(
          code: ApiErrorCode.E_NETWORK_TIMEOUT,
          message: 'timeout',
          retryable: true,
          requestId: newRun,
        ),
        eventId: '$newRun:2',
        sequence: 2,
      ),
      runId: newRun,
    );
    expect(reducer.state.retryPreview, isNull);
    expect(reducer.state.slots[0]?.displayText, 'committed');

    reducer.beginRetry(newRun, 0);
    reducer.applyDelta(
      DeltaSseEvent(
        text: 'new translation',
        chunkIndex: 0,
        seq: 1,
        eventId: '$newRun:1',
        sequence: 1,
      ),
      runId: newRun,
    );
    reducer.applyChunkStatus(
      ChunkStatusSseEvent(
        docId: doc,
        chunkId: chunk,
        chunkIndex: 0,
        status: BlockState.completed,
        progressPercent: 100,
        completedChunks: 1,
        totalChunks: 1,
        eventId: '$newRun:2',
        sequence: 2,
      ),
      runId: newRun,
    );
    expect(reducer.state.retryPreview, isNull);
    expect(reducer.state.slots[0]?.displayText, 'new translation');
  });

  test('410 Detail alignment replaces snapshot and preserved shows original source', () {
    final reducer = DocumentSlotReducer(docId: doc, runId: newRun);
    reducer.applyDelta(delta(0, 1, 'stale'), runId: newRun);
    reducer.alignDetail(
      detail(
        eventId: '$run:9',
        snapshot: 'aligned snapshot',
        state: BlockState.preserved,
      ),
    );
    expect(reducer.state.runId, run);
    expect(reducer.state.lastSequence, 9);
    expect(reducer.state.finalText, 'aligned snapshot');
    expect(reducer.state.slots[0]?.isPreserved, isTrue);
    expect(reducer.state.slots[0]?.displayText, 'source');
  });
}
