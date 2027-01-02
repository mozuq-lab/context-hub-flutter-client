import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../../core/tags.dart';
import '../../storage/recent_store.dart';
import '../dialogs/tag_chooser.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/row.dart' show HubRow;
import '../look/tap.dart';
import '../notice.dart';
import '../parts.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_more.dart';
import 'next_row.dart' show nextWritten;
import 'records_page.dart';

/// 期間の選び方（何日前までか。0はすべて）。
const recordPeriods = {
  0: 'すべての期間',
  7: 'この7日間',
  30: 'この30日',
  90: 'この90日',
  365: 'この1年',
};

/// 書いている途中の「#タグ」（語の終わりにあるもの）。
final _tagging = RegExp(r'(?:^|\s)([#＃][^\s#＃]*)$');

/// 「記録」の、探すところ。検索欄と、欄に止まっている間に出す手がかり（最近開いたもの・タグ）、種類の札、絞り込み。
extension HubRecordFind on HubViewState {
  static const _more = 'find-more', _recents = 'recents', _hintsPart = 'hints';

  /// 検索欄から、付けた条件の札まで。1つにまとめて、欄に止まっている間だけ出すものを、この中で開け閉めする。
  Widget findArea(ColumnFrame frame) {
    final look = HubLook.of(context),
        side = frame.gutter + HubRow.overhang(look),
        below = _suggestions(),
        narrowing = nextOpened.contains(_more) ? _narrowing(frame) : null,
        applied = _applied();
    // Tabでは[turn]の順に回る。間のものが出たり消えたりしても、ほかは作り直さない（止まっているところや、開いた一覧を失わない）。
    Widget part(
      String name,
      double turn,
      Widget child, {
      double top = 0,
      bool inset = true,
    }) => FocusTurns.turn(
      key: ValueKey('find-$name'),
      turn,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          inset ? side : 0,
          top,
          inset ? side : 0,
          0,
        ),
        child: child,
      ),
    );
    return FullWidth(
      key: const ValueKey('part-find'),
      child: FocusTurns(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            part('box', 0, _findBox()),
            part(
              'tabs',
              2,
              _tabs(frame),
              top: look.touch ? 10 : 12,
              inset: false,
            ),
            if (applied != null)
              part('applied', 3, applied, top: look.touch ? 4 : 8),
            if (below != null) part('below', 1, _hints(below), top: 14),
            if (narrowing != null) part('narrowing', 4, narrowing, top: 16),
          ],
        ),
      ),
    );
  }

  /// 欄の手がかり。中へ移っている間は、出したままにする。
  Widget _hints(Widget child) {
    final part = nextLine(_hintsPart);
    return Focus(
      focusNode: part,
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (inside) => refresh(() => findingBelow = inside),
      child: CallbackShortcuts(
        bindings: {
          // いちばん上の行からは、見た目のすぐ上の札ではなく、来た欄へ戻る。
          const SingleActivator(LogicalKeyboardKey.arrowUp): () {
            final at = FocusManager.instance.primaryFocus!,
                top = part.traversalDescendants
                    .map((stop) => stop.rect.top)
                    .reduce(math.min);
            if (at.rect.top > top + 8) {
              at.focusInDirection(TraversalDirection.up);
            } else {
              widget.searchFocus?.requestFocus();
            }
          },
        },
        child: TextFieldTapRegion(child: child),
      ),
    );
  }

  /// 検索欄。書くたびに探す（日を選んでいたら、選んだ日から離れて全部から探す）。
  Widget _findBox() {
    final look = HubLook.of(context), filled = queryController.text.isNotEmpty;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (inside) => refresh(() => findingField = inside),
      child: ArrowsLeaveField(
        controller: queryController,
        // 手がかりは札の下にあるが、札へ移ると消えるので、先に手がかりへ移る。
        onDown: () => stopInside(nextLine(_hintsPart)),
        child: FieldName(
          '記録を探す',
          controller: queryController,
          child: TextField(
            key: const Key('search-query'),
            controller: queryController,
            focusNode: widget.searchFocus,
            textInputAction: TextInputAction.search,
            style: look.rowStyle.copyWith(fontSize: look.large, height: 1.4),
            decoration: InputDecoration(
              hintText: '記録を探す',
              hintStyle: look.rowStyle.copyWith(
                fontSize: look.large,
                height: 1.4,
                color: look.sub,
              ),
              contentPadding: EdgeInsets.symmetric(
                vertical: look.touch ? 12 : 11,
              ),
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 14, right: 12),
                child: HubIcon(HubIcons.find, size: 18, color: look.sub),
              ),
              prefixIconConstraints: const BoxConstraints(),
              suffixIcon: !filled
                  ? null
                  : IconButton(
                      key: const Key('search-erase'),
                      tooltip: '書いた語を消す',
                      onPressed: () {
                        queryController.clear();
                        findBy(find.put(words: ''));
                        widget.searchFocus?.requestFocus();
                      },
                      icon: const HubIcon(HubIcons.close, size: 17),
                    ),
            ),
            // 確定しても欄から外れない（続けて直せるように）。
            onEditingComplete: () {},
            onChanged: (text) => findBy(find.put(words: text, day: null)),
          ),
        ),
      ),
    );
  }

  /// 種類の札。よく使うものを並べ、残りと、プロジェクト・期間・タグは「絞り込み」の中に置く。
  Widget _tabs(ColumnFrame frame) {
    final open = nextOpened.contains(_more);
    return chipStrip(
      frame.gutter,
      key: const Key('search-kinds'),
      chips: [
        for (final tab in RecordTab.values)
          if (tab.front)
            ChoiceChip(
              key: Key('search-kind-${tab.name}'),
              label: Text(tab.label),
              selected: find.tab == tab,
              // 選んでいる札をもう一度押したら、「すべて」に戻す。
              onSelected: (_) =>
                  findBy(find.put(tab: find.tab == tab ? RecordTab.all : tab)),
            ),
      ],
      end: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: HubLink(
          '絞り込み',
          key: const Key('search-more'),
          size: HubLook.of(context).small,
          expanded: open,
          onPressed: () => refresh(
            () => open ? nextOpened.remove(_more) : nextOpened.add(_more),
          ),
        ),
      ),
    );
  }

  /// 「絞り込み」で開く欄。プロジェクト・期間・タグと、ふだんは出さない種類。
  Widget _narrowing(ColumnFrame frame) {
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        paired = frame.width >= 400 * scale,
        width = paired ? (frame.width - 12) / 2 : frame.width;
    final fields = [
      DropdownButtonFormField<String>(
        // 条件をほかのところ（付けた条件の札など）で外したら、欄も作り直して合わせる。
        key: ValueKey(('find-project', find.project)),
        style: fieldTextStyle(context),
        initialValue: find.project ?? '',
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'プロジェクト'),
        items: [
          const DropdownMenuItem(value: '', child: Text('すべて')),
          for (final p in repo.orderedProjects)
            DropdownMenuItem(
              value: p.id,
              child: Text(p.title, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) =>
            findBy(find.put(project: v == '' ? null : v, day: null)),
      ),
      DropdownButtonFormField<int>(
        key: ValueKey(('find-period', find.days)),
        style: fieldTextStyle(context),
        initialValue: find.days ?? 0,
        isExpanded: true,
        decoration: const InputDecoration(labelText: '期間'),
        items: [
          for (final MapEntry(:key, :value) in recordPeriods.entries)
            DropdownMenuItem(value: key, child: Text(value)),
        ],
        onChanged: (v) => findBy(find.put(days: v == 0 ? null : v, day: null)),
      ),
    ];
    return KeyedSubtree(
      key: const Key('search-narrowing'),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (i, field) in fields.indexed)
                  SizedBox(
                    key: Key(i == 0 ? 'search-project' : 'search-period'),
                    width: width,
                    child: field,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: look.touch ? 7 : 6,
              runSpacing: look.touch ? 7 : 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final tab in RecordTab.values)
                  if (!tab.front &&
                      (tab != RecordTab.history || c.workSwitching))
                    ChoiceChip(
                      key: Key('search-kind-${tab.name}'),
                      label: Text(tab.label),
                      selected: find.tab == tab,
                      onSelected: (_) => findBy(
                        find.put(tab: find.tab == tab ? RecordTab.all : tab),
                      ),
                    ),
                if (repo.tagChoices.isNotEmpty)
                  ActionChip(
                    key: const Key('search-tag-choose'),
                    label: const Text('#タグを選ぶ'),
                    onPressed: findTag,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 付けている条件。押すと、その条件だけを外す。見えない条件で絞ったままにならないよう、「絞り込み」を閉じていても出す。
  Widget? _applied() {
    final look = HubLook.of(context), project = find.project;
    Widget chip(String key, String label, VoidCallback off) => ActionChip(
      key: Key(key),
      tooltip: '「$label」の絞り込みを外す',
      backgroundColor: look.sel,
      side: BorderSide(color: look.acc),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: look.acc),
            ),
          ),
          const SizedBox(width: 7),
          HubIcon(HubIcons.close, size: 13, color: look.acc),
        ],
      ),
      onPressed: off,
    );
    final chips = [
      if (!find.tab.front)
        chip(
          'search-on-tab',
          find.tab.label,
          () => findBy(find.put(tab: RecordTab.all)),
        ),
      if (project != null)
        chip(
          'search-on-project',
          repo.projects[project]?.title ?? project,
          () => findBy(find.put(project: null)),
        ),
      if (find.days case final days?)
        chip(
          'search-on-days',
          recordPeriods[days] ?? 'この$days日',
          () => findBy(find.put(days: null)),
        ),
      if (find.tag case final tag?)
        chip(
          'search-tag',
          '#${tagLabel(tag)}',
          () => findBy(find.put(tag: null)),
        ),
    ];
    if (chips.isEmpty) return null;
    return Wrap(
      spacing: look.touch ? 7 : 6,
      runSpacing: look.touch ? 0 : 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ...chips,
        if (chips.length > 1)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: HubLink(
              '条件をクリア',
              key: const Key('search-clear'),
              size: look.small,
              onPressed: () =>
                  findBy(RecordQuery(words: find.words, ranked: find.ranked)),
            ),
          ),
      ],
    );
  }

  /// タグの表示名（本体の一覧か読み込んだ記録での書き方。見つからなければ比べる形のまま）。
  String tagLabel(String key) {
    for (final t in repo.tagChoices) {
      if (t.key == key) return t.tag;
    }
    return key;
  }

  /// タグを一覧から選んで絞り込む。
  Future<void> findTag() async {
    final chosen = await chooseTag(
      context,
      choices: repo.tagChoices,
      indexed: repo.tagIndex != null,
    );
    if (chosen != null && mounted) {
      findBy(find.put(tag: chosen, day: null));
    }
  }

  // ---- 欄に止まっている間の手がかり ----

  /// 検索欄に止まっている間、欄の下に出すもの。空なら最近開いたものとタグ、「#」で始まる語を書いている間は、当てはまるタグ。
  Widget? _suggestions() {
    if (!finding) return null;
    final text = queryController.text;
    if (_tagging.firstMatch(text) case final m?) return _tagHints(m);
    if (text.trim().isNotEmpty || find.day != null || find.narrowed) {
      return null;
    }
    final recents = _recentHints(), tags = _tags();
    if (recents == null && tags == null) return null;
    return KeyedSubtree(
      key: const Key('search-hints'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?recents,
          if (recents != null && tags != null) const SizedBox(height: 18),
          ?tags,
        ],
      ),
    );
  }

  /// 書いている途中の「#…」に当てはまるタグ（8個まで）。選ぶと、書いた「#…」を欄から外して、そのタグで絞る。
  Widget? _tagHints(RegExpMatch typed) {
    final part = tagKey(typed[1]!.substring(1)),
        all = repo.tagChoices,
        hits = [
          for (final t in all)
            if (t.key.startsWith(part)) t,
          for (final t in all)
            if (!t.key.startsWith(part) && t.key.contains(part)) t,
        ];
    if (hits.isEmpty) return null;
    return _tagChips(
      hits.take(8).toList(),
      key: const Key('search-tag-hints'),
      onPick: (tag) {
        final rest = queryController.text.substring(0, typed.start).trimRight();
        queryController.text = rest;
        findBy(find.put(words: rest, tag: tag, day: null));
      },
    );
  }

  Widget _tagChips(
    List<({String tag, String key, int count})> tags, {
    required Key key,
    required ValueChanged<String> onPick,
    Widget? end,
  }) {
    final look = HubLook.of(context);
    return FocusBlock(
      child: Wrap(
        key: key,
        spacing: look.touch ? 7 : 6,
        runSpacing: look.touch ? 0 : 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final t in tags)
            ActionChip(
              key: Key('search-tag-${t.key}'),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      '#${t.tag}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${t.count}',
                    style: look.numberStyle.copyWith(color: look.mute),
                  ),
                ],
              ),
              onPressed: () => onPick(t.key),
            ),
          ?end,
        ],
      ),
    );
  }

  /// タグの一覧（最後に使った順）。
  Widget? _tags() {
    final all = repo.tagChoices, look = HubLook.of(context);
    if (all.isEmpty) return null;
    const limit = 12;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HubSection('タグ', size: look.row),
        SizedBox(height: look.touch ? 0 : 6),
        _tagChips(
          all.take(limit).toList(),
          key: const Key('search-tags'),
          onPick: (tag) => findBy(find.put(tag: tag, day: null)),
          end: all.length <= limit
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: HubLink(
                    'すべてのタグ（${all.length}個）',
                    key: const Key('search-tags-all'),
                    size: look.small,
                    onPressed: findTag,
                  ),
                ),
        ),
      ],
    );
  }

  // ---- 最近開いたもの ----

  static const _kinds = {
    'project': 'プロジェクト',
    'person': '人',
    'record': '記録',
    'item': 'やること',
    'day': '日付',
  };

  /// 最近開いたもの。この端末だけの履歴で、開くときは今のVaultで引き直す。
  Widget? _recentHints() {
    final all = c.recents, look = HubLook.of(context);
    if (all.isEmpty) return null;
    const first = 5;
    final open = nextOpened.contains(_recents) || all.length <= first + 1,
        shown = open ? all : all.take(first);
    return FocusBlock(
      key: const Key('search-recents'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HubSection(
            '最近開いたもの',
            size: look.row,
            note: open ? 'この端末だけ' : null,
            trailing: !open
                ? null
                : HubLink(
                    'すべて消す',
                    key: const Key('recents-clear'),
                    size: look.small,
                    semanticLabel: 'すべて消す（この端末の「最近開いたもの」）',
                    onPressed: () => unawaited(_clearRecents()),
                  ),
          ),
          for (final (i, e) in shown.indexed) _recentLine(e, ruled: i > 0),
          if (!open)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                'ほか${all.length - first}件',
                key: const Key('search-recents-all'),
                size: look.small,
                semanticLabel: '最近開いたものの、ほか${all.length - first}件を出す',
                onPressed: () => refresh(() => nextOpened.add(_recents)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _recentLine(RecentEntry e, {required bool ruled}) {
    final look = HubLook.of(context),
        at = _resolve(e),
        note = [
          _kinds[e.kind] ?? '',
          if (at == null) '見つかりません' else ?at.note,
          nextWritten(hubToday(e.at), hubToday()),
        ].join('・');
    return DecoratedBox(
      decoration: BoxDecoration(
        border: ruled ? Border(top: BorderSide(color: look.line)) : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: HubTap(
              key: Key('recent-${e.kind}-${e.id}'),
              radius: 6,
              label: '${e.title}、$note',
              onTap: at?.open,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
                child: EndsRow(
                  labels: [note],
                  ends: [Text(note, style: look.numberStyle)],
                  child: Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: look.rowStyle.copyWith(
                      color: at == null ? look.mute : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: Key('recent-forget-${e.kind}-${e.id}'),
            tooltip: '「${e.title}」を履歴から外す',
            visualDensity: look.touch
                ? VisualDensity.standard
                : VisualDensity.compact,
            onPressed: () => guarded(context, () => c.forgetRecent(e)),
            icon: const HubIcon(HubIcons.close, size: 14),
          ),
        ],
      ),
    );
  }

  /// 今のVaultでの様子。開けないならnull（見つからない）。
  ({String? note, VoidCallback open})? _resolve(RecentEntry e) {
    switch (e.kind) {
      case 'project':
        final project = repo.projects[e.id];
        if (project == null) return null;
        final into = project.mergedInto == null
            ? null
            : repo.projects[project.mergedInto!];
        // 統合されたプロジェクトは統合先を開く（統合先が見つからなければ統合元の画面）。
        return (
          note: project.merged
              ? into == null
                    ? '統合済み'
                    : '統合済み（${into.title}へ）'
              : project.lifecycle != 'active'
              ? project.lifecycleLabel
              : null,
          open: () => widget.onNavigate('project:${into?.id ?? project.id}'),
        );
      case 'person':
        if (repo.people[e.id] == null) return null;
        return (note: null, open: () => widget.onNavigate('person:${e.id}'));
      case 'record':
        final entry = book.entryOf(e.id);
        if (entry == null) {
          return repo.records[e.id] == null
              ? null
              : (note: null, open: () => open(e.id));
        }
        return (note: null, open: () => openRecord(entry.id));
      case 'item':
        if (c.workSwitching) return null;
        final split = RecentEntry.splitItem(e.id);
        final item = split == null
            ? null
            : (repo.itemsOf(split.scope) ?? const <NowItemRef>[])
                  .where((i) => i.key == split.key)
                  .firstOrNull;
        if (item == null) return null;
        return (
          note: item.resolved ? '片付けたこと' : null,
          open: () => openItem(split!.scope, item),
        );
      case 'day':
        return (note: null, open: () => findDay(e.id));
    }
    return null;
  }

  Future<void> _clearRecents() async {
    final ok = await confirmAction(
      'この端末の「最近開いたもの」を消しますか？',
      'Vaultの記録は変わりません。',
      '消す',
    );
    if (ok && mounted) await guarded(context, c.clearRecents);
  }
}
