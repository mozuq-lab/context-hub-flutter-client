part of '../../repository.dart';

// 次の一手・未解決の項目への報告と印（期日・手間の目安・札・連絡待ち・手順など）。

/// 完了・解決・未解決へ戻す・誤りとして外す報告。
final _itemResolutionKind = _IntakeKind(
  const ['item-resolution'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m) &&
        const ['resolve', 'reopen', 'exclude'].contains(m['action']) &&
        (m['action'] == 'exclude'
            ? exclusionReasons.contains(m['reason']) &&
                  (!m.containsKey('note') || validExclusionNote(m['note'])) &&
                  validExclusionLine(m['reason'], m['not_doing_line'])
            : !m.containsKey('reason') &&
                  !m.containsKey('note') &&
                  !m.containsKey('not_doing_line')) &&
        // 決めて解決にするときの、選んだ選択肢の名前か自分で書いた決めたこと（どちらか1つ）と、理由（解決のときだけ）。
        (m.containsKey('chosen') || m.containsKey('decided')
            ? m['action'] == 'resolve' &&
                  !(m.containsKey('chosen') && m.containsKey('decided')) &&
                  (m.containsKey('chosen')
                      ? validOptionText(m['chosen'], 1000)
                      : validDecidedText(m['decided'], 1000)) &&
                  (!m.containsKey('decision_reason') ||
                      validOptionText(m['decision_reason'], 1000))
            : !m.containsKey('decision_reason')) &&
        // 未解決を解決にするときに付ける答え合わせの日（解決のときだけ）。
        (!m.containsKey('check_on') ||
            (m['action'] == 'resolve' && validScheduleDate(m['check_on']))),
  ),
  title: (repo, read) {
    final m = read.m;
    final check = m['check_on'] is String ? '（答え合わせ ${m['check_on']}）' : '';
    if (m['chosen'] ?? m['decided'] case final String what) {
      return '「$what」に決めた報告$check: ${repo._itemTitle(m['project_id'], m['item_key'])}';
    }
    if (check.isNotEmpty) {
      return '決まった報告$check: ${repo._itemTitle(m['project_id'], m['item_key'])}';
    }
    final item = repo._itemOf(m['project_id'], m['item_key']);
    // 断る依頼では外せない候補は、「もう古い」として外している。画面で押したのは「やらない」なので、断る依頼と同じ見出しにする。
    if (m['action'] == 'exclude' &&
        m['reason'] == 'outdated' &&
        item != null &&
        repo._candidateItem(m['project_id'], item)) {
      return '候補に「やらない」: ${repo._itemTitle(m['project_id'], m['item_key'])}';
    }
    return '${m['action'] == 'resolve'
        ? switch (item) {
            null => '片付けた',
            _ when item.repeating => '繰り返しをやめる',
            _ => repo.settledQuestion(item) ? '決まった' : '完了',
          }
        : m['action'] == 'exclude' && m['project_id'] == unassignedScope
        ? 'もうやらない'
        : m['action'] == 'exclude'
        ? '外す（${exclusionReasonText(m['reason'], m['not_doing_line'] as String?)}）'
        : '元に戻す'}報告: ${repo._itemTitle(m['project_id'], m['item_key'])}';
  },
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(r['action'] == read.m['action']);
  },
  apply: (repo, read, scan) =>
      repo._itemRequest(read.item, read.m, read.recordId),
  record: (_, r) => _ackRecordId(r, 'resolutionId', 'RES'),
  reverse: (repo, read) => repo._reopenReversal(read),
  // 完了だけの報告は文を持たない。決めた理由・外した理由は、消えると書き直しになる。
  words: (m, _) => _wordsIn(m, const [
    'chosen',
    'decided',
    'decision_reason',
    'note',
    'not_doing_line',
  ]),
);

String _hintDismissTitle(HubRepository repo, _IntakeRead read) {
  final m = read.m, item = repo._itemTitle(m['project_id'], m['item_key']);
  return repo._hintAnswered(m, read.recordId)
      ? '「片付いたかも」に「まだ」: $item'
      : '「関係ありそうなメモ」に「関係ない」: $item';
}

