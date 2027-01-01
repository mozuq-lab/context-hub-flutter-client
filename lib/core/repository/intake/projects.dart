part of '../../repository.dart';

// プロジェクトの状態・定義・領域の変更、作成、統合と取り消し。

/// プロジェクトの状態（進行中・休止・完了）の変更。本文は休止・完了に添える締めのひとこと（任意）で、進行中へ戻す依頼は本文なし。
final _projectStatusKind = _IntakeKind(
  const ['project-status'],
  check: (repo, m, doc) {
    final note = normalizeDayNote(doc.body);
    _require(
      m['confirmed'] == true &&
          _projectTarget(m) &&
          projectLifecycles.contains(m['status']) &&
          (note == null || (m['status'] != 'active' && validStatusNote(note))) &&
          (!m.containsKey('resume_on') ||
              (m['status'] == 'paused' && validScheduleDate(m['resume_on']))),
    );
  },
  title: (repo, read) {
    final m = read.m, note = normalizeDayNote(read.doc.body);
    return '状態変更依頼: ${repo.projects[m['project_id']]?.title ?? m['project_id']} → ${projectLifecycleLabels[m['status']]}${note == null ? '' : '（${clip(note.replaceAll('\n', ' / '), 60)}）'}${m['resume_on'] is String ? '（また始めるかを考える日 ${m['resume_on']}）' : ''}';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] && r['status'] == read.m['status'],
    );
    read.recordId = _ackRecordId(r, 'changeId', 'PST');
  },
  apply: (repo, read, scan) => repo._projectRequest(
    read.item,
    read.m,
    read.recordId,
    records: repo._statusChanges,
    latest: repo.latestStatusChangeId,
    outstanding: repo._outstandingStatus,
    what: '状態の変更',
  ),
  words: _bodyWords,
);

/// プロジェクトの呼び名・キーワード・望む結果の変更。
final _projectDefinitionKind = _IntakeKind(
  const ['project-definition'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _projectTarget(m) &&
        m['title'] is String &&
        _intakeTerms(m['aliases']) &&
        _intakeTerms(m['keywords']) &&
        (!m.containsKey('outcome') || m['outcome'] is String) &&
        _intakeNotDoing(m),
  ),
  title: (repo, read) =>
      '${_definitionWhat(read.m)}の変更依頼: ${read.m['title']}',
  accept: (repo, read, r, ack, input) {
    _require(r['projectId'] == read.m['project_id'] && r['changed'] is List);
    read.recordId = _ackRecordId(r, 'changeId', 'PDEF');
  },
  apply: (repo, read, scan) => repo._projectRequest(
    read.item,
    read.m,
    read.recordId,
    records: repo._definitionChanges,
    latest: repo.latestDefinitionChangeId,
    outstanding: repo._outstandingDefinition,
    what: '${_definitionWhat(read.m)}の変更',
  ),
  words: _definitionWords,
);

/// 定義に書いた文（名前・呼び名・キーワード・どうなったら終わりか・やらないこと）。
List<String> _definitionWords(Map<String, dynamic> m, MarkdownDocument _) =>
    _wordsIn(m, const ['title', 'aliases', 'keywords', 'outcome', 'not_doing']);

/// やらないこと（`not_doing`）は任意で、送るなら文字列の一覧（空の一覧は外す）。
bool _intakeNotDoing(Map<String, dynamic> m) =>
    !m.containsKey('not_doing') ||
    (m['not_doing'] is List && (m['not_doing'] as List).every((v) => v is String));

/// 定義の変更の依頼で変えるもの（一覧の見出しと反映待ちの文に使う）。
String _definitionWhat(Map<String, dynamic> m) => [
  '呼び名・キーワード',
  if (m.containsKey('outcome')) '「どうなったら終わりか」',
  if (m.containsKey('not_doing')) 'やらないこと',
].join('・').replaceFirst(RegExp(r'^呼び名・キーワード$'), '呼び名とキーワード');

