import 'package:ai_translator/features/documents/application/document_job_controller.dart';
import 'package:ai_translator/features/documents/application/document_list_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class DocumentTaskDrawer extends ConsumerWidget {
  const DocumentTaskDrawer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(documentListControllerProvider);
    final selected = ref.watch(selectedDocumentIdProvider);
    return Column(
      children: [
        ListTile(
          title: const Text('文档任务'),
          trailing: IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: ref
                .read(documentListControllerProvider.notifier)
                .refresh,
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: tasks.length,
            itemBuilder: (context, index) {
              final task = tasks[index];
              return ListTile(
                selected: selected == task.docId,
                title: Text(task.fileName, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${task.status.name} · ${task.completedChunks}/${task.totalChunks}',
                ),
                trailing: SizedBox(
                  width: 56,
                  child: LinearProgressIndicator(
                    value: task.progressPercent / 100,
                  ),
                ),
                onTap: () {
                  ref.read(selectedDocumentIdProvider.notifier).state =
                      task.docId;
                  ref
                      .read(documentJobControllerProvider(task.docId).notifier)
                      .loadDetail();
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
