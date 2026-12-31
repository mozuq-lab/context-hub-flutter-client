part of '../../repository.dart';

// 見直し（「いつかやる」・週次レビュー）、1日の締め、アイデアの束ね、今週の気づきへの反応。

/// 「いつかやる」のアイデア・休止中のプロジェクトを見直した報告。
final _somedayReviewKind = _IntakeKind(
  const ['someday-review'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        const ['idea', 'project'].contains(m['target']) &&
        m['target_id'] is String &&
        (m['target'] == 'idea'
                ? RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$')
                : projectIdPattern)
            .hasMatch(m['target_id']) &&
        somedayReviewActions.contains(m['action']) &&
        (m['target'] != 'project' || m['action'] == 'keep') &&
        (!m.containsKey('resume_on') ||
            (m['target'] == 'project' &&
                (m['resume_on'] == null ||
                    validScheduleDate(m['resume_on'])))) &&
        validScheduleDate(m['on']),
  ),
  title: (repo, read) {
    final m = read.m;
    return '${m['target'] == 'project' ? '休んでいるプロジェクトを見直した（${!m.containsKey('resume_on') ? 'そのまま' : m['resume_on'] == null ? 'また始めるかを考える日を外す' : 'まだ休む・また始めるかを考える日 ${m['resume_on']}'}）' : switch (m['action']) {
            'add' => 'アイデアを「いつかやる」に置く依頼',
            'keep' => '「いつかやる」のアイデアを見直した（そのまま）',
            // しまう操作に対応する前の本体では、始めた・やめたは「いつかやる」から外すだけ。
            'start' => repo.intakeFeatures.ideaClose ? 'アイデアを始めた（しまう）' : '「いつかやる」のアイデアを始めた',
            'reopen' => 'しまったアイデアを戻す依頼',
            _ => repo.intakeFeatures.ideaClose ? 'アイデアをしまう依頼' : '「いつかやる」のアイデアをやめた',
          }}: ${repo._somedayTargetTitle(m['target'] as String, m['target_id'] as String)}';
  },
  accept: (repo, read, r, ack, input) {
    final m = read.m;
    _require(
      r['target'] == m['target'] &&
          r['targetId'] == m['target_id'] &&
          r['action'] == m['action'],
    );
    read.recordId = _ackRecordId(r, 'reviewId', 'SDR');
  },
  apply: (repo, read, scan) =>
      repo._somedayReviewRequest(read.item, read.m, read.recordId),
  words: _noWords,
);

/// 週次レビューを見直した報告。本文は空で、見直した日だけを送る。
final _weeklyReviewKind = _IntakeKind(
  const ['weekly-review'],
  check: (repo, m, doc) =>
      _require(_confirmedEmpty(m, doc) && validScheduleDate(m['on'])),
  title: (repo, read) => '週次レビューを見直した（${read.m['on']}）',
  accept: (repo, read, r, ack, input) {
    _require(r['on'] == read.m['on']);
    read.recordId = _ackRecordId(r, 'weeklyReviewId', 'WRV');
  },
  apply: (repo, read, scan) =>
      repo._weeklyReviewRequest(read.item, read.recordId),
  words: _noWords,
);

/// 1日の締め（本文は明日へのひとこと。なければ空）と、表示中のひとことを消す依頼（本文は空）。
final _dayCloseKind = _IntakeKind(
  const ['day-close'],
  check: (repo, m, doc) {
    final note = normalizeDayNote(doc.body);
    _require(
      m['confirmed'] == true &&
          (m['action'] == 'close'
              ? validScheduleDate(m['on']) &&
                    !m.containsKey('close_id') &&
                    (note == null || validDayNote(note))
              : m['action'] == 'dismiss' &&
                    !m.containsKey('on') &&
                    m['close_id'] is String &&
                    RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$')
                        .hasMatch(m['close_id']) &&
                    doc.body.trim().isEmpty),
    );
  },
  title: (repo, read) {
    final m = read.m, note = normalizeDayNote(read.doc.body);
    return m['action'] == 'dismiss'
        ? '「明日の自分へ」を消す依頼'
        : '1日の締め（${m['on']}）${note == null ? '' : ': ${clip(note.replaceAll('\n', ' / '), 60)}'}';
  },
  accept: (repo, read, r, ack, input) {
    _require(r['action'] == read.m['action']);
    read.recordId = _ackRecordId(r, 'dayCloseId', 'DAY');
  },
  apply: (repo, read, scan) {
    final item = read.item;
    if (item.state == 'waiting' ||
        (item.state == 'accepted' &&
            !repo._dayCloseIds.contains(read.recordId))) {
      // 新しい依頼を後に数える（同じ端末から続けて送った依頼は、最後の依頼を待つ）。
      final previous = repo.dayCloseRequestId;
      if (previous == null || previous.compareTo(item.id) < 0) {
        repo.dayCloseRequestId = item.id;
        final at = item.at;
        repo.pendingDayClose = read.m['action'] == 'dismiss' || at == null
            ? null
            : DayClose(
                item.id,
                read.m['on'] as String,
                normalizeDayNote(read.doc.body),
                at,
              );
      }
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。締めの記録の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = read.m['action'] == 'dismiss'
          ? 'ひとことを消しました。'
          : '締めをMac miniが記録しました。';
    }
  },
  words: _bodyWords,
);

