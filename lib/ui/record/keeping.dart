part of '../record_view.dart';

/// 記録の中身の、付いている値（プロジェクト・また読む日・資料）と、抜き書き。
extension _RecordKeeping on _RecordDetailState {
  Widget? _values() {
    final values = [..._places(), ?_revisitValue(), ?_referenceValue()];
    return values.isEmpty
        ? null
        : inset(HubFacts(key: const Key('record-values'), values));
  }

  /// プロジェクト。自分で選んだものがなければ、AIが結び付けたもの。
  List<HubFact> _places() {
    final open = widget.onProject, places = repo.placesOf(root);
    HubFact fact(String value, {String? id, String? note, bool first = true}) =>
        (
          key: Key('record-project-${id ?? 'none'}'),
          label: first ? 'プロジェクト' : '',
          value: value,
          note: note,
          late: false,
          onTap: id == null || open == null ? null : () => open(id),
        );
    return [
      for (final (i, id) in places.indexed)
        if (repo.projects[id] case final project?)
          fact(
            project.title,
            id: id,
            note: !root.pending && repo.projectRelation(root, id) == 'estimated'
                ? 'AIの推測'
                : null,
            first: i == 0,
          ),
      if (places.isEmpty &&
          memoLike &&
          !root.pending &&
          root.status == 'organized')
        fact('プロジェクト未定'),
    ];
  }

  HubFact? _revisitValue() {
    if (!memoLike || root.pending) return null;
    final again = repo.revisitOf(inputId), on = again?.on;
    if (again == null || on == null) return null;
    final today = hubToday(), came = on.compareTo(today) <= 0;
    return (
      key: const Key('revisit-status'),
      label: 'また読む日',
      value: nextDate(on, today, weekday: true),
      note: [
        came ? '読み返す日が来ています' : 'あと${waitingDays(today, on)}日',
        if (again.note case final note?) '「$note」',
      ].join('・'),
      late: false,
      onTap: null,
    );
  }

  HubFact? _referenceValue() {
    if (!memoLike || root.pending) return null;
    final entry = repo.referenceEntryOf(inputId),
        removed = entry == null ? repo.removedReferenceOf(inputId) : null;
    if (entry == null && removed == null) return null;
    return (
      key: const Key('reference-status'),
      label: '資料',
      value: entry?.label ?? '資料棚から外しています',
      note: entry != null && !entry.addedByPerson ? 'AIが参考資料と読み取り' : null,
      late: false,
      onTap: null,
    );
  }

  /// 「ほか」に並べる、また読む日の操作。頼んだ変更が反映されるまでは、重ねて頼まない。
  List<HubChoice> _revisitChoices() {
    if (!memoLike ||
        root.pending ||
        !repo.intakeFeatures.revisits ||
        repo.revisitRequestIdFor(inputId) != null) {
      return const [];
    }
    final on = repo.revisitOf(inputId)?.on;
    void send(String reason, String saved) => sendRecordRevisit(
      context,
      c,
      inputId,
      on: null,
      reason: reason,
      saved: saved,
    );
    return [
      (
        key: const Key('revisit-set'),
        label: on == null ? 'また読む日を付ける' : 'また読む日を変える',
        onPressed: busy
            ? null
            : () => pickRecordRevisit(context, c, inputId, root.title),
      ),
      if (on != null && on.compareTo(hubToday()) <= 0)
        (
          key: const Key('revisit-read'),
          label: '読んだ',
          onPressed: busy
              ? null
              : () => send('read', '読んだことを保存しました。反映されると、「確認」から外れます。'),
        ),
      if (on != null)
        (
          key: const Key('revisit-cancel'),
          label: 'また読む日を外す',
          onPressed: busy ? null : () => send('cancelled', '「また読む日」を外しました。'),
        ),
    ];
  }

  /// 「ほか」に並べる、資料の操作。資料の一覧を書く本体にだけ出す。
  List<HubChoice> _referenceChoices() {
    if (!memoLike ||
        root.pending ||
        repo.referenceIndex == null ||
        !repo.intakeFeatures.references ||
        repo.referenceRequestIdFor(inputId) != null) {
      return const [];
    }
    final entry = repo.referenceEntryOf(inputId);
    // 話ごとに分けたメモは資料に足せない（載ったままなら、外せるように残す）。
    if (entry == null && hidden) return const [];
    final removed = entry == null ? repo.removedReferenceOf(inputId) : null;
    VoidCallback? when(VoidCallback go) => busy ? null : go;
    return [
      if (entry != null) ...[
        (
          key: const Key('reference-rename'),
          label: '資料の名前を変える',
          onPressed: when(
            () => renameReference(
              context,
              c,
              inputId,
              current: entry.title,
              aiSummary: entry.aiSummary,
            ),
          ),
        ),
        (
          key: const Key('reference-remove'),
          label: '資料棚から外す',
          onPressed: when(
            () => removeReference(context, c, inputId, entry.label),
          ),
        ),
      ] else if (removed != null)
        (
          key: const Key('reference-restore'),
          label: '資料棚に戻す',
          onPressed: when(
            () => sendReferenceMark(
              context,
              c,
              inputId,
              'add',
              title: removed.title,
              done: '資料棚に戻す依頼をしました。',
            ),
          ),
        )
      else
        (
          key: const Key('reference-add'),
          label: '資料に加える',
          onPressed: when(
            () => renameReference(context, c, inputId, adding: true),
          ),
        ),
    ];
  }

  /// 抜き書き。
  Widget? _quotes() {
    final quotes = memoLike && !root.pending
        ? repo.excerptsOf(inputId)
        : const <ExcerptView>[];
    if (quotes.isEmpty) return null;
    final look = HubLook.of(context);
    return section('抜き書き', count: quotes.length, [
      for (final (i, e) in quotes.indexed)
        inset(
          Padding(
            key: Key('excerpt-${e.excerpt.id}'),
            padding: EdgeInsets.only(top: i == 0 ? 2 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  '「${excerptLine(e.excerpt.quote!, 600)}」',
                  style: _own ? look.ownStyle(look.body + 1) : look.bodyStyle,
                ),
                if (e.excerpt.note case final note?) say('— $note'),
                if (e.changed)
                  say(
                    'メモを編集したので、いまの文には、この文がありません。',
                    key: const Key('excerpt-changed'),
                  ),
                if (repo.excerptRemovalRequestIdFor(e.excerpt.id)
                    case final request?)
                  WaitingLine('外しています（反映待ち）', controller: c, requestId: request)
                else
                  HubLink(
                    '外す',
                    key: Key('excerpt-remove-${e.excerpt.id}'),
                    size: look.small,
                    semanticLabel:
                        '外す（抜き書き「${excerptLine(e.excerpt.quote!, 24)}」）',
                    onPressed: busy
                        ? null
                        : () => removeExcerpt(context, c, e.excerpt),
                  ),
              ],
            ),
          ),
        ),
    ]);
  }
}
