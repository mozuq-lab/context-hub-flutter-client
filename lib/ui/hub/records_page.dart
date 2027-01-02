import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/next_list.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/row.dart' show HubRow;
import '../look/tap.dart';
import '../work_decisions.dart';
import 'columns.dart';
import 'hub_view.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_pane.dart';
import 'record_ask.dart';
import 'record_find.dart';
import 'record_nav.dart';
import 'record_pane.dart';
import 'record_rows.dart';
import 'screen_head.dart';
import 'session.dart';
import 'shelf_page.dart';

/// 「記録」の画面。書いたもの・片付けたこと・決めたことを、月ごとの1つの一覧で読み返し、語と条件で探す。
///
/// 右の欄（狭い画面では、右上の印から下に出る面）には、カレンダー・ふりかえり・人の入口を置き、1件を選んでいる間は、その中身を出す。
extension HubRecords on HubViewState {
  /// 記録の一覧（読み込みごとに1回だけ作る）。
  RecordBook get book => RecordBook.of(repo);

  Widget recordsScreen(List<Widget> notices) {
    // 同期で消えたプロジェクトで、絞ったままにしない。
    if (find.project != null && !repo.projects.containsKey(find.project)) {
      find = find.put(project: null);
    }
    if (!c.workSwitching && find.tab == RecordTab.history) {
      find = find.put(tab: RecordTab.all);
    }
    final id = nextPicked;
    return columns(
      at: 'recent',
      rows: const [],
      notices: notices,
      middle: (frame) {
        final look = HubLook.of(context),
            view = RecordListing(
              wide: frame.wide,
              tokens: HubRepository.searchTokens(
                find.day == null ? find.words : '',
              ),
              project: find.day == null ? find.project : null,
              dated: find.day == null,
              tab: find.tab,
              picked: id == null ? null : recordLineName(id),
            );
        return [
          mainHead(
            '記録',
            trailing: [
              if (!frame.wide)
                IconButton(
                  key: const Key('records-nav'),
                  tooltip: '日付・ふりかえり・人',
                  onPressed: () => openPane(recordNavPane, wide: false),
                  icon: HubIcon(HubIcons.calendar, size: look.touch ? 22 : 20),
                ),
            ],
          ),
          SizedBox(height: frame.wide ? 24 : 16),
          if (c.workSwitching && !c.workActive) nextInset(Text(c.workStatus)),
          findArea(frame),
          if (asking case final what?) askPart(what),
          if (find.active) ..._found(frame, view) else ..._all(frame, view),
        ];
      },
      side: recordSide,
    );
  }

  // ---- 探す条件 ----

  /// 探す条件を[to]に替え、一覧を先頭の1ページに戻す。
  void findBy(RecordQuery to) {
    if (to == find) return;
    // 日を選ぶ・日から離れるときは、別の一覧に替わるので、先頭（離れるときは、選ぶ前に見ていたところ）から見せる。
    final from = find.day, day = to.day;
    if (from == null && day != null) beforeDay = middleOffset;
    refresh(() {
      find = to;
      nextOpened.removeWhere((name) => name.startsWith('$_foundName+'));
    });
    if (day != null && from != day) {
      scrollMiddle(0);
    } else if (from != null && day == null) {
      scrollMiddle(to.active ? 0 : beforeDay ?? 0);
    }
  }

  /// 語と条件を全部外して、月ごとの一覧に戻る。
  void clearFind() {
    queryController.clear();
    findBy(const RecordQuery());
  }

  /// [day]（YYYY-MM-DD）の1日分を並べる。ほかの画面からは、「記録」を開いて並べる。
  void findDay(String day) {
    c.rememberRecent('day', day, '$day（${weekdayName(day).substring(0, 1)}）');
    if (widget.page != 'recent') {
      widget.shell.open(
        'recent',
        HubPlace(find: RecordQuery(day: day), direct: true),
      );
      return;
    }
    queryController.clear();
    dayMonth = day.substring(0, 7);
    findBy(RecordQuery(day: day));
  }

