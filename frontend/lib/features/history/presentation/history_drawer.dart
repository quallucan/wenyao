import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/features/history/application/history_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class HistoryDrawer extends ConsumerStatefulWidget {
  const HistoryDrawer({super.key, required this.taskType});
  final TaskType taskType;
  @override
  ConsumerState<HistoryDrawer> createState() => _HistoryDrawerState();
}

final class _HistoryDrawerState extends ConsumerState<HistoryDrawer> {
  final _search = TextEditingController();
  bool _loaded = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      Future.microtask(
        () => ref
            .read(historyControllerProvider.notifier)
            .load(taskType: widget.taskType),
      );
    }
  }

  @override
  void didUpdateWidget(HistoryDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.taskType != widget.taskType) {
      unawaited(
        ref
            .read(historyControllerProvider.notifier)
            .selectTask(widget.taskType),
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(historyControllerProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: '搜索原文与译文',
            ),
            onSubmitted: (value) => ref
                .read(historyControllerProvider.notifier)
                .setFilter(
                  state.filter.copyWith(q: value.isEmpty ? null : value),
                ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '翻译历史',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (state.isLoading)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                key: const Key('history-refresh'),
                tooltip: '刷新历史',
                onPressed: state.isLoading
                    ? null
                    : () => unawaited(
                        ref
                            .read(historyControllerProvider.notifier)
                            .load(taskType: widget.taskType),
                      ),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            FilterChip(
              label: const Text('收藏'),
              selected: state.filter.isPinned ?? false,
              onSelected: (value) => ref
                  .read(historyControllerProvider.notifier)
                  .setFilter(
                    state.filter.copyWith(isPinned: value ? true : null),
                  ),
            ),
            TextButton(
              onPressed: () => _batchDelete(state.filter),
              child: const Text('按筛选批删'),
            ),
          ],
        ),
        Expanded(
          child: ListView.builder(
            itemCount: state.items.length,
            itemBuilder: (context, index) {
              final item = state.items[index];
              return ListTile(
                title: Text(
                  item.sourceText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.createdAt.toLocal()}\n${item.modelName}',
                  maxLines: 2,
                ),
                leading: IconButton(
                  icon: Icon(
                    item.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                  ),
                  onPressed: () => ref
                      .read(historyControllerProvider.notifier)
                      .pin(item, !item.isPinned),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => ref
                      .read(historyControllerProvider.notifier)
                      .deleteItem(item),
                ),
                onTap: () => _detail(item),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${state.offset + 1}–${state.offset + state.items.length} / ${state.total}',
              ),
              IconButton(
                onPressed: state.offset == 0
                    ? null
                    : () => ref
                          .read(historyControllerProvider.notifier)
                          .page(-state.limit),
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                onPressed: state.offset + state.items.length >= state.total
                    ? null
                    : () => ref
                          .read(historyControllerProvider.notifier)
                          .page(state.limit),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _detail(HistoryItem item) async {
    await ref.read(historyControllerProvider.notifier).detail(item.historyId);
    final detail = ref.read(historyControllerProvider).selected;
    if (!mounted || detail == null) return;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('历史回看（不会跳过 LLM 重译）'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: SelectableText(detail.resultText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _batchDelete(HistoryFilter filter) async {
    final unfiltered = filter.toQuery().isEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认批量删除历史'),
        content: Text(
          unfiltered ? '无筛选删除必须显式 confirm_all=true，且需要二次确认。' : '将按当前筛选条件删除历史。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed == true)
      await ref
          .read(historyControllerProvider.notifier)
          .deleteBatch(confirmAll: unfiltered);
  }
}