/// 「片付いたかも」か「関係ありそうなメモ」を見送る依頼。
final _itemHintDismissKind = _IntakeKind(
  const ['item-hint-dismiss'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m, unassigned: false) &&
        m['input_id'] is String &&
        inputIdPattern.hasMatch(m['input_id']),
  ),
  title: _hintDismissTitle,
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(r['hintInputId'] == read.m['input_id']);
  },
  apply: (repo, read, scan) {
    repo._hintDismissRequest(read.item, read.m);
    // どちらへの答えかは、受け取られた後なら、見送りの記録のIDで確かに見分けられる。
    if (read.recordId != null) read.item.title = _hintDismissTitle(repo, read);
  },
  record: (_, r) => _ackRecordId(r, 'dismissalId', 'HDM'),
  reverse: (repo, read) => repo._answerReversal(read, AnswerKind.hint),
  words: _noWords,
);

/// 連絡待ちの「返事が来たかも」を「違う」とする依頼（そのメモについてだけ見送る。項目は連絡待ちのまま）。
final _itemWaitReplyKind = _IntakeKind(
  const ['item-wait-reply'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m) &&
        m['action'] == 'dismiss' &&
        m['input_id'] is String &&
        inputIdPattern.hasMatch(m['input_id']),
  ),
  // 受領結果の`inputId`は返事らしいメモで、この依頼の入力ではない（整理の進み具合で状態を変えない）。
  resultInput: false,
  title: (repo, read) =>
      '「返事が来たかも」に「返事ではない」: ${repo._itemTitle(read.m['project_id'], read.m['item_key'])}',
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(r['inputId'] == read.m['input_id']);
  },
  apply: (repo, read, scan) => repo._waitReplyDismissRequest(read.item, read.m),
  record: (_, r) => _ackRecordId(r, 'dismissalId', 'WREP'),
  reverse: (repo, read) => repo._answerReversal(read, AnswerKind.waitReply),
  words: _noWords,
);

/// 定例の今回を完了・見送りにする依頼。
final _itemOccurrenceKind = _IntakeKind(
  const ['item-occurrence'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m) &&
        occurrenceActions.contains(m['action']) &&
        validScheduleDate(m['due']),
  ),
  title: (repo, read) {
    final m = read.m;
    return '繰り返しの「${occurrenceActionLabels[m['action']]}」（期日 ${m['due']}）: ${repo._itemTitle(m['project_id'], m['item_key'])}';
  },
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(
      r['action'] == read.m['action'] && validScheduleDate(r['nextDue']),
    );
    read
      ..nextDue = r['nextDue'] as String
      ..received = timestamp(ack['received_at']);
  },
  apply: (repo, read, scan) =>
      repo._occurrenceRequest(read.item, read.m, read.nextDue, read.received),
  record: (_, r) => _ackRecordId(r, 'occurrenceId', 'OCC'),
  reverse: (repo, read) => repo._answerReversal(read, AnswerKind.round),
  words: _noWords,
);

/// 項目の印（期日・手間の目安・札など）の依頼の定義。どれも変更後の全体を送り、本体の記録が反映されたNOWの
/// 項目一覧が同期されるまで反映待ちにする（`_itemRequest`）。[records]は本体が書く記録の種類（受領の記録IDの接頭辞と、
/// 反映を確かめる作成時刻に使う）。[unassigned]ならプロジェクト未定の置き場も指せる。
/// [words]は、依頼に入っている、本人の書いた文（文を持たない印は[_noWords]）。
_IntakeKind _itemMarkKind(
  String operation, {
  required bool Function(Map<String, dynamic> m) valid,
  required _Words words,
  required String Function(HubRepository repo, Map<String, dynamic> m) label,
  required String idField,
  required _ItemMarkRecords records,
  required Map<String, String> Function(HubRepository repo) outstanding,
  required String what,
  bool unassigned = true,
}) => _IntakeKind(
  [operation],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m, unassigned: unassigned) &&
        valid(m),
  ),
  title: (repo, read) =>
      '${label(repo, read.m)}: ${repo._itemTitle(read.m['project_id'], read.m['item_key'])}',
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    read.recordId = _ackRecordId(r, idField, records.prefix);
  },
  apply: (repo, read, scan) => repo._itemRequest(
    read.item,
    read.m,
    read.recordId,
    times: repo._markTimes[records]!,
    outstanding: outstanding(repo),
    what: what,
  ),
  words: words,
);

