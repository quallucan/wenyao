import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/markdown/academic_markdown.dart';
import 'package:ai_translator/core/widgets/error_feedback.dart';
import 'package:ai_translator/core/widgets/rate_limit_banner.dart';
import 'package:ai_translator/core/widgets/target_language_picker.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/glossary/presentation/glossary_picker.dart';
import 'package:ai_translator/features/text_translation/application/text_translate_controller.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class TextTranslationPage extends ConsumerStatefulWidget {
  const TextTranslationPage({super.key});
  @override
  ConsumerState<TextTranslationPage> createState() =>
      _TextTranslationPageState();
}

final class _TextTranslationPageState
    extends ConsumerState<TextTranslationPage> {
  late final TextEditingController _input;
  final _focus = FocusNode();
  final _languageKey = GlobalKey<TargetLanguagePickerState>();
  final _unregisters = <VoidCallback>[];
  double _fraction = .5;
  @override
  void initState() {
    super.initState();
    _input = TextEditingController();
    _focus.onKeyEvent = _handleSourceKeyEvent;
  }

  KeyEventResult _handleSourceKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final macos = defaultTargetPlatform == TargetPlatform.macOS;
    if (keyboard.isAltPressed ||
        (macos ? keyboard.isControlPressed : keyboard.isMetaPressed)) {
      return KeyEventResult.ignored;
    }
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final hasPrimaryOrShift =
        (macos ? keyboard.isMetaPressed : keyboard.isControlPressed) ||
        keyboard.isShiftPressed;
    final newlineShortcut = ref
        .read(sessionControllerProvider)
        .textNewlineShortcut;
    if (newlineShortcut == TextNewlineShortcut.enter) {
      if (hasPrimaryOrShift) {
        if (event is KeyDownEvent) {
          _submitFromShortcut();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (hasPrimaryOrShift) {
      _insertNewline();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent) {
      _submitFromShortcut();
    }
    return KeyEventResult.handled;
  }

  void _submitFromShortcut() {
    final notifier = ref.read(textTranslateControllerProvider.notifier);
    if (!ref.read(textTranslateControllerProvider).active) {
      notifier.submit();
    }
  }

  void _insertNewline() {
    final value = _input.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final updated = text.replaceRange(start, end, '\n');
    _input.value = value.copyWith(
      text: updated,
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
    ref.read(textTranslateControllerProvider.notifier).updateQuery(updated);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_unregisters.isNotEmpty) return;
    final registry = ref.read(appActionRegistryProvider)..scope = 'text';
    _unregisters.add(registry.register(AppActions.focus, _focus.requestFocus));
    _unregisters.add(
      registry.register(AppActions.submit, () {
        if (ref.read(textTranslateControllerProvider).active)
          ref.read(textTranslateControllerProvider.notifier).cancel();
        else
          ref.read(textTranslateControllerProvider.notifier).submit();
      }),
    );
    _unregisters.add(
      registry.register(AppActions.cancel, () {
        if (ref.read(textTranslateControllerProvider).active)
          ref.read(textTranslateControllerProvider.notifier).cancel();
      }),
    );
    _unregisters.add(registry.register(AppActions.copyBody, _copyBody));
    _unregisters.add(registry.register(AppActions.copyFull, _copyFull));
    _unregisters.add(
      registry.register(
        AppActions.language,
        () => _languageKey.currentState?.open(),
      ),
    );
  }

  @override
  void dispose() {
    for (final unregister in _unregisters) unregister();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _copyBody() => Clipboard.setData(
    ClipboardData(text: ref.read(textTranslateControllerProvider).copyBody),
  );
  void _copyFull() => Clipboard.setData(
    ClipboardData(text: ref.read(textTranslateControllerProvider).copyFull),
  );
  void _clearAll() {
    _input.clear();
    ref.read(textTranslateControllerProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(textTranslateControllerProvider);
    final session = ref.watch(sessionControllerProvider);
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Text('文本翻译', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(width: 16),
              TargetLanguagePicker(
                key: _languageKey,
                target: state.target,
                source: state.source,
                catalog: session.catalog,
                onChanged: ref
                    .read(textTranslateControllerProvider.notifier)
                    .setLanguages,
              ),
              const SizedBox(width: 8),
              DropdownButton<TranslationMode?>(
                value: state.translationMode,
                hint: const Text('学术模式（设置默认）'),
                items: const [
                  DropdownMenuItem(
                    value: TranslationMode.academic_research,
                    child: Text('学术科研'),
                  ),
                  DropdownMenuItem(
                    value: TranslationMode.general,
                    child: Text('通用翻译'),
                  ),
                  DropdownMenuItem(
                    value: TranslationMode.custom,
                    child: Text('自定义'),
                  ),
                ],
                onChanged: ref
                    .read(textTranslateControllerProvider.notifier)
                    .setMode,
              ),
              const SizedBox(width: 8),
              GlossaryPickerButton(
                selectedIds: state.glossaryIds,
                onChanged: ref
                    .read(textTranslateControllerProvider.notifier)
                    .setGlossaryIds,
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('text-submit'),
                onPressed: state.active
                    ? ref.read(textTranslateControllerProvider.notifier).cancel
                    : ref.read(textTranslateControllerProvider.notifier).submit,
                icon: Icon(state.active ? Icons.close : Icons.play_arrow),
                label: Text(
                  state.active
                      ? '取消'
                      : '翻译 ${session.textNewlineShortcut.submitShortcutLabel}',
                ),
              ),
            ],
          ),
        ),
        if (state.active) const LinearProgressIndicator(),
        if (state.retryAfterMs != null)
          RateLimitBanner(
            retryAfterMs: state.retryAfterMs!,
            onCancel: ref.read(textTranslateControllerProvider.notifier).cancel,
          ),
        if (state.error != null)
          ErrorFeedbackBanner(
            feedback: state.error is ApiErrorDto
                ? ErrorFeedbackMapper.fromError(
                    (state.error! as ApiErrorDto).code,
                  )
                : const ErrorFeedback(
                    message: '翻译失败，已保留原文与部分输出。',
                    tier: FeedbackTier.banner,
                    action: '显式重试',
                  ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1100;
              if (!wide) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 300,
                        child: _SourcePane(
                          input: _input,
                          focus: _focus,
                          count: state.query.runes.length,
                          onClear: _clearAll,
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 460,
                        child: _OutputPane(
                          state: state,
                          onCopyBody: _copyBody,
                          onCopyFull: _copyFull,
                        ),
                      ),
                    ],
                  ),
                );
              }
              final available = constraints.maxWidth - 44;
              return Row(
                children: [
                  SizedBox(
                    width: available * _fraction,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _SourcePane(
                        input: _input,
                        focus: _focus,
                        count: state.query.runes.length,
                        onClear: _clearAll,
                      ),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (details) => setState(() {
                      _fraction = (_fraction + details.delta.dx / available)
                          .clamp(.35, .65);
                    }),
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: SizedBox(
                        width: 12,
                        child: Center(child: VerticalDivider(width: 1)),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _OutputPane(
                        state: state,
                        onCopyBody: _copyBody,
                        onCopyFull: _copyFull,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

final class _SourcePane extends ConsumerWidget {
  const _SourcePane({
    required this.input,
    required this.focus,
    required this.count,
    required this.onClear,
  });
  final TextEditingController input;
  final FocusNode focus;
  final int count;
  final VoidCallback onClear;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '原文 · $count / 100000',
                  style: Theme.of(context).textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                key: const Key('text-clear'),
                onPressed: onClear,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: TextField(
              key: const Key('text-source-input'),
              controller: input,
              focusNode: focus,
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: '输入一句话或一段科研文本，公式、换行与空白将完整保留',
              ),
              onChanged: ref
                  .read(textTranslateControllerProvider.notifier)
                  .updateQuery,
            ),
          ),
        ],
      ),
    ),
  );
}

final class _OutputPane extends StatelessWidget {
  const _OutputPane({
    required this.state,
    required this.onCopyBody,
    required this.onCopyFull,
  });
  final TextTranslationState state;
  final VoidCallback onCopyBody;
  final VoidCallback onCopyFull;
  @override
  Widget build(BuildContext context) {
    final full = state.copyFull;
    final noteIndex = full.lastIndexOf('\n注：');
    final body = noteIndex >= 0 ? full.substring(0, noteIndex) : state.copyBody;
    final note = noteIndex >= 0 ? full.substring(noteIndex + 1) : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                if (state.prefix != null)
                  Chip(label: Text('【${state.prefix!.label}】')),
                if (state.active) const Chip(label: Text('翻译中…')),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (full.isEmpty)
                      const Text('译文将由 LLM 直接生成。')
                    else
                      AcademicMarkdownRenderer(
                        source: body,
                        isFinal: state.status == TranslationRunStatus.completed,
                      ),
                    if (note != null)
                      Card(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(note),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    key: const Key('text-copy-body'),
                    onPressed: full.isEmpty ? null : onCopyBody,
                    icon: const Icon(Icons.content_copy, size: 18),
                    label: const Text('复制纯正文'),
                  ),
                  TextButton.icon(
                    key: const Key('text-copy-full'),
                    onPressed: full.isEmpty ? null : onCopyFull,
                    icon: const Icon(Icons.copy_all, size: 18),
                    label: const Text('复制完整输出'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
