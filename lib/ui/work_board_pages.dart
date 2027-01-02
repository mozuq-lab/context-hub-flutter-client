part of 'work_board.dart';

/// 通常の画面は共通のナビゲーションとスクロールを使う。
/// 各行の操作・反映待ちの扱いは、所属を固定して開いたときと共通。
extension _BoardPages on _BoardState {
  String owner(String? id) =>
      id == null ? '未所属' : c.repository?.projects[id]?.title ?? id;

  Widget pageBody(String page) {
    if (c.work.view.screen == null) return Text(c.workStatus);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page == 'home') ...[
          todayBody(),
          OutlinedButton.icon(
            key: const Key('work-choose-today'),
            onPressed: c.work.view.updating ? null : () => c.openPage('next'),
            icon: const Icon(Icons.add),
            label: const Text('今日に追加する項目を選ぶ'),
          ),
        ] else if (page == 'next') ...[
          if (!c.work.view.updating)
            const Text('項目を開いて「今日やる」や「今日検討する」を選ぶと、今日の一覧に加わります。'),
          ...personalSections(allProjects: true),
          const Divider(),
          ...remainingRecords(),
        ] else
          ...proposals(allProjects: true),
      ],
    );
  }

  // 本人の一覧だけが先に届いた所属や統合元には、通常の詳細への入口がない。
  Iterable<Widget> remainingRecords() sync* {
    for (final id in <String?>[null, ...projectIds]) {
      final p = c.repository?.projects[id];
      if (p != null && !p.merged) continue;
      final name = id == null
          ? '未所属'
          : p == null
          ? '$id（定義未着）'
          : '${p.title}（統合済み）';
      yield ExpansionTile(
        key: storage('records', scope: id),
        title: Text('$nameの決定・履歴と資料'),
        children: [
          WorkDecisions(controller: c, projectId: id),
          WorkHistory(controller: c, projectId: id),
          recordsLink(id),
        ],
      );
    }
  }

  Widget recordsLink(String? id) {
    final gen = screen['generation'] as String;
    return ListTile(
      title: const Text('資料・関連メモ'),
      leading: const Icon(Icons.library_books_outlined),
      enabled: c.repository != null && !c.work.view.updating,
      onTap: () =>
          showWorkRecords(context, c, id, (cmd) => c.sendWork(cmd, gen)),
    );
  }

  List<Widget> personalSections({required bool allProjects}) {
    final index = WorkHistoryIndex(screen);
    final review = (summary['review']['items'] as List).toSet();
    final held = index.held.where(
      (r) => allProjects || r['project_id'] == project,
    );
    return [
      for (final (name, kind, add) in [
        ('やること', 'task', '＋追加'),
        ('検討中', 'question', '＋問い'),
      ])
        section(
          name,
          allProjects
              ? index.open.where((r) => r['kind'] == kind).toList()
              : index.openItems(project, kind),
          item,
          add: add,
          action: c.work.view.can('create')
              ? () =>
                    addWorkItem(context, c, allProjects ? null : project, kind)
              : null,
        ),
      for (final (name, due) in [('見直す', true), ('保留中', false)])
        if (held.any((r) => review.contains(r['item_id']) == due))
          section(
            name,
            held.where((r) => review.contains(r['item_id']) == due).toList(),
            item,
            folded: !due,
          ),
    ];
  }

  List<Widget> proposals({required bool allProjects}) {
    bool belongs(WorkRow r) => allProjects || r['project_id'] == project;
    final pastIds = Set<String>.from(view['past_candidate_ids'] ?? const []);
    final candidates = rows('candidates').where(belongs);
    bool prior(WorkRow row) => pastIds.contains(row['candidate_id']);
    final past = candidates.where(prior).toList();
    final watching = rows('tracked').where(belongs).toList();
    final replies = rows('replies').where((r) => belongs(r['candidate']));
    final changes = rows('changes').where(belongs).toList();
    return [
      section(
        'AIからの提案',
        candidates.where((row) => !prior(row)).toList(),
        proposal,
        folded: !allProjects,
      ),
      if (watching.isNotEmpty)
        section('以前から追っている項目', watching, tracked, folded: true),
      if (past.isNotEmpty) pastReadings(past),
      if (changes.isNotEmpty)
        section('読み取りの変更', changes, proposal, folded: true),
      for (final (name, states) in [
        ('見送った候補', {'dismissed'}),
        ('採用・関連付けた候補', {'accepted', 'linked'}),
      ])
        if (replies.any((r) => states.contains(r['state'])))
          section(
            name,
            replies.where((r) => states.contains(r['state'])).toList(),
            proposal,
            folded: true,
          ),
    ];
  }
}
