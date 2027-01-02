import 'package:flutter/material.dart';

import '../../core/confirm_list.dart';
import '../../core/models.dart';
import '../../core/policies.dart';
import '../../core/record_list.dart' show RecordQuery;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../review_view.dart' show policyUseNote;
import 'columns.dart';
import 'confirm_policies.dart';
import 'flow_section.dart';
import 'hub_view.dart';
import 'metric_excerpt_section.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'record_pane.dart';
import 'session.dart';
import 'shelf_page.dart';
import 'today_page.dart';

/// プロジェクトの画面の添えもの（やることの候補・最近のメモ・数字・方針・資料など）。
///
/// 広い画面では、何も選んでいないときの右の欄に、狭い画面では、まん中の列の続きに並べる。
extension HubProjectPane on HubViewState {
  /// はじめに並べる、最近のメモの数。
  static const _memos = 4;

  List<Widget> projectAside(
    HubProject project,
    NextView? view, {
    required bool editable,
  }) => [
    if (view != null) ?_candidates(project, view),
    _recent(project),
    ?metricsPart(project, editable: editable),
    ?_policies(project),
    ?_references(project),
    ?excerptsPart(project),
    ?_backlinks(project),
    if (view != null) ?flowFold(project.id),
  ];

  // ---- 並べ方 ----

