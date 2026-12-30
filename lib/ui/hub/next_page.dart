import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/due_load.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show plainInline;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/day_strip.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import 'action_add.dart' show canAddAction;
import 'columns.dart';
import 'due_load_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'next_add.dart';
import 'next_candidates.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';
import 'unassigned_section.dart';

/// 「次の一手」の画面。まん中に自分のやることを1列に並べ、右の欄に選んだ行の中身を出す。
///
/// どの行をどのまとまりに入れるかは[nextListOf]が決める。ここでは並べ方と、残りの畳み方だけを決める。
extension HubNext on HubViewState {
  /// いまの絞り込みで並べるもの。
  NextList nextListNow() {
    final now = DateTime.now();
    NextList read() => nextListOf(
      repo,
      now: now,
      filter: NextFilter(
        effort: narrowing.effort,
        context: narrowing.context,
        day: nextDay,
      ),
      picked: c.today.keys,
    );
    // 日付が変わった・期日のものがなくなったなど、日の帯と「期日が重なる日」のどちらにも出ない日の絞り込みは残さない。
    if (nextDay != null && nextDay!.compareTo(hubToday(now)) < 0) {
      nextDay = null;
    }
    final list = read();
    if (nextDay == null ||
        _stripDays(list).isNotEmpty ||
        _crowdedDays.any((d) => d.date == nextDay)) {
      return list;
    }
    nextDay = null;
    return read();
  }

  /// 期日が重なる日。
  List<DueLoadDay> get _crowdedDays =>
      dueLoadToday?.crowded ?? const <DueLoadDay>[];

  /// 選んでいた札がなくなったときに、隠れる行が出ないよう絞り込みを外す。
  void _settle() {
    final features = repo.intakeFeatures, tag = narrowing.context;
    if (!features.effort) narrowing.effort = null;
    if (tag != null &&
        (!features.contexts ||
            (tag != contextFilterNone &&
                !repo.contextTagsInUse.contains(tag)))) {
      narrowing.context = null;
    }
  }

  /// 画面全体。[notices]は、どの画面でも先頭に出す知らせ（読み込みの上限・読めなかった記録など）。
  Widget nextScreen(List<Widget> notices) {
    _settle();
    final list = nextListNow();
    // 反映されて名前の変わった行を選び直してから、選んでいる行を示す。
    final picked = nextPickedRow(list);
    return columns(
      at: 'next',
      rows: [for (final r in list.rows) r.id],
      notices: notices,
      middle: (frame) => _listPage(listView(list, frame)),
      side: ({required roomy}) => sidePane(
        picked,
        today: list.today,
        roomy: roomy,
        idleLabel: 'やることの候補',
        idle: () => candidatesPane(list),
      ),
    );
  }

  /// [list]の行を、まん中の列に描くときの値。
  NextView listView(NextList list, ColumnFrame frame) => NextView(
    list: list,
    wide: frame.wide,
    shape: frame.shape,
    gutter: frame.gutter,
    added: {
      for (final p in repo.actionableProjects)
        p.id: {
          for (final i in c.changesSince(p)?.added ?? const <SeenItem>[]) i.id,
        },
    },
  );

