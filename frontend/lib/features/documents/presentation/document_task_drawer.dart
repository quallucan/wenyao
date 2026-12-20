import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/application/document_list_controller.dart';
import 'package:ai_translator/features/documents/presentation/document_preview_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class DocumentTaskDrawer extends ConsumerStatefulWidget {
  const DocumentTaskDrawer({super.key});

  @override
  ConsumerState<DocumentTaskDrawer> createState() => _DocumentTaskDrawerState();
}

final class _DocumentTaskDrawerState extends ConsumerState<DocumentTaskDrawer> {
  String? _openingDocId;

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(documentListControllerProvider);
    final selected = ref.watch(selectedDocumentIdProvider);
    return Column(
      children: [
        ListTile(
          title: const Text('文档任务'),
          trailing: IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => unawaited(
              ref.read(documentListControllerProvider.notifier).refresh(),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: tasks.length,
            itemBuilder: (context, index) {
              final task = tasks[index];
              final opening = _openingDocId == task.docId;
              return ListTile(
                selected: selected == task.docId,
                title: Text(task.fileName, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${task.status.name} · ${task.completedChunks}/${task.totalChunks}',
                ),
                trailing: opening
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : SizedBox(
                        width: 56,
                        child: LinearProgressIndicator(
                          value: task.progressPercent / 100,
                        ),
                      ),
                onTap: _openingDocId == null
                    ? () => unawaited(_openTask(task))
                    : null,
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _openTask(DocumentSummary task) async {
    if (_openingDocId != null) return;
    setState(() => _openingDocId = task.docId);
    try {
      final refreshed = await ref
          .read(documentListControllerProvider.notifier)
          .refresh();
      if (!mounted) return;
      if (!refreshed.any((item) => item.docId == task.docId)) {
        _handleMissing(task.docId);
        return;
      }
      await ref
          .read(documentJobControllerProvider(task.docId).notifier)
          .loadDetail();
      if (!mounted) return;
      ref.read(selectedDocumentIdProvider.notifier).state = task.docId;
    } catch (error) {
      if (!mounted) return;
      if (isApiNotFound(error)) {
        await ref.read(documentListControllerProvider.notifier).refresh();
        if (!mounted) return;
        _handleMissing(task.docId);
      } else {
        _showMessage('文档任务打开失败，请检查连接后重试');
      }
    } finally {
      if (mounted && _openingDocId == task.docId) {
        setState(() => _openingDocId = null);
      }
    }
  }

  void _handleMissing(String docId) {
    ref.invalidate(documentJobControllerProvider(docId));
    if (ref.read(selectedDocumentIdProvider) == docId) {
      ref.read(documentFullPreviewProvider.notifier).state = false;
      ref.read(selectedDocumentIdProvider.notifier).state = null;
    }
    _showMessage('该文档任务不存在或已被删除，列表已刷新');
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
    );
  }
}
