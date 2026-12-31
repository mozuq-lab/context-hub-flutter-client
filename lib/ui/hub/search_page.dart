import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../core/tags.dart';
import '../../storage/basket_store.dart';
import '../labels.dart';
import '../look/look.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';
import 'recent_page.dart';
import 'unassigned_section.dart';

/// 一致箇所の前後を抜き出す。最初に見つかった語の少し前から始める。
/// 本文は検索と同じくNFKCで正規化してから探す（全角・半角の違いでも一致箇所を示す）。
String searchSnippet(String body, List<String> words) {
  final text = unicode.nfkc(body).replaceAll(RegExp(r'\s+'), ' ').trim();
  var start = 0;
  for (final w in words) {
    final m = RegExp(RegExp.escape(w), caseSensitive: false).firstMatch(text);
    if (m != null) {
      start = m.start > 40 ? m.start - 40 : 0;
      break;
    }
  }
  if (start > text.length) start = text.length;
  var end = start + 160 < text.length ? start + 160 : text.length;
  // サロゲートペアの途中で切らない。
  bool low(int i) =>
      i > 0 && i < text.length && (text.codeUnitAt(i) & 0xFC00) == 0xDC00;
  if (low(start)) start--;
  if (low(end)) end--;
  return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
}

/// 抜粋の中の検索語を強調する。大文字・小文字は区別しない。
List<TextSpan> highlightSpans(String text, List<String> words, Color color) {
  // 長い語を先に試し、「a|ab」のように一部だけ強調しない。
  final pattern =
      (words.where((w) => w.isNotEmpty).toList()
            ..sort((a, b) => b.length.compareTo(a.length)))
          .map(RegExp.escape)
          .join('|');
  if (pattern.isEmpty) return [TextSpan(text: text)];
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in RegExp(pattern, caseSensitive: false).allMatches(text)) {
    if (m.start > last) {
      spans.add(TextSpan(text: text.substring(last, m.start)));
    }
    spans.add(
      TextSpan(
        text: m.group(0),
        style: TextStyle(fontWeight: FontWeight.bold, backgroundColor: color),
      ),
    );
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return spans;
}

/// 検索と文脈かご。
extension HubSearch on HubViewState {
  /// 検索条件を変えたら、表示件数を最初のページに戻す。
  void updateSearch(void Function() change) => refresh(() {
    change();
    shown = HubViewState.pageSize;
  });

  SearchFilter get searchFilter {
    final now = DateTime.now();
    return SearchFilter(
      project: searchProject,
      kinds: {...selectedKinds},
      since: searchDays == null
          ? null
          : now.subtract(Duration(days: searchDays!)),
      sort: searchSort,
      tag: searchTag,
    );
  }

  /// 記録の画面で押されたタグを受け取り、ほかの条件と検索語を外してそのタグで絞り込む。
  void _takeTagSearch() {
    final tag = c.tagSearch;
    if (tag == null) return;
    c.tagSearch = null;
    searchTag = tag;
    searchProject = null;
    selectedKinds.clear();
    searchDays = null;
    query = '';
    queryController.clear();
    shown = HubViewState.pageSize;
  }

  /// タグの表示名（本体の一覧か読み込んだ記録での書き方。見つからなければ比べる形のまま）。
  String tagLabel(String key) {
    for (final t in repo.tagChoices) {
      if (t.key == key) return t.tag;
    }
    return key;
  }