/// 期日・次に見直す日・定例の繰り返し。
final _itemScheduleKind = _itemMarkKind(
  'item-schedule',
  words: _noWords,
  valid: (m) =>
      m.containsKey('due') &&
      m.containsKey('review_after') &&
      (m['due'] == null || validScheduleDate(m['due'])) &&
      (m['review_after'] == null || validScheduleDate(m['review_after'])) &&
      (m['repeat'] == null ||
          (m['due'] != null && _validRepeatRequest(m['repeat']))) &&
      (m['firmness'] == null ||
          (m['due'] != null && dueFirmnesses.contains(m['firmness']))),
  label: (repo, m) => m['due'] == null && m['review_after'] == null
      ? '日付を外す依頼'
      : '日付の依頼（${[if (m['due'] != null) '期日 ${m['due']}${m['repeat'] is Map ? '・${_repeatLabelOf(m['repeat'])}' : ''}${m['firmness'] is String && dueFirmnessLabels.containsKey(m['firmness']) ? '・${dueFirmnessLabels[m['firmness']]}' : ''}', if (m['review_after'] != null) '見直す日 ${m['review_after']}'].join('・')}）',
  idField: 'scheduleId',
  records: _scheduleRecords,
  outstanding: (repo) => repo._outstandingSchedules,
  what: '日付',
);

/// 手間の目安。
final _itemEffortKind = _itemMarkKind(
  'item-effort',
  words: _noWords,
  valid: (m) =>
      m.containsKey('effort') &&
      (m['effort'] == null || itemEfforts.contains(m['effort'])),
  label: (repo, m) => m['effort'] == null
      ? '手間の目安を外す依頼'
      : '手間の目安の依頼（${itemEffortLabels[m['effort']]}）',
  idField: 'effortId',
  records: _effortRecords,
  outstanding: (repo) => repo._outstandingEfforts,
  what: '手間の目安',
);

/// 場所・道具の札（変更後の全体。nullは外す）。
final _itemContextsKind = _itemMarkKind(
  'item-contexts',
  words: _noWords,
  valid: (m) {
    final value = m['contexts'];
    return m.containsKey('contexts') &&
        (value == null ||
            (value is List &&
                validContextTags([
                  for (final t in value)
                    if (t is String) t else '',
                ])));
  },
  label: (repo, m) => m['contexts'] == null
      ? '場所・道具の札を外す依頼'
      : '場所・道具の札の依頼（${contextsLabel(List<String>.from(m['contexts'] as List))}）',
  idField: 'contextId',
  records: _contextRecords,
  outstanding: (repo) => repo._outstandingContexts,
  what: '場所・道具の札',
);

/// 次の一手・未解決に添える資料（変更後の全体。nullは外す）。
final _itemReferencesKind = _itemMarkKind(
  'item-references',
  words: (m, _) => _wordsInEach(m['references'], const ['title', 'url']),
  valid: (m) {
    final value = m['references'];
    if (!m.containsKey('references')) return false;
    if (value == null) return true;
    if (value is! List) return false;
    final list = value.map(ItemReference.tryParse).toList();
    return !list.contains(null) &&
        validItemReferences(list.cast<ItemReference>());
  },
  label: (repo, m) => m['references'] == null
      ? '資料を外す依頼'
      : '資料の依頼（${(m['references'] as List).length}件）',
  idField: 'referenceId',
  records: _itemReferenceRecords,
  outstanding: (repo) => repo._outstandingItemReferences,
  what: '資料',
);

/// 連絡待ち（相手・頼んだ日。nullは外す）。
final _itemWaitKind = _itemMarkKind(
  'item-wait',
  words: (m, _) => _wordsIn(m['waiting'], const ['who']),
  valid: (m) {
    final value = m['waiting'];
    return m.containsKey('waiting') &&
        (value == null ||
            (value is Map &&
                validScheduleDate(value['since']) &&
                (value['who'] == null || validWaitWho(value['who'])) &&
                value.keys.every((k) => k == 'since' || k == 'who')));
  },
  label: (repo, m) {
    final value = m['waiting'];
    return value == null
        ? '返事待ちを外す依頼'
        : '返事待ちの依頼（${(value as Map)['who'] == null ? '' : '相手: ${value['who']}・'}頼んだ日 ${value['since']}）';
  },
  idField: 'waitId',
  records: _waitRecords,
  outstanding: (repo) => repo._outstandingWaits,
  what: '返事待ち',
);

/// 「いつかやる」の依頼が頼むこと。
enum _SomedayMove {
  /// 「いつかやる」へ移す。
  move('「いつかやる」へ移す依頼', '「いつかやる」へ移すこと'),

  /// 見直したが、このまま置く。
  keep('「いつかやる」を見直した（そのまま）', '「このまま置く」'),

