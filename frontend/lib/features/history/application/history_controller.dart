import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class HistoryState {
  const HistoryState({
    this.items = const [],
    this.total = 0,
    this.offset = 0,
    this.limit = 20,
    this.filter = const HistoryFilter(),
    this.selected,
    this.error,
    this.isLoading = false,
  });
  final List<HistoryItem> items;
  final int total;
  final int offset;
  final int limit;
  final HistoryFilter filter;
  final HistoryItem? selected;
  final Object? error;
  final bool isLoading;
  HistoryState copyWith({
    List<HistoryItem>? items,
    int? total,
    int? offset,
    int? limit,
    HistoryFilter? filter,
    HistoryItem? selected,
    Object? error = undefined,
    bool? isLoading,
  }) => HistoryState(
    items: items ?? this.items,
    total: total ?? this.total,
    offset: offset ?? this.offset,
    limit: limit ?? this.limit,
    filter: filter ?? this.filter,
    selected: selected ?? this.selected,
    error: error == undefined ? this.error : error,
    isLoading: isLoading ?? this.isLoading,
  );
}

final class HistoryController extends Notifier<HistoryState> {
  @override
  HistoryState build() => const HistoryState();
  ApiClient get _client => ref.read(sessionControllerProvider).client!;
  Future<bool> load({TaskType? taskType}) async {
    state = state.copyWith(isLoading: true);
    try {
      final filter = state.filter.copyWith(
        taskType: taskType ?? state.filter.taskType,
      );
      final page = await _client.history(
        offset: state.offset,
        limit: state.limit,
        filter: filter,
      );
      state = state.copyWith(
        items: page.items,
        total: page.total,
        filter: filter,
        error: null,
      );
      return true;
    } catch (error) {
      state = state.copyWith(error: error);
      return false;
    } finally {
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> refreshIfMatching(TaskType taskType) async {
    if (state.filter.taskType == taskType) await load();
  }

  Future<void> selectTask(TaskType taskType) async {
    state = state.copyWith(offset: 0);
    await load(taskType: taskType);
  }

  Future<void> setFilter(HistoryFilter filter) async {
    state = state.copyWith(filter: filter, offset: 0);
    await load();
  }

  Future<void> page(int delta) async {
    final next = (state.offset + delta).clamp(
      0,
      (state.total - 1).clamp(0, 1 << 30),
    );
    state = state.copyWith(offset: next);
    await load();
  }

  Future<void> detail(String id) async {
    final item = await _client.historyDetail(id);
    state = state.copyWith(selected: item);
  }

  Future<void> pin(HistoryItem item, bool pinned) async {
    final previous = state.items;
    final previousTotal = state.total;
    final filterPinned = state.filter.isPinned;
    final removedByFilter =
        filterPinned != null && filterPinned != pinned;
    state = state.copyWith(
      items: removedByFilter
          ? [
              for (final current in previous)
                if (current.historyId != item.historyId) current,
            ]
          : [
              for (final current in previous)
                current.historyId == item.historyId
                    ? current.copyWith(isPinned: pinned)
                    : current,
            ],
      total: removedByFilter ? (previousTotal - 1).clamp(0, 1 << 30) : previousTotal,
    );
    try {
      await _client.setHistoryPinned(item.historyId, pinned);
      if (removedByFilter) {
        await load();
      }
    } catch (error) {
      state = state.copyWith(
        items: previous,
        total: previousTotal,
        error: error,
      );
    }
  }

  /// Returns false when the item was already absent on the backend.
  Future<bool> deleteItem(HistoryItem item) async {
    var deleted = true;
    try {
      await _client.deleteHistoryItem(item.historyId);
    } catch (error) {
      if (!isApiNotFound(error)) {
        await load();
        rethrow;
      }
      deleted = false;
    }
    await load();
    return deleted;
  }

  /// Returns null when the requested history selection was already absent.
  Future<int?> deleteBatch({
    HistoryFilter? filter,
    bool confirmAll = false,
  }) async {
    int? deleted;
    try {
      deleted = await _client.deleteHistory(
        filter: filter ?? state.filter,
        confirmAll: confirmAll,
      );
    } catch (error) {
      if (!isApiNotFound(error)) {
        await load();
        rethrow;
      }
    }
    state = state.copyWith(offset: 0);
    await load();
    return deleted;
  }
}

final historyControllerProvider =
    NotifierProvider<HistoryController, HistoryState>(HistoryController.new);