  /// タグを選んで絞り込む。本体の一覧（すべての記録の件数）と、読み込んだ記録のタグから選ぶ。
  Future<void> chooseTag() async {
    final choices = repo.tagChoices;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialog) =>
          _TagChooser(choices: choices, indexed: repo.tagIndex != null),
    );
    if (chosen != null && mounted) updateSearch(() => searchTag = chosen);
  }

  /// 検索欄が空のとき、検索画面に並べるタグ（最後に使った順に[limit]個まで）。
  List<Widget> tagsForSearch({int limit = 12}) {
    final choices = repo.tagChoices;
    if (choices.isEmpty) return const [];
    return [
      Text('タグ', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Wrap(
        key: const Key('search-tags'),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in choices.take(limit))
            ActionChip(
              key: Key('search-tag-${t.key}'),
              label: Text('#${t.tag}（${t.count}）'),
              onPressed: () => updateSearch(() => searchTag = t.key),
            ),
          if (choices.length > limit)
            TextButton(
              key: const Key('search-tags-all'),
              onPressed: chooseTag,
              child: Text('すべてのタグ（${choices.length}個）'),
            ),
        ],
      ),
      const SizedBox(height: 20),
    ];
  }

  /// 文脈かご。選んだ記録を並べ、出典・方針付きの1つの文章としてコピーする。
  List<Widget> basketView() {
    final ids = c.basket.ids, missing = c.missingInBasket.toSet();
    final out = <Widget>[
      title(
        '文脈かご',
        '別のAIに渡す記録を集めます。コピーすると、出典と注意書き付きの1つの文章になります。中身はこの端末だけに残ります。',
      ),
    ];
    if (ids.isEmpty) {
      out.add(
        const Text(
          'かごは空です。記録の一覧や詳細で ⊕ を押すと、ここに入ります。',
          key: Key('basket-empty'),
        ),
      );
      return out;
    }
    out.add(
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const Key('copy-bundle'),
            onPressed: c.loading || missing.isNotEmpty
                ? null
                : () async {
                    try {
                      final result = await c.bundleContext();
                      await Clipboard.setData(ClipboardData(text: result.text));
                      told.say(
                        result.omitted.isEmpty
                            ? '${result.included.length}件をまとめてコピーしました'
                            : '${result.included.length}件をコピーしました。上限に収まらない${result.omitted.length}件は省き、末尾にIDを示しています',
                      );
                    } catch (e) {
                      tellFailure(e);
                    }
                  },
            icon: const Icon(Icons.copy, size: 18),
            label: Text('${ids.length}件をまとめてコピー'),
          ),
          SegmentedButton<int>(
            key: const Key('basket-limit'),
            segments: [
              for (final limit in Basket.limits)
                ButtonSegment(value: limit, label: Text('$limit字')),
            ],
            selected: {c.basket.maxChars},
            onSelectionChanged: (v) =>
                guarded(context, () => c.setBasketLimit(v.first)),
          ),
          TextButton(
            key: const Key('basket-clear'),
            onPressed: () async {
              final yes = await showDialog<bool>(
                context: context,
                builder: (dialog) => HubAlertDialog(
                  title: const Text('かごを空にしますか'),
                  onClose: () => Navigator.pop(dialog, false),
                  content: DialogScroll(
                    child: Text('${ids.length}件をかごから外します。記録そのものは消えません。'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('やめる'),
                    ),
                    FilledButton(
                      key: const Key('basket-clear-confirm'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('空にする'),
                    ),
                  ],
                ),
              );
              if (yes == true && mounted) {
                await guarded(context, c.clearBasket);
              }
            },
            child: const Text('かごを空にする'),
          ),
        ],
      ),
    );
    out.add(const SizedBox(height: 8));
    out.add(
      Text(
        '上限（${c.basket.maxChars}字）に収まらない記録は、本文の途中で切らずに丸ごと省きます。方針は必ず含めます。',
        style: noteStyle(context),
      ),
    );
    if (missing.isNotEmpty) {
      out.add(
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: NoticeBox(
            'このVaultで見つからない記録があります。同期を待つか、かごから外してからコピーしてください。',
            error: true,
          ),
        ),
      );
    }
    out.add(const SizedBox(height: 16));
    final rows = <Widget>[];
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i], record = repo.records[id];
      rows.add(
        ListTile(
          key: Key('basket-item-$i'),
          contentPadding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
          leading: Text(
            '${i + 1}',
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          title: Text(
            record == null || missing.contains(id) ? '見つからない記録' : record.title,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: record == null || missing.contains(id)
              ? const Text('同期で消えたか、まだ届いていません。')
              : Text(
                  '${searchKindLabels[HubRepository.searchKindOf(record)] ?? record.kind} · ${originLabel(record.origin)} · ${recordWhen(record)}'
                  '${(repo.correctionChainOf(id)?.length ?? 1) > 1 ? '\n編集済み（最新の文を渡します）' : ''}',
                  style: noteStyle(context),
                ),
          onTap: record == null || missing.contains(id) ? null : () => open(id),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('basket-up-$i'),
                tooltip: '上へ',
                onPressed: i == 0
                    ? null
                    : () => guarded(context, () => c.moveInBasket(i, i - 1)),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                key: Key('basket-down-$i'),
                tooltip: '下へ',
                onPressed: i == ids.length - 1
                    ? null
                    : () => guarded(context, () => c.moveInBasket(i, i + 1)),
                icon: const Icon(Icons.arrow_downward),
              ),
              IconButton(
                key: Key('basket-remove-$i'),
                tooltip: 'かごから外す',
                onPressed: () => guarded(context, () => c.removeFromBasket(id)),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isNotEmpty) out.add(groupCard(rows));
    return out;
  }

  /// 検索画面。検索語と、プロジェクト・種類・期間・並び順の絞り込み。
  List<Widget> searchView() {
    _takeTagSearch();
    // 同期で消えたプロジェクトが選ばれたままにならないようにする。
    if (searchProject != null && !repo.projects.containsKey(searchProject)) {
      searchProject = null;
    }
    final words = HubRepository.searchTokens(query);
    final filter = searchFilter;
    final unassignedShelf =
        repo.referenceIndex != null &&
        (repo.unassignedReferences.isNotEmpty ||
            repo.unassignedRemovedReferences.isNotEmpty);
    final out = <Widget>[
      title('検索', 'タイトルと本文から探します。語は空白で区切ります。絞り込みだけでも一覧できます。'),
      if (unassignedShelf)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('unassigned-shelf'),
              style: compactOutlinedStyle(context),
              onPressed: showUnassignedShelf,
              icon: const Icon(Icons.bookmarks_outlined, size: 18),
              label: Text('プロジェクト未定の資料（${repo.unassignedReferences.length}件）'),
            ),
          ),
        ),
      TextField(
        key: const Key('search-query'),
        controller: queryController,
        focusNode: widget.searchFocus,
        decoration: const InputDecoration(
          hintText: '思い出したいことを入力',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (v) => updateSearch(() => query = v),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 260,
            child: DropdownButtonFormField<String>(
              key: const Key('search-project'),
              style: fieldTextStyle(context),
              initialValue: searchProject ?? '',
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
                  updateSearch(() => searchProject = v == '' ? null : v),
            ),
          ),
          SizedBox(
            width: 180,
            child: DropdownButtonFormField<int>(
              key: const Key('search-period'),
              style: fieldTextStyle(context),
              initialValue: searchDays ?? 0,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '期間'),
              items: const [
                DropdownMenuItem(value: 0, child: Text('すべて')),
                DropdownMenuItem(value: 7, child: Text('この7日間')),
                DropdownMenuItem(value: 30, child: Text('この30日')),
                DropdownMenuItem(value: 90, child: Text('この90日')),
                DropdownMenuItem(value: 365, child: Text('この1年')),
              ],
              onChanged: (v) =>
                  updateSearch(() => searchDays = v == 0 ? null : v),
            ),
          ),
          SegmentedButton<String>(
            key: const Key('search-sort'),
            segments: const [
              ButtonSegment(value: 'relevance', label: Text('一致の多い順')),
              ButtonSegment(value: 'newest', label: Text('新しい順')),
            ],
            selected: {words.isEmpty ? 'newest' : searchSort},
            onSelectionChanged: words.isEmpty
                ? null
                : (v) => updateSearch(() => searchSort = v.first),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final kind in searchKinds)
            FilterChip(
              key: Key('search-kind-$kind'),
              // 複数を選べる札は、色だけに頼らず印でも選んだことを示す。
              showCheckmark: true,
              label: Text(searchKindLabels[kind]!),
              selected: selectedKinds.contains(kind),
              onSelected: (on) => updateSearch(
                () => on ? selectedKinds.add(kind) : selectedKinds.remove(kind),
              ),
            ),
          if (searchTag != null)
            InputChip(
              key: const Key('search-tag'),
              avatar: const Icon(Icons.tag, size: 18),
              label: Text('#${tagLabel(searchTag!)}'),
              tooltip: 'タグを選び直す',
              deleteButtonTooltipMessage: 'タグの絞り込みを外す',
              onPressed: chooseTag,
              onDeleted: () => updateSearch(() => searchTag = null),
            )
          else if (repo.tagChoices.isNotEmpty)
            ActionChip(
              key: const Key('search-tag-choose'),
              avatar: const Icon(Icons.tag, size: 18),
              label: const Text('タグで絞り込む'),
              onPressed: chooseTag,
            ),
          if (filter.active)
            TextButton(
              key: const Key('search-clear'),
              onPressed: () => updateSearch(() {
                searchProject = null;
                selectedKinds.clear();
                searchDays = null;
                searchTag = null;
              }),
              child: const Text('条件をクリア'),
            ),
        ],
      ),
      const SizedBox(height: 20),
    ];
    if (words.isEmpty && !filter.active) {
      out.addAll(recentsForSearch());
      out.addAll(tagsForSearch());
      out.add(const Text('語を入力するか、条件で絞り込んでください。'));
      return out;
    }
    // 画面の再構築（入力・続きの読み込み・保存中の通知）ごとに全件を検索し直さない。
    final key = (
      repo,
      query,
      searchProject,
      (selectedKinds.toList()..sort()).join(','),
      searchDays,
      searchSort,
      searchTag,
    );
    if (searchCacheKey != key) {
      searchCacheKey = key;
      searchCache = repo.search(query, filter);
      doneCache = repo.searchDone(query, filter);
    }
    final results = searchCache, done = doneCache;
    out.add(
      Text(
        done.isEmpty
            ? '${results.length}件'
            : '${results.length + done.length}件（片付けたこと ${done.length}件を含む）',
        key: const Key('search-count'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
    out.add(const SizedBox(height: 10));
    if (done.isNotEmpty) out.addAll(_doneResults(done, words));
    if (results.isNotEmpty) {
      out.add(
        recordList(
          results.take(shown),
          keyOf: (_) => const Key('search-result'),
          words: words,
          badgeOf: (r) =>
              searchProject != null &&
                  repo.projectRelation(r, searchProject!) == 'estimated'
              ? 'AIの推測で関連'
              : null,
        ),
      );
    }
    out.add(moreButton(results.length));
    return out;
  }

  /// 検索に当たった片付けた項目。種類を「片付けた項目」だけにしているときはすべて（ページごと）、
  /// ほかの記録と一緒に探しているときは先頭の数件と「片付けた項目だけを見る」を示す。
  List<Widget> _doneResults(List<DoneItem> done, List<String> words) {
    const preview = 5;
    final only = selectedKinds.length == 1 && selectedKinds.contains('done');
    final rows = only ? done.take(shown) : done.take(preview);
    final mark = HubLook.of(context).hit;
    return [
      sectionHeading(
        '片付けたこと（${done.length}件）',
        note: '完了にした次の一手と、決まった問いです。片付けた日で並べ、押すと項目の詳細を開きます。',
      ),
      groupCard([
        for (final (i, d) in rows.indexed)
          ListTile(
            key: Key('search-done-$i'),
            leading: const Icon(Icons.check_circle_outline),
            title: Text.rich(
              TextSpan(
                children: highlightSpans(clip(d.text, 200), words, mark),
              ),
            ),
            subtitle: Text(
              '${displayTime(d.at)} · ${d.how} · ${d.place}'
              '${d.decision == null ? '' : '\n${decisionLabel(d.decision!.chosen, d.decision!.reason, d.decision!.others)}'}',
              style: noteStyle(context),
            ),
            // 項目一覧から外れた項目（完了の後でメモを訂正したなど）は、詳細を開けない。
            onTap: d.item == null
                ? null
                : () => openItemDetail(d.scope, d.item!),
          ),
      ]),
      if (only)
        moreButton(done.length)
      else if (done.length > preview)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('search-done-only'),
            onPressed: () => updateSearch(() {
              selectedKinds
                ..clear()
                ..add('done');
            }),
            child: Text('片付けたことだけを見る（${done.length}件）'),
          ),
        ),
      const SizedBox(height: 16),
    ];
  }
}

