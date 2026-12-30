part of '../repository.dart';

/// 前の今ごろの1日（本体のLookingBackDay）。[inputs]は先頭から[lookingBackPerDay]件、[total]はその日のメモ・作業要約の数。
typedef LookingBackDay = ({
  int months,
  String label,
  String date,
  List<DayInput> inputs,
  int total,
});

/// 見直す日が来た懸念と、そのプロジェクト。
typedef DueConcern = ({HubProject project, Concern concern});

/// プロジェクトの懸念（本体のproject-concerns）と、前の今ごろ（本体のlooking-back）の読み取り。
extension HubRepositoryConcernsLookingBack on HubRepository {
  static final _concernsPath = RegExp(
    r'^90_system/project-concerns/(PCN-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _concernsKeys = {
    'schema_version',
    'id',
    'project_id',
    'concerns',
    'closed',
    'base',
    'source',
    'source_event_id',
    'changed_at',
  };

  /// 閉じた懸念の1件（本体のclosedConcernSchemaと同じ）。形が合わなければnull。
  static ClosedConcern? _closed(Object? raw) {
    if (raw is! Map ||
        raw.keys.any(
          (k) => !const [
            'id',
            'text',
            'prep',
            'weight',
            'outcome',
            'on',
          ].contains(k),
        ) ||
        raw['id'] is! String ||
        !concernIdPattern.hasMatch(raw['id']) ||
        !validConcernText(raw['text'], concernTextChars) ||
        (raw.containsKey('prep') &&
            !validConcernText(raw['prep'], concernPrepChars)) ||
        !concernWeights.contains(raw['weight']) ||
        !concernOutcomeLabels.containsKey(raw['outcome']) ||
        !validScheduleDate(raw['on'])) {
      return null;
    }
    return (
      id: raw['id'] as String,
      text: raw['text'] as String,
      prep: raw['prep'] as String?,
      weight: raw['weight'] as String,
      outcome: raw['outcome'] as String,
      on: raw['on'] as String,
    );
  }

  /// 懸念の記録を読む。プロジェクトごとに最後の記録（IDの新しいもの）を残す。
  void _readConcerns() {
    for (final e in _files.entries) {
      final match = _concernsPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final at = timestamp(j['changed_at']),
            list = j['concerns'],
            closedList = j['closed'];
        if (j['schema_version'] != 1 ||
            j.keys.any((k) => !_concernsKeys.contains(k)) ||
            !j.containsKey('base') ||
            !HubRepositoryExcerptsMetrics._sourceOk(j, 200) ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            !projectIdPattern.hasMatch(j['project_id']) ||
            (j['base'] != null &&
                (j['base'] is! String ||
                    !concernsRecordIdPattern.hasMatch(j['base']))) ||
            list is! List ||
            list.length > concernsMax ||
            closedList is! List ||
            closedList.length > concernsMax ||
            at == null) {
          throw const FormatException();
        }
        final concerns = list.map(Concern.tryParse).toList();
        final closed = closedList.map(_closed).toList();
        final ids = [
          ...concerns.map((c) => c?.id),
          ...closed.map((c) => c?.id),
        ];
        if (concerns.contains(null) ||
            closed.contains(null) ||
            ids.toSet().length != ids.length) {
          throw const FormatException();
        }
        final id = j['id'] as String, projectId = j['project_id'] as String;
        _concernRecordIds.add(id);
        final last = _concerns[projectId];
        if (last == null || id.compareTo(last.recordId) > 0) {
          _concerns[projectId] = ProjectConcerns(
            recordId: id,
            projectId: projectId,
            concerns: concerns.cast<Concern>(),
            closed: closed.cast<ClosedConcern>(),
            changedAt: at,
          );
        }
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// プロジェクトに今効いている懸念の並び。懸念を置いていない・対応前の本体ではnull。
  ProjectConcerns? concernsOf(String projectId) => _concerns[projectId];

  /// 見直す日が来た懸念（進行中・休止のプロジェクト。統合済み・完了は除く）を、見直す日の古い順に並べる（本体のHOMEの「見直す懸念」と同じ）。
  List<DueConcern> dueConcernsAll(String today) {
    final rows = <DueConcern>[];
    for (final project in projects.values) {
      if (project.merged || project.lifecycle == 'done') continue;
      final list = _concerns[project.id];
      if (list == null) continue;
      for (final c in dueConcerns(list.concerns, today)) {
        rows.add((project: project, concern: c));
      }
    }
    // 同じ見直す日のなかでは、プロジェクトごとの並び（重い順）を保つ（Dartのsortは安定ではないので位置で比べる）。
    final order = [for (final (i, r) in rows.indexed) (i: i, r: r)]
      ..sort(
        (a, b) =>
            switch (a.r.concern.reviewOn!.compareTo(b.r.concern.reviewOn!)) {
              0 => a.i.compareTo(b.i),
              final n => n,
            },
      );
    return [for (final x in order) x.r];
  }

  /// 反映を待っている、このプロジェクトの懸念の依頼。
  String? concernsRequestIdFor(String projectId) =>
      _outstandingConcerns[projectId];

  /// 見直す日が来た懸念のうち、同じプロジェクトの前の答えが反映されるまで答えられないもの。
  /// 懸念の依頼はプロジェクトの懸念の並びごと送るので、反映されるまで、次の依頼を重ねられない。
  List<DueConcern> heldConcerns(String today) => [
    for (final r in dueConcernsAll(today))
      if (_keptConcerns[r.project.id] case final kept?
          when kept.containsKey(r.concern.id) &&
              kept[r.concern.id] == r.concern.reviewOn)
        r,
  ];

  /// 懸念の依頼の反映状況。受け付けた記録が同期されたら反映済みとする。
  void _concernsRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final projectId = m['project_id'] as String;
    void wait() {
      _outstandingConcerns[projectId] = item.id;
      _keptConcerns[projectId] = {
        if (m['concerns'] case final List rows)
          for (final row in rows)
            if (row is Map && row['id'] is String && row['reviewed'] != true)
              row['id'] as String: row['review_on'] as String?,
      };
    }

    if (item.state == 'waiting') {
      wait();
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_concernRecordIds.contains(recordId)) {
      wait();
      item.detail = 'Mac miniが受け取り済み。懸念の記録の同期を待っています。';
      return;
    }
    item.detail = _concerns[projectId]?.recordId == recordId
        ? '懸念をMac miniが反映しました。'
        : '懸念をMac miniが反映しました（その後に別の変更があります）。';
  }

  /// 前の今ごろ（本体のlookingBackFromと同じ）。記録のある日だけ、何か月前の近い順に並べる。
  List<LookingBackDay> lookingBack(String today) {
    final months = intakeFeatures.lookingBack?.months ?? lookingBackMonths,
        perDay = intakeFeatures.lookingBack?.perDay ?? lookingBackPerDay;
    return [
      for (final m in months)
        for (final date in lookingBackDates(today, m))
          if (dayView(date).inputs
                  .where(
                    (i) =>
                        i.root.kind == 'memo' || i.root.kind == 'work-summary',
                  )
                  .toList()
              case final all when all.isNotEmpty)
            (
              months: m,
              label: lookingBackLabel(m),
              date: date,
              inputs: all.take(perDay).toList(),
              total: all.length,
            ),
    ];
  }
}
