import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/today.dart';
import '../../core/today_view.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../notice.dart';
import 'columns.dart';
import 'hub_view.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';
import 'session.dart';
import 'today_page.dart';

typedef _PickGroup = ({String title, List<NextRow> rows, bool scoped});

/// 今日の3つを、「次の一手」の並びから選ぶ画面（「今日」の中で開く）。
///
/// 上に3つの枠を付けたまま、下の行を押して選ぶ・外す。押したらすぐに入るので、「決める」は戻るだけ。
extension HubTodayPick on HubViewState {
  /// 今日の3つを選ぶ画面を開く（ほかの画面からも。知らせの「選び直す」は、設定を開いた後にも押せる）。
  void openTodayPick() {
    if (!mounted || widget.page != 'home') {
      widget.shell.open('home', const HubPlace(picking: true, direct: true));
      return;
    }
    refresh(() {
      picking = true;
      nextPicked = null;
      nextPaneOpen = null;
    });
  }

  /// 選ぶ画面を閉じる。ほかの画面から直接開いていたときは、その画面へ戻る。
  void leaveTodayPick() {
    if (direct) {
      widget.shell.back();
      return;
    }
    final held = nextMiddle.currentState?.hasFocus ?? false;
    refresh(() {
      picking = false;
      nextPicked = null;
      nextPaneOpen = null;
    });
    // キーボードで動かしていたときは、開いた行へ止まる場所を移す。
    if (held) focusNext(pickOpener);
  }

  /// 選ぶ画面を開く「次の一手から選ぶ」の、フォーカスの名前。
  static const pickOpener = 'open-pick';

