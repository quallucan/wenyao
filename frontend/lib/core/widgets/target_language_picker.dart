import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:flutter/material.dart';

final class LanguagePickerResult {
  const LanguagePickerResult({required this.target, required this.source});
  final LanguageSelection target;
  final LanguageSelection source;
}

final class TargetLanguagePicker extends StatefulWidget {
  const TargetLanguagePicker({
    super.key,
    required this.target,
    required this.source,
    required this.onChanged,
    this.catalog,
    this.enabled = true,
  });
  final LanguageSelection target;
  final LanguageSelection source;
  final Catalog? catalog;
  final bool enabled;
  final void Function(LanguageSelection target, LanguageSelection source)
  onChanged;
  @override
  State<TargetLanguagePicker> createState() => TargetLanguagePickerState();
}

final class TargetLanguagePickerState extends State<TargetLanguagePicker> {
  Future<void> open() async {
    final result = await showDialog<LanguagePickerResult>(
      context: context,
      builder: (dialogContext) => _LanguageDialog(
        target: widget.target,
        source: widget.source,
        catalog: widget.catalog,
      ),
    );
    if (result != null) widget.onChanged(result.target, result.source);
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('target-language-picker'),
    onPressed: widget.enabled ? open : null,
    icon: const Icon(Icons.translate),
    label: Text('目标：${widget.target.isAuto ? '自动' : widget.target.value}'),
  );
}

final class _LanguageDialog extends StatefulWidget {
  const _LanguageDialog({
    required this.target,
    required this.source,
    this.catalog,
  });
  final LanguageSelection target;
  final LanguageSelection source;
  final Catalog? catalog;
  @override
  State<_LanguageDialog> createState() => _LanguageDialogState();
}

final class _LanguageDialogState extends State<_LanguageDialog> {
  late final TextEditingController _query;
  late final TextEditingController _source;
  @override
  void initState() {
    super.initState();
    _query = TextEditingController();
    _source = TextEditingController(text: widget.source.value);
  }

  @override
  void dispose() {
    _query.dispose();
    _source.dispose();
    super.dispose();
  }

  void _select(LanguageSelection target) {
    try {
      final source = _source.text.trim() == 'auto'
          ? LanguageSelection.auto
          : LanguageSelection.custom(_source.text);
      Navigator.of(context)
          .pop(LanguagePickerResult(target: target, source: source));
    } on ArgumentError {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('源语言需为 1–128 码点且不含控制字符')));
    }
  }

  void _selectCustom(String value) {
    try {
      _select(LanguageSelection.custom(value));
    } on ArgumentError {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('目标语言需为 1–128 码点且不含控制字符')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.text.trim();
    final items = widget.catalog == null || query.runes.length > 64
        ? const <Language>[]
        : LanguageCatalog(widget.catalog!).search(query);
    final pinned = items.where((item) => item.pinned).take(10).toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * .88,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('结果语言标签', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              TextField(
                controller: _query,
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: '搜索语言：中文 / English / BCP-47 / 关键词',
                ),
                onChanged: (_) => setState(() {}),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount:
                      2 +
                      pinned.length +
                      items.length +
                      (query.isEmpty ? 0 : 1),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return const ListTile(
                        leading: Icon(Icons.info_outline),
                        title: Text('自动 / 默认规则'),
                        subtitle: Text('中文 → 英语；非中文 → 中文；原文尾注仍可被后端识别'),
                      );
                    }
                    if (index == 1) {
                      return ListTile(
                        leading: const Icon(Icons.auto_awesome),
                        title: const Text('自动 / 默认规则'),
                        onTap: () => _select(LanguageSelection.auto),
                      );
                    }
                    index -= 2;
                    if (index < pinned.length) {
                      final item = pinned[index];
                      return ListTile(
                        key: Key('pinned-${item.code}'),
                        leading: const Icon(Icons.push_pin_outlined),
                        title: Text('${item.nameZh}  ${item.nameEn}'),
                        subtitle: Text(item.code),
                        onTap: () =>
                            _select(LanguageSelection.custom(item.nameZh)),
                      );
                    }
                    index -= pinned.length;
                    if (index < items.length) {
                      final item = items[index];
                      return ListTile(
                        title: Text('${item.nameZh}  ${item.nameEn}'),
                        subtitle: Text(
                          '${item.code} · ${item.keywords.join(' / ')}',
                        ),
                        onTap: () =>
                            _select(LanguageSelection.custom(item.nameZh)),
                      );
                    }
                    return ListTile(
                      leading: const Icon(Icons.edit),
                      title: Text('使用“$query”作为自定义自然语言'),
                      onTap: () => _selectCustom(query),
                    );
                  },
                ),
              ),
              if (widget.catalog == null)
                const Text(
                  '目录不可用，可直接输入自定义语言。',
                  style: TextStyle(color: Colors.orange),
                ),
              ExpansionTile(
                title: const Text('高级：源语言'),
                subtitle: const Text('默认自动，由模型判断'),
                children: [
                  TextField(
                    controller: _source,
                    decoration: const InputDecoration(
                      labelText: '源语言（auto 或任意自然语言）',
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () {
                    final value = query.isEmpty ? 'auto' : query;
                    if (value == 'auto') {
                      _select(LanguageSelection.auto);
                    } else {
                      _selectCustom(value);
                    }
                  },
                  child: const Text('确认选择'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