/// プロジェクトの作成（最初の次の一手を添えられる）。
final _projectCreateKind = _IntakeKind(
  const ['project-create'],
  check: (repo, m, doc) => _require(
    m['confirmed'] == true &&
        m['project_id'] is String &&
        newProjectIdPattern.hasMatch(m['project_id']) &&
        m['title'] is String &&
        (m['title'] as String).isNotEmpty &&
        m['aliases'] is List &&
        m['keywords'] is List &&
        (m['aliases'] as List).every((a) => a is String) &&
        (m['keywords'] as List).every((k) => k is String) &&
        (!m.containsKey('outcome') || m['outcome'] is String) &&
        _intakeNotDoing(m) &&
        HubRepositoryUnassigned._validCreationAction(m),
  ),
  // 作成に添えた最初の次の一手が引き継ぐ元の行。
  prepare: (repo, read) =>
      read.creationFrom = HubRepositoryUnassigned._creationActionSource(read.m),
  title: (repo, read) => '新しいプロジェクトの作成依頼: ${read.m['title']}',
  accept: (repo, read, r, ack, input) {
    final m = read.m,
        memo = r['firstMemoInputId'],
        first = r['firstActionInputId'];
    _require(
      first == null || (first is String && inputIdPattern.hasMatch(first)),
    );
    // 本体が保存した最初の次の一手の入力ID。
    read.creationActionId = first as String?;
    _require(
      r['projectId'] == m['project_id'] &&
          (memo == null || (memo is String && inputIdPattern.hasMatch(memo))),
    );
    _ackRecordId(r, 'creationId', 'PCR');
    read.item.detail = repo.projects.containsKey(m['project_id'])
        ? 'プロジェクトを作成しました。'
        : 'Mac miniが受け取り済み。プロジェクト定義の同期を待っています。';
  },
  // 引き継ぐ行を確かめられずに断られた作成依頼は、行のことだと分かる文にする（本体はプロジェクトを作る前に断る）。
  refused: (read, error) {
    final reason = error['reason'];
    if (read.item.state == 'rejected' &&
        reason is Map &&
        const ['item-closed', 'item-missing'].contains(reason['code'])) {
      read.item.detail =
          '${reason['code'] == 'item-closed' ? '最初の次の一手にする行は、既に完了しているか、外されていました。' : '最初の次の一手にする行が、一覧に見当たりませんでした（既に「やることにする」を押したか、ほかの場所へ移した可能性があります）。'}'
          'プロジェクトは作成していません。行を確かめてから、もう一度依頼してください。';
    }
  },
  apply: (repo, read, scan) {
    final m = read.m, item = read.item, from = read.creationFrom;
    // 作成に添えた最初の次の一手が元の行を引き継ぐ依頼は、行動が新しいプロジェクトの一覧に載るまで、元の行を「反映待ち」として示す
    // （プロジェクトがこの端末に届くまで移した先に出せないので、元の行は隠さない）。断られた依頼では、元の行をそのまま操作できる。
    // 受け付けた結果に行動がない依頼（作成の後に止まり、再送までに元の行が片付いたとき）は、行を引き継いでいないので示さない。
    if (from != null &&
        (item.state == 'waiting' ||
            (item.state == 'accepted' &&
                read.creationActionId != null &&
                !repo.projects.values.any(
                  (p) => p.nowItems.any(
                    (i) => i.inputId == read.creationActionId && i.action,
                  ),
                )))) {
      repo._creationActionRefs['${from.inputId}\n${from.text}'] =
          m['title'] as String;
      repo._creationActionInputs[from.inputId] = m['title'] as String;
    }
    if (['waiting', 'accepted'].contains(item.state) &&
        !repo.projects.containsKey(m['project_id'])) {
      repo.pendingProjectCreations.add(
        PendingProjectCreation(
          requestId: item.id,
          projectId: m['project_id'] as String,
          title: m['title'] as String,
          state: item.state,
        ),
      );
    }
  },
  words: (m, doc) => [
    ..._definitionWords(m, doc),
    ..._wordsIn(m, const ['action_text']),
  ],
);

