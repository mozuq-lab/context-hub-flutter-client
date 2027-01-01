import 'package:flutter/material.dart';

import '../../core/milestones.dart';
import '../../core/models.dart';
import '../parts.dart';

/// [next]に、[seen]にはない、書いた文（節目の名前・越えたときのひとこと）があるか。
bool milestoneWords(List<Milestone> seen, List<Milestone> next) => next.any(
  (m) => !seen.any((s) => s.title == m.title && (m.note ?? s.note) == s.note),
);

/// 書き直した節目の並び[next]（新しく足した節目はIDなし）と、書いたときに見ていた並び[seen]。
typedef MilestonesEdit = ({List<Milestone> seen, List<Milestone> next});

/// プロジェクトの節目の並びを編集する。足す・名前と目標日を直す・越えた・越えていないに戻す・並べ替える・外すを
/// 手元の並びに重ね、「依頼する」で変更後の並び全体（[MilestonesEdit]）を返す。
class MilestonesDialog extends StatefulWidget {
  const MilestonesDialog({
    super.key,
    required this.projectTitle,
    required this.milestones,
    this.initial,
    this.max = milestonesMax,
    this.titleMaxChars = milestoneTitleChars,
    this.noteMaxChars = milestoneNoteChars,
    this.assigned = const {},
  });
  final String projectTitle;

  /// 今の並び（節目がなければ空）。
  final List<Milestone> milestones;

  /// 最初に並べておく、前に書いた並び（`sendWritten`）。nullなら今の並び。
  final List<Milestone>? initial;
  final int max, titleMaxChars, noteMaxChars;

  /// 節目ごとの、振り分けた片付いていない項目の数（外すときの注意に使う）。
  final Map<String, int> assigned;

  @override
  State<MilestonesDialog> createState() => _MilestonesDialogState();
}

class _MilestonesDialogState extends State<MilestonesDialog> {
  late final list = [...widget.initial ?? widget.milestones];

  bool get changed => !_sameList(list, widget.milestones);