  /// 元の欄へ戻す（いまやる）。
  back('「いつかやる」から戻す依頼', '「いまやる」');

  const _SomedayMove(this.title, this.name);

  /// 送ったものの一覧の題と、「…は、まだ反映されていません。」と言うときの名前。
  final String title, name;

  static _SomedayMove of(Map<String, dynamic> m) => switch (m['someday']) {
    {'since': final since, 'reviewed': final seen?} when seen != since => keep,
    null => back,
    _ => move,
  };
}

/// 「いつかやる」へ移す・見直した・戻す（nullは戻す）。
final _itemSomedayKind = _itemMarkKind(
  'item-someday',
  words: _noWords,
  valid: (m) {
    final value = m['someday'];
    return m.containsKey('someday') &&
        (value == null ||
            (value is Map &&
                validScheduleDate(value['since']) &&
                (value['reviewed'] == null ||
                    validScheduleDate(value['reviewed'])) &&
                value.keys.every((k) => k == 'since' || k == 'reviewed')));
  },
  label: (repo, m) => _SomedayMove.of(m).title,
  idField: 'somedayId',
  records: _somedayRecords,
  outstanding: (repo) => repo._outstandingSomedays,
  what: '「いつかやる」',
);

/// 手順の依頼のうち、今までになかった手順の文。「ここまで済み」を進めただけなら、文は前の記録に残っている。
List<String> _newSteps(Map<String, dynamic> m, MarkdownDocument _) {
  final known = {...?ItemSteps.tryParse(m['expected'])?.items};
  return [
    for (final step in ItemSteps.tryParse(m['steps'])?.items ?? const [])
      if (!known.contains(step)) step,
  ];
}

/// 大きな次の一手の手順（変更後の全体と、本人が見ていた手順。nullは外す）。
final _itemStepsKind = _itemMarkKind(
  'item-steps',
  words: _newSteps,
  valid: (m) =>
      m.containsKey('steps') &&
      (m['steps'] == null || ItemSteps.tryParse(m['steps']) != null) &&
      m.containsKey('expected') &&
      (m['expected'] == null || ItemSteps.tryParse(m['expected']) != null),
  label: (repo, m) => switch (ItemSteps.tryParse(m['steps'])) {
    null => '手順を外す依頼',
    final next => '手順の依頼（${next.items.length}つのうち${next.done}つ済み）',
  },
  idField: 'stepsId',
  records: _stepRecords,
  outstanding: (repo) => repo._outstandingSteps,
  what: '手順',
);

/// 先に済ませること。afterは変更後の全体（先の項目の置き場とキー）で、nullは外す依頼。付けられるのはプロジェクトの項目だけ。
final _itemBlocksKind = _itemMarkKind(
  'item-blocks',
  unassigned: false,
  words: _noWords,
  valid: (m) {
    final value = m['after'];
    return m.containsKey('after') &&
        (value == null ||
            (value is List &&
                value.isNotEmpty &&
                value.length <= itemBlocksMax &&
                value.every(
                  (a) =>
                      a is Map &&
                      a.length == 2 &&
                      a['project_id'] is String &&
                      (a['project_id'] == unassignedScope ||
                          projectIdPattern.hasMatch(a['project_id'])) &&
                      _isSha256(a['item_key']),
                )));
  },
  label: (repo, m) => m['after'] == null
      ? '先に済ませることを外す依頼'
      : '先に済ませることの依頼（${(m['after'] as List).length}件）',
  idField: 'blocksId',
  records: _blockRecords,
  outstanding: (repo) => repo._outstandingBlocks,
  what: '先に済ませること',
);

/// 取りかかり中の印（始めた日とどこまで進んだかのひとこと）か、印を外すnull。
bool _progressShape(Object? v) =>
    v == null ||
    (v is Map &&
        validScheduleDate(v['since']) &&
        // ひとことの上限は対応表で変わりうるので、ここでは項目一覧と同じく広めに確かめる。
        (v['note'] == null || validProgressNote(v['note'], 200)) &&
        v.keys.every((k) => k == 'since' || k == 'note'));

