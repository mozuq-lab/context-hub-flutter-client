import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/rebase.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../send_written.dart';

/// 選択肢の数と各欄の文字数の上限（本体の`item_options`）。
typedef OptionsLimits = ({
  int min,
  int max,
  int labelMaxChars,
  int noteMaxChars,
});

/// 書き直した選択肢の並び全体と、書いたときに見ていた項目。
typedef OptionsEdit = Edit<NowItemRef, List<ItemOption>>;

/// 書き直した並び[next]のうち、書き直した選択肢と欄だけを、今の並び[now]に重ねる。選択肢は名前で見分ける。
List<ItemOption> rebaseOptions(
  List<ItemOption> seen,
  List<ItemOption> next,
  List<ItemOption> now,
) => rebaseRows(
  seen,
  next,
  now,
  idOf: (o) => o.label,
  same: (next, seen) => next == seen,
  merge: (next, seen, now) => ItemOption(
    next.label,
    pros: rebaseValue(seen.pros, next.pros, now.pros),
    cons: rebaseValue(seen.cons, next.cons, now.cons),
  ),
  fresh: (next) => next,
);

/// 未解決に並べる選択肢を編集する（足す・名前や良い点・気になる点を変える・並べ替え・外す）。結果は[OptionsEdit]。
/// 選択肢をすべて外すときは、ここではなく「選択肢を外す」を使う。
class OptionsDialog extends StatefulWidget {
  const OptionsDialog({
    super.key,
    required this.item,
    required this.limits,
    this.initial,
  });
  final NowItemRef item;
  final OptionsLimits limits;

  /// 最初に入れておく、前に書いた並び（[sendWritten]）。nullなら項目の今の並び。
  final List<ItemOption>? initial;

  @override
  State<OptionsDialog> createState() => _OptionsDialogState();
}

/// 編集中の1つの選択肢の欄。
class _OptionRow {
  _OptionRow(ItemOption? o)
    : label = RequiredText(text: o?.label ?? ''),
      pros = TextEditingController(text: o?.pros ?? ''),
      cons = TextEditingController(text: o?.cons ?? '');
  final RequiredText label;
  final TextEditingController pros, cons;

  void dispose() {
    label.dispose();
    pros.dispose();
    cons.dispose();
  }
}

String? _value(TextEditingController c) {
  final v = c.text.trim();
  return v.isEmpty ? null : v;
}

class _OptionsDialogState extends State<OptionsDialog> {
  late final rows = [
    for (final o
        in widget.initial ??
            (widget.item.options.isEmpty
                ? const <ItemOption?>[null, null]
                : widget.item.options))
      _OptionRow(o),
  ];

  @override
  void dispose() {
    for (final r in rows) {
      r.dispose();
    }
    super.dispose();
  }

  String? labelProblem(_OptionRow r) {
    final v = _value(r.label);
    if (v == null) return '選択肢の名前を入れてください。';
    if (!validOptionText(v, widget.limits.labelMaxChars)) {
      return '1行・${widget.limits.labelMaxChars}文字以内で入力してください。';
    }
    return rows.where((o) => _value(o.label) == v).length > 1
        ? '同じ名前の選択肢があります。'
        : null;
  }

  String? noteProblem(TextEditingController c) {
    final v = _value(c);
    return v == null || validOptionText(v, widget.limits.noteMaxChars)
        ? null
        : '1行・${widget.limits.noteMaxChars}文字以内で入力してください。';
  }

  bool get valid =>
      rows.length >= widget.limits.min &&
      rows.length <= widget.limits.max &&
      rows.every(
        (r) =>
            labelProblem(r) == null &&
            noteProblem(r.pros) == null &&
            noteProblem(r.cons) == null,
      );

  List<ItemOption> get result => [
    for (final r in rows)
      ItemOption(_value(r.label)!, pros: _value(r.pros), cons: _value(r.cons)),
  ];

  bool get changed {
    final next = result, before = widget.item.options;
    if (next.length != before.length) return true;
    for (var i = 0; i < next.length; i++) {
      if (next[i] != before[i]) return true;
    }
    return false;
  }

