import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/history/application/history_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum _HistoryTimeRange {
  all('全部时间'),
  today('今天'),
  last7Days('近 7 天'),
  last30Days('近 30 天'),
  olderThan30Days('30 天前');

  const _HistoryTimeRange(this.label);
  final String label;

  ({DateTime? from, DateTime? before}) bounds(DateTime nowLocal) {
    final nowUtc = nowLocal.toUtc();
    return switch (this) {
      _HistoryTimeRange.all => (from: null, before: null),
      _HistoryTimeRange.today => (
        from: DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day,
        ).toUtc(),
        before: null,
      ),
      _HistoryTimeRange.last7Days => (
        from: nowUtc.subtract(const Duration(days: 7)),
        before: null,
      ),
      _HistoryTimeRange.last30Days => (
        from: nowUtc.subtract(const Duration(days: 30)),
        before: null,
      ),
      _HistoryTimeRange.olderThan30Days => (
        from: null,
        before: nowUtc.subtract(const Duration(days: 30)),
      ),
    };
  }
}

final class HistoryDrawer extends ConsumerStatefulWidget {
  const HistoryDrawer({super.key, required this.taskType});
  final TaskType taskType;
  @override
  ConsumerState<HistoryDrawer> createState() => _HistoryDrawerState();
}

final class _HistoryDrawerState extends ConsumerState<HistoryDrawer> {
  final _search = TextEditingController();
  _HistoryTimeRange _timeRange = _HistoryTimeRange.all;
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

  Future<void> _applySearch() async {
    final trimmed = _search.text.trim();
    final filter = ref.read(historyControllerProvider).filter;
    final nextQ = trimmed.isEmpty ? null : trimmed;
    if (filter.q == nextQ) return;
    await ref
        .read(historyControllerProvider.notifier)
        .setFilter(filter.copyWith(q: nextQ));
  }

  Future<void> _selectTimeRange(_HistoryTimeRange range) async {
    setState(() => _timeRange = range);
    final filter = ref.read(historyControllerProvider).filter;
    final bounds = range.bounds(DateTime.now());
    await ref
        .read(historyControllerProvider.notifier)
        .setFilter(
          filter.copyWith(
            createdFrom: bounds.from,
            createdBefore: bounds.before,
          ),
        );
  }