  /// 一覧の1件（[RecordEntry.id]）の中身を開く。
  void openRecord(String id) {
    final entry = book.find(id);
    if (entry != null) openEntry(entry, wide: wideWindow);
  }

  /// 条件に当てはまるもの。同じ条件の間は、描き直しても探し直さない。
  List<RecordHit> get _hits {
    final key = (book, find);
    if (foundFor != key) {
      foundFor = key;
      found = book.search(find);
      foundNow = book.nowOf(find);
    }
    return found;
  }

  // ---- 探した結果 ----

  static const _foundName = 'found';

  List<Widget> _found(ColumnFrame frame, RecordListing view) {
    final hits = _hits, now = foundNow, day = find.day;
    return [
      if (now != null)
        screenPart('now', [
          nextInset(const HubSection('いまの状態', key: Key('record-now'))),
          const SizedBox(height: 4),
          ..._nowRows(now, frame),
        ]),
      if (day == null && find.worded) ?_askBand(),
      if (day != null)
        screenPart('day', _dayHead(day, hits.length))
      else if (hits.isNotEmpty)
        screenPart('found', [_foundHead(hits.length)]),
      if (find.tab == RecordTab.reference) ?_looseShelf(),
      if (hits.isEmpty)
        screenPart('none', _none(now != null), gap: day == null ? null : 8)
      else ...[
        const SizedBox(height: 4),
        ...recordPages(
          day == null ? _foundName : 'day-$day',
          hits.take(listLimit(_foundName)).toList(),
          view,
        ),
        ?moreLine(
          _foundName,
          hits.length,
          (i) => hits[i].entry.id,
          key: const Key('show-more'),
        ),
      ],
    ];
  }

  /// 当てはまった件数と、並べ方。
  Widget _foundHead(int count) => nextInset(
    Semantics(
      liveRegion: true,
      child: HubSection(
        find.worded
            ? '見つかったもの'
            : find.tab == RecordTab.all
            ? '記録'
            : find.tab.label,
        key: const Key('search-count'),
        count: count,
        trailing: !find.worded
            ? null
            : HubLink(
                find.ranked ? '新しい順に並べる' : '一致の多い順に並べる',
                key: const Key('search-sort'),
                size: HubLook.of(context).small,
                onPressed: () => findBy(find.put(ranked: !find.ranked)),
              ),
      ),
    ),
  );