/// タグを選ぶダイアログ。名前の一部で絞り込める。
class _TagChooser extends StatefulWidget {
  const _TagChooser({required this.choices, required this.indexed});
  final List<({String tag, String key, int count})> choices;

  /// 本体の一覧（すべての記録の件数）を読めたか。読めなければ、読み込んだ記録で数えた件数だと示す。
  final bool indexed;
  @override
  State<_TagChooser> createState() => _TagChooserState();
}

class _TagChooserState extends State<_TagChooser> {
  String filter = '';
  @override
  Widget build(BuildContext context) {
    final words = tagKey(filter.trim().replaceFirst(RegExp(r'^[#＃]'), ''));
    final shown = widget.choices
        .where((t) => words.isEmpty || t.key.contains(words))
        .toList();
    return HubAlertDialog(
      key: const Key('tag-chooser'),
      title: const Text('タグで絞り込む'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 420,
        // 絞り込んで数が変わっても、面の大きさと欄の場所を変えない。題も本文と一緒に送る低い画面では、中身の高さのままにする
        // （中に別の送る面があると、指を置いたところで、送れるものが変わる）。
        child: LayoutBuilder(
          builder: (context, box) => SizedBox(
            height: box.hasBoundedHeight ? 420 : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('tag-chooser-filter'),
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'タグの名前で絞り込む',
                    prefixIcon: Icon(Icons.tag),
                  ),
                  onChanged: (v) => setState(() => filter = v),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: DialogScroll(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 書き始めたら、当てはまるタグを、欄のすぐ下に出す。
                        if (words.isEmpty) ...[
                          Text(
                            widget.indexed
                                ? 'メモ・AIの作業の記録の本文に書いた #タグ です。件数はすべての記録の数で、絞り込みはこの端末に読み込んだ記録から探します。'
                                : 'この端末に読み込んだメモ・AIの作業の記録の本文に書いた #タグ です（件数も読み込んだ記録の数）。',
                            style: noteStyle(context),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (shown.isEmpty) const Text('当てはまるタグはありません。'),
                        for (final t in shown)
                          ListTile(
                            key: Key('tag-choice-${t.key}'),
                            dense: true,
                            title: Text('#${t.tag}'),
                            trailing: Text('${t.count}件'),
                            onTap: () => Navigator.pop(context, t.key),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