  static bool _sameList(List<Milestone> a, List<Milestone> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// [except]番目を除いた名前の重なりの鍵。
  Set<String> _titleKeys({int? except}) => {
    for (var i = 0; i < list.length; i++)
      if (i != except) milestoneTitleKey(list[i].title),
  };

  Future<void> _edit({int? index}) async {
    final current = index == null ? null : list[index];
    final value = await showDialog<({String title, String? target})>(
      context: context,
      builder: (_) => _MilestoneFieldsDialog(
        current: current,
        titleMaxChars: widget.titleMaxChars,
        taken: _titleKeys(except: index),
      ),
    );
    if (value == null || !mounted) return;
    setState(() {
      if (current == null) {
        list.add(Milestone(id: null, title: value.title, target: value.target));
      } else {
        list[index!] = current.copyWith(
          title: value.title,
          target: () => value.target,
        );
      }
    });
  }

  Future<void> _pass(int index) async {
    final m = list[index];
    final value = await showDialog<({String on, String? note})>(
      context: context,
      builder: (_) =>
          _MilestonePassDialog(milestone: m, noteMaxChars: widget.noteMaxChars),
    );
    if (value == null || !mounted) return;
    setState(
      () => list[index] = m.copyWith(
        passedOn: () => value.on,
        note: () => value.note,
      ),
    );
  }

  void _unpass(int index) => setState(
    () => list[index] = list[index].copyWith(
      passedOn: () => null,
      note: () => null,
    ),
  );

  void _move(int index, int by) => setState(() {
    final m = list.removeAt(index);
    list.insert(index + by, m);
  });

  void _remove(int index) => setState(() => list.removeAt(index));

  String _subtitle(Milestone m, bool current) => [
    if (m.passed) '越えた日 ${m.passedOn}',
    if (current) '今の節目',
    if (m.target != null) '目標日 ${m.target}',
    if (m.note != null) '「${m.note}」',
    if (m.id == null) '新しく足す',
    if (m.id != null && (widget.assigned[m.id] ?? 0) > 0)
      '入れた項目 ${widget.assigned[m.id]}件',
  ].join('・');

  @override
  Widget build(BuildContext context) {
    final current = list.where((m) => !m.passed).firstOrNull;
    final removed = [
      for (final m in widget.milestones)
        if (!list.any((x) => x.id == m.id) && (widget.assigned[m.id] ?? 0) > 0)
          m,
    ];
    return HubAlertDialog(
      key: const Key('milestones-dialog'),
      title: const Text('節目'),
      onClose: () => Navigator.pop(context),
      words: [
        for (final m in list) ...[m.title, ?m.note],
      ],
      content: SizedBox(
        width: 560,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.projectTitle,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'プロジェクトの途中に置く区切りです。上から順に越えていき、越えていない最初の節目が「今の節目」になります（${widget.max}つまで）。次の一手は「ほか」の「節目に入れる」で振り分けます。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 8),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('節目はありません。', style: noteStyle(context)),
                ),
              for (var i = 0; i < list.length; i++)
                ListTile(
                  key: Key('milestone-row-$i'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    list[i].passed
                        ? Icons.check_circle_outline
                        : identical(list[i], current)
                        ? Icons.flag
                        : Icons.flag_outlined,
                    size: 20,
                  ),
                  title: Text('${i + 1}. ${list[i].title}'),
                  subtitle: Text(
                    _subtitle(list[i], identical(list[i], current)),
                  ),
                  trailing: PopupMenuButton<VoidCallback>(
                    key: Key('milestone-menu-$i'),
                    tooltip: '節目の操作',
                    onSelected: (f) => f(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        key: Key('milestone-edit-$i'),
                        value: () => _edit(index: i),
                        child: const Text('名前・目標日を直す'),
                      ),
                      if (!list[i].passed)
                        PopupMenuItem(
                          key: Key('milestone-pass-$i'),
                          value: () => _pass(i),
                          child: const Text('越えた'),
                        )
                      else
                        PopupMenuItem(
                          key: Key('milestone-unpass-$i'),
                          value: () => _unpass(i),
                          child: const Text('越えていないに戻す'),
                        ),
                      if (i > 0)
                        PopupMenuItem(
                          key: Key('milestone-up-$i'),
                          value: () => _move(i, -1),
                          child: const Text('上へ'),
                        ),
                      if (i < list.length - 1)
                        PopupMenuItem(
                          key: Key('milestone-down-$i'),
                          value: () => _move(i, 1),
                          child: const Text('下へ'),
                        ),
                      PopupMenuItem(
                        key: Key('milestone-remove-$i'),
                        value: () => _remove(i),
                        child: const Text('外す'),
                      ),
                    ],
                  ),
                ),
              ...overLimit(context, '節目', list.length, widget.max, 'つ'),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                key: const Key('milestone-add'),
                style: compactOutlinedStyle(context),
                onPressed: list.length >= widget.max ? null : () => _edit(),
                icon: const Icon(Icons.add, size: 18),
                label: Text(
                  list.length >= widget.max ? '節目は${widget.max}つまでです' : '節目を足す',
                ),
              ),
              if (removed.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    '外す節目（${removed.map((m) => m.title).join('、')}）に入れた項目は、節目なしになります。',
                    key: const Key('milestone-removed-note'),
                    style: noteStyle(context),
                  ),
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
          key: const Key('milestones-submit'),
          onPressed: changed && list.length <= widget.max
              ? () => Navigator.pop<MilestonesEdit>(context, (
                  seen: widget.milestones,
                  next: list,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 節目の名前と目標日。
class _MilestoneFieldsDialog extends StatefulWidget {
  const _MilestoneFieldsDialog({
    required this.current,
    required this.titleMaxChars,
    required this.taken,
  });
  final Milestone? current;
  final int titleMaxChars;

  /// ほかの節目の名前の重なりの鍵。
  final Set<String> taken;

  @override
  State<_MilestoneFieldsDialog> createState() => _MilestoneFieldsDialogState();
}

class _MilestoneFieldsDialogState extends State<_MilestoneFieldsDialog> {
  late final title = TextEditingController(text: widget.current?.title ?? ''),
      target = TextEditingController(text: widget.current?.target ?? '');

  @override
  void dispose() {
    title.dispose();
    target.dispose();
    super.dispose();
  }

  String get titleValue => normalizeMilestoneText(title.text);
  String? get targetValue =>
      target.text.trim().isEmpty ? null : target.text.trim();

  String? get titleProblem {
    final v = titleValue;
    if (v.isEmpty) return null;
    if (!validMilestoneTitle(v, widget.titleMaxChars)) {
      return '1行・${widget.titleMaxChars}文字以内で入力してください。';
    }
    return widget.taken.contains(milestoneTitleKey(v)) ? '同じ名前の節目があります。' : null;
  }

  String? get targetProblem {
    final v = targetValue;
    return v == null || validScheduleDate(v)
        ? null
        : 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
  }

  @override
  Widget build(BuildContext context) {
    final valid =
        titleValue.isNotEmpty && titleProblem == null && targetProblem == null;
    return HubAlertDialog(
      key: const Key('milestone-fields-dialog'),
      title: Text(widget.current == null ? '節目を足す' : '節目を直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 480,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('milestone-title'),
                controller: title,
                autofocus: true,
                decoration: InputDecoration(
                  counterText:
                      '${title.text.trim().length}/${widget.titleMaxChars}',
                  labelText: '節目の名前',
                  hintText: '例: β版を配る',
                  errorText: titleProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('milestone-target'),
                controller: target,
                decoration: InputDecoration(
                  labelText: '目標日（任意）',
                  hintText: 'YYYY-MM-DD',
                  errorText: targetProblem,
                  suffixIcon: target.text.isEmpty
                      ? null
                      : IconButton(
                          key: const Key('milestone-target-clear'),
                          tooltip: '消す',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(target.clear),
                        ),
                ),
                onChanged: (_) => setState(() {}),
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
          key: const Key('milestone-fields-submit'),
          onPressed: valid
              ? () => Navigator.pop(context, (
                  title: titleValue,
                  target: targetValue,
                ))
              : null,
          child: const Text('決める'),
        ),
      ],
    );
  }
}

/// 節目を越えた日と、越えたときのひとこと（任意）。
class _MilestonePassDialog extends StatefulWidget {
  const _MilestonePassDialog({
    required this.milestone,
    required this.noteMaxChars,
  });
  final Milestone milestone;
  final int noteMaxChars;

  @override
  State<_MilestonePassDialog> createState() => _MilestonePassDialogState();
}

class _MilestonePassDialogState extends State<_MilestonePassDialog> {
  late final on = TextEditingController(text: hubToday()),
      note = TextEditingController();

  @override
  void dispose() {
    on.dispose();
    note.dispose();
    super.dispose();
  }

  String? get noteValue =>
      note.text.trim().isEmpty ? null : normalizeMilestoneText(note.text);
  String? get noteProblem {
    final v = noteValue;
    return v == null || validMilestoneNote(v, widget.noteMaxChars)
        ? null
        : '1行・${widget.noteMaxChars}文字以内で入力してください。';
  }

  String? get onProblem {
    final v = on.text.trim();
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
    return v.compareTo(hubToday()) > 0 ? '越えた日に先の日付は付けられません。' : null;
  }

  @override
  Widget build(BuildContext context) {
    final valid = noteProblem == null && onProblem == null;
    return HubAlertDialog(
      key: const Key('milestone-pass-dialog'),
      title: const Text('節目を越えた'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 480,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.milestone.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('milestone-passed-on'),
                controller: on,
                decoration: InputDecoration(
                  labelText: '越えた日',
                  hintText: 'YYYY-MM-DD',
                  errorText: onProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('milestone-note'),
                controller: note,
                autofocus: true,
                decoration: InputDecoration(
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: '越えたときのひとこと（任意）',
                  hintText: '例: 3人に配って反応は上々',
                  errorText: noteProblem,
                ),
                onChanged: (_) => setState(() {}),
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
          key: const Key('milestone-pass-submit'),
          onPressed: valid
              ? () => Navigator.pop(context, (
                  on: on.text.trim(),
                  note: noteValue,
                ))
              : null,
          child: const Text('越えたことにする'),
        ),
      ],
    );
  }
}
