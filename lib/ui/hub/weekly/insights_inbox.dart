part of '../weekly_page.dart';

/// 週次レビューの「今週の気づき」「候補」「プロジェクト未定」の段。
extension HubWeeklyInbox on HubViewState {
  /// 「今週の気づき」の段: AIが今週のメモを読み直した気づき（未検証）。
  List<Widget> weeklyInsightsStep(WeeklyFrame f) {
    final body = <Widget>[];
    body
      ..add(
        const Text(
          'AIが今週のメモをまとめて読み直した気づきです。AIの推測なので、もとのメモを開いて確かめ、気になったことは「やることにする」か「答える」で残してください。',
          style: TextStyle(fontSize: 12),
        ),
      )
      ..add(const SizedBox(height: 12))
      ..addAll(insightList());
    return body;
  }

  /// 「候補」の段: プロジェクト案・方針の候補と、作業記録の下書き。
  List<Widget> weeklyInboxStep(WeeklyFrame f) {
    final body = <Widget>[];
    final rows = c.review?.pendingRows ?? const [],
        drafts = [
          for (final p in repo.orderedProjects)
            if (!p.merged && p.drafts.isNotEmpty) p,
        ];
    body.add(
      const Text(
        'AIが見つけたプロジェクトの案・方針の候補と、コミットの履歴から作った下書きです。開いて内容と元のメモを確かめ、1件ずつ決めてください。種類ごとにまとめて決めるなら「確認」が使えます。',
        style: TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    final mixed = _weeklyMixed();
    if (rows.isEmpty && drafts.isEmpty && mixed.isEmpty) {
      body.add(const Text('決めるものは、ありません。', key: Key('weekly-inbox-empty')));
    }
    if (rows.isNotEmpty) {
      body.add(
        weeklyCard([
          for (final i in rows)
            ListTile(
              key: Key('weekly-review-${i.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(i.title),
              subtitle: Text('${i.label} · ${reviewState(i)}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ReviewDetail(
                    controller: c,
                    id: i.id,
                    identity: c.location!.identity,
                  ),
                ),
              ),
            ),
        ], gap: 0),
      );
    }
    if (drafts.isNotEmpty) {
      body.add(const SizedBox(height: 12));
      body.add(
        weeklyCard([
          for (final p in drafts)
            ListTile(
              key: Key('weekly-drafts-${p.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${p.title}: コミット履歴の下書き ${p.drafts.length}件'),
              subtitle: const Text('プロジェクトの画面で、メモとして保存するか、送らないかを決めます'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => widget.onNavigate('project:${p.id}'),
            ),
        ], gap: 0),
      );
    }
    return body..addAll(mixed);
  }

  /// 複数の話が混ざっているかもしれないメモ（本体が選ぶ。2つ以上のプロジェクトに結び付いたもの）。
  List<Widget> _weeklyMixed() {
    final mixed = repo.mixedMemos;
    if (mixed.memos.isEmpty) return const [];
    final busy = c.saving || c.loading;
    return [
      sectionHeading(
        '複数の話が混ざっているかもしれないメモ（${mixed.total}件）',
        key: const Key('weekly-mixed'),
        note: '2つ以上のプロジェクトに結び付いたメモです。分けると、AIが話ごとに読み取ります。',
      ),
      weeklyCard([
        for (final m in mixed.memos.take(_mixedShown))
          ListTile(
            key: Key('weekly-mixed-${m.inputId}'),
            contentPadding: EdgeInsets.zero,
            title: Text(m.text, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.projects.map(repo.dayPlaceTitle).join('・')),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      key: Key('weekly-mixed-split-${m.inputId}'),
                      onPressed:
                          busy || repo.splittableMemo(_mixedRecord(m)) == null
                          ? null
                          : () => splitMemo(context, c, _mixedRecord(m)),
                      child: const Text('分ける'),
                    ),
                    TextButton(
                      key: Key('weekly-mixed-keep-${m.inputId}'),
                      onPressed: busy
                          ? null
                          : () => keepMixedMemo(context, c, m.inputId),
                      child: const Text('このままでいい'),
                    ),
                  ],
                ),
              ],
            ),
            onTap: () => open(_mixedRecord(m)),
          ),
      ], gap: 0),
      if (mixed.total > _mixedShown)
        fieldNote(context, '新しい$_mixedShown件を並べています。答えると次のメモが出ます。'),
    ];
  }

  static const _mixedShown = 5;
  String _mixedRecord(MixedMemo m) => repo.inputRecord(m.inputId)!.id;

  /// 「プロジェクト未定」の段: どのプロジェクトにも結び付いていない行動と、メモから出たタスク・提案。
  List<Widget> weeklyUnassignedStep(WeeklyFrame f) {
    final body = <Widget>[];
    body.add(
      const Text(
        'どのプロジェクトにも入っていない次の一手と、メモからAIが拾った候補です。「やることにする」・完了・「もうやらない」を選んでください。',
        style: TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    if (repo.unassignedMemos.isNotEmpty || repo.unassignedActionCount > 0) {
      body.addAll(unassignedGroup());
    } else {
      body.add(
        const Text('プロジェクト未定のものは、ありません。', key: Key('weekly-unassigned-empty')),
      );
    }
    return body;
  }
}