/// 月・年のひとことを残す依頼（本文がひとこと。空なら、前に書いたひとことを消す）。
final _periodNoteKind = _IntakeKind(
  const ['period-note'],
  check: (repo, m, doc) => _require(
    m['confirmed'] == true && validPeriod(m['period']),
  ),
  title: (repo, read) {
    final label = periodLabel(read.m['period']),
        note = normalizeDayNote(read.doc.body);
    return note == null
        ? '$labelのひとことを消す依頼'
        : '$labelのひとこと: ${clip(note.replaceAll('\n', ' / '), 60)}';
  },
  accept: (repo, read, r, ack, input) {
    _require(r['period'] == read.m['period']);
    read.recordId = _ackRecordId(r, 'periodNoteId', 'PN');
  },
  apply: (repo, read, scan) => repo._periodNoteRequest(
    read.item,
    read.m['period'],
    normalizeDayNote(read.doc.body),
    read.recordId,
  ),
  words: _bodyWords,
);

/// 2つのアイデアを束ねる・別の話とする依頼。同じ組への判断は最後の依頼だけが有効なので、反映待ちは読み終えてから決める。
final _ideaLinkKind = _IntakeKind(
  const ['idea-link'],
  check: (repo, m, doc) {
    final ids = m['idea_ids'], hashes = m['idea_hashes'];
    _require(
      _confirmedEmpty(m, doc) &&
          ids is List &&
          ids.length == 2 &&
          ids.every((i) => i is String && ideaIdPattern.hasMatch(i)) &&
          ids[0] != ids[1] &&
          hashes is List &&
          hashes.length == 2 &&
          hashes.every(_isSha256) &&
          ideaLinkActions.contains(m['action']),
    );
  },
  title: (repo, read) {
    final m = read.m, ids = m['idea_ids'] as List;
    return '${m['action'] == 'link' ? 'アイデアを束ねる依頼' : 'アイデアを別の話とする依頼'}: ${repo._ideaTitle(ids[0])} / ${repo._ideaTitle(ids[1])}';
  },
  accept: (repo, read, r, ack, input) {
    _require(r['action'] == read.m['action']);
    read.recordId = _ackRecordId(r, 'linkId', 'ILNK');
    read.item.detail = read.m['action'] == 'link'
        ? 'Mac miniがアイデアを束ねました。'
        : 'Mac miniが別の話として記録しました。';
  },
  apply: (repo, read, scan) =>
      scan.ideaLinks.add((read.item, read.m, read.recordId)),
  words: _noWords,
);

/// 今週の気づきへの反応（反応を外す依頼も含む）。反映待ちは読み終えてからまとめて決める。
final _insightReactionKind = _IntakeKind(
  const ['insight-reaction'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['run_id'] is String &&
        HubRepository._insightRunId.hasMatch(m['run_id']) &&
        m['item_key'] is String &&
        HubRepository._insightKey.hasMatch(m['item_key']) &&
        insightReactions.contains(m['reaction']),
  ),
  title: (repo, read) {
    final m = read.m;
    return '今週の気づきへの反応（${insightReactionLabels[m['reaction']] ?? '反応を外す'}）: ${repo._insightTitle(m['run_id'], m['item_key'])}';
  },
  accept: (repo, read, r, ack, input) {
    final m = read.m;
    _require(
      r['runId'] == m['run_id'] &&
          r['itemKey'] == m['item_key'] &&
          r['reaction'] == m['reaction'],
    );
    read.recordId = _ackRecordId(r, 'reactionId', 'IRX');
    read.item.detail = 'Mac miniが反応を記録しました。';
  },
  apply: (repo, read, scan) =>
      scan.reactions.add((read.item, read.m, read.recordId)),
  words: _noWords,
);
