part of '../repository.dart';

/// その日が来た読み返しの予約（ホームの「今日読み返す」）。[record]は元の記録、[latest]は最新の訂正（なければ元の記録）。
typedef DueRevisit = ({
  RecordRevisit revisit,
  HubRecord record,
  HubRecord latest,
  String reservedOn,
  int overdueDays,
});

/// プロジェクトの節目（本体のproject-milestones・item-milestones）と、記録の「また読む日」（record-revisits）の読み取り。
extension HubRepositoryMilestonesRevisits on HubRepository {
  static final _milestonesPath = RegExp(
    r'^90_system/project-milestones/(PMS-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _milestonesRecordKeys = {
    'schema_version',
    'id',
    'project_id',
    'milestones',
    'base',
    'source',
    'source_event_id',
    'changed_at',
  };
  static final _revisitPath = RegExp(
    r'^90_system/record-revisits/(RRV-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );

  /// 節目の並びの記録を読み、プロジェクトごとに最後の記録（IDの新しいもの）を残す。
  void _readMilestones() {
    for (final e in _files.entries) {
      final match = _milestonesPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final at = timestamp(j['changed_at']),
            list = j['milestones'],
            source = j['source'],
            event = j['source_event_id'];
        // 本体の記録の形（projectMilestonesRecordSchema）と同じ。本体が読まない記録を今の並びにしない。
        if (j['schema_version'] != 1 ||
            j.keys.any((k) => !_milestonesRecordKeys.contains(k)) ||
            !j.containsKey('base') ||
            source is! String ||
            source.isEmpty ||
            source.length > 200 ||
            (j.containsKey('source_event_id') &&
                (event is! String || event.isEmpty || event.length > 200)) ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            !projectIdPattern.hasMatch(j['project_id']) ||
            (j['base'] != null &&
                (j['base'] is! String ||
                    !milestonesRecordIdPattern.hasMatch(j['base']))) ||
            list is! List ||
            list.length > milestonesMax ||
            at == null) {
          throw const FormatException();
        }
        final milestones = list.map(Milestone.tryParse).toList();
        if (milestones.contains(null) ||
            milestones.map((m) => m!.id).toSet().length != milestones.length) {
          throw const FormatException();
        }
        final id = j['id'] as String, projectId = j['project_id'] as String;
        _milestoneRecordIds.add(id);
        final last = _milestones[projectId];
        if (last == null || id.compareTo(last.recordId) > 0) {
          _milestones[projectId] = ProjectMilestones(
            recordId: id,
            projectId: projectId,
            milestones: milestones.cast<Milestone>(),
            changedAt: at,
          );
        }
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// 読み返しの予約の記録を読む。
  void _readRevisits() {
    for (final e in _files.entries) {
      final match = _revisitPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final decided = timestamp(j['decided_at']),
            created = timestamp(j['created_at']);
        final on = j['on'], note = j['note'], reason = j['reason'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['input_id'] is! String ||
            !inputIdPattern.hasMatch(j['input_id']) ||
            decided == null ||
            created == null ||
            (on == null
                ? !const ['read', 'cancelled'].contains(reason) || note != null
                : !validScheduleDate(on) ||
                      reason != null ||
                      (note != null && !validRevisitNote(note, 1000)))) {
          throw const FormatException();
        }
        _revisits.add(
          RecordRevisit(
            id: j['id'] as String,
            inputId: j['input_id'] as String,
            on: on as String?,
            note: note as String?,
            reason: reason as String?,
            decidedAt: decided,
            createdAt: created,
          ),
        );
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  // ---- 節目 ----

  /// プロジェクトに今効いている節目の並び。節目を置いていない・対応前の本体ではnull。
  ProjectMilestones? milestonesOf(String projectId) => _milestones[projectId];

  /// 今の節目までの残り（本体のHOMEと同じ）。節目がなければnull。[today]はYYYY-MM-DD。
  MilestoneSummary? milestoneSummaryOf(String projectId, String today) {
    final list = _milestones[projectId];
    if (list == null) return null;
    return milestoneSummary(
      list.milestones,
      projects[projectId]?.nowItems ?? const <NowItemRef>[],
      today,
    );
  }

  /// 項目が入っている節目（今の並びにあるもの）。入っていなければnull。
  Milestone? milestoneOfItem(String projectId, NowItemRef item) {
    final id = item.milestoneId;
    if (id == null) return null;
    return _milestones[projectId]?.milestones
        .where((m) => m.id == id)
        .firstOrNull;
  }

  /// 反映を待っている、このプロジェクトの節目の並びの依頼。
  String? milestonesRequestIdFor(String projectId) =>
      _outstandingMilestones[projectId];

  /// 反映を待っている、この項目の節目への振り分けの依頼。
  String? itemMilestoneRequestIdFor(String itemKey) =>
      _outstandingItemMilestones[itemKey];

  /// この項目の最新の振り分けの記録ID（外した記録を含む）。
  String? latestItemMilestoneIdFor(String itemKey) =>
      _latestMarkOf(_itemMilestoneRecords, itemKey);

  /// 節目の並びの依頼の反映状況。受け付けた記録が同期され、今の並びがその記録か後の記録なら反映済みとする。
  void _milestonesRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final projectId = m['project_id'] as String;
    if (item.state == 'waiting') {
      _outstandingMilestones[projectId] = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_milestoneRecordIds.contains(recordId)) {
      _outstandingMilestones[projectId] = item.id;
      item.detail = 'Mac miniが受け取り済み。節目の記録の同期を待っています。';
      return;
    }
    final current = _milestones[projectId]?.recordId;
    item.detail = current == recordId
        ? '節目をMac miniが反映しました。'
        : '節目をMac miniが反映しました（その後に別の変更があります）。';
  }

  // ---- また読む日 ----

  /// 訂正の入力IDを、元の入力ID（訂正のチェーンの根）に直す。見つからなければそのまま。
  String revisitRootOf(String inputId) {
    var id = inputId;
    for (var depth = 0; depth < 100; depth++) {
      final target = _inputs[id]?.metadata['corrects_input_id'];
      if (target is! String) break;
      id = target;
    }
    return id;
  }

  /// 元の記録の最新の訂正（なければ元の記録）。
  HubRecord _latestOfRoot(HubRecord root) =>
      correctionChainOf(root.id)?.last ?? root;

  /// この記録（訂正のIDでもよい）に今付いている予約。付いていなければnull。
  RecordRevisit? revisitOf(String inputId) {
    final r = _latestRevisits[revisitRootOf(inputId)];
    return r == null || r.on == null ? null : r;
  }

  /// この記録の最新の予約の記録ID（外した記録を含む）。
  String? latestRevisitIdFor(String inputId) =>
      _latestRevisits[revisitRootOf(inputId)]?.id;

  /// 反映を待っている、この記録の読み返しの依頼。
  String? revisitRequestIdFor(String inputId) =>
      _outstandingRevisits[revisitRootOf(inputId)];

  /// その日が来た予約（今日以前）を、読み返す日の古い順・予約した日の古い順に返す。元の記録が届いていない予約は[missing]に数える。
  ({List<DueRevisit> due, int upcoming, int missing}) dueRevisits(
    String today,
  ) {
    final due = <DueRevisit>[];
    var upcoming = 0, missing = 0;
    for (final r in _latestRevisits.values) {
      final on = r.on;
      if (on == null) continue;
      if (on.compareTo(today) > 0) {
        upcoming++;
        continue;
      }
      final record = _inputs[r.inputId];
      if (record == null) {
        missing++;
        continue;
      }
      due.add((
        revisit: r,
        record: record,
        latest: _latestOfRoot(record),
        reservedOn: hubToday(r.decidedAt),
        overdueDays: revisitDaysBetween(on, today),
      ));
    }
    due.sort((a, b) {
      final byOn = a.revisit.on!.compareTo(b.revisit.on!);
      if (byOn != 0) return byOn;
      final byReserved = a.reservedOn.compareTo(b.reservedOn);
      return byReserved != 0
          ? byReserved
          : a.revisit.id.compareTo(b.revisit.id);
    });
    return (due: due, upcoming: upcoming, missing: missing);
  }

  /// 読み返しの依頼の反映状況。受け付けた記録が同期されたら反映済みとする。
  void _revisitRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final root = revisitRootOf(m['input_id'] as String);
    if (item.state == 'waiting') {
      _outstandingRevisits[root] = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_revisits.any((r) => r.id == recordId)) {
      _outstandingRevisits[root] = item.id;
      item.detail = 'Mac miniが受け取り済み。読み返しの記録の同期を待っています。';
      return;
    }
    item.detail = _latestRevisits[root]?.id == recordId
        ? '読み返しの予約をMac miniが反映しました。'
        : '読み返しの予約をMac miniが反映しました（その後に別の判断があります）。';
  }
}