  bool _hasUserFilter(HistoryFilter filter) =>
      (filter.q != null && filter.q!.isNotEmpty) ||
      filter.isPinned != null ||
      filter.createdFrom != null ||
      filter.createdBefore != null;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(historyControllerProvider);
    final pinnedOnly = state.filter.isPinned == true;
    final hasFilter = _hasUserFilter(state.filter);
    final rangeLabel = state.items.isEmpty
        ? '0 / ${state.total}'
        : '${state.offset + 1}–${state.offset + state.items.length} / ${state.total}';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            key: const Key('history-search-input'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: '搜索原文与译文',
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      key: const Key('history-search-clear'),
                      tooltip: '清除搜索',
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                        unawaited(_applySearch());
                      },
                    ),
            ),
            onSubmitted: (_) => unawaited(_applySearch()),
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: '仅显示已收藏记录；已收藏记录不会随历史保留天数自动过期',
                child: FilterChip(
                  key: const Key('history-pinned-filter'),
                  avatar: Icon(
                    pinnedOnly ? Icons.star : Icons.star_border,
                    size: 16,
                  ),
                  label: const Text('仅看已收藏'),
                  selected: pinnedOnly,
                  onSelected: (value) => ref
                      .read(historyControllerProvider.notifier)
                      .setFilter(
                        state.filter.copyWith(isPinned: value ? true : null),
                      ),
                ),
              ),
              PopupMenuButton<_HistoryTimeRange>(
                key: const Key('history-time-filter'),
                tooltip: '按时间范围筛选',
                initialValue: _timeRange,
                onSelected: (value) => unawaited(_selectTimeRange(value)),
                itemBuilder: (_) => [
                  for (final range in _HistoryTimeRange.values)
                    PopupMenuItem(value: range, child: Text(range.label)),
                ],
                child: Chip(
                  avatar: const Icon(Icons.schedule, size: 16),
                  label: Text(_timeRange.label),
                ),
              ),
              TextButton(
                key: const Key('history-batch-delete'),
                onPressed: state.isLoading || state.total == 0
                    ? null
                    : () => unawaited(_batchDelete()),
                child: Text(hasFilter ? '删除筛选结果' : '批量清理'),
              ),
            ],
          ),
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
                  tooltip: item.isPinned
                      ? '已收藏（免自动过期），点击取消'
                      : '收藏此条（免自动过期）',
                  icon: Icon(
                    item.isPinned ? Icons.star : Icons.star_border,
                    color: item.isPinned
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  onPressed: () => ref
                      .read(historyControllerProvider.notifier)
                      .pin(item, !item.isPinned),
                ),
                trailing: IconButton(
                  tooltip: '删除此条',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(_delete(item)),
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
              Text(rangeLabel),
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
    final loaded = await ref.read(historyControllerProvider.notifier).load();
    if (!mounted) return;
    if (!loaded) {
      _showMessage('历史记录加载失败，请检查连接后重试');
      return;
    }
    final exists = ref
        .read(historyControllerProvider)
        .items
        .any((current) => current.historyId == item.historyId);
    if (!exists) {
      _showMissing();
      return;
    }
    try {
      await ref.read(historyControllerProvider.notifier).detail(item.historyId);
    } catch (error) {
      if (isApiNotFound(error)) {
        await ref.read(historyControllerProvider.notifier).load();
        if (mounted) _showMissing();
      } else if (mounted) {
        _showMessage('历史记录打开失败，请检查连接后重试');
      }
      return;
    }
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

  Future<void> _delete(HistoryItem item) async {
    try {
      final deleted = await ref
          .read(historyControllerProvider.notifier)
          .deleteItem(item);
      if (!mounted) return;
      if (!deleted) _showMissing();
    } catch (_) {
      if (mounted) _showMessage('历史记录删除失败，请检查连接后重试');
    }
  }

  void _showMissing() => _showMessage('该历史记录不存在或已被删除');

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
    );
  }

  Future<void> _batchDelete() async {
    await _applySearch();
    if (!mounted) return;
    final state = ref.read(historyControllerProvider);
    final filter = state.filter;
    if (state.total == 0) {
      _showMessage('没有符合条件的历史记录');
      return;
    }
    final hasFilter = _hasUserFilter(filter);
    final taskLabel = widget.taskType == TaskType.word ? '词典查询' : '文本翻译';
    final canProtectPinned = filter.isPinned != true;
    var protectPinned = canProtectPinned;
    final conditions = <String>[
      '分类：$taskLabel',
      if (filter.q != null && filter.q!.isNotEmpty) '关键词：“${filter.q}”',
      if (_timeRange != _HistoryTimeRange.all) '时间：${_timeRange.label}',
      if (filter.isPinned == true) '状态：仅已收藏',
    ];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(hasFilter ? '确认删除筛选结果' : '批量清理历史'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasFilter
                    ? '当前筛选条件（${conditions.join(' · ')}）共命中 ${state.total} 条记录。'
                    : '当前「$taskLabel」历史共 ${state.total} 条记录。',
              ),
              if (canProtectPinned) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('history-batch-protect-pinned'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: protectPinned,
                  onChanged: (value) =>
                      setDialogState(() => protectPinned = value ?? true),
                  title: const Text('保留已收藏记录（仅删未收藏）'),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                protectPinned
                    ? '仅删除上述范围内未收藏的记录，已收藏记录将保留。删除后不可恢复。'
                    : '将删除上述范围内的全部匹配记录（包含已收藏记录），删除后不可恢复。',
                style: TextStyle(
                  color: protectPinned
                      ? null
                      : Theme.of(dialogContext).colorScheme.error,
                ),
              ),
            ],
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
      ),
    );
    if (confirmed != true || !mounted) return;
    final effectiveFilter =
        protectPinned ? filter.copyWith(isPinned: false) : filter;
    final unfiltered = effectiveFilter.toQuery().isEmpty;
    try {
      final deleted = await ref
          .read(historyControllerProvider.notifier)
          .deleteBatch(filter: effectiveFilter, confirmAll: unfiltered);
      if (!mounted) return;
      if (deleted == null) {
        _showMissing();
      } else if (deleted == 0) {
        _showMessage('没有可删除的匹配历史记录');
      } else {
        _showMessage('已删除 $deleted 条历史记录');
      }
    } catch (_) {
      if (mounted) _showMessage('历史记录删除失败，请检查连接后重试');
    }
  }
}
