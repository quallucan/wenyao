import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/core/widgets/rate_limit_banner.dart';
import 'package:ai_translator/core/widgets/target_language_picker.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:ai_translator/features/dictionary/presentation/dictionary_cards.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class DictionaryPage extends ConsumerStatefulWidget {
  const DictionaryPage({super.key});
  @override
  ConsumerState<DictionaryPage> createState() => _DictionaryPageState();
}

final class _DictionaryPageState extends ConsumerState<DictionaryPage> {
  late final TextEditingController _input;
  final _focus = FocusNode();
  final _languageKey = GlobalKey<TargetLanguagePickerState>();
  final _unregisters = <VoidCallback>[];
  bool _showRaw = false;
  @override
  void initState() {
    super.initState();
    _input = TextEditingController();
    _focus.onKeyEvent = _handleInputKeyEvent;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unregisters.isEmpty) {
      final registry = ref.read(appActionRegistryProvider)
        ..scope = 'dictionary';
      _unregisters.add(
        registry.register(AppActions.focus, _focus.requestFocus),
      );
      _unregisters.add(
        registry.register(AppActions.submit, () {
          final active = ref.read(dictionaryControllerProvider).active;
          if (active)
            ref.read(dictionaryControllerProvider.notifier).cancel();
          else
            _submit();
        }),
      );
      _unregisters.add(
        registry.register(AppActions.cancel, () {
          if (ref.read(dictionaryControllerProvider).active)
            ref.read(dictionaryControllerProvider.notifier).cancel();
        }),
      );
      _unregisters.add(registry.register(AppActions.copyFull, _copyFull));
      _unregisters.add(
        registry.register(
          AppActions.language,
          () => _languageKey.currentState?.open(),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final unregister in _unregisters) unregister();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final hasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed;
    if (event is KeyDownEvent &&
        !hasModifier &&
        !ref.read(dictionaryControllerProvider).active) {
      _submit();
    }
    return KeyEventResult.handled;
  }

  void _submit() {
    if (ref.read(dictionaryControllerProvider).active) return;
    ref.read(dictionaryControllerProvider.notifier).updateQuery(_input.text);
    ref.read(dictionaryControllerProvider.notifier).submit();
  }

  void _copyFull() {
    final result = ref.read(dictionaryControllerProvider).result;
    if (result != null)
      Clipboard.setData(ClipboardData(text: result.authoritativeText));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dictionaryControllerProvider);
    final session = ref.watch(sessionControllerProvider);
    final result = state.result;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('词典查询', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 520,
                    child: TextField(
                      key: const Key('dictionary-input'),
                      controller: _input,
                      focusNode: _focus,
                      maxLines: 1,
                      maxLength: 256,
                      decoration: const InputDecoration(
                        labelText: '输入单词或固定学术短语',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                  TargetLanguagePicker(
                    key: _languageKey,
                    target: state.target,
                    source: state.source,
                    catalog: session.catalog,
                    onChanged: ref
                        .read(dictionaryControllerProvider.notifier)
                        .setLanguages,
                  ),
                  FilledButton.icon(
                    key: const Key('dictionary-submit'),
                    onPressed: state.active
                        ? ref.read(dictionaryControllerProvider.notifier).cancel
                        : _submit,
                    icon: Icon(state.active ? Icons.close : Icons.search),
                    label: Text(
                      state.active ? '取消' : '查询 Enter',
                    ),
                  ),
                ],
              ),
              if (state.active) const LinearProgressIndicator(),
              if (state.retryAfterMs != null)
                RateLimitBanner(
                  retryAfterMs: state.retryAfterMs!,
                  onCancel: ref
                      .read(dictionaryControllerProvider.notifier)
                      .cancel,
                ),
              if (state.error != null) _error(state.error!),
              const SizedBox(height: 16),
              if (result == null || result.kind == DictionaryViewKind.probe)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: state.active
                        ? const Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 12),
                              Expanded(child: Text('正在查询并整理词典卡片…')),
                            ],
                          )
                        : const Text('输入单词后由配置的 LLM 生成 A1/A2 词典内容。'),
                  ),
                ),
              if (result?.kind == DictionaryViewKind.a1Partial)
                A1DictionaryCard(result: result!, isStreaming: state.active),
              if (result?.kind == DictionaryViewKind.a2Partial)
                A2DictionaryCards(result: result!, isStreaming: state.active),
              if (result?.kind == DictionaryViewKind.markdownFallback)
                AcademicMarkdownRenderer(source: result!.authoritativeText),
              if (result != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _showRaw = !_showRaw),
                      icon: const Icon(Icons.code),
                      label: Text(_showRaw ? '隐藏原始输出' : '查看原始输出'),
                    ),
                    IconButton(
                      tooltip: '复制词条',
                      onPressed: _copyFull,
                      icon: const Icon(Icons.copy_all),
                    ),
                    IconButton(
                      tooltip: state.historyId == null
                          ? '历史不可用'
                          : state.isPinned
                          ? '已收藏（免自动过期），点击取消'
                          : '收藏此条（免自动过期）',
                      onPressed: state.historyId == null
                          ? null
                          : () => ref
                                .read(dictionaryControllerProvider.notifier)
                                .pin(!state.isPinned),
                      icon: Icon(
                        state.isPinned ? Icons.star : Icons.star_border,
                        color: state.isPinned
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: state.active ? null : _submit,
                      icon: const Icon(Icons.refresh),
                      label: const Text('重新查询'),
                    ),
                  ],
                ),
                if (_showRaw)
                  Container(
                    constraints: const BoxConstraints(maxHeight: 500),
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      child: SelectableText(result.authoritativeText),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _error(Object error) {
    final feedback = error is ApiErrorDto
        ? ErrorFeedbackMapper.fromError(error.code)
        : const ErrorFeedback(
            message: '查询失败，已保留当前输入与不完整结果。',
            tier: FeedbackTier.banner,
            action: '请显式重试',
          );
    return ErrorFeedbackBanner(
      feedback: feedback,
      requestId: error is ApiErrorDto ? error.requestId : null,
    );
  }
}
