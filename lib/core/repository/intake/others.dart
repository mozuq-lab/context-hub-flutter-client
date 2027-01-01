part of '../../repository.dart';

// そのほかの依頼: 作業記録の下書きの見送り、現状をAIの版に戻す、AIに聞く、端末どうしの好み、人の登録。

/// 受領・拒否と本人の入力は、比較画面の readWorkRequest で照合する。
final _workChangeKind = _IntakeKind(
  const ['work-change'],
  comparison: true,
  resultInput: false,
  title: (repo, read) => '比較用の本人項目の操作',
);

/// 作業記録の下書きを見送る依頼。
final _gitDraftDismissKind = _IntakeKind(
  const ['git-draft-dismiss'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['draft_id'] is String &&
        RegExp(r'^GDR-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['draft_id']) &&
        _isSha256(m['draft_hash']),
  ),
  title: (repo, read) =>
      '下書きを送らない: ${repo.gitDrafts[read.m['draft_id']]?.repo ?? read.m['draft_id']}',
  accept: (repo, read, r, ack, input) {
    _require(
      r['draftId'] == read.m['draft_id'] &&
          r['dismissed'] == true &&
          r['deduped'] is bool,
    );
    read.item.detail = 'Mac miniが見送りを受け取りました。';
  },
  apply: (repo, read, scan) {
    final m = read.m, item = read.item;
    if (['waiting', 'accepted'].contains(item.state) &&
        repo.gitDrafts.containsKey(m['draft_id'])) {
      repo._outstandingDrafts[m['draft_id'] as String] = item.id;
    }
  },
  words: _noWords,
);

/// 現状を戻す依頼の対象のプロジェクト（`10_projects/<id>/NOW.md`の`<id>`）。NOW.mdでなければnull。
String? _conflictProjectOf(Map<String, dynamic> m) {
  final target = m['target'];
  return target is String
      ? RegExp(r'^10_projects/([a-z0-9][a-z0-9-]{1,40})/NOW\.md$')
            .firstMatch(target)
            ?.group(1)
      : null;
}

/// 手で変えて止まった現状（NOW.md・HOME.md・REVIEW.md）をAIの版に戻す依頼。
final _conflictResolveKind = _IntakeKind(
  const ['conflict-resolve'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        (_conflictProjectOf(m) != null ||
            const ['HOME.md', 'REVIEW.md'].contains(m['target'])) &&
        _isSha256(m['target_hash']),
  ),
  prepare: (repo, read) => read.conflictProject = _conflictProjectOf(read.m),
  title: (repo, read) =>
      'まとめをAIの版に戻す依頼: ${repo.projects[read.conflictProject]?.title ?? read.m['target']}',
  accept: (repo, read, r, ack, input) {
    final memo = r['memoInputId'];
    _require(
      r['target'] == read.m['target'] &&
          r['conflictResolutionId'] is String &&
          RegExp(r'^CRS-[0-9A-HJKMNP-TV-Z]{26}$')
              .hasMatch(r['conflictResolutionId']) &&
          (memo == null || (memo is String && inputIdPattern.hasMatch(memo))) &&
          r['archived'] is int &&
          r['deduped'] is bool,
    );
    read.acceptedMemo = memo is String;
  },
  apply: (repo, read, scan) {
    final project = read.conflictProject, item = read.item;
    if (project == null) return;
    final conflict = repo.projects[project]?.nowConflict;
    if (item.state == 'waiting' && conflict?.nowHash == read.m['target_hash']) {
      repo._outstandingConflicts[project] = item.id;
    } else if (item.state == 'accepted') {
      // 確認したNOWのままなら同期待ち。片付け後に新しく止まったNOWは、別の競合として扱う。
      if (conflict != null && conflict.nowHash == read.m['target_hash']) {
        repo._outstandingConflicts[project] = item.id;
        item.detail = 'Mac miniが受け取り済み。まとめの同期を待っています。';
      } else {
        item.detail = read.acceptedMemo
            ? 'まとめをAIの版に戻しました。手で変えた行はメモとして残っています。'
            : 'まとめをAIの版に戻しました。';
      }
    }
  },
  words: _noWords,
);

/// 記録に聞く（問い）。答えは本体が書き、問いの一覧に並べる。
final _askKind = _IntakeKind(
  const ['ask'],
  check: (repo, m, doc) => _require(
    doc.body.trim().isNotEmpty &&
        doc.body.length <= askQuestionChars &&
        (m['project'] == null ||
            (m['project'] is String &&
                projectIdPattern.hasMatch(m['project']))),
  ),
  title: (repo, read) =>
      'AIに聞く: ${clip(read.doc.body.trim().replaceAll(RegExp(r'\s+'), ' '), 60)}',
  accept: (repo, read, r, ack, input) {
    read.recordId = _ackRecordId(r, 'askId', 'ASK');
    read.received = timestamp(ack['received_at']);
  },
  apply: (repo, read, scan) => repo._askRequest(
    read.item,
    read.m,
    read.doc.body,
    read.recordId,
    read.received,
  ),
);

/// 調べてまとめる（依頼）。下書きは本体が書き、依頼の一覧に並べる。
final _researchKind = _IntakeKind(
  const ['research'],
  check: (repo, m, doc) => _require(
    doc.body.trim().isNotEmpty &&
        doc.body.length <= researchQuestionChars &&
        (m['project'] == null ||
            (m['project'] is String &&
                projectIdPattern.hasMatch(m['project']))) &&
        (m['records'] == null || m['records'] is bool),
  ),
  title: (repo, read) =>
      '調べてまとめる: ${clip(read.doc.body.trim().replaceAll(RegExp(r'\s+'), ' '), 60)}',
  accept: (repo, read, r, ack, input) {
    read.recordId = _ackRecordId(r, 'researchId', 'RSR');
    read.received = timestamp(ack['received_at']);
  },
  apply: (repo, read, scan) => repo._researchRequest(
    read.item,
    read.m,
    read.doc.body,
    read.recordId,
    read.received,
  ),
);

/// まだ調べ始めていない「調べてまとめる」を取り消す依頼（メモから頼んだつもりのない依頼を止めるなど）。調べた結果ごとに、新しい依頼を覚える。
final _researchCancelKind = _IntakeKind(
  const ['research-cancel'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['research_id'] is String &&
        RegExp(r'^RSR-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['research_id']),
  ),
  title: (repo, read) => '「調べてまとめる」の取り消し',
  accept: (repo, read, r, ack, input) => _require(
    r['researchId'] == read.m['research_id'] &&
        r['cancelled'] == true &&
        r['deduped'] is bool,
  ),
  apply: (repo, read, scan) {
    final id = read.m['research_id'] as String,
        previous = repo.researchCancels[id];
    if (previous == null ||
        (read.item.at ?? DateTime(0)).isAfter(previous.at ?? DateTime(0))) {
      repo.researchCancels[id] = read.item;
    }
  },
  words: _noWords,
);

/// 端末どうしでそろえる好み（札・領域の語彙など）。語彙の反映待ちは読み終えてから決める。
final _clientPreferencesKind = _IntakeKind(
  const ['client-preferences'],
  check: (repo, m, doc) =>
      _require(m['confirmed'] == true && preferenceGroupsOf(doc.body) != null),
  title: (repo, read) {
    final groups = preferenceGroupsOf(read.doc.body)!,
        names = groups.map((g) => preferenceGroupLabels[g]).join('・');
    return groups.every(vaultPreferenceGroups.contains)
        ? '$namesを変える'
        : groups.every((g) => g == todayGroup)
        ? '「$names」をほかの端末とそろえる'
        : '好みをほかの端末とそろえる（$names）';
  },
  accept: (repo, read, r, ack, input) {
    final raw = r['applied'];
    final applied = raw is List && raw.every((v) => v is String)
        ? raw.cast<String>().map(preferenceGroupOf).toList()
        : null;
    _require(
      applied != null &&
          applied.every(sharedPreferenceGroups.contains) &&
          r['deduped'] is bool,
    );
    read.preferenceAck = (
      applied: applied!,
      received: timestamp(ack['received_at']),
    );
    read.item.detail = applied.isEmpty
        ? 'Mac miniが受け取り済み。ほかの端末の変更の方が新しいか、同じ内容のため、記録は変わりませんでした。'
        : 'Mac miniが記録しました（${applied.map((g) => preferenceGroupLabels[g]).join('・')}）。';
  },
  apply: (repo, read, scan) {
    final item = read.item, ack = read.preferenceAck, received = ack?.received;
    item.sharing = preferenceSharingOf(read.doc.body);
    if (ack != null) item.received = (at: received, groups: ack.applied);
    for (final group in vaultPreferenceGroups) {
      final entry = preferenceEntryOf(read.doc.body, group);
      if (entry == null) continue;
      // 受け付けたが語彙を記録しなかった依頼（ほかの端末の変更の方が新しい）は、反映待ちにしない。
      if (item.state == 'waiting' ||
          (item.state == 'accepted' &&
              ack != null &&
              ack.applied.contains(group))) {
        // 変えた日時は、受け付けた後は本体が記録した日時（受け付けた時刻より先なら受け付けた時刻）。
        scan.vocabularies[group]!.add((
          item,
          (
            at: received != null && entry.at.isAfter(received)
                ? received
                : entry.at,
            value: entry.value,
          ),
        ));
      }
    }
  },
  words: _noWords,
);

/// 人の登録・名前と呼び名の変更・外す依頼。
final _personDefinitionKind = _IntakeKind(
  const ['person-definition'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['person_id'] is String &&
        personIdPattern.hasMatch(m['person_id']) &&
        const ['add', 'edit', 'remove'].contains(m['action']) &&
        (m['action'] == 'add'
            ? !m.containsKey('person_hash')
            : _isSha256(m['person_hash'])) &&
        (m['action'] == 'remove'
            ? !m.containsKey('name') && !m.containsKey('aliases')
            : m['name'] is String &&
                  (!m.containsKey('aliases') || _intakeTerms(m['aliases']))),
  ),
  title: (repo, read) {
    final m = read.m;
    return '${switch (m['action']) {
      'add' => '人の登録依頼',
      'edit' => '人の名前・呼び名の変更依頼',
      _ => '人を外す依頼',
    }}: ${m['name'] ?? repo.people[m['person_id']]?.name ?? m['person_id']}';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['personId'] == read.m['person_id'] && r['action'] == read.m['action'],
    );
    read.recordId = _ackRecordId(r, 'changeId', 'PPL');
  },
  apply: (repo, read, scan) =>
      repo._personRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsIn(m, const ['name', 'aliases']),
);