/// 取りかかり中（変更後の全体と、本人が見ていた今の印）。
final _itemProgressKind = _itemMarkKind(
  'item-progress',
  // 手がかりを変えていなければ、文は前の記録に残っている。
  words: (m, _) => [
    for (final note in _wordsIn(m['progress'], const ['note']))
      if (!_wordsIn(m['expected'], const ['note']).contains(note)) note,
  ],
  valid: (m) =>
      m.containsKey('progress') &&
      m.containsKey('expected') &&
      _progressShape(m['progress']) &&
      _progressShape(m['expected']),
  label: (repo, m) {
    final value = m['progress'];
    return value == null
        ? '取りかかり中をやめる依頼'
        : m['expected'] == null
        ? '取りかかり中にする依頼'
        : 'どこまで進んだかの依頼${(value as Map)['note'] is String ? '（${value['note']}）' : ''}';
  },
  idField: 'progressId',
  records: _progressRecords,
  outstanding: (repo) => repo._outstandingProgress,
  what: '取りかかり中',
);

/// 次に話すこと（登録した人。nullは外す）。
final _itemAgendaKind = _itemMarkKind(
  'item-agenda',
  words: _noWords,
  valid: (m) {
    final value = m['person'];
    return m.containsKey('person') &&
        (value == null || (value is String && personIdPattern.hasMatch(value)));
  },
  label: (repo, m) {
    final value = m['person'];
    return value == null
        ? '「次に話すこと」から外す依頼'
        : '「次に話すこと」の依頼（相手: ${repo.people[value]?.name ?? value}）';
  },
  idField: 'agendaId',
  records: _agendaRecords,
  outstanding: (repo) => repo._outstandingAgendas,
  what: '次に話すこと',
);

/// 頼まれたことの印（頼まれた日と、登録した人のIDか名前のどちらか1つ）か、印を外すnull。
bool _promiseShape(Object? v) =>
    v == null ||
    (v is Map &&
        validScheduleDate(v['since']) &&
        v.keys.every((k) => k == 'since' || k == 'person' || k == 'who') &&
        (v['person'] == null) != (v['who'] == null) &&
        (v['person'] == null ||
            (v['person'] is String && personIdPattern.hasMatch(v['person']))) &&
        (v['who'] == null || validWaitWho(v['who'])));

/// 頼まれたこと（相手と頼まれた日。nullは外す）。相手の名前は依頼の一覧に出す（端末の中だけ）。
final _itemPromiseKind = _itemMarkKind(
  'item-promise',
  words: (m, _) => _wordsIn(m['promise'], const ['who']),
  valid: (m) => m.containsKey('promise') && _promiseShape(m['promise']),
  label: (repo, m) {
    final value = m['promise'];
    if (value is! Map) return '「頼まれたこと」から外す依頼';
    final person = value['person'];
    final from = person is String
        ? repo.people[person]?.name ?? person
        : value['who'];
    return '「頼まれたこと」の依頼（相手: $from・頼まれた日 ${value['since']}）';
  },
  idField: 'promiseId',
  records: _promiseRecords,
  outstanding: (repo) => repo._outstandingPromises,
  what: '頼まれたこと',
);

/// AIに任せる印（任せた日・相手のAI・ひとこと）か、印を外すnull。文字数の上限は対応表で変わりうるので、ここでは本体の既定で確かめる。
bool _delegationShape(Object? v) =>
    v == null ||
    (v is Map &&
        validScheduleDate(v['since']) &&
        v.keys.every((k) => k == 'since' || k == 'to' || k == 'note') &&
        (v['to'] == null || validDelegationText(v['to'], 200)) &&
        (v['note'] == null || validDelegationText(v['note'], 1000)));

/// AIに任せる（nullは外す）。
final _itemDelegationKind = _itemMarkKind(
  'item-delegation',
  words: (m, _) => _wordsIn(m['delegation'], const ['to', 'note']),
  valid: (m) =>
      m.containsKey('delegation') && _delegationShape(m['delegation']),
  label: (repo, m) {
    final value = m['delegation'];
    if (value is! Map) return '「AIに任せる」をやめる依頼';
    return 'AIに任せる依頼（${[if (value['to'] is String) '相手: ${value['to']}', '任せた日 ${value['since']}'].join('・')}）';
  },
  idField: 'delegationId',
  records: _delegationRecords,
  outstanding: (repo) => repo._outstandingDelegations,
  what: 'AIに任せる',
);

