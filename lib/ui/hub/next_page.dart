import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/due_load.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip, plainInline;
import '../../core/repository.dart';
import '../../core/today.dart';
import '../dialogs/guide_dialog.dart';
import '../dialogs/question_answer_dialog.dart';
import '../look/buttons.dart';
import '../look/day_strip.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../notice.dart';
import 'due_load_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'next_add.dart';
import 'next_candidates.dart';
import 'next_pane.dart';
import 'next_row.dart';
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
      section: nextSection,
      now: now,
      filter: NextFilter(
        effort: effortFilter,
        context: contextFilter,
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

  /// 期日が重なる日（「次の一手」だけに出す）。
  List<DueLoadDay> get _crowdedDays => nextSection == 'next'
      ? dueLoadToday?.crowded ?? const <DueLoadDay>[]
      : const [];

  /// 期日の通知から開いたときと、選んでいた札がなくなったときに、隠れる行が出ないよう絞り込みを外す。
  void _settle() {
    if (c.dueOpened != dueOpenedShown) {
      dueOpenedShown = c.dueOpened;
      nextSection = 'next';
      effortFilter = null;
      contextFilter = null;
      nextDay = null;
      nextCandidatesShown = false;
      const groups = ['next-due', 'next-soft-late'];
      nextOpened.addAll(groups);
      nextClosed.removeAll(groups);
    }
    final features = repo.intakeFeatures, tag = contextFilter;
    if (!features.effort) effortFilter = null;
    if (tag != null &&
        (!features.contexts ||
            (tag != contextFilterNone &&
                !repo.contextTagsInUse.contains(tag)))) {
      contextFilter = null;
    }
  }

  /// 画面全体。[notices]は、どの画面でも先頭に出す知らせ（読み込みの上限・読めなかった記録など）。
  Widget nextScreen(List<Widget> notices) {
    _settle();
    final window = MediaQuery.sizeOf(context).width,
        wide = window >= hubWideWindow,
        list = nextListNow(),
        look = HubLook.of(context);
    // 画面が広がったら、下から出る面を閉じて、同じ行を右の欄に出す。狭まったら、右の欄と一緒に選んだ印も外す
    // （残すと、見えないものを閉じるだけのEscが1回要る）。
    if (closeNextSheet case final close? when wide) {
      WidgetsBinding.instance.addPostFrameCallback((_) => close());
    } else if (!wide && closeNextSheet == null) {
      nextPicked = null;
      nextPaneOpen = null;
    }
    // 反映されて名前の変わった行を選び直してから、選んでいる行を示す。
    nextPickedRow(list);
    nextDrawn([
      for (final r in nextCandidatesShown ? list.candidates : list.rows) r.id,
    ]);
    final middle = PopScope(
      // Androidの「戻る」では、候補の一覧から先に戻る。
      canPop: !nextCandidatesShown,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && nextCandidatesShown) hideCandidates();
      },
      child: FocusColumn(
        key: nextMiddle,
        toRight: wide ? () => nextSide.currentState?.enter() : null,
        child: _middle(list, notices, window: window, wide: wide),
      ),
    );
    if (!wide) return middle;
    // 右の端に切り欠きなどがあるときは、右の欄の地をそこまで伸ばし、中身だけを内側へ寄せる。
    final edge = MediaQuery.paddingOf(context).right;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: middle),
        DecoratedBox(
          decoration: BoxDecoration(
            color: look.pane,
            border: Border(left: BorderSide(color: look.line)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              key: const Key('next-pane'),
              width:
                  edge +
                  (window >= hubRoomyWindow
                      ? 348
                      : window >= 980
                      ? 328
                      : 316),
              child: Padding(
                padding: EdgeInsets.only(right: edge),
                child: nextPane(list, roomy: window >= hubRoomyWindow),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _middle(
    NextList list,
    List<Widget> notices, {
    required double window,
    required bool wide,
  }) => LayoutBuilder(
    builder: (context, box) {
      final look = HubLook.of(context),
          over = HubRow.overhang(look),
          base = window >= hubRoomyWindow
              ? const EdgeInsets.fromLTRB(40, 46, 40, 88)
              : wide
              ? const EdgeInsets.fromLTRB(28, 40, 28, 80)
              // 狭い画面では、右下の「メモを追加」に最後の行が隠れないよう下を空ける。
              : window < 600
              ? const EdgeInsets.fromLTRB(20, 14, 20, 96)
              : const EdgeInsets.fromLTRB(28, 20, 28, 96),
          side = math.max(base.left, (box.maxWidth - 640) / 2),
          view = NextView(
            list: list,
            wide: wide,
            shape: HubRowShape.fit(
              box.maxWidth - side * 2,
              MediaQuery.textScalerOf(context),
              touch: look.touch,
            ),
            gutter: side - over,
            added: {
              for (final p in repo.actionableProjects)
                p.id: {
                  for (final i
                      in c.changesSince(p)?.added ?? const <SeenItem>[])
                    i.id,
                },
            },
          );
      final page = ListView(
        // 候補の一覧から戻ったら、前に見ていたところへ戻す。画面を開き直したら先頭から始める。
        key: PageStorageKey(
          'next:$nextVisit:${c.location?.handle}:$nextSection:$nextCandidatesShown',
        ),
        padding: EdgeInsets.only(top: base.top, bottom: base.bottom),
        children: [
          for (final child in [
            for (final notice in notices) nextInset(notice),
            ...(nextCandidatesShown
                ? nextCandidatesPage(view)
                : _listPage(view)),
          ])
            // 行は本文の左右へ少しはみ出させるので、その分だけ余白を減らす。
            child is _Flow
                ? child
                : Padding(
                    key: child.key == null
                        ? null
                        : ValueKey(('next-part', child.key)),
                    padding: EdgeInsets.symmetric(horizontal: view.gutter),
                    child: child,
                  ),
        ],
      );
      if (!look.touch) return page;
      return RefreshIndicator(
        onRefresh: () => guarded(context, c.reload),
        child: page,
      );
    },
  );

  /// 開いているところを1つ閉じる（足す欄の入力・右の欄・候補の一覧の順）。閉じるものがなければfalse。
  bool backInNext() {
    if (nextAddFocus.hasFocus) {
      nextAddFocus.unfocus();
    } else if (nextPicked != null || nextPaneOpen != null) {
      closeNextPane();
    } else if (nextCandidatesShown) {
      hideCandidates();
    } else {
      return false;
    }
    return true;
  }

  /// 行ではないもの（見出し・札など）を、本文の幅に収める。
  Widget nextInset(Widget child) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: HubRow.overhang(HubLook.of(context)),
    ),
    child: child,
  );

  List<Widget> _listPage(NextView view) {
    final list = view.list,
        next = list.section == 'next',
        look = HubLook.of(context),
        filtering = list.filter.active,
        days = _stripDays(list),
        counted = _counted(view),
        gap = look.touch ? 18.0 : 22.0;
    // 上に行が増えたり減ったりしても、書いている途中の欄と、行に重ねている印・止まっている所を作り直さないよう、まとまりに名前を付ける。
    return [
      nextInset(_head(list, wide: view.wide)),
      if (_todayLine() case final line?) nextInset(line),
      if (next && !filtering)
        if (_intro(list) case final intro?) ...[
          SizedBox(height: gap),
          nextInset(intro),
        ],
      if (canAddNext(question: !next)) ...[
        SizedBox(height: gap),
        KeyedSubtree(
          key: const ValueKey('part-add'),
          child: nextAddField(question: !next),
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
      if (next && !view.wide && list.candidates.isNotEmpty) ...[
        SizedBox(height: gap),
        nextInset(nextCandidatesEntry(list)),
      ],
      if (next && !filtering) ?_questions(view),
      ..._groups(view),
      ?counted,
      if (counted == null) ?_empty(view),
      ..._tail(view),
    ];
  }

  /// 見出しと、「次の一手」「未解決」の切り替え。
  Widget _head(NextList list, {required bool wide}) {
    final look = HubLook.of(context),
        other = nextListOf(
          repo,
          section: list.section == 'next' ? 'open' : 'next',
          now: DateTime.now(),
          picked: c.today.keys,
        ),
        count = {list.section: list.count, other.section: other.count};
    final switcher = HubSegments<String>(
      key: const Key('next-section'),
      name: 'next-section',
      label: '並べるもの',
      expand: !wide,
      values: [
        ('next', '次の一手 ${count['next']}件'),
        ('open', '未解決 ${count['open']}件'),
      ],
      selected: list.section,
      onChanged: (value) => refresh(() {
        nextSection = value;
        nextDay = null;
        nextPicked = null;
        nextPaneOpen = null;
      }),
    );
    final guide = GuideButton(controller: c, page: 'next');
    if (!wide) {
      return Row(
        children: [
          Expanded(child: switcher),
          const SizedBox(width: 4),
          guide,
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: Text('次の一手', style: look.headingStyle),
              ),
            ),
            const SizedBox(width: 4),
            guide,
          ],
        ),
        switcher,
      ],
    );
  }

  /// 「今日の3つ」に選んでいる数と、前の日からの持ち越し。選び直すのはホームなので、ここからは開くだけにする。
  Widget? _todayLine() {
    final focus = c.today;
    if (focus.isEmpty) return null;
    final look = HubLook.of(context),
        picks = focus.picks.length,
        carry = focus.carry.length;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 14,
        children: [
          if (picks > 0)
            HubLink(
              '今日の3つ $picks/$todayMax',
              key: const Key('next-today'),
              size: look.small,
              semanticLabel: '今日の3つ $picks/$todayMax。ホームで見る',
              onPressed: () => widget.onNavigate('home'),
            ),
          if (carry > 0)
            HubLink(
              '前の日からの持ち越し $carry件',
              key: const Key('next-today-carry'),
              size: look.small,
              semanticLabel: '前の日からの持ち越し $carry件。ホームで決める',
              onPressed: () => widget.onNavigate('home'),
            ),
        ],
      ),
    );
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

  Widget _strip(NextView view, List<HubStripDay> days) => _Flow(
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
    final day = nextDay,
        load = nextSection == 'next' && day != null
            ? dueLoadToday?.on(day)
            : null;
    if (load == null || !load.crowded) return null;
    final listed = {
          for (final r in view.list.rows)
            if (!r.candidate && r.item != null) '${r.scope}:${r.item!.key}',
        },
        rest = [
          for (final x in load.items)
            if ((x.round || !listed.contains('${x.scope}:${x.item.key}')) &&
                // 手間や札でも絞っているときは、それに合わないものを並べない。
                effortFits(effortFilter, x.item.effort) &&
                contextFits(contextFilter, x.item.contexts))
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
                        '定例の次の回'
                      else if (scheduleBucket(
                        x.item.due,
                        x.item.reviewAfter,
                        today,
                      ).hidden)
                        '${nextDate(x.item.reviewAfter!, today)}に見直す'
                      else if (x.item.section == 'open')
                        '未解決',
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
      effortFilter == key,
      () => refresh(() => effortFilter = effortFilter == key ? null : key),
      count: count,
    );
    Widget context_(String key, int count) => chip(
      key == contextFilterNone
          ? 'context-filter-none'
          : 'context-filter-tag-$key',
      key == contextFilterNone ? '札なし' : '@$key',
      contextFilter == key,
      () => refresh(() => contextFilter = contextFilter == key ? null : key),
      count: count,
    );
    // 選んでいる間は、見えないまま絞り込まれていることがないよう、残りも出しておく。
    final more =
            nextOpened.contains('filters') ||
            effortFilter == effortFilterNone ||
            contextFilter == contextFilterNone,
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
        effortFilter == null && contextFilter == null,
        () => refresh(() {
          effortFilter = null;
          contextFilter = null;
        }),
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
    return _Flow(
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

  /// 任せた項目に、任せたAIが残した質問。答えるまでAIが進めないので、先頭のほうに出す。
  Widget? _questions(NextView view) {
    final rows = repo.intakeFeatures.questionAnswers
        ? repo.waitingQuestions
        : const <({String scope, NowItemRef item})>[];
    if (rows.isEmpty) return null;
    final look = HubLook.of(context);
    return Padding(
      key: const ValueKey('part-questions'),
      padding: EdgeInsets.only(top: look.touch ? 28 : 32),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nextInset(
              HubSection(
                'AIからの質問',
                key: const Key('next-questions'),
                count: rows.length,
              ),
            ),
            nextInset(
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '答えると、任せたAIが次に一覧を読んだときに受け取ります。答えなくてよい質問は、「答える」を押した先で取り下げられます。',
                  style: look.noteStyle,
                ),
              ),
            ),
            for (final r in rows) _question(r.scope, r.item, view),
          ],
        ),
      ),
    );
  }

  Widget _question(String scope, NowItemRef item, NextView view) {
    final look = HubLook.of(context),
        q = item.question!,
        tag = item.key.substring(0, 12),
        project = repo.projects[scope]?.title ?? 'プロジェクト未定',
        note = [
          ?q.by ?? item.delegationTo,
          '「${clip(plainInline(item.text), 40)}」',
          if (q.choices.isNotEmpty) '候補: ${q.choices.join(' / ')}',
        ].join('・'),
        // 任せた項目の行が一覧にあれば、その中身を右の欄に出す。
        row = view.list.rows
            .where((r) => r.scope == scope && r.item?.key == item.key)
            .firstOrNull;
    return HubRow(
      key: Key('next-question-$tag'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: const Center(child: DiamondMark(DiamondState.own)),
      ),
      text: q.text,
      note: note,
      project: project,
      when: nextDate(q.askedOn, view.today, weekday: false),
      shape: view.shape,
      semanticLabel: 'AIからの質問: ${q.text}、$note、$project',
      onTap: () =>
          row == null ? openItemDetail(scope, item) : pickNext(row, view),
      below: Padding(
        padding: EdgeInsets.only(left: look.touch ? 0 : 4),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: HubLink(
            '答える',
            key: Key('next-answer-$tag'),
            size: look.small,
            semanticLabel: '答える: ${clip(q.text, 60)}',
            onPressed: busy
                ? null
                : () => answerItemQuestion(context, c, scope, item),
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
    // 残りが1件だけなら、畳んでも場所は変わらないので出す。
    final cut =
            limit != null &&
            !view.list.filter.active &&
            !nextOpened.contains(name) &&
            rows.length > limit + 1,
        shown = cut ? rows.take(limit).toList() : rows;
    // 選んでいる行が畳んだ中にあるときは、その行まで出す。
    final picked = cut ? rows.indexWhere((r) => r.id == nextPicked) : -1,
        list = picked >= shown.length ? rows.take(picked + 1).toList() : shown,
        rest = rows.length - list.length;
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
            for (final row in list) nextRow(row, view, project: project),
            if (rest > 0)
              Padding(
                padding: EdgeInsets.only(
                  left: HubRow.textInset(look),
                  top: look.touch ? 0 : 6,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HubLink(
                    'ほか$rest件',
                    key: Key('$name-more'),
                    semanticLabel: '$titleの、ほか$rest件を出す',
                    onPressed: () {
                      // キーボードで押したら、押した文字は消えるので、出てきた先頭の行へ移る。
                      final at = FocusManager.instance.primaryFocus?.context
                          ?.findAncestorWidgetOfExactType<HubLink>();
                      refresh(() => nextOpened.add(name));
                      if (at?.key == Key('$name-more')) {
                        focusNext(rows[list.length].id);
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 押すと開くまとまり（ふだんは手を付けないもの）。[inside]は、ほかのまとまりの中に並べるとき
  /// （Tabで止まる区画を、入れ子にしない）。
  Widget? _fold(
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
    return inside ? fold : FocusBlock(key: ValueKey('part-$name'), child: fold);
  }

  List<Widget> _groups(NextView view) {
    final list = view.list,
        next = list.section == 'next',
        limit = repo.intakeFeatures.progressLimits?.limit,
        folded = nextFolds(list.section, list.count) ? 5 : null,
        // 件数に入れないのは連絡待ちだけ（AIに任せたもの・先に済ませることが残っているものは入る）。
        uncounted = list.waiting.any(
          (r) => r.item!.waiting && !r.item!.promised && !r.item!.delegated,
        ),
        // 動いているプロジェクトが1つもなければ、止まっているプロジェクトも畳まずに並べる。
        moving = list.projects.isEmpty
            ? list.stale
            : list.projects,
        still = list.projects.isEmpty ? const <NextProject>[] : list.stale,
        open = next ? '次の一手' : '未解決';
    return [
      ?_group(
        view,
        'next-wait-replies',
        '返事が来たかも',
        list.replies,
        below: '頼んだ日より後のメモに、相手の名前と項目の言葉が出たものです。返事かどうかは、まだ確かめていません。',
      ),
      ?_group(
        view,
        'next-waiting-checks',
        '連絡待ちの確認',
        list.checks,
        below: '見直す日が来た連絡待ちです。',
      ),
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
        ?_fold(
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
        list.waiting,
        limit: 5,
        below: uncounted ? '連絡待ちは、$openの件数に入れていません。' : null,
      ),
      ?_still(view, still),
      if (list.routines.isNotEmpty || list.resting.isNotEmpty)
        const SizedBox(height: 24),
      ?_fold(
        view,
        'next-routines',
        '次の回を待っている定例 ${list.routines.length}件',
        list.routines,
        note: list.routines.isEmpty
            ? null
            : '最も近い回 ${nextDate(list.routines.first.due!, list.today)}',
      ),
      ?_fold(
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
              ?_fold(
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
    final list = view.list,
        look = HubLook.of(context),
        next = list.section == 'next';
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
    final waiting = next ? list.candidates.length : 0;
    return nextInset(
      Padding(
        key: const Key('next-empty'),
        padding: const EdgeInsets.only(top: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhraseText(
              next ? '自分のやることは、まだありません。' : '未解決は、まだありません。',
              style: look.rowStyle,
            ),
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

  /// 一覧の終わりに添えるもの（ほかの画面への入口・片付けた行・次の一手のないプロジェクト）。
  List<Widget> _tail(NextView view) {
    final list = view.list,
        next = list.section == 'next',
        look = HubLook.of(context),
        filtering = list.filter.active,
        closed = next && !filtering && repo.intakeFeatures.unassignedItems
            ? repo.closedUnassigned
            : const <NowItemRef>[];
    if (filtering) return const [];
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
              for (final item in closed)
                Padding(
                  padding: EdgeInsets.only(
                    left: HubRow.textInset(look),
                    right: HubRow.overhang(look),
                  ),
                  child: closedUnassignedRow(item),
                ),
            ],
          ),
        ),
      if (list.someday > 0)
        nextInset(
          HubLink(
            '「いつかやる」へ移した${next ? '次の一手' : '未解決'} ${list.someday}件',
            key: const Key('next-someday'),
            onPressed: () => widget.onNavigate('someday'),
          ),
        ),
      if (list.movedCandidates > 0)
        nextInset(
          HubLink(
            'AIの読み取り${list.movedCandidates}件は、次の一手の「やることの候補」にあります',
            key: const Key('next-moved-candidates'),
            onPressed: () {
              refresh(() => nextSection = 'next');
              showCandidates();
            },
          ),
        ),
      if (list.empty.isNotEmpty && list.rows.isNotEmpty)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${next ? '次の一手' : '未解決'}がないプロジェクト: ${list.empty.map((p) => p.title).join('、')}',
              key: const Key('next-empty-projects'),
              style: look.noteStyle,
            ),
          ),
        ),
    ];
  }
}

/// 一覧の左右の余白まで使うもの（横に流す日の帯と札）。流す範囲を列の幅いっぱいにして、端に見えていて押せない所を作らない。
class _Flow extends StatelessWidget {
  const _Flow({required super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
