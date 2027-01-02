import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/option_ideas.dart';
import '../core/parser.dart' show clip;
import '../core/repository.dart';
import '../core/work_advice.dart';
import '../core/work_sync.dart';
import 'dialogs/option_ideas_dialog.dart';
import 'labels.dart';
import 'notice.dart';
import 'parts.dart';

part 'work_records.dart';

typedef SendWorkCommand = Future<void> Function(WorkRow command);

bool _editable(HubController c, WorkRow row) =>
    row['kind'] == 'question' &&
    row['item_id'] != null &&
    row['legacy'] != true &&
    const ['open', 'held'].contains(row['state']) &&
    c.work.view.can('edit') &&
    !c.work.blocked(row);

/// 確認した世代の問いの文だけを渡す。元のメモ全体、他の案や決定の理由を相談に含めない。
Future<void> showWorkAdvice(
  BuildContext context,
  HubController c,
  WorkRow row,
  SendWorkCommand send,
) async {
  final previous = c.work.view, vault = c.location?.identity;
  final editable = _editable(c, row);
  IdeaInput read(HubRepository repo) {
    if (vault == null || c.location?.identity != vault || c.work.blocked(row)) {
      throw const FormatException('問いの状態が変わりました。表示を更新して開き直してください。');
    }
    return workAdviceInput(repo, previous, row);
  }

  final ideas = await compareOptionIdeas(
    context,
    c,
    read,
    editable: editable,
    explanation: editable
        ? '今の選択肢に案の名前を追加して編集できます。保存しても決定にはなりません。'
        : 'ここでは案を比べるだけです。選択肢は本人が検討中の問いに保存できます。',
  );
  if (ideas == null || !context.mounted || c.location?.identity != vault) {
    return;
  }
  await showWorkOptions(
    context,
    c,
    row,
    send,
    suggestions: ideas.choices.map((o) => o.label),
  );
}

/// 本人の問いの選択肢だけを編集する。相談を経ずに直接書くこともできる。
Future<void> showWorkOptions(
  BuildContext context,
  HubController c,
  WorkRow row,
  SendWorkCommand send, {
  Iterable<String> suggestions = const [],
}) async {
  if (!_editable(c, row)) {
    notice(context, '更新中か反映待ちです。表示を更新してから確認してください。');
    return;
  }
  final before = List<String>.from(row['options'] ?? []);
  await showForm<void>(
    context,
    (_) => _Entry(
      heading: '選択肢を編集',
      explanation: '${row['text']}\n1行に1案ずつ書きます。空にするとすべて外します。結論は決まりません。',
      initial: {...before, ...suggestions}.join('\n'),
      field: 'work-options',
      label: '選択肢',
      action: '選択肢を保存',
      submit: (text, _, _) async {
        final options = text
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (options.toSet().length != options.length) {
          throw StateError('同じ案が重なっています。');
        }
        if (options.join('\n') == before.join('\n')) {
          throw StateError('選択肢に変更がありません。');
        }
        await send({
          'action': 'edit',
          'item_id': row['item_id'],
          'expected_revision': row['revision'],
          'options': options,
        });
      },
    ),
  );
}

/// 保存に失敗したときは入力欄を閉じずに理由を示す。
class _Entry extends StatefulWidget {
  const _Entry({
    required this.heading,
    required this.explanation,
    required this.field,
    required this.label,
    required this.action,
    required this.submit,
    this.initial = '',
    this.reference = false,
    this.excerpt = false,
  });
  final String heading, explanation, field, label, action, initial;
  final bool reference, excerpt;
  final Future<void> Function(String text, String title, bool question) submit;
  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  late final text = TextEditingController(text: widget.initial);
  final title = TextEditingController();
  bool busy = false, question = false;
  String? error;

  @override
  void dispose() {
    text.dispose();
    title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.submit(text.text.trim(), title.text.trim(), question);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = HubController.message(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    title: Text(widget.heading),
    onClose: busy ? null : () => Navigator.pop(context),
    step: error,
    content: SizedBox(
      width: 520,
      child: DialogScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) entryNote(context, error!, problem: true),
            Text(widget.explanation),
            if (widget.reference)
              TextField(
                key: const Key('work-title'),
                controller: title,
                enabled: !busy,
                decoration: const InputDecoration(labelText: '資料の名前（任意）'),
              ),
            if (widget.excerpt)
              Wrap(
                spacing: 8,
                children: [
                  for (final (value, name, key) in const [
                    (false, 'やること', 'work-task'),
                    (true, '問い', 'work-question'),
                  ])
                    ChoiceChip(
                      key: Key(key),
                      label: Text(name),
                      selected: value == question,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => question = value),
                    ),
                ],
              ),
            TextField(
              key: Key(widget.field),
              controller: text,
              enabled: !busy,
              minLines: widget.excerpt ? 1 : 4,
              maxLines: widget.excerpt ? 1 : 10,
              decoration: InputDecoration(labelText: widget.label),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('やめる'),
      ),
      FilledButton(
        key: const Key('work-submit'),
        onPressed: busy ? null : _save,
        child: Text(
          widget.excerpt ? (question ? '検討に加える' : 'やることにする') : widget.action,
        ),
      ),
    ],
  );
}