  Widget _field(
    Key key,
    TextEditingController controller,
    String label,
    String hint,
    int max,
    String? problem,
  ) => TextField(
    key: key,
    controller: controller,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      // 本体と同じく、絵文字などはUTF-16の長さで数える（maxLengthは見た目の文字数で数えるため使わない）。
      counterText: '${controller.text.trim().length}/$max',
      errorText: problem,
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _row(int index) {
    final r = rows[index];
    return Card(
      key: Key('option-row-$index'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    Key('option-label-$index'),
                    r.label,
                    '選択肢${index + 1}',
                    '例: 直接渡す',
                    widget.limits.labelMaxChars,
                    r.label.shown(labelProblem(r), [r.pros, r.cons]),
                  ),
                ),
                IconButton(
                  tooltip: '上へ',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: index == 0
                      ? null
                      : () => setState(
                          () => rows.insert(index - 1, rows.removeAt(index)),
                        ),
                ),
                IconButton(
                  key: Key('option-remove-$index'),
                  tooltip: '外す',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: rows.length <= widget.limits.min
                      ? null
                      : () => setState(() => rows.removeAt(index).dispose()),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: Column(
                children: [
                  _field(
                    Key('option-pros-$index'),
                    r.pros,
                    '良い点（任意）',
                    '例: 確実に届く',
                    widget.limits.noteMaxChars,
                    noteProblem(r.pros),
                  ),
                  const SizedBox(height: 8),
                  _field(
                    Key('option-cons-$index'),
                    r.cons,
                    '気になる点（任意）',
                    '例: 往復で半日かかる',
                    widget.limits.noteMaxChars,
                    noteProblem(r.cons),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return HubAlertDialog(
      key: const Key('options-dialog'),
      title: Text(widget.item.options.isEmpty ? '選択肢を並べる' : '選択肢を直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 600,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '比べたい案を${widget.limits.min}〜${widget.limits.max}個並べます。決めるときに案を選ぶと、選んだ理由と見送った案が、経緯に残ります。選択肢の中身は、AIに渡す文章にも、AIの読み取りにも使いません（渡す文章には個数だけが載ります）。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _row(i),
              ],
              ...overLimit(context, '選択肢', rows.length, widget.limits.max, 'つ'),
              if (rows.length < widget.limits.max)
                TextButton.icon(
                  key: const Key('option-add'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('選択肢を足す'),
                  onPressed: () => setState(() => rows.add(_OptionRow(null))),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('options-submit'),
          onPressed: valid && changed
              ? () => Navigator.pop<OptionsEdit>(context, (
                  seen: widget.item,
                  next: result,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 未解決に選択肢を並べる・直す依頼をする。名前・良い点・気になる点に秘密情報らしい文字列があれば、保存の前に知らせる。
Future<void> editItemOptions(
  BuildContext context,
  HubController c,
  String projectId,
  NowItemRef item, {
  List<ItemOption> suggestions = const [],
}) async {
  final features = c.repository?.intakeFeatures.optionsLimits;
  if (features == null) return;
  final limits = (
    min: features.min,
    max: features.max,
    labelMaxChars: features.labelMaxChars,
    noteMaxChars: features.noteMaxChars,
  );
  NowItemRef now() => latestItem(c, projectId, item);
  await sendWritten<OptionsEdit>(
    context,
    c,
    name: 'options/$projectId/${item.key}',
    form: (written) {
      final current = now();
      var initial = written == null
          ? null
          : rebaseOptions(written.seen.options, written.next, current.options);
      // 戻した書きかけや、すでに並ぶ選択肢は消さない。送れず開き直したときに案を足し直さない。
      if (suggestions.isNotEmpty) {
        initial = [...(initial ?? current.options), ...suggestions];
        suggestions = const [];
      }
      return OptionsDialog(item: current, limits: limits, initial: initial);
    },
    check: (context, edit) => _checkSecrets(context, c, edit, limits),
    hasWords: (edit) => edit.next.any(
      (o) => !edit.seen.options.any(
        (b) =>
            b.label == o.label &&
            (o.pros ?? b.pros) == b.pros &&
            (o.cons ?? b.cons) == b.cons,
      ),
    ),
    since: (edit) => rewrittenElsewhere(
      '今の選択肢',
      _shown(edit.seen.options),
      _shown(edit.next),
      _shown(now().options),
    ),
    send: (edit) => c.requestItemOptions(
      projectId,
      item.key,
      edit.next,
      seen: edit.seen.options,
    ),
    saved: (_) => '選択肢の依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

String _shown(List<ItemOption> options) => [
  for (final o in options)
    [
      o.label,
      if (o.pros case final pros?) '良い点: $pros',
      if (o.cons case final cons?) '気になる点: $cons',
    ].join('、'),
].join(' / ');

/// 名前・良い点・気になる点を確かめる。伏せ字にしたら、文字数と、名前の重なりも確かめる。
Future<Checked<OptionsEdit>> _checkSecrets(
  BuildContext context,
  HubController c,
  OptionsEdit edit,
  OptionsLimits limits,
) async {
  final next = edit.next;
  final checked = await checkSecretLinesBeforeSave(context, [
    for (final o in next) ...[o.label, ?o.pros, ?o.cons],
  ], secrets: c.repository?.secretPolicy);
  if (checked == null) return (value: null, problem: null);
  var i = 0;
  final result = [
    for (final o in next)
      ItemOption(
        checked[i++],
        pros: o.pros == null ? null : checked[i++],
        cons: o.cons == null ? null : checked[i++],
      ),
  ];
  return validOptionList(
        result,
        min: limits.min,
        max: limits.max,
        labelMax: limits.labelMaxChars,
        noteMax: limits.noteMaxChars,
      )
      ? (value: (seen: edit.seen, next: result), problem: null)
      : (value: null, problem: '伏せ字にすると文字数を超えるか、同じ名前の選択肢になります。直してください。');
}