  /// 選んだ日の見出し。前後の、記録のある日へも移れる。
  List<Widget> _dayHead(String day, int count) {
    final near = book.around(day), look = HubLook.of(context);
    Widget step(String key, String label, HubIcons icon, String? to) =>
        IconButton(
          key: Key(key),
          tooltip: to == null ? '$label（ありません）' : '$label（${monthDay(to)}）',
          onPressed: to == null ? null : () => findDay(to),
          icon: HubIcon(icon, size: 17),
        );
    final year = day.substring(0, 4),
        date =
            '${year == hubToday().substring(0, 4) ? '' : '$year年'}${monthDay(day)} ${weekdayName(day)}';
    return [
      nextInset(
        Semantics(
          liveRegion: true,
          child: HubSection(
            date,
            key: const Key('day-title'),
            count: count == 0 ? null : count,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                step('day-previous', '前の記録のある日', HubIcons.back, near.previous),
                step('day-next', '次の記録のある日', HubIcons.forward, near.next),
              ],
            ),
          ),
        ),
      ),
      nextInset(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: HubLink(
            'すべて見る',
            key: const Key('day-clear'),
            size: look.small,
            semanticLabel: 'すべて見る（日を選ぶのをやめる）',
            onPressed: clearFind,
          ),
        ),
      ),
    ];
  }

  /// 何も当てはまらないとき。種類や条件で絞っていれば、外して探し直せるようにする。
  List<Widget> _none(bool elsewhere) {
    final look = HubLook.of(context),
        words = '「${clip(find.words.trim(), 40)}」';
    final text = find.day != null
        ? find.tab == RecordTab.all
              ? 'この日の記録はありません。'
              : 'この日に、この種類の記録はありません。'
        : !find.worded
        ? 'この条件に当てはまるものは、まだありません。'
        : find.narrowed
        ? '$wordsは、この条件では見つかりませんでした。'
        : elsewhere
        ? '$wordsは、メモには見つかりませんでした。'
        : '$wordsは、見つかりませんでした。';
    return [
      nextInset(
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            key: const Key('search-none'),
            style: look.rowStyle.copyWith(color: look.sub),
          ),
        ),
      ),
      if (find.worded && find.narrowed)
        nextInset(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              '条件を外して、全部から探す',
              key: const Key('search-wider'),
              onPressed: () =>
                  findBy(RecordQuery(words: find.words, ranked: find.ranked)),
            ),
          ),
        ),
    ];
  }

  /// どのプロジェクトにも結び付いていない資料の画面への入口。
  Widget? _looseShelf() {
    if (repo.referenceIndex == null ||
        repo.unassignedReferences.isEmpty &&
            repo.unassignedRemovedReferences.isEmpty) {
      return null;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: HubLine(
        'プロジェクト未定の資料',
        key: const Key('unassigned-shelf'),
        note: '${repo.unassignedReferences.length}件',
        onPressed: showLooseShelf,
      ),
    );
  }

  /// 語が当たった、いまの次の一手・決めていないこと・現在地・プロジェクト・人。押すと、項目の中身か、その画面を開く。
  List<Widget> _nowRows(RecordNow now, ColumnFrame frame) {
    final look = HubLook.of(context),
        tokens = HubRepository.searchTokens(find.words),
        lists = now.lists,
        next = lists == null ? null : listView(lists.next, frame),
        open = lists == null ? null : listView(lists.open, frame);
    Widget personal(NextRow row) {
      final item = book.workIndex!.items[row.id]!;
      final note = [
        if (item['state'] == 'held')
          item['review_on'] == null ? '保留中' : "保留中・見直す日 ${item['review_on']}"
        else
          row.section == 'next' ? 'やること' : '検討中',
        repo.dayPlaceTitle(row.scope),
        if (c.work.blocked(item)) '反映待ち',
      ].join('・');
      return HubRow(
        mark: row.section == 'next'
            ? const RingMark(RingState.own)
            : const DiamondMark(DiamondState.own),
        key: ValueKey('record-now-${row.id}'),
        text: row.text,
        lines: 3,
        note: note,
        semanticLabel: '${row.text}、$note',
        onTap: () {
          if (identical(book.workIndex?.items[row.id], item)) {
            showPersonalItem(context, c, item);
          }
        },
      );
    }

    // 語が短い見出しになければ、もとの文の当たった所を添える。
    List<String> behind(NextRow row) => [
      if (!recordTouches(row.line, tokens))
        'もとの文: ${recordSnippet(row.shown, tokens, max: 60)}',
    ];
    return [
      if (open == null || next == null) ...[
        for (final (name, title, entries) in [
          ('now-next', 'やること', now.next),
          ('now-open', '検討中', now.open),
          ('now-held', '保留中', now.held),
        ])
          if (entries.isNotEmpty) ...[
            nextInset(
              HubSection(
                title,
                key: Key('record-$name'),
                count: entries.length,
                size: look.small,
              ),
            ),
            ...cutList(
              name,
              '見つかった$title',
              entries,
              (row, _) => personal(row),
              limit: 4,
              indent: true,
            ),
          ],
      ] else ...[
        ...cutList(
          'now-next',
          '見つかった次の一手',
          now.next,
          (row, _) => nextRow(row, next, lead: behind(row)),
          limit: 4,
          indent: true,
        ),
        ...cutList(
          'now-open',
          '見つかった、まだ決めていないこと',
          now.open,
          (row, _) => nextRow(row, open, lead: behind(row)),
          limit: 3,
          indent: true,
        ),
      ],
      ...cutList(
        'now-current',
        '見つかった現在地',
        now.current,
        limit: 2,
        indent: true,
        (at, _) => HubRow(
          key: ValueKey(
            'now-current-${at.project.id}-${at.entry.raw.hashCode}',
          ),
          mark: SizedBox.fromSize(
            size: look.ringBox,
            child: const Center(child: AiMark()),
          ),
          text: at.entry.text,
          lines: 3,
          note: '${at.project.title}の現在地',
          semanticLabel: '${at.entry.text}、${at.project.title}の現在地',
          onTap: () => widget.onNavigate('project:${at.project.id}'),
        ),
      ),
      ...cutList(
        'now-projects',
        '見つかったプロジェクト',
        now.projects,
        limit: 3,
        (p, i) => HubLine(
          p.title,
          key: Key('now-project-${p.id}'),
          note: 'プロジェクト',
          below: now.inside[p.id],
          ruled: i > 0,
          onPressed: () => widget.onNavigate('project:${p.id}'),
        ),
      ),
      ...cutList(
        'now-people',
        '見つかった人',
        now.people,
        limit: 3,
        (p, i) => HubLine(
          p.name,
          key: Key('now-person-${p.id}'),
          note: '人',
          // 名前に語がなければ、別名に当たっている。
          below: recordTouches(p.name, tokens) ? null : p.aliases.join('、'),
          ruled: i > 0,
          onPressed: () => widget.onNavigate('person:${p.id}'),
        ),
      ),
    ];
  }

  /// 語で探しているときに出す、AIに頼む入口。書いた語を、そのまま問いの欄に入れて開く。
  Widget? _askBand() {
    final features = repo.intakeFeatures, look = HubLook.of(context);
    if (asking != null || !features.ask && !features.research) return null;
    return screenPart('ask-band', [
      nextInset(
        DecoratedBox(
          decoration: BoxDecoration(
            color: look.hover,
            borderRadius: BorderRadius.circular(look.r2),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Wrap(
              spacing: 14,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  features.ask
                      ? 'メモをつないだ答えがほしいときは、AIに聞けます。答えは、${c.answersSoon ? 'まもなく' : '次の反映で'}届きます。'
                      : 'メモにないことは、AIがWebを調べて資料の下書きにします。',
                  style: look.noteStyle,
                ),
                if (features.ask)
                  OutlinedButton(
                    key: const Key('find-ask'),
                    onPressed: () => openAsking(Asking.ask, find),
                    child: const Text('AIに聞く'),
                  ),
                if (features.research)
                  OutlinedButton(
                    key: const Key('find-research'),
                    onPressed: () => openAsking(Asking.research, find),
                    child: const Text('Webを調べてもらう'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ]);
  }

  // ---- 全部の一覧 ----

  List<Widget> _all(ColumnFrame frame, RecordListing view) {
    final asks = book.asks, months = book.months, look = HubLook.of(context);
    return [
      if (asks.isNotEmpty)
        screenPart('asks', [
          nextInset(const HubSection('AIに聞いたこと', key: Key('record-asks'))),
          const SizedBox(height: 4),
          ...cutList(
            'asks',
            'AIに聞いたこと',
            asks,
            (ask, _) => askLine(ask, wide: view.wide),
            limit: 3,
          ),
        ]),
      if (months.isEmpty)
        screenPart('empty', [
          nextInset(
            Text(
              'まだありません。書いたメモや、片付けたことが、ここに並びます。',
              key: const Key('records-empty'),
              style: look.rowStyle.copyWith(color: look.sub),
            ),
          ),
        ])
      else
        for (final (i, month) in months.indexed)
          ..._month(month, view, first: i == 0),
    ];
  }

  /// はじめから開いておく月のうち、いちばん古い月。新しい月から、合わせて20件ほどになるまで開く。見ている間は変えない。
  String? _openFrom(List<RecordMonth> months) {
    final at = (nextVisit, c.location?.identity);
    if (openMonths case (final saved, final month) when saved == at) {
      return month;
    }
    var count = 0;
    String? oldest;
    for (final m in months) {
      oldest = m.month;
      count += m.entries.length;
      if (count >= 20) break;
    }
    openMonths = (at, oldest);
    return oldest;
  }

  List<Widget> _month(
    RecordMonth month,
    RecordListing view, {
    required bool first,
  }) {
    final look = HubLook.of(context),
        name = 'month-${month.month ?? 'none'}',
        from = _openFrom(book.months),
        opens =
            from == null ||
            month.month != null && month.month!.compareTo(from) >= 0,
        open = opens ? !nextClosed.contains(name) : nextOpened.contains(name),
        entries = month.entries,
        gap = first
            ? (look.touch ? 26.0 : 30.0)
            : open
            ? (look.touch ? 22.0 : 26.0)
            : (look.touch ? 4.0 : 8.0),
        title = switch (month.month) {
          null => '日付の分からないもの',
          final m when m.startsWith(hubToday().substring(0, 4)) =>
            '${int.parse(m.substring(5))}月',
          final m => '${m.substring(0, 4)}年${int.parse(m.substring(5))}月',
        };
    return [
      Padding(
        key: ValueKey('part-$name'),
        padding: EdgeInsets.only(top: gap),
        child: HubFold(
          title,
          tapKey: Key(name),
          head: true,
          note: '${entries.length}件',
          open: open,
          onChanged: (now) => refresh(() {
            if (opens) {
              now ? nextClosed.remove(name) : nextClosed.add(name);
            } else {
              now ? nextOpened.add(name) : nextOpened.remove(name);
            }
          }),
        ),
      ),
      if (open) ...[
        const SizedBox(height: 4),
        ...recordPages(name, [
          for (final e in entries.take(listLimit(name)))
            (entry: e, older: null, summary: null),
        ], view),
        ?moreLine(
          name,
          entries.length,
          (i) => entries[i].id,
          key: Key('$name-more'),
          title: '$titleの',
        ),
      ],
    ];
  }

  // ---- 続き ----

  /// 続きを出した回数。
  int _pages(String name) {
    var pages = 0;
    while (nextOpened.contains('$name+${pages + 1}')) {
      pages++;
    }
    return pages;
  }

  /// [name]の一覧で、いま出している件数の上限。はじめは[first]件で、続きを出すたびに、1ページ分ずつ増える。
  int listLimit(String name, [int first = HubViewState.pageSize]) =>
      first + _pages(name) * HubViewState.pageSize;

  /// 続きを出す文字。残りがなければnull。[id]は、[i]番目の1件の名前。[first]は、[listLimit]に渡すものと同じ件数。
  Widget? moreLine(
    String name,
    int total,
    String Function(int i) id, {
    required Key key,
    String title = '',
    int first = HubViewState.pageSize,
  }) {
    final shown = listLimit(name, first), rest = total - shown;
    if (rest <= 0) return null;
    final link = nextLine('$name-more'),
        next = math.min(rest, HubViewState.pageSize);
    return nextInset(
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: HubLink(
            rest <= HubViewState.pageSize ? '残りの$next件' : 'さらに$next件（残り$rest件）',
            key: key,
            focusNode: link,
            semanticLabel: '$title残り$rest件のうち、$next件を出す',
            onPressed: () {
              final held = link.hasFocus;
              refresh(() => nextOpened.add('$name+${_pages(name) + 1}'));
              // キーボードで押したら、出てきた先頭の1件へ移る。
              if (held && keyboardMoves) focusNext(id(shown));
            },
          ),
        ),
      ),
    );
  }
}