  Widget todayPickScreen(TodayView view, List<Widget> notices) {
    // 右の欄のない狭い画面では、やることの候補も下に並べる。選ぶと並ぶところが変わらないよう、選んだ候補もそのまま残す。
    final list = wideWindow
            ? view.list
            : nextListOf(repo, now: view.now, picked: const {}),
        groups = _pickGroups(list);
    return columns(
      at: 'home-pick',
      rows: [
        for (final g in groups)
          for (final r in g.rows) r.id,
      ],
      notices: notices,
      top: (frame) => _pickTop(view, frame),
      // 枠を上に付けたままでも、下に選ぶ行が何行か見える高さ。
      topRoom: (frame) => (_pickStacked(frame) ? 560 : 440) * _pickScale,
      middle: (frame) => [
        for (final (i, g) in groups.indexed)
          _pickGroup(g, listView(list, frame), first: i == 0),
        if (groups.isEmpty)
          nextInset(
            PhraseText(
              '選べるものがありません。',
              key: const Key('pick-empty'),
              style: HubLook.of(context).bodyStyle,
            ),
          ),
      ],
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: view.today,
        roomy: roomy,
        idleLabel: 'やることの候補',
        idle: () => candidatesPane(view.list),
      ),
    );
  }

  /// 選べる行。待っているもの・次の回を待つもの・休ませているものは、今日は手を付けられないので並べない。
  /// 置き場ごとのまとまり（[_PickGroup.scoped]）では、行に置き場の名前を繰り返さない。
  List<_PickGroup> _pickGroups(NextList list) => [
    for (final (title, rows, scoped) in [
      ('動けるようになった項目', list.ready, false),
      ('取りかかり中', list.progress, false),
      ('期日のあるもの', list.due, false),
      ('目安を過ぎた', list.softLate, false),
      ('頼まれたこと', list.promised, false),
      for (final p in list.projects) (p.project.title, p.rows, true),
      ('プロジェクト未定', list.unassigned, true),
      for (final p in list.stale) (p.project.title, p.rows, true),
      if (!wideWindow) ('やることの候補', list.candidates, false),
    ])
      if ([
            for (final r in rows)
              // 足したばかりの行は、反映されて項目になってから選べる。片付けると送った行は選べない。
              if (r.item != null && !nextLeaving(r) && !nextRoundSent(r)) r,
          ]
          case final free when free.isNotEmpty)
        (title: title, rows: free, scoped: scoped),
  ];

  double get _pickScale => MediaQuery.textScalerOf(context).scale(10) / 10;

  /// 幅が狭いときは、枠を1列に積む。
  bool _pickStacked(ColumnFrame frame) => frame.width < 540 * _pickScale;

  Widget _pickTop(TodayView view, ColumnFrame frame) {
    final look = HubLook.of(context),
        stacked = _pickStacked(frame),
        // 片付いたものは、次に選んだものと入れ替わるので、枠には出さない。
        picks = [
          for (final p in view.focus.picks)
            if (todayOpen(repo, p, since: view.focus.sinceOf(p))) p,
        ];
    final slots = [
      for (var i = 0; i < todayMax; i++)
        _slot(
          i,
          i < picks.length ? todayEntry(repo, picks[i]) : null,
          look,
          // 選ぶたびに枠の高さが変わると、下の行がずれて別のものを押してしまうので、決まった行数の高さにする。
          lines: stacked ? 1 : 2,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 14,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  Semantics(
                    header: true,
                    child: PhraseText(
                      '今日の3つを選ぶ',
                      style: frame.wide
                          ? look.headingStyle
                          : look.sectionStyle(look.title),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(bottom: frame.wide ? 5 : 3),
                    child: Text(
                      '${picks.length} / $todayMax',
                      key: const Key('pick-count'),
                      style: look.numberStyle,
                    ),
                  ),
                ],
              ),
            ),
            if (!wideWindow) ?syncMark(iconOnly: true),
            const SizedBox(width: 12),
            FilledButton(
              key: const Key('pick-done'),
              onPressed: leaveTodayPick,
              child: const Text('決める'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!stacked)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, slot) in slots.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: slot),
                ],
              ],
            ),
          )
        else
          for (final (i, slot) in slots.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: slot,
            ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          // 文が替わっても下の行がずれないように、どちらの文も入る高さにしておく。
          child: Stack(
            children: [
              for (final (text, shown, key) in [
                ('下の行を押すと入り、もう一度押すと外れます。', !view.full, null),
                (
                  '3つ選んであります。入れ替えるときは、上の×で外してください。',
                  view.full,
                  const Key('pick-full'),
                ),
              ])
                Visibility(
                  visible: shown,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: PhraseText(
                    text,
                    key: shown ? key : null,
                    style: look.noteStyle,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  /// 選んだものの枠。
  Widget _slot(int i, TodayEntry? entry, HubLook look, {required int lines}) =>
      Semantics(
        container: true,
        label: entry == null
            ? '${i + 1}つめは、まだ'
            : '${i + 1}つめ: ${clip(entry.line, 60)}',
        child: _slotBox(i, entry, look, lines),
      );

  Widget _slotBox(int i, TodayEntry? entry, HubLook look, int lines) {
    final on = entry != null;
    // 文の高さ（[lines]行）と、上下の余白。
    final height =
            (MediaQuery.textScalerOf(context).scale(look.body) * 1.5)
                    .ceilToDouble() *
                lines +
            18,
            // 1行だけの枠では縦の中央に、2行分の枠では上にそろえる。
            middle =
            lines == 1;
    return DecoratedBox(
      key: Key('pick-slot-$i'),
      decoration: BoxDecoration(
        color: on ? look.sel : null,
        borderRadius: BorderRadius.circular(look.r1),
        border: Border.all(color: on ? look.acc : look.line2),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // 指では、×（48）と上下の余白（6ずつ）が入る高さ。
            minHeight: math.max(look.touch ? 60 : 44, height),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 6, on ? 4 : 12, 6),
            child: Row(
              crossAxisAlignment: middle
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: middle ? 0 : 5),
                  child: ExcludeSemantics(
                    child: Text('${i + 1}', style: look.numberStyle),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Padding(
                    padding: middle
                        ? EdgeInsets.zero
                        : const EdgeInsets.only(top: 4, bottom: 2),
                    child: ExcludeSemantics(
                      child: PhraseText(
                        on ? clip(entry.line, 60) : 'まだ',
                        maxLines: lines,
                        overflow: TextOverflow.ellipsis,
                        style: look.bodyStyle.copyWith(
                          height: 1.5,
                          color: on ? look.ink : look.mute,
                        ),
                      ),
                    ),
                  ),
                ),
                if (on)
                  IconButton(
                    key: Key('pick-remove-$i'),
                    tooltip: '「${clip(entry.text, 30)}」を外す',
                    constraints: BoxConstraints.tightFor(
                      width: look.touch ? 48 : 30,
                      height: look.touch ? 48 : 30,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      // 外すと、残りの枠が前に詰まる。続けて押しても、隣のものまで外さない。
                      if (!takePress()) return;
                      setToday(entry.pick.projectId, entry.pick.itemKey, false);
                    },
                    icon: const HubIcon(HubIcons.close, size: 15),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pickGroup(_PickGroup group, NextView view, {required bool first}) =>
      screenPart('pick-${group.title}', gap: first ? 18 : null, [
        nextInset(HubSection(group.title, count: group.rows.length)),
        for (final row in group.rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _pickRow(row, view, project: !group.scoped),
          ),
      ]);

  /// 選ぶ行。行のどこを押しても、選ぶ・外す。
  Widget _pickRow(NextRow row, NextView view, {required bool project}) {
    final look = HubLook.of(context),
        item = row.item!,
        on = c.today.picked(item.key),
        when = nextWhen(row, view.today),
        notes = [
          ...nextNotes(row, view.today),
          // ここでは行を押すと選ぶので、短い見出しのもとの文を、ここで読めるようにする。
          if (row.line != row.shown) 'もとの文: ${clip(row.shown, 80)}',
        ];
    return HubRow(
      key: Key('pick-row-${nextTag(row)}'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: SquareMark(on)),
      ),
      text: row.line,
      lines: 4,
      focusNode: nextLine(row.id),
      onTap: () {
        if (nextShifting) return;
        !on && c.todayFull
            ? notice(context, '3つ選んであります。入れ替えるときは、上の×で外してください。')
            : setToday(row.scope, item.key, !on);
      },
      checked: on,
      semanticLabel: nextSpoken(row, view.today, notes: notes),
      shape: view.shape,
      project: !project ? null : row.project?.title ?? 'プロジェクト未定',
      when: when?.text,
      wideWhen: when?.wide ?? false,
      late: when?.late ?? false,
      due: nextDueNote(row, view.today),
      note: notes.isEmpty ? null : notes.join('・'),
    );
  }
}