/// 任されたAIが残す質問（MCPのcontexthub_ask_ownerが書く。本人の確認を経ないので`confirmed`はない）。このアプリは書かない。
final _itemQuestionKind = _IntakeKind(
  const ['item-question'],
  check: (repo, m, doc) {
    final choices = m['choices'], tool = m['tool'];
    _require(
      doc.body.trim().isEmpty &&
          _itemTarget(m) &&
          validDelegationText(m['question'], 1000) &&
          (choices == null ||
              (choices is List &&
                  choices.isNotEmpty &&
                  choices.length <= 20 &&
                  choices.every((c) => validDelegationText(c, 1000)))) &&
          (tool == null || validDelegationText(tool, 200)),
    );
  },
  title: (repo, read) =>
      'AIからの質問「${clip(read.m['question'] as String, 60)}」: ${repo._itemTitle(read.m['project_id'], read.m['item_key'])}',
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    read.recordId = _ackRecordId(r, 'questionId', _questionRecords.prefix);
  },
  // 質問の反映待ちは項目の操作を止めないので、項目ごとには覚えない。
  apply: (repo, read, scan) => repo._itemRequest(
    read.item,
    read.m,
    read.recordId,
    times: repo._markTimes[_questionRecords]!,
    outstanding: {},
    what: 'AIからの質問',
  ),
  words: _noWords,
);

/// AIからの質問に答える（answer。答えは本文）か、質問を取り下げる（dismiss。本文は空）依頼。
final _itemAnswerKind = _IntakeKind(
  const ['item-answer'],
  check: (repo, m, doc) => _require(
    m['confirmed'] == true &&
        _itemTarget(m) &&
        m['question_id'] is String &&
        questionIdPattern.hasMatch(m['question_id']) &&
        switch (m['action']) {
          'dismiss' => doc.body.trim().isEmpty,
          'answer' =>
            parseQuestionAnswer(doc.body, maxChars: 10000, maxLines: 1000) !=
                null,
          _ => false,
        },
  ),
  title: (repo, read) {
    final m = read.m;
    final what = m['action'] == 'dismiss'
        ? 'AIからの質問に「答えなくてよい」'
        : 'AIからの質問への答え「${clip(read.doc.body.trim().replaceAll(RegExp(r'\s+'), ' '), 40)}」';
    return '$what: ${repo._itemTitle(m['project_id'], m['item_key'])}';
  },
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(
      r['questionId'] == read.m['question_id'] &&
          r['state'] ==
              (read.m['action'] == 'dismiss' ? 'dismissed' : 'answered') &&
          r['deduped'] is bool,
    );
    read.received = timestamp(ack['received_at']);
  },
  apply: (repo, read, scan) => repo._answerRequest(read.item, read),
  words: _bodyWords,
);

/// 期日の依頼の繰り返し（定例）。日にちの指定（day）は本体が期日から決めるので、依頼には含めない。
bool _validRepeatRequest(Object? value) {
  try {
    RepeatRule.parse(value);
    return value is Map && !value.containsKey('day');
  } catch (_) {
    return false;
  }
}

String _repeatLabelOf(Object? value) {
  try {
    return RepeatRule.parse(value).label;
  } catch (_) {
    return '繰り返し';
  }
}

/// 続いていない定例を「そのまま」にする依頼（間隔も繰り返しも変えない。本文は空）。
final _itemRoundKeepKind = _itemMarkKind(
  'item-round-keep',
  words: _noWords,
  valid: (m) => true,
  label: (repo, m) => '続いていない繰り返しを「そのまま」にする依頼',
  idField: 'keepId',
  records: _roundKeepRecords,
  outstanding: (repo) => repo._outstandingRoundKeeps,
  what: '繰り返しの「そのまま」',
);

/// プロジェクトの節目への振り分け（nullは外す）。節目はプロジェクトのものなので、プロジェクト未定の行動は指せない。
final _itemMilestoneKind = _itemMarkKind(
  'item-milestone',
  unassigned: false,
  words: _noWords,
  valid: (m) {
    final value = m['milestone'];
    return m.containsKey('milestone') &&
        (value == null ||
            (value is String && milestoneIdPattern.hasMatch(value)));
  },
  label: (repo, m) {
    final value = m['milestone'];
    if (value == null) return '節目から外す依頼';
    final title = repo._milestones[m['project_id']]?.milestones
        .where((x) => x.id == value)
        .firstOrNull
        ?.title;
    return '節目に入れる依頼（${title ?? value}）';
  },
  idField: 'itemMilestoneId',
  records: _itemMilestoneRecords,
  outstanding: (repo) => repo._outstandingItemMilestones,
  what: '節目への振り分け',
);

