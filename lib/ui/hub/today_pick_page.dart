import 'dart:math' as math;

import 'package:flutter/material.dart';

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
import 'columns.dart';
import 'hub_view.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';
import 'session.dart';
import 'today_page.dart';

typedef _PickGroup = ({String title, List<NextRow> rows, bool scoped});

/// 今日やることを、「次の一手」の並びから選ぶ画面（「今日」の中で開く）。
///
/// 上の一覧で順番を変え、下の行を押して選ぶ・外す。押したらすぐに入るので、「決める」は戻るだけ。
extension HubTodayPick on HubViewState {
  /// 今日やることを選ぶ画面を開く。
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
        groups = _pickGroups(list),
        keys = {for (final p in view.focus.picks) p.itemKey};
    return columns(
      at: 'home-pick',
      rows: [
        for (final g in groups)
          for (final r in g.rows) r.id,
      ],
      notices: notices,
      top: (frame) => _pickTop(view, frame),
      // 枠を上に付けたままでも、下に選ぶ行が何行か見える高さ。
      topRoom: (frame) => 520 * _pickScale,
      middle: (frame) => [
        for (final (i, g) in groups.indexed)
          _pickGroup(g, listView(list, frame), keys, first: i == 0),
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

  Widget _pickTop(TodayView view, ColumnFrame frame) {
    final look = HubLook.of(context), picks = view.focus.picks;
    // 選んだ件数で下の行がずれないように、この中だけを送れるようにする。
    final height = math.max(
      look.touch ? 60.0 : 44.0,
      MediaQuery.textScalerOf(context).scale(look.body) * 1.5 + 18,
    );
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
                      '今日やることを選ぶ',
                      style: frame.wide
                          ? look.headingStyle
                          : look.sectionStyle(look.title),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(bottom: frame.wide ? 5 : 3),
                    child: Text(
                      '${picks.length}件',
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
        SizedBox(
          key: const Key('pick-list'),
          height: height * 2 + 8,
          child: picks.isEmpty
              ? Center(child: PhraseText('まだ選んでいません。', style: look.noteStyle))
              : ListView.separated(
                  primary: false,
                  itemCount: picks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _slot(
                    i,
                    picks.length,
                    todayEntry(repo, picks[i]),
                    look,
                    height,
                  ),
                ),
        ),
        const SizedBox(height: 10),
        PhraseText(
          '下の行を押すと入り、もう一度押すと外れます。上の一覧で順番を変えられます。',
          style: look.noteStyle,
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  /// 選んだもの。長い一覧でも、行番号で別の項目を動かさないようにキーで渡す。
  Widget _slot(
    int i,
    int length,
    TodayEntry entry,
    HubLook look,
    double height,
  ) {
    final pick = entry.pick, name = clip(entry.line, 60);
    Widget button(String id, String verb, Widget icon, VoidCallback? run) =>
        IconButton(
          key: Key('pick-$id-$i'),
          tooltip: '「$name」を$verb',
          constraints: BoxConstraints.tightFor(
            width: look.touch ? 48 : 30,
            height: look.touch ? 48 : 30,
          ),
          padding: EdgeInsets.zero,
          onPressed: run == null
              ? null
              : () {
                  // 続けて押したとき、前に詰まった隣のものを動かしたり外したりしない。
                  if (takePress()) run();
                },
          icon: icon,
        );
    const arrow = HubIcon(HubIcons.up, size: 16);
    return Semantics(
      container: true,
      label: '${i + 1}つめ: $name',
      child: Container(
        key: Key('pick-slot-$i'),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: look.sel,
          borderRadius: BorderRadius.circular(look.r1),
          border: Border.all(color: look.acc),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              Flexible(
                flex: 1,
                child: ExcludeSemantics(
                  child: Text(
                    '${i + 1}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: look.numberStyle,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 5,
                child: ExcludeSemantics(
                  child: PhraseText(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: look.bodyStyle,
                  ),
                ),
              ),
              button(
                'up',
                '上へ',
                arrow,
                i == 0 ? null : () => moveToday(pick.itemKey, -1),
              ),
              button(
                'down',
                '下へ',
                const RotatedBox(quarterTurns: 2, child: arrow),
                i == length - 1 ? null : () => moveToday(pick.itemKey, 1),
              ),
              button(
                'remove',
                '外す',
                const HubIcon(HubIcons.close, size: 15),
                () => setToday(pick.projectId, pick.itemKey, false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pickGroup(
    _PickGroup group,
    NextView view,
    Set<String> keys, {
    required bool first,
  }) => screenPart('pick-${group.title}', gap: first ? 18 : null, [
    nextInset(HubSection(group.title, count: group.rows.length)),
    for (final row in group.rows)
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: _pickRow(row, view, keys, project: !group.scoped),
      ),
  ]);

  /// 選ぶ行。行のどこを押しても、選ぶ・外す。
  Widget _pickRow(
    NextRow row,
    NextView view,
    Set<String> keys, {
    required bool project,
  }) {
    final look = HubLook.of(context),
        item = row.item!,
        on = keys.contains(item.key),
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
        setToday(row.scope, item.key, !on);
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