  /// 添えものの1つの節。右の欄では、見出しを小さくする。
  Widget asidePart(
    String name,
    String title,
    List<Widget> children, {
    int? count,
    String? note,
    Widget? trailing,
  }) {
    final look = HubLook.of(context);
    return FocusBlock(
      key: ValueKey('part-$name'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          nextInset(
            HubSection(
              title,
              key: Key(name),
              size: wideWindow ? look.row : null,
              count: count,
              trailing: trailing,
            ),
          ),
          if (note != null)
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
                child: PhraseText(note, style: look.noteStyle),
              ),
            ),
          ...children,
        ],
      ),
    );
  }

  /// [items]の先頭[limit]件と、残りを出す「ほかN件」。残りが1件だけなら、畳まずに出す。知らせの中などに並べるときは、[inset]を
  /// falseにして、「ほかN件」の左の余白を付けない。
  List<Widget> cutList<T>(
    String name,
    String title,
    List<T> items,
    Widget Function(T item, int i) line, {
    required int limit,
    bool indent = false,
    bool inset = true,
  }) {
    final opened = nextOpened.contains(name),
        all = opened || items.length <= limit + 1,
        shown = all ? items : items.take(limit).toList(),
        look = HubLook.of(context);
    final more = nextLine('$name-more'), rest = nextLine('$name-rest');
    Widget place(Widget child) => inset ? nextInset(child) : child;
    return [
      for (final (i, item) in shown.indexed)
        if (opened && i == limit)
          Focus(
            focusNode: rest,
            canRequestFocus: false,
            skipTraversal: true,
            child: line(item, i),
          )
        else
          line(item, i),
      if (!all)
        place(
          Padding(
            padding: EdgeInsets.only(
              top: 4,
              left: indent ? HubRow.textInset(look) - HubRow.overhang(look) : 0,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                'ほか${items.length - limit}件',
                key: Key('$name-more'),
                focusNode: more,
                size: look.small,
                semanticLabel: '$titleの、ほか${items.length - limit}件を出す',
                onPressed: () {
                  // キーボードで押したら、押した文字は消えるので、出てきた先頭の操作へ移る。
                  final held = more.hasFocus;
                  refresh(() => nextOpened.add(name));
                  if (held) focusNext('$name-rest');
                },
              ),
            ),
          ),
        ),
    ];
  }

  /// 押すと開く、短い文の1つ。[note]は、文の下に小さく添える。
  Widget asideLine({
    required Key key,
    required String label,
    required VoidCallback? onTap,
    required String text,
    required TextStyle style,
    String note = '',
  }) {
    final look = HubLook.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HubRow.overhang(look) - 6),
      child: HubTap(
        key: key,
        radius: 6,
        label: note.isEmpty ? label : '$label、$note',
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
                if (note.isNotEmpty) Text(note, style: look.numberStyle),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---- それぞれの節 ----

  /// AIがこのプロジェクトのメモから拾った、やることの候補。
  Widget? _candidates(HubProject project, NextView view) {
    final rows = view.list.candidates;
    if (rows.isEmpty) return null;
    final below = NextView(
      list: view.list,
      shape: view.wide ? HubRowShape.below : view.shape,
      added: view.added,
      wide: view.wide,
      gutter: view.gutter,
    );
    return asidePart(
      'project-candidates',
      'やることの候補',
      count: rows.length,
      note: 'AIがメモから拾いました。丸を押すと、自分のやることになります。',
      limitedRows(
        'project-candidates',
        'やることの候補',
        rows,
        limit: 3,
        line: (row, i) => Padding(
          padding: EdgeInsets.only(bottom: view.wide ? 6 : 0),
          child: nextRow(
            row,
            below,
            above: i == 0 ? null : rows[i - 1],
            project: false,
          ),
        ),
      ),
    );
  }

  /// このプロジェクトのメモか。まだ届いていないメモは、書いたときに選んだプロジェクトで見分ける。
  bool _memoOf(RecentMemo m, HubProject project) {
    // 足した行動は、一覧の行として出ているので、メモとしては出さない。
    if (m.root.kind == 'action') return false;
    if (!m.root.pending) {
      return repo.projectRelation(m.root, project.id) != null;
    }
    final id = m.root.metadata['project'];
    return id is String && repo.resolveProject(id) == project.id;
  }

  Widget _recent(HubProject project) {
    final memos = repo.recentMemos
            .where((m) => _memoOf(m, project))
            .take(_memos)
            .toList(),
        drafts = project.drafts
            .where((d) => repo.draftRequestIdFor(d.id) == null)
            .length;
    return asidePart(
      'project-memos',
      '最近のメモ',
      [
        if (memos.isEmpty) paneSay('このプロジェクトのメモは、まだありません。'),
        for (final m in memos) recentMemoLine(m),
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                '＋ メモを書く',
                key: const Key('project-write'),
                semanticLabel: 'このプロジェクトのメモを書く',
                onPressed: widget.shell.write == null || c.composing
                    ? null
                    : () => widget.shell.write!(project.id),
              ),
            ),
          ),
        ),
        // コミットの履歴から作った下書きは、「確認」でまとめて決める。
        if (drafts > 0)
          HubLine(
            ConfirmGroup.draft.title,
            key: const Key('project-drafts'),
            note: '$drafts件',
            onPressed: () => widget.shell.open(
              'review',
              const HubPlace(group: ConfirmGroup.draft, direct: true),
            ),
          ),
      ],
      trailing: memos.isEmpty
          ? null
          : HubLink(
              'すべて見る',
              key: const Key('project-memos-all'),
              size: HubLook.of(context).small,
              semanticLabel: 'このプロジェクトの記録をすべて見る',
              onPressed: () => showProjectRecords(project),
            ),
    );
  }

  /// このプロジェクトに絞って、記録を探す画面を開く。
  void showProjectRecords(HubProject project) => widget.shell.open(
    'recent',
    HubPlace(find: RecordQuery(project: project.id), direct: true),
  );

  /// このプロジェクトだけに使っている方針。一覧を読めないときは、方針がないのと見分けられるように、そう示す。
  Widget? _policies(HubProject project) {
    final policies = repo.activePolicies, look = HubLook.of(context);
    const name = 'project-policies';
    if (policies == null) {
      return asidePart(name, 'いま有効な方針', [
        nextInset(
          Text(
            repo.activePoliciesProblem ?? ActivePolicies.unreadPoliciesMessage,
            style: look.noteStyle,
          ),
        ),
      ]);
    }
    final own = policies.of(project.id), shared = policies.global.length;
    if (own.isEmpty) return null;
    return asidePart(
      name,
      'いま有効な方針',
      count: own.length,
      note:
          'このプロジェクトだけの方針です。$policyUseNote${shared == 0 ? '' : 'すべてのメモに使う方針（$shared件）も、合わせて添えます。'}',
      trailing: HubLink(
        'すべて見る',
        key: const Key('project-policies-all'),
        size: look.small,
        semanticLabel: '方針をすべて見る',
        onPressed: () => widget.onNavigate('candidates'),
      ),
      cutList(
        name,
        'いま有効な方針',
        own,
        limit: 3,
        (policy, i) => nextInset(activePolicyRow(policy, first: i == 0)),
      ),
    );
  }

  /// 資料の新しいもの。押すと、もとのメモを開く。
  Widget? _references(HubProject project) {
    final all = repo.referencesFor(project.id);
    if (all.isEmpty) return null;
    final look = HubLook.of(context), today = hubToday();
    return asidePart(
      'project-references',
      '資料',
      count: all.length,
      trailing: HubLink(
        'すべて見る',
        key: const Key('project-references-all'),
        size: look.small,
        semanticLabel: '資料をすべて見る',
        onPressed: () => showShelf(project),
      ),
      [
        for (final e in all.take(3))
          asideLine(
            key: Key('project-reference-${e.inputId}'),
            label: '資料: ${e.label}',
            text: e.label,
            style: look.bodyStyle,
            note: [
              if (e.file case final file?) file.name,
              if (e.urls.isNotEmpty) ?Uri.tryParse(e.urls.first)?.host,
              if (e.occurredAt case final at?) nextWritten(hubToday(at), today),
            ].join('・'),
            onTap: () => openReference(e.inputId),
          ),
      ],
    );
  }

  /// メモに[[プロジェクト名]]と書いてつないだメモ（統合したプロジェクトの分は、統合先に集まる）。
  Widget? _backlinks(HubProject project) {
    final sources = repo.projectBacklinks(project.id);
    if (repo.recordLinks == null || sources.isEmpty) return null;
    final look = HubLook.of(context), today = hubToday();
    return asidePart(
      'backlinks-project',
      '[[ ]]で指しているメモ',
      count: sources.length,
      note: [
        '自分でメモに書いたつながりです。',
        if (repo.recordLinks!.truncated) '本体の一覧が上限で切れているため、一部だけを並べています。',
      ].join(),
      cutList('backlinks-project', '[[ ]]で指しているメモ', sources, limit: 3, (
        source,
        i,
      ) {
        final shown = repo.correctionChainOf(source.id)?.last ?? source,
            at = source.at ?? source.receivedAt;
        return asideLine(
          key: Key('backlink-project-${source.sourceId}'),
          label: 'メモ: ${shown.title}',
          text: shown.title,
          style: look.ownStyle(look.row),
          note: at == null ? '' : nextWritten(hubToday(at), today),
          onTap: () => openMemo(source),
        );
      }),
    );
  }
}