/// プロジェクトの統合と、統合の取り消し。
final _projectMergeKind = _IntakeKind(
  const ['project-merge', 'project-unmerge'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _projectTarget(m) &&
        m['into_id'] is String &&
        projectIdPattern.hasMatch(m['into_id']) &&
        m['into_id'] != m['project_id'] &&
        _isSha256(m['into_hash']),
  ),
  title: (repo, read) {
    final m = read.m, merge = m['operation'] == 'project-merge';
    return '${merge ? '統合の依頼' : '統合の取り消しの依頼'}: ${repo.projects[m['project_id']]?.title ?? m['project_id']} ${merge ? '→' : '←'} ${repo.projects[m['into_id']]?.title ?? m['into_id']}';
  },
  accept: (repo, read, r, ack, input) {
    final m = read.m;
    _require(
      r['fromId'] == m['project_id'] &&
          r['intoId'] == m['into_id'] &&
          r['action'] ==
              (m['operation'] == 'project-merge' ? 'merge' : 'unmerge'),
    );
    read.recordId = _ackRecordId(r, 'mergeId', 'PMG');
  },
  apply: (repo, read, scan) {
    final m = read.m, item = read.item, changeId = read.recordId;
    repo._projectRequest(
      item,
      m,
      changeId,
      records: repo._mergeChanges,
      latest: repo.latestMergeChangeId,
      outstanding: repo._outstandingMerge,
      what: m['operation'] == 'project-merge' ? '統合' : '統合の取り消し',
    );
    // 統合先の別名・キーワードも変わるため、反映されるまで統合先への依頼も止める。
    // 統合元の定義だけが先に同期されることがあるので、統合先の定義が記録の変更前のままの間も待つ。
    final into = m['into_id'] as String, record = repo._mergeChanges[changeId];
    if (repo._outstandingMerge[m['project_id']] == item.id) {
      repo._outstandingMergeInto[into] = item.id;
    } else if (item.state == 'accepted' &&
        record != null &&
        record['into_before_hash'] is String &&
        record['into_before_hash'] != record['into_after_hash'] &&
        repo.projects[into]?.definitionHash == record['into_before_hash'] &&
        repo._latestMergeIntoId(into) == changeId) {
      repo._outstandingMergeInto[into] = item.id;
      repo._outstandingMergeInto[m['project_id'] as String] = item.id;
      item.detail = 'Mac miniが受け取り済み。統合先のプロジェクト定義の同期を待っています。';
    }
  },
  words: _noWords,
);

/// プロジェクトの領域の変更。
final _projectAreaKind = _IntakeKind(
  const ['project-area'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _projectTarget(m) &&
        m.containsKey('area') &&
        (m['area'] == null || validArea(m['area'])),
  ),
  title: (repo, read) {
    final m = read.m;
    return '${m['area'] == null ? '領域を外す依頼' : '領域の依頼（${m['area']}）'}: ${repo.projects[m['project_id']]?.title ?? m['project_id']}';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] && r['area'] == read.m['area'],
    );
    read.recordId = _ackRecordId(r, 'areaChangeId', 'PAREA');
  },
  apply: (repo, read, scan) => repo._projectRequest(
    read.item,
    read.m,
    read.recordId,
    records: repo._areaChanges,
    latest: repo.latestAreaChangeId,
    outstanding: repo._outstandingArea,
    what: '領域の変更',
  ),
  words: _noWords,
);

/// 本人が書く現在地（本文が文。空なら下げる）。
final _projectCurrentKind = _IntakeKind(
  const ['project-current'],
  check: (repo, m, doc) => _require(
    m['confirmed'] == true &&
        m['project_id'] is String &&
        projectIdPattern.hasMatch(m['project_id']) &&
        m.containsKey('base') &&
        (m['base'] == null ||
            m['base'] is String &&
                projectCurrentIdPattern.hasMatch(m['base'])) &&
        // 上限は本体の版で変わりうるので、ここでは使えない文字だけを確かめる。
        validProjectCurrentLines(
          splitProjectCurrent(doc.body),
          maxLines: 100,
          maxChars: 1000,
        ),
  ),
  title: (repo, read) {
    final lines = splitProjectCurrent(read.doc.body),
        project =
            repo.projects[read.m['project_id']]?.title ?? read.m['project_id'];
    return lines.isEmpty
        ? read.m['base'] == null
              ? 'AIのまとめを下げる依頼: $project'
              : '書いた現在地を下げる依頼: $project'
        : '現在地の依頼: ${clip(lines.join(' / '), 60)}（$project）';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] &&
          r['cleared'] == splitProjectCurrent(read.doc.body).isEmpty,
    );
    read.recordId = _ackRecordId(r, 'currentId', 'PCU');
  },
  apply: (repo, read, scan) => repo._currentRequest(
    read.item,
    read.m,
    splitProjectCurrent(read.doc.body),
    read.recordId,
  ),
  words: _bodyWords,
);

