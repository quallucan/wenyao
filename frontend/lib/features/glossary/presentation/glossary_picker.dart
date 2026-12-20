import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final glossaryListProvider = FutureProvider<List<GlossaryDto>>((ref) async {
  final client = ref.watch(sessionControllerProvider).client;
  return client == null ? <GlossaryDto>[] : client.glossaries();
});

final class GlossaryPickerButton extends ConsumerWidget {
  const GlossaryPickerButton({
    super.key,
    required this.selectedIds,
    required this.onChanged,
  });
  final List<String> selectedIds;
  final void Function(List<String> ids) onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ActionChip(
    avatar: const Icon(Icons.menu_book_outlined),
    label: Text('术语表 ${selectedIds.length} 项'),
    onPressed: () async {
      final glossaries = await ref.read(glossaryListProvider.future);
      if (!context.mounted) return;
      final selected = await showDialog<List<String>>(
        context: context,
        builder: (dialogContext) =>
            _GlossaryDialog(glossaries: glossaries, selected: selectedIds),
      );
      if (selected != null) onChanged(selected);
    },
  );
}

final class _GlossaryDialog extends StatefulWidget {
  const _GlossaryDialog({required this.glossaries, required this.selected});
  final List<GlossaryDto> glossaries;
  final List<String> selected;
  @override
  State<_GlossaryDialog> createState() => _GlossaryDialogState();
}

final class _GlossaryDialogState extends State<_GlossaryDialog> {
  late final List<String> _selected = [...widget.selected];
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('有序选择术语表（最多 16 项）'),
    content: SizedBox(
      width: 480,
      height: 420,
      child: ListView(
        children: widget.glossaries.map((glossary) {
          final index = _selected.indexOf(glossary.glossaryId);
          return CheckboxListTile(
            value: index >= 0,
            title: Text(glossary.name),
            subtitle: index >= 0 ? Text('优先级 ${index + 1}') : null,
            onChanged: (checked) {
              if (checked == true && _selected.length >= 16) return;
              setState(() {
                if (checked == true)
                  _selected.add(glossary.glossaryId);
                else
                  _selected.remove(glossary.glossaryId);
              });
            },
          );
        }).toList(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_selected),
        child: const Text('确定'),
      ),
    ],
  );
}