/// 未解決に並べる選択肢（変更後の並びの全体。nullは外す）。文字数の上限は対応表で変わりうるので、ここでは数と形を確かめる。
final _itemOptionsKind = _itemMarkKind(
  'item-options',
  words: (m, _) => _wordsInEach(m['options'], const ['label', 'pros', 'cons']),
  valid: (m) {
    final v = m['options'];
    if (!m.containsKey('options')) return false;
    if (v == null) return true;
    if (v is! List) return false;
    final list = <ItemOption>[];
    for (final o in v) {
      if (o is! Map ||
          !o.keys.every((k) => k == 'label' || k == 'pros' || k == 'cons') ||
          o['label'] is! String) {
        return false;
      }
      list.add(
        ItemOption(
          o['label'] as String,
          pros: o['pros'] is String ? o['pros'] as String : null,
          cons: o['cons'] is String ? o['cons'] as String : null,
        ),
      );
    }
    return validOptionList(list, labelMax: 1000, noteMax: 1000);
  },
  label: (repo, m) {
    final value = m['options'];
    return value is List
        ? '選択肢の依頼（${[for (final o in value) (o as Map)['label']].join('・')}）'
        : '選択肢を外す依頼';
  },
  idField: 'optionsId',
  records: _optionsRecords,
  outstanding: (repo) => repo._outstandingOptions,
  what: '選択肢',
  unassigned: false,
);

/// ほぼ同じ行として本体がまとめた行（方針の候補を含む）を分けて、元の欄へ戻す依頼。
final _itemUnfoldKind = _IntakeKind(
  const ['item-unfold'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['project_id'] is String &&
        (m['project_id'] == policyFoldScope
            ? m['item_key'] is String &&
                  RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(m['item_key'])
            : _itemTarget(m)),
  ),
  title: (repo, read) {
    final text = repo._unfoldTitle(
      read.m['project_id'] as String,
      read.m['item_key'] as String,
    );
    return text.isEmpty ? '似た行を分ける' : '似た行を分ける: $text';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['scope'] == read.m['project_id'] && r['key'] == read.m['item_key'],
    );
    _ackRecordId(r, 'unfoldId', 'UNF');
  },
  resultInput: false,
  apply: (repo, read, scan) => repo._unfoldRequest(read.item, read.m),
  words: _noWords,
);

/// AIの候補を「やらない」と断る・断った候補を戻す依頼（1件ずつ・まとめて）。
final _candidateDeclineKind = _IntakeKind(
  const ['candidate-decline'],
  check: (repo, m, doc) {
    _require(
      _confirmedEmpty(m, doc) &&
          const ['decline', 'restore'].contains(m['action']),
    );
    _candidateTargets(m['candidates']);
  },
  title: (repo, read) => repo._candidateDeclineTitle(read.m),
  accept: (repo, read, r, ack, input) {
    final asked = _candidateTargets(read.m['candidates']),
        skipped = {
          for (final (i, t) in _candidateTargets(
            r['skipped'],
            empty: true,
          ).indexed)
            t: '${((r['skipped'] as List)[i] as Map)['cause']}',
        },
        answered = {..._candidateTargets(r['candidates']), ...skipped.keys};
    // 当てはまらない候補は飛ばされる。断った候補と飛ばした候補を合わせると、依頼と同じ候補になる。
    _require(
      r['action'] == read.m['action'] &&
          answered.length == asked.length &&
          answered.containsAll(asked),
    );
    read.skipped = skipped;
  },
  resultInput: false,
  apply: (repo, read, scan) => scan.candidateDeclines.add(read),
  record: (_, r) => _ackRecordId(r, 'declineId', 'CDC'),
  reverse: (repo, read) => repo._restoreReversal(read),
  words: _noWords,
);

/// 反映された答えを取り消す依頼。取り消せるのは、方針の候補・プロジェクト案を外した答え、「片付いたかも」「返事が来たかも」を見送った答え、
/// 繰り返しの回、答え合わせの答え。
final _answerUndoKind = _IntakeKind(
  const ['answer-undo'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['answer_id'] is String &&
        answerIdPattern.hasMatch(m['answer_id']),
  ),
  // 何についての答えかは、元の依頼を読んでから付ける（_answerUndoRequests）。
  title: (repo, read) => '答えを元に戻す',
  accept: (repo, read, r, ack, input) {
    final id = read.m['answer_id'] as String, due = r['due'];
    _require(
      r['answerId'] == id &&
          r['kind'] == AnswerKind.of(id).code &&
          r['deduped'] is bool &&
          (due == null || validScheduleDate(due)),
    );
    read.nextDue = due as String?;
    if (r case {
      'projectId': final String scope,
      'itemKey': final String key,
    }) {
      read.place = (scope: scope, key: key);
    }
  },
  resultInput: false,
  refused: (read, error) => read.refusal = error,
  apply: (repo, read, scan) => scan.answerUndos.add(read),
  words: _noWords,
);