/// 節目の依頼の1件（本体のproject-milestonesの`milestones`の1件。新しく足す節目はIDなし）。
bool _milestoneRequestEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every(
      (k) => const ['id', 'title', 'target', 'passed_on', 'note'].contains(k),
    ) &&
    (!raw.containsKey('id') ||
        raw['id'] is String && milestoneIdPattern.hasMatch(raw['id'])) &&
    validMilestoneTitle(raw['title'], 1000) &&
    (raw['target'] == null || validScheduleDate(raw['target'])) &&
    (raw['passed_on'] == null || validScheduleDate(raw['passed_on'])) &&
    (raw['note'] == null ||
        validMilestoneNote(raw['note'], 1000) && raw['passed_on'] != null);

/// プロジェクトの節目の並びの変更（変更後の並び全体）。
final _projectMilestonesKind = _IntakeKind(
  const ['project-milestones'],
  check: (repo, m, doc) {
    final list = m['milestones'];
    _require(
      _confirmedEmpty(m, doc) &&
          m['project_id'] is String &&
          projectIdPattern.hasMatch(m['project_id']) &&
          m.containsKey('base') &&
          (m['base'] == null ||
              m['base'] is String &&
                  milestonesRecordIdPattern.hasMatch(m['base'])) &&
          list is List &&
          list.length <= 100 &&
          list.every(_milestoneRequestEntry),
    );
  },
  title: (repo, read) {
    final m = read.m, list = m['milestones'] as List;
    return '${list.isEmpty ? '節目をすべて外す依頼' : '節目の依頼（${list.length}件）'}: ${repo.projects[m['project_id']]?.title ?? m['project_id']}';
  },
  accept: (repo, read, r, ack, input) {
    final ids = r['milestoneIds'];
    _require(
      r['projectId'] == read.m['project_id'] &&
          ids is List &&
          ids.length == (read.m['milestones'] as List).length &&
          ids.every((id) => id is String && milestoneIdPattern.hasMatch(id)),
    );
    read.recordId = _ackRecordId(r, 'milestonesId', 'PMS');
  },
  apply: (repo, read, scan) =>
      repo._milestonesRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsInEach(m['milestones'], const ['title', 'note']),
);

bool _metricRequestEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every(
      (k) => const [
        'id',
        'name',
        'unit',
        'direction',
        'target',
        'target_on',
      ].contains(k),
    ) &&
    (!raw.containsKey('id') ||
        raw['id'] is String && metricIdPattern.hasMatch(raw['id'])) &&
    validMetricName(raw['name'], 1000) &&
    (raw['unit'] == null || validMetricUnit(raw['unit'], 1000)) &&
    const ['up', 'down'].contains(raw['direction']) &&
    (raw['target'] == null || validMetricNumber(raw['target'])) &&
    (raw['target_on'] == null ||
        validScheduleDate(raw['target_on']) && raw['target'] != null);

/// プロジェクトの数字の並びの変更（変更後の並び全体）。
final _projectMetricsKind = _IntakeKind(
  const ['project-metrics'],
  check: (repo, m, doc) {
    final list = m['metrics'];
    _require(
      _confirmedEmpty(m, doc) &&
          m['project_id'] is String &&
          projectIdPattern.hasMatch(m['project_id']) &&
          m.containsKey('base') &&
          (m['base'] == null ||
              m['base'] is String &&
                  metricsRecordIdPattern.hasMatch(m['base'])) &&
          list is List &&
          list.length <= 100 &&
          list.every(_metricRequestEntry),
    );
  },
  title: (repo, read) {
    final m = read.m, list = m['metrics'] as List;
    return '${list.isEmpty ? '数字をすべて外す依頼' : '数字の依頼（${list.length}件）'}: ${repo.projects[m['project_id']]?.title ?? m['project_id']}';
  },
  accept: (repo, read, r, ack, input) {
    final ids = r['metricIds'];
    _require(
      r['projectId'] == read.m['project_id'] &&
          ids is List &&
          ids.length == (read.m['metrics'] as List).length &&
          ids.every((id) => id is String && metricIdPattern.hasMatch(id)),
    );
    read.recordId = _ackRecordId(r, 'metricsId', 'PMT');
  },
  apply: (repo, read, scan) =>
      repo._metricsRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsInEach(m['metrics'], const ['name', 'unit']),
);