  List<Widget> _listPage(NextView view) {
    final list = view.list,
        look = HubLook.of(context),
        filtering = list.filter.active,
        days = _stripDays(list),
        counted = _counted(view),
        gap = look.touch ? 18.0 : 22.0;
    // 上に行が増えたり減ったりしても、書いている途中の欄と、行に重ねている印・止まっている所を作り直さないよう、まとまりに名前を付ける。
    return [
      if (view.wide)
        nextInset(
          screenHead(
            '次の一手',
            count: '${list.count}件',
            countKey: const Key('next-count'),
          ),
        )
      else
        dayHead(),
      if (!filtering)
        if (_intro(list) case final intro?) ...[
          SizedBox(height: gap),
          nextInset(intro),
        ],
      if (canAddAction(c)) ...[
        SizedBox(height: gap),
        KeyedSubtree(
          key: const ValueKey('part-add'),
          child: quickAddField(hint: '次の一手を足す'),
        ),
      ],
      if (days.isNotEmpty) ...[SizedBox(height: gap), _strip(view, days)],
      ..._crowded(),
      if (nextDay case final day?) nextInset(_dayLine(list, day)),
      if (!filtering)
        if (list.datedAfter(14) case final later when later.isNotEmpty)
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'その先に${later.length}件（${nextDate(later.first.due!, list.today)}から）',
                key: const Key('next-later'),
                style: look.noteStyle,
              ),
            ),
          ),
      if (_filters(view) case final filters?) ...[
        SizedBox(height: gap),
        filters,
      ],
      if (!view.wide && list.candidates.isNotEmpty) ...[
        SizedBox(height: gap),
        nextInset(nextCandidatesEntry(list)),
      ],
      ..._groups(view),
      ?counted,
      if (counted == null) ?_empty(view),
      ..._tail(view),
    ];
  }

  /// AIが拾っただけの行を候補に分けたことの知らせ（1回だけ。端末に覚える）。
  Widget? _intro(NextList list) {
    if (list.candidates.isEmpty ||
        c.readNotes.contains(HubController.nextIntro)) {
      return null;
    }
    final look = HubLook.of(context);
    return HubNote(
      key: const Key('next-intro'),
      children: [
        PhraseText(
          'AIがメモから拾っただけの行は、「やることの候補」に分けました。次の一手の件数には入れていません。行を押すと、もとのメモと操作が出ます。',
          style: look.noteStyle.copyWith(color: look.ink),
        ),
        Wrap(
          spacing: 18,
          children: [
            HubLink(
              '候補を見る',
              key: const Key('next-intro-open'),
              size: look.small,
              onPressed: showCandidates,
            ),
            HubLink(
              '閉じる',
              key: const Key('next-intro-close'),
              size: look.small,
              onPressed: () => c.closeNote(HubController.nextIntro),
            ),
          ],
        ),
      ],
    );
  }

  /// 14日の帯に出す日。14日のあいだに期日のものがなければ空（帯を出さない）。
  List<HubStripDay> _stripDays(NextList list) {
    final days = [
      for (var i = 0; i < 14; i++)
        switch (addScheduleDays(list.today, i)) {
          final day => (
            date: day,
            count: list.datedOn(day).length,
            late: list
                .datedOn(day)
                .where((r) => nextLate(r, list.today))
                .length,
          ),
        },
    ];
    return days.any((d) => d.count > 0) ? days : const [];
  }

  Widget _strip(NextView view, List<HubStripDay> days) => FullWidth(
    key: const ValueKey('part-days'),
    child: DayStrip(
      key: const Key('next-days'),
      days: days,
      selected: nextDay,
      gutter: view.gutter,
      edge: HubRow.overhang(HubLook.of(context)),
      onChanged: (day) => refresh(() => nextDay = day),
    ),
  );

  /// 日を選んでいるときの、絞り込みの説明と「すべて見る」。
  Widget _dayLine(NextList list, String day) {
    final look = HubLook.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 14,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            day == list.today
                ? '期日が今日までのものだけを見ています'
                : '期日が${nextDate(day, list.today, weekday: true)}のものだけを見ています',
            style: look.noteStyle,
          ),
          HubLink(
            'すべて見る',
            key: const Key('next-day-clear'),
            size: look.small,
            onPressed: () => refresh(() => nextDay = null),
          ),
        ],
      ),
    );
  }

  /// 期日が重なる日の知らせ。押すとその日のものだけを並べ、数え方も添える。朱は期日を過ぎたものに使うので、ここでは使わない。
  List<Widget> _crowded() {
    final crowded = _crowdedDays;
    if (crowded.isEmpty) return const [];
    final look = HubLook.of(context), today = hubToday();
    return [
      const SizedBox(height: 6),
      nextInset(
        Wrap(
          key: const Key('next-due-load'),
          spacing: 14,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('期日が重なる日', style: look.noteStyle),
            for (final d in crowded)
              HubLink(
                '${nextDate(d.date, today, weekday: true)} ${d.label}',
                key: Key('next-due-load-${d.date}'),
                size: look.small,
                onPressed: () => refresh(() => nextDay = d.date),
              ),
          ],
        ),
      ),
      if (crowded.any((d) => d.date == nextDay))
        nextInset(
          Text(
            dueLoadNote(dueLoadToday!, fix: 'ずらせる項目は、行を押して「期日」から付け直してください。'),
            key: const Key('next-due-load-rule'),
            style: look.noteStyle,
          ),
        ),
    ];
  }

  /// 重なる日を選んでいるときの、その日の件数に入っていて、一覧には並ばないもの
  /// （定例の後の回・見直す日まで休ませている項目・未解決）。分けて並べないと、件数と行の数が合わず、見落としたように見える。
  Widget? _counted(NextView view) {
    final day = nextDay, load = day == null ? null : dueLoadToday?.on(day);
    if (load == null || !load.crowded) return null;
    final listed = {
          for (final r in view.list.rows)
            if (!r.candidate && r.item != null) '${r.scope}:${r.item!.key}',
        },
        rest = [
          for (final x in load.items)
            if ((x.round || !listed.contains('${x.scope}:${x.item.key}')) &&
                // 手間や札でも絞っているときは、それに合わないものを並べない。
                effortFits(narrowing.effort, x.item.effort) &&
                contextFits(narrowing.context, x.item.contexts))
              x,
        ];
    if (rest.isEmpty) return null;
    final look = HubLook.of(context), today = view.today;
    return Padding(
      key: const ValueKey('part-counted'),
      padding: EdgeInsets.only(top: look.touch ? 28 : 32),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nextInset(
              HubSection(
                'ほかに数えているもの',
                key: const Key('next-due-rest'),
                count: rest.length,
              ),
            ),
            nextInset(
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'この日の件数に入っていて、いまの一覧には並ばないものです。',
                  style: look.noteStyle,
                ),
              ),
            ),
            for (final x in rest)
              if ((
                    x.item.section == 'open',
                    [
                      if (x.round)
                        '繰り返しの次の回'
                      else if (scheduleBucket(
                        x.item.due,
                        x.item.reviewAfter,
                        today,
                      ).hidden)
                        '${nextDate(x.item.reviewAfter!, today)}に見直す'
                      else if (x.item.section == 'open')
                        'まだ決めていないこと',
                      ?itemEffortLabels[x.item.effort],
                    ].join('・'),
                    repo.projects[x.scope]?.title ?? 'プロジェクト未定',
                    // ほかの行と同じく、区分の語（「本人が追加: 」など）は付けない。
                    plainInline(x.item.text),
                  )
                  case (final question, final note, final project, final text))
                HubRow(
                  key: Key('next-due-rest-${x.item.key.substring(0, 12)}'),
                  mark: SizedBox.fromSize(
                    size: look.ringBox,
                    child: Center(
                      child: question
                          ? const DiamondMark(DiamondState.own)
                          : const RingMark(RingState.resting),
                    ),
                  ),
                  text: text,
                  note: note.isEmpty ? null : note,
                  project: project,
                  shape: view.shape,
                  semanticLabel: [
                    text,
                    if (note.isNotEmpty) note,
                    project,
                  ].join('、'),
                  onTap: () => openItemDetail(x.scope, x.item),
                ),
          ],
        ),
      ),
    );
  }

  /// 手間と、場所・道具の札での絞り込み。使っている札が1つもなければ出さない。
  /// 札の付いていないものを選ぶ札と、札の一覧の編集は、「…」を押したときに出す（ふだんは使わないため）。
  Widget? _filters(NextView view) {
    final list = view.list;
    if (list.efforts.isEmpty && list.contexts.isEmpty) return null;
    final look = HubLook.of(context),
        side = view.gutter + HubRow.overhang(look);
    Widget chip(
      String key,
      String label,
      bool selected,
      VoidCallback onPressed, {
      int? count,
    }) => ChoiceChip(
      key: Key(key),
      label: count == null
          ? Text(label)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: look.numberStyle.copyWith(
                    color: selected ? look.acc : look.mute,
                  ),
                ),
              ],
            ),
      selected: selected,
      onSelected: (_) => onPressed(),
    );
    Widget effort(String key, int count) => chip(
      'effort-filter-$key',
      effortFilters[key]!,
      narrowing.effort == key,
      () => refresh(
        () => narrowing.effort = narrowing.effort == key ? null : key,
      ),
      count: count,
    );
    Widget context_(String key, int count) => chip(
      key == contextFilterNone
          ? 'context-filter-none'
          : 'context-filter-tag-$key',
      key == contextFilterNone ? '札なし' : '@$key',
      narrowing.context == key,
      () => refresh(
        () => narrowing.context = narrowing.context == key ? null : key,
      ),
      count: count,
    );
    // 選んでいる間は、見えないまま絞り込まれていることがないよう、残りも出しておく。
    final more =
            nextOpened.contains('filters') ||
            narrowing.effort == effortFilterNone ||
            narrowing.context == contextFilterNone,
        editable = repo.intakeFeatures.contexts,
        rest =
            list.efforts.containsKey(effortFilterNone) ||
            list.contexts.containsKey(contextFilterNone) ||
            editable,
        // 指で押す端末では、押せる範囲を縮めない。
        dense = look.touch
            ? VisualDensity.standard
            : VisualDensity.compact;
    final chips = [
      chip(
        'effort-filter-all',
        'すべて',
        narrowing.effort == null && narrowing.context == null,
        () => refresh(narrowing.clear),
      ),
      for (final e in list.efforts.entries)
        if (more || e.key != effortFilterNone) effort(e.key, e.value),
      for (final e in list.contexts.entries)
        if (more || e.key != contextFilterNone) context_(e.key, e.value),
    ];
    final end = more && editable
        ? IconButton(
            key: const Key('context-vocabulary-edit'),
            tooltip: '札の一覧を編集',
            visualDensity: dense,
            onPressed: busy ? null : () => editContextVocabulary(),
            icon: const HubIcon(HubIcons.pen, size: 17),
          )
        : !more && rest
        ? IconButton(
            key: const Key('next-filters-more'),
            tooltip: '札をもっと見る',
            visualDensity: dense,
            onPressed: () => refresh(() => nextOpened.add('filters')),
            icon: const HubIcon(HubIcons.more, size: 17),
          )
        : null;
    return FullWidth(
      key: const ValueKey('part-filters'),
      child: FocusBlock(
        child: look.touch
            // 指で押す端末では1列に並べ、横に流す。
            ? SingleChildScrollView(
                key: const Key('next-filters'),
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Row(
                  children: [
                    for (final (i, chip) in [...chips, ?end].indexed) ...[
                      if (i > 0) const SizedBox(width: 7),
                      chip,
                    ],
                  ],
                ),
              )
            : Padding(
                key: const Key('next-filters'),
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ...chips.take(chips.length - 1),
                    // 末尾の印だけが次の行に残らないよう、最後の札と一緒に折り返す。
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: chips.last),
                        if (end != null) const SizedBox(width: 6),
                        ?end,
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  /// 1つのまとまり。[limit]を超えた分は「ほかN件」に畳む。空なら出さない。
  Widget? _group(
    NextView view,
    String name,
    String title,
    List<NextRow> rows, {
    int? limit,
    bool project = true,
    String? below,
    VoidCallback? onPressed,
  }) {
    if (rows.isEmpty) return null;
    final look = HubLook.of(context);
    return Padding(
      key: ValueKey('part-$name'),
      padding: EdgeInsets.only(top: look.touch ? 28 : 32),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nextInset(
              HubSection(
                title,
                key: Key(name),
                count: rows.length,
                onPressed: onPressed,
              ),
            ),
            if (below != null)
              nextInset(
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(below, style: look.noteStyle),
                ),
              ),
            ...limitedRows(
              name,
              title,
              rows,
              limit: view.list.filter.active ? null : limit,
              line: (row, _) => nextRow(row, view, project: project),
            ),
          ],
        ),
      ),
    );
  }

  /// まとまり[name]の行。[limit]を超えた分は「ほかN件」に畳む。[line]は、行と、その番号から部品を作る。
  List<Widget> limitedRows(
    String name,
    String title,
    List<NextRow> rows, {
    required int? limit,
    required Widget Function(NextRow row, int i) line,
  }) {
    final look = HubLook.of(context);
    // 残りが1件だけなら、畳んでも場所は変わらないので出す。
    final cut =
            limit != null &&
            !nextOpened.contains(name) &&
            rows.length > limit + 1,
        // 選んでいる行が畳んだ中にあるときは、その行まで出す。
        picked = cut
            ? rows.indexWhere((r) => r.id == nextPicked)
            : -1,
        shown = !cut
            ? rows.length
            : picked >= limit
            ? picked + 1
            : limit;
    return [
      for (final (i, row) in rows.take(shown).indexed) line(row, i),
      if (shown < rows.length)
        Padding(
          padding: EdgeInsets.only(
            left: HubRow.textInset(look),
            top: look.touch ? 0 : 6,
          ),
          child: moreRows(name, title, rows, shown: shown),
        ),
    ];
  }

  /// まとまり[name]の、出していない残りを開く「ほかN件」。[shown]は、いま出している件数。
  Widget moreRows(
    String name,
    String title,
    List<NextRow> rows, {
    required int shown,
  }) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: HubLink(
      'ほか${rows.length - shown}件',
      key: Key('$name-more'),
      semanticLabel: '$titleの、ほか${rows.length - shown}件を出す',
      onPressed: () {
        // キーボードで押したら、押した文字は消えるので、出てきた先頭の行へ移る。
        final at = FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<HubLink>();
        refresh(() => nextOpened.add(name));
        if (at?.key == Key('$name-more')) focusNext(rows[shown].id);
      },
    ),
  );

  /// 押すと開くまとまり（ふだんは手を付けないもの）。[inside]は、ほかのまとまりの中に並べるとき
  /// （Tabで止まる区画を、入れ子にしない）。
  Widget? foldRows(
    NextView view,
    String name,
    String title,
    List<NextRow> rows, {
    String? note,
    bool project = true,
    bool inside = false,
    String? below,
  }) {
    if (rows.isEmpty) return null;
    final look = HubLook.of(context);
    final fold = HubFold(
      title,
      tapKey: Key(name),
      note: note,
      open:
          rows.any((r) => r.id == nextPicked) ||
          !nextClosed.contains(name) &&
              (nextOpened.contains(name) || view.list.filter.active),
      onChanged: (open) => refresh(() {
        open ? nextOpened.add(name) : nextOpened.remove(name);
        open ? nextClosed.remove(name) : nextClosed.add(name);
        if (!open && rows.any((r) => r.id == nextPicked)) nextPicked = null;
      }),
      children: [
        if (below != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              HubRow.textInset(look),
              0,
              HubRow.overhang(look),
              4,
            ),
            child: Text(below, style: look.noteStyle),
          ),
        for (final row in rows) nextRow(row, view, project: project),
      ],
    );
    // 「確認」の止まっているプロジェクトから来たときは、開いたところを見えるところまで送る。
    final shown = KeepInView(active: nextReveal == name, child: fold);
    return inside
        ? shown
        : FocusBlock(key: ValueKey('part-$name'), child: shown);
  }

  List<Widget> _groups(NextView view) {
    final list = view.list,
        limit = repo.intakeFeatures.progressLimits?.limit,
        folded = nextFolds(list.count) ? 5 : null,
        // 返事が来たかもしれないもの・見直す日が来たものは「確認」で1件ずつ答えるが、行はここに残す。
        waiting = [
          ...list.replies,
          ...list.checks,
          ...list.waiting,
        ],
        // 件数に入れないのは返事待ちだけ（AIに任せたもの・先に済ませることが残っているものは入る）。
        uncounted = waiting.any(
          (r) => r.item!.waiting && !r.item!.promised && !r.item!.delegated,
        ),
        // 動いているプロジェクトが1つもなければ、止まっているプロジェクトも畳まずに並べる。
        moving = list.projects.isEmpty
            ? list.stale
            : list.projects,
        still = list.projects.isEmpty ? const <NextProject>[] : list.stale;
    return [
      ?_group(
        view,
        'next-progress',
        '取りかかり中',
        list.progress,
        limit: 9,
        below: limit != null && list.progress.length > limit
            ? '$limit件を超えています。終えたものは完了に、手を止めているものは取りかかり中をやめると、今の仕事が見えやすくなります。'
            : null,
      ),
      ?_group(
        view,
        'next-ready',
        '動けるようになった項目',
        list.ready,
        below: '先に済ませることが、すべて片付いた項目です。',
      ),
      ?_group(view, 'next-due', '期日のあるもの', list.due, limit: 7),
      if (list.softLate.isNotEmpty) ...[
        SizedBox(height: list.due.isEmpty ? 28 : 4),
        ?foldRows(
          view,
          'next-soft-late',
          '目安を過ぎた ${list.softLate.length}件',
          list.softLate,
          note: '最も古い目安 ${nextDate(list.softLate.first.due!, list.today)}',
          below: '自分で決めた目安の日を過ぎたものです。日を付け直すか、外すか、「いつかやる」へ移せます。',
        ),
      ],
      ?_group(view, 'next-promised', '頼まれたこと', list.promised),
      for (final p in moving)
        ?_group(
          view,
          'next-project-${p.project.id}',
          p.project.title,
          p.rows,
          project: false,
          limit: folded,
          onPressed: () => widget.onNavigate('project:${p.project.id}'),
        ),
      ?_group(
        view,
        'next-unassigned',
        'プロジェクト未定',
        list.unassigned,
        project: false,
        limit: folded,
      ),
      ?_group(
        view,
        'next-waiting',
        '待っているもの',
        waiting,
        limit: 5,
        below: uncounted ? '返事待ちは、次の一手の件数に入れていません。' : null,
      ),
      ?_still(view, still),
      if (list.routines.isNotEmpty || list.resting.isNotEmpty)
        const SizedBox(height: 24),
      ?foldRows(
        view,
        'next-routines',
        '次の回を待っている繰り返し ${list.routines.length}件',
        list.routines,
        note: list.routines.isEmpty
            ? null
            : '最も近い回 ${nextDate(list.routines.first.due!, list.today)}',
      ),
      ?foldRows(
        view,
        'next-resting',
        '見直す日まで休ませている項目 ${list.resting.length}件',
        list.resting,
      ),
    ];
  }

  /// しばらく動いていないプロジェクト。1つを1行に畳む。
  Widget? _still(NextView view, List<NextProject> projects) {
    if (projects.isEmpty) return null;
    const note = '$projectStaleDays日以上、動きのないものです';
    final look = HubLook.of(context), now = DateTime.now();
    return Padding(
      key: const ValueKey('part-still'),
      padding: EdgeInsets.only(top: look.touch ? 28 : 32),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nextInset(
              HubSection(
                '止まっているプロジェクト',
                key: const Key('next-stale'),
                note: look.touch ? null : note,
              ),
            ),
            // 幅の狭い端末では、見出しの隣に入りきらないので下に置く。
            if (look.touch) nextInset(Text(note, style: look.noteStyle)),
            for (final p in projects)
              ?foldRows(
                view,
                'next-stale-${p.project.id}',
                p.project.title,
                p.rows,
                project: false,
                inside: true,
                note: [
                  if (p.project.daysSinceEvidence(now) case final days?)
                    '$days日前',
                  '${p.rows.length}件',
                ].join('・'),
              ),
          ],
        ),
      ),
    );
  }

  /// 並べるものがないときの一言。
  Widget? _empty(NextView view) {
    final list = view.list, look = HubLook.of(context);
    if (list.rows.any((r) => !r.candidate)) return null;
    if (list.filter case final filter when filter.active) {
      final chosen = [
        ?effortFilters[filter.effort],
        if (filter.context case final tag?)
          tag == contextFilterNone ? '札なし' : '@$tag',
      ].join('・');
      return nextInset(
        Padding(
          padding: const EdgeInsets.only(top: 28),
          child: PhraseText(
            chosen.isEmpty
                ? 'この日が期日のものはありません。'
                : '「$chosen」に合うものはありません。「すべて」を押すと戻ります。',
            key: const Key('effort-filter-empty'),
            style: look.bodyStyle.copyWith(color: look.sub),
          ),
        ),
      );
    }
    final waiting = list.candidates.length;
    return nextInset(
      Padding(
        key: const Key('next-empty'),
        padding: const EdgeInsets.only(top: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhraseText('自分のやることは、まだありません。', style: look.rowStyle),
            if (waiting > 0) ...[
              const SizedBox(height: 4),
              PhraseText(
                'AIがメモから拾った候補が$waiting件あります。やると決めたものを選ぶと、ここに並びます。',
                style: look.bodyStyle.copyWith(color: look.sub),
              ),
              const SizedBox(height: 4),
              HubLink(
                '候補を見る',
                key: const Key('next-empty-candidates'),
                onPressed: showCandidates,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 一覧の終わりに添えるもの（片付けた行・いつかやる・次の一手のないプロジェクト）。
  List<Widget> _tail(NextView view) {
    final list = view.list, look = HubLook.of(context);
    if (list.filter.active) return const [];
    final closed = closedUnassignedRows(), someday = repo.somedayEntries.length;
    return [
      const SizedBox(height: 28),
      if (closed.isNotEmpty)
        FocusBlock(
          child: HubFold(
            'プロジェクト未定の、片付けた行 ${closed.length}件',
            tapKey: const Key('unassigned-closed'),
            open: nextOpened.contains('unassigned-closed'),
            onChanged: (open) => refresh(
              () => open
                  ? nextOpened.add('unassigned-closed')
                  : nextOpened.remove('unassigned-closed'),
            ),
            children: [
              for (final line in closed)
                Padding(
                  padding: EdgeInsets.only(
                    left: HubRow.textInset(look),
                    right: HubRow.overhang(look),
                  ),
                  child: line,
                ),
            ],
          ),
        ),
      if (someday > 0)
        HubLine(
          'いつかやる',
          key: const Key('next-someday'),
          note: '$someday件',
          onPressed: () => widget.onNavigate('someday'),
        ),
      if (list.empty.isNotEmpty && list.rows.isNotEmpty)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '次の一手がないプロジェクト: ${list.empty.map((p) => p.title).join('、')}',
              key: const Key('next-empty-projects'),
              style: look.noteStyle,
            ),
          ),
        ),
    ];
  }
}