/// 依頼と受領結果の、候補の並び（`{project_id, item_key}`。重なりのないもの）。形が合わなければ[FormatException]を投げる。
Set<CandidateTarget> _candidateTargets(Object? list, {bool empty = false}) {
  _require(list is List && (empty || list.isNotEmpty) && list.length <= 1000);
  final out = <CandidateTarget>{};
  for (final t in list as List) {
    _require(
      t is Map &&
          _itemTarget({
            'project_id': t['project_id'],
            'item_key': t['item_key'],
          }) &&
          out.add((
            scope: t['project_id'] as String,
            key: t['item_key'] as String,
          )),
    );
  }
  return out;
}

/// 決めたことの答え合わせに答える依頼（よかった・まずかった・まだ分からない。まだ分からないは次に確かめる日を付ける）。
final _itemDecisionCheckKind = _IntakeKind(
  const ['item-decision-check'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        _itemTarget(m, unassigned: false) &&
        m['resolution_id'] is String &&
        RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['resolution_id']) &&
        decisionCheckOutcomes.contains(m['outcome']) &&
        (m['outcome'] == 'unsure'
            ? validScheduleDate(m['check_on'])
            : !m.containsKey('check_on')) &&
        (!m.containsKey('note') ||
            (m['note'] is String && validDecisionCheckNote(m['note'], 1000))),
  ),
  title: (repo, read) {
    final m = read.m;
    final outcome = decisionCheckOutcomeLabels[m['outcome']];
    return '答え合わせ（$outcome${m['check_on'] is String ? '・次は${m['check_on']}' : ''}）: ${repo._itemTitle(m['project_id'], m['item_key'])}';
  },
  accept: (repo, read, r, ack, input) {
    _ackSameItem(r, read.m);
    _require(
      r['resolutionId'] == read.m['resolution_id'] &&
          r['outcome'] == read.m['outcome'],
    );
  },
  resultInput: false,
  apply: (repo, read, scan) =>
      repo._decisionCheckRequest(read.item, read.m, read.recordId),
  // 受領結果には、答えた決めごとの記録（`resolutionId`）も入っている。
  record: (_, r) => _ackRecordId(r, 'decisionCheckId', 'DCK'),
  reverse: (repo, read) => repo._answerReversal(read, AnswerKind.check),
  words: (m, _) => _wordsIn(m, const ['note']),
);

/// 決めたことの一覧へ入れる・外す依頼と、前に決めた問いと似ている未解決への返事（考え直す・別の問い・前の結論のまま）。
final _itemDecisionMarkKind = _IntakeKind(
  const ['item-decision-mark'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['project_id'] is String &&
        projectIdPattern.hasMatch(m['project_id']) &&
        m['resolution_id'] is String &&
        resolutionIdPattern.hasMatch(m['resolution_id']) &&
        decisionMarkActions.contains(m['action']) &&
        (decisionReplyActions.contains(m['action'])
            ? _isSha256(m['item_key'])
            : !m.containsKey('item_key')),
  ),
  title: (repo, read) {
    final m = read.m, label = decisionMarkActionLabels[m['action']];
    if (m['item_key'] case final String key) {
      return '前に決めた問いへの返事（$label）: ${repo._itemTitle(m['project_id'], key)}';
    }
    final list = repo.decisionsFor(repo.resolveProject(m['project_id'])),
        id = m['resolution_id'];
    final question =
        list?.decisions
            .where((d) => d.resolution == id)
            .firstOrNull
            ?.question ??
        list?.plain.where((d) => d.resolution == id).firstOrNull?.question;
    return question == null ? '$label' : '$label: ${clip(question, 80)}';
  },
  accept: (repo, read, r, ack, input) {
    _require(
      r['projectId'] == read.m['project_id'] &&
          r['resolutionId'] == read.m['resolution_id'] &&
          r['action'] == read.m['action'],
    );
    _ackRecordId(r, 'decisionMarkId', 'DMK');
    read.received = timestamp(ack['received_at']);
  },
  resultInput: false,
  apply: (repo, read, scan) =>
      repo._decisionMarkRequest(read.item, read.m, read.received),
  words: _noWords,
);