/// 数字の値の記録（valueがnullならその日の値を取り消す）。
final _metricValueKind = _IntakeKind(
  const ['metric-value'],
  check: (repo, m, doc) {
    final value = m['value'];
    _require(
      _confirmedEmpty(m, doc) &&
          m['project_id'] is String &&
          projectIdPattern.hasMatch(m['project_id']) &&
          m['metric'] is String &&
          metricIdPattern.hasMatch(m['metric']) &&
          validScheduleDate(m['on']) &&
          m.containsKey('value') &&
          (value == null || validMetricNumber(value)) &&
          (!m.containsKey('note') ||
              value != null && validMetricNote(m['note'], 1000)),
    );
  },
  title: (repo, read) {
    final m = read.m;
    final metric = repo._metrics[m['project_id']]?.metrics
        .where((x) => x.id == m['metric'])
        .firstOrNull;
    final name = metric?.name ?? '数字';
    final value = m['value'];
    return value == null
        ? '数字の値を取り消す依頼（${m['on']}）: $name'
        : '数字の値の依頼（${m['on']}）: $name ${metricNumber(value as num)}${metric?.unit ?? ''}';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] &&
          r['metric'] == read.m['metric'] &&
          r['on'] == read.m['on'] &&
          r['value'] == read.m['value'],
    );
    read.recordId = _ackRecordId(r, 'valueId', 'MVAL');
  },
  apply: (repo, read, scan) =>
      repo._metricValueRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsIn(m, const ['note']),
);

bool _concernRequestEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every(
      (k) => const [
        'id',
        'text',
        'sign',
        'prep',
        'weight',
        'review_on',
        'reviewed',
      ].contains(k),
    ) &&
    (!raw.containsKey('id') ||
        raw['id'] is String && concernIdPattern.hasMatch(raw['id'])) &&
    validConcernText(raw['text'], 1000) &&
    (raw['sign'] == null || validConcernText(raw['sign'], 1000)) &&
    (raw['prep'] == null || validConcernText(raw['prep'], 1000)) &&
    concernWeights.contains(raw['weight']) &&
    (raw['review_on'] == null || validScheduleDate(raw['review_on'])) &&
    (!raw.containsKey('reviewed') ||
        raw['reviewed'] is bool &&
            (raw['reviewed'] == false || raw.containsKey('id')));

bool _concernCloseEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every((k) => const ['id', 'outcome'].contains(k)) &&
    raw['id'] is String &&
    concernIdPattern.hasMatch(raw['id']) &&
    concernOutcomeLabels.containsKey(raw['outcome']);

/// プロジェクトの懸念の並びの変更（変更後の見張っている並び全体と、見直しで閉じる懸念）。
final _projectConcernsKind = _IntakeKind(
  const ['project-concerns'],
  check: (repo, m, doc) {
    final list = m['concerns'], closed = m['closed'];
    _require(
      _confirmedEmpty(m, doc) &&
          m['project_id'] is String &&
          projectIdPattern.hasMatch(m['project_id']) &&
          m.containsKey('base') &&
          (m['base'] == null ||
              m['base'] is String &&
                  concernsRecordIdPattern.hasMatch(m['base'])) &&
          list is List &&
          list.length <= 100 &&
          list.every(_concernRequestEntry) &&
          (closed == null ||
              closed is List &&
                  closed.length <= 100 &&
                  closed.every(_concernCloseEntry)),
    );
  },
  title: (repo, read) {
    final m = read.m,
        list = m['concerns'] as List,
        closed = (m['closed'] as List?) ?? const [];
    final what = [
      if (closed.isNotEmpty) '閉じる${closed.length}件',
      if (list.any((c) => (c as Map)['reviewed'] == true)) '見直し',
    ];
    return '${list.isEmpty && closed.isEmpty ? '懸念をすべて外す依頼' : '懸念の依頼（${list.length}件${what.isEmpty ? '' : '・${what.join('・')}'}）'}: ${repo.projects[m['project_id']]?.title ?? m['project_id']}';
  },
  accept: (repo, read, r, ack, input) {
    final ids = r['concernIds'];
    _require(
      r['projectId'] == read.m['project_id'] &&
          ids is List &&
          ids.length == (read.m['concerns'] as List).length &&
          ids.every((id) => id is String && concernIdPattern.hasMatch(id)),
    );
    read.recordId = _ackRecordId(r, 'concernsId', 'PCN');
  },
  apply: (repo, read, scan) =>
      repo._concernsRequest(read.item, read.m, read.recordId),
  words: (m, _) =>
      _wordsInEach(m['concerns'], const ['text', 'sign', 'prep']),
);

bool _goalRequestEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every(
      (k) => const [
        'id',
        'title',
        'done_when',
        'start',
        'end',
        'project_ids',
      ].contains(k),
    ) &&
    (!raw.containsKey('id') ||
        raw['id'] is String && goalIdPattern.hasMatch(raw['id'])) &&
    validGoalText(raw['title'], 1000) &&
    (raw['done_when'] == null || validGoalText(raw['done_when'], 1000)) &&
    validScheduleDate(raw['start']) &&
    validScheduleDate(raw['end']) &&
    raw['project_ids'] is List &&
    (raw['project_ids'] as List).length <= 100 &&
    (raw['project_ids'] as List).every(
      (p) => p is String && projectIdPattern.hasMatch(p),
    );

bool _goalCloseEntry(Object? raw) =>
    raw is Map &&
    raw.keys.every((k) => const ['id', 'outcome', 'note'].contains(k)) &&
    raw['id'] is String &&
    goalIdPattern.hasMatch(raw['id']) &&
    goalOutcomeLabels.containsKey(raw['outcome']) &&
    (raw['note'] == null || validGoalText(raw['note'], 1000));

/// 期間のある目標の並びの変更（変更後の目標の並び全体と、閉じる目標）。
final _goalsKind = _IntakeKind(
  const ['goals'],
  check: (repo, m, doc) {
    final list = m['goals'], closed = m['closed'];
    _require(
      _confirmedEmpty(m, doc) &&
          m.containsKey('base') &&
          (m['base'] == null ||
              m['base'] is String &&
                  goalsRecordIdPattern.hasMatch(m['base'])) &&
          list is List &&
          list.length <= 100 &&
          list.every(_goalRequestEntry) &&
          (closed == null ||
              closed is List &&
                  closed.length <= 100 &&
                  closed.every(_goalCloseEntry)),
    );
  },
  title: (repo, read) {
    final m = read.m,
        list = m['goals'] as List,
        closed = (m['closed'] as List?) ?? const [];
    return list.isEmpty && closed.isEmpty
        ? '目標をすべて外す依頼'
        : '目標の依頼（${list.length}件${closed.isEmpty ? '' : '・閉じる${closed.length}件'}）';
  },
  accept: (repo, read, r, ack, input) {
    final ids = r['goalIds'];
    _require(
      ids is List &&
          ids.length == (read.m['goals'] as List).length &&
          ids.every((id) => id is String && goalIdPattern.hasMatch(id)),
    );
    read.recordId = _ackRecordId(r, 'goalsId', 'GLS');
  },
  apply: (repo, read, scan) => repo._goalsRequest(read.item, read.recordId),
  words: (m, _) => [
    ..._wordsInEach(m['goals'], const ['title', 'done_when']),
    ..._wordsInEach(m['closed'], const ['note']),
  ],
);

/// キーワードの候補の語を「候補にしない」依頼。加えるときは定義の変更（project-definition）を使う。
final _keywordHintDismissKind = _IntakeKind(
  const ['keyword-hint-dismiss'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['project_id'] is String &&
        projectIdPattern.hasMatch(m['project_id']) &&
        m['term'] is String &&
        validKeywordHintTerm(m['term']),
  ),
  title: (repo, read) =>
      'キーワードの候補にしない: ${read.m['term']}（${repo.projects[read.m['project_id']]?.title ?? read.m['project_id']}）',
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] && r['term'] == read.m['term'],
    );
    read.recordId = _ackRecordId(r, 'dismissalId', 'KHD');
  },
  apply: (repo, read, scan) =>
      repo._keywordHintDismissRequest(read.item, read.m),
  words: _noWords,
);
