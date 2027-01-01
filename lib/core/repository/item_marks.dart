part of '../repository.dart';

/// 項目に付ける印（期日・定例・手間・札・手順・先に済ませること・連絡待ち・取りかかり中・いつかやる）と1日の締めの読み取り。
extension HubRepositoryItemMarks on HubRepository {
  /// 1日の締めの記録（本体のday-closes）を読む。日ごとに最後の締めを残し、消したひとことの締めを控える。
  void _readDayCloses() {
    final pattern = RegExp(
      r'^90_system/day-closes/(DAY-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final closes = <DayClose>[];
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            at == null ||
            j['source'] is! String) {
          throw const FormatException();
        }
        if (j['action'] == 'close') {
          final note = j['note'];
          if (!validScheduleDate(j['on']) ||
              !j.containsKey('note') ||
              (note != null && !validDayNote(note))) {
            throw const FormatException();
          }
          closes.add(
            DayClose(j['id'] as String, j['on'] as String, note as String?, at),
          );
        } else if (j['action'] == 'dismiss') {
          final target = j['close_id'];
          if (target is! String ||
              !RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(target)) {
            throw const FormatException();
          }
          _dismissedDayCloses.add(target);
        } else {
          throw const FormatException();
        }
        _dayCloseIds.add(j['id'] as String);
      } catch (_) {
        _problem(e.key);
      }
    }
    // 記録IDの順（作った順）に並べ、同じ日を締め直したときは最後の締めをその日の締めにする。
    closes.sort((a, b) => a.id.compareTo(b.id));
    final byDate = <String, DayClose>{};
    for (final c in closes) {
      byDate[c.on] = c;
    }
    dayCloses.addAll(
      byDate.values.toList()..sort((a, b) => a.on.compareTo(b.on)),
    );
  }

  /// 反映を待っている、この項目への期日・見直す日の依頼。
  String? scheduleRequestIdFor(String itemKey) =>
      _outstandingSchedules[itemKey];

  /// 反映を待っている、この項目の定例の回を片付ける（完了・見送り）依頼があるか。
  bool roundRequested(String itemKey) => _outstandingRounds.contains(itemKey);

  /// 反映を待っている、この項目への手間の目安の依頼。
  String? effortRequestIdFor(String itemKey) => _outstandingEfforts[itemKey];

  /// 反映を待っている、この項目への手順の依頼。
  String? stepsRequestIdFor(String itemKey) => _outstandingSteps[itemKey];

  /// この項目の最新の手順の記録のID（外した記録を含む）。記録がなければnull。
  String? latestStepsIdFor(String itemKey) =>
      _latestMarkOf(_stepRecords, itemKey);

  /// 反映を待っている、この項目への先に済ませることの依頼。
  String? blocksRequestIdFor(String itemKey) => _outstandingBlocks[itemKey];

  /// この項目の最新の先に済ませることの記録のID（外した記録を含む）。記録がなければnull。
  String? latestBlocksIdFor(String itemKey) =>
      _latestMarkOf(_blockRecords, itemKey);

  /// いま示す明日へのひとこと（本体のcurrentDayNoteと同じ）。いちばん新しい日の締めにひとことがあり、消していなければ、その締め。
  DayClose? get currentDayNote {
    final latest = dayCloses.lastOrNull;
    if (latest == null ||
        latest.note == null ||
        _dismissedDayCloses.contains(latest.id)) {
      return null;
    }
    return latest;
  }

  /// その日の締め（同じ日を締め直したときは最後の締め）。なければnull。
  DayClose? dayCloseOn(String on) =>
      dayCloses.where((c) => c.on == on).firstOrNull;

  /// その日を締めてあるか（反映を待っている締めを含む）。
  bool dayClosed(String on) =>
      pendingDayClose?.on == on || dayCloseOn(on) != null;

  /// 反映を待っている、この項目への場所・道具の札の依頼。
  String? contextsRequestIdFor(String itemKey) =>
      _outstandingContexts[itemKey];

  /// 反映を待っている、この項目への資料の依頼。
  String? itemReferencesRequestIdFor(String itemKey) =>
      _outstandingItemReferences[itemKey];

  /// この項目の最新の資料の記録のID（外した記録を含む）。記録がなければnull。
  String? latestItemReferenceIdFor(String itemKey) =>
      _latestMarkOf(_itemReferenceRecords, itemKey);

  /// この項目の最新の場所・道具の札の記録のID（外した記録を含む）。記録がなければnull。
  String? latestContextIdFor(String itemKey) =>
      _latestMarkOf(_contextRecords, itemKey);

  /// 札を選ぶときの語彙（本人が決めた並び）。反映を待っている変更があればそれを、なければVaultの好み、
  /// どちらもなければ既定の例を使う。
  List<String> get contextVocabulary {
    if (_pendingVocabularies['contexts'] case final pending?) {
      return pending.items;
    }
    final shared = sharedPreferences['contexts'];
    final items = shared == null ? null : contextsValue(shared.value);
    return items ?? defaultContextVocabulary;
  }

  /// 札の語彙の変更が、まだ本体に反映されていない。
  bool get contextVocabularyPending =>
      _pendingVocabularies.containsKey('contexts');

  /// 札の語彙の、知っている最も新しい版の日時（Vaultの記録と反映待ちの変更のうち新しい方）。次の変更はこれより後にする。
  DateTime? get contextVocabularyAt => vocabularyAt('contexts');

  /// 語彙と1日の区切り（好みのまとまり[group]）の、知っている最も新しい版の日時。次の変更はこれより後にする。
  DateTime? vocabularyAt(String group) {
    final shared = sharedPreferences[group]?.updatedAt,
        pending = group == 'day'
        ? _pendingDayStart?.at
        : _pendingVocabularies[group]?.at;
    if (shared == null) return pending;
    if (pending == null) return shared;
    return pending.isAfter(shared) ? pending : shared;
  }

  /// 語彙と、今の項目に付いている札（語彙から外した札を含む）。絞り込みと札を選ぶ画面で使う。
  List<String> get contextTagsInUse {
    final out = [...contextVocabulary];
    // 「次の一手」画面に並ぶ項目（進行中のプロジェクトの、連絡待ち・「いつかやる」でない項目）の札だけを足す。
    void add(NowItemRef i) {
      if (i.resolved || i.waiting || i.someday) return;
      for (final t in i.contexts) {
        if (!out.contains(t)) out.add(t);
      }
    }
    for (final p in projects.values) {
      if (!p.active) continue;
      for (final i in p.nowItems) {
        add(i);
      }
    }
    for (final i in unassignedItems) {
      add(i);
    }
    return out;
  }

  /// 反映を待っている、この項目への連絡待ちの依頼。
  String? waitRequestIdFor(String itemKey) => _outstandingWaits[itemKey];

  /// この項目の最新の連絡待ちの記録のID（外した記録を含む）。記録がなければnull。
  String? latestWaitIdFor(String itemKey) =>
      _latestMarkOf(_waitRecords, itemKey);

  /// [personId]の人と「次に話すこと」にしている、片付いていない項目と置き場（プロジェクトの並び順、プロジェクト未定は最後）。
  /// 統合済みのプロジェクトの項目は統合先の一覧にあるので数えない。完了したプロジェクトの項目は本体の人の一覧と同じく数えない。
  List<({String scope, NowItemRef item})> agendaFor(String personId) => [
    for (final p in orderedProjects)
      if (!p.merged && p.lifecycle != 'done')
        for (final i in p.nowItems)
          if (i.agendaPerson == personId && !promisedBy(i).contains(personId))
            (scope: p.id, item: i),
    for (final i in unassignedItems)
      if (i.agendaPerson == personId && !promisedBy(i).contains(personId))
        (scope: unassignedScope, item: i),
  ];

  /// 「頼まれたこと」の相手にした登録した人のID。登録した人を相手にしたならその人（登録から外した人は除く）、
  /// 名前で書いた相手なら、その名前に名前か呼び名が出てくる人（本体の人の一覧と同じ規則）。印がなければ空。
  List<String> promisedBy(NowItemRef item) =>
      item.promised ? _askers(item.promisePerson, item.promiseWho) : const [];

  List<String> _askers(Object? person, Object? who) => person != null
      ? [if (people.containsKey(person)) person as String]
      : [
          if (who is String)
            for (final p in orderedPeople)
              if (mentionsPerson(who, p)) p.id,
        ];

  /// 片付いていない「頼まれたこと」の項目と置き場（プロジェクトの並び順、プロジェクト未定は最後）。
  /// 本体のHOMEと同じく、進行中のプロジェクトとプロジェクト未定の本人の行動を数える。[personId]を渡すと、
  /// 本体の人の画面と同じく休止中のプロジェクトも含めて、その人に頼まれた項目だけにする。
  List<({String scope, NowItemRef item})> promisedItems([String? personId]) => [
    for (final p in orderedProjects)
      if (!p.merged &&
          (personId == null ? p.lifecycle == 'active' : p.lifecycle != 'done'))
        for (final i in p.nowItems)
          if (i.promised &&
              (personId == null || promisedBy(i).contains(personId)))
            (scope: p.id, item: i),
    for (final i in unassignedItems)
      if (i.action &&
          i.promised &&
          (personId == null || promisedBy(i).contains(personId)))
        (scope: unassignedScope, item: i),
  ];

  /// [personId]の人に返したこと（頼まれたことのうち、完了・解決にしたもの。新しい順）。
  ///
  /// 片付いた項目の一覧には印が残らないので、片付けるまで効いていた最後の「頼まれたこと」の記録から引く。
  /// 本体の人の一覧（SUMMARY.md）の「返したこと」と同じ決まり。
  List<DoneItem> returnedTo(String personId) {
    final marks = [
      for (final r in _itemRecords)
        if (r.kind == 'promise') r,
    ];
    return [
      if (marks.isNotEmpty)
        for (final d in doneItems.reversed)
          if (_promiseBefore(d, marks) case final p?)
            if (_askers(p['person'], p['who']).contains(personId)) d,
    ];
  }

  /// [done]を片付けるまで効いていた「頼まれたこと」の印。[marks]は、その記録のすべて（作った順）。
  Map<dynamic, dynamic>? _promiseBefore(
    DoneItem done,
    List<_ItemRecord> marks,
  ) {
    final report = _itemRecordById[done.id]!,
        key = _settledItemKey(report),
        input = report['input_id'] as String,
        action = _isAction(input);
    // 作業の記録が届くと、項目のキーが変わることがある。そのときは、同じ欄の同じ文（自分で足した行動は、同じ入力）で引き継ぐ。
    // 今も一覧にある項目の印と、先に片付いた項目の印は、文が同じでも別の項目のもの。
    bool sameRow(_ItemRecord r) {
      final its = _settledItemKey(r.j);
      if (its == key) return true;
      return r.j['section'] == done.section &&
          (action
              ? r.j['input_id'] == input
              : r.j['text'] == done.text &&
                    !_isAction(r.j['input_id'] as String)) &&
          !(itemsOf(done.scope)?.any((i) => i.key == its) ?? false) &&
          !_itemRecords.any(
            (x) =>
                x.kind == 'resolution' &&
                x.j['action'] != 'reopen' &&
                x.j['item_key'] == r.j['item_key'] &&
                !x.at.isBefore(r.at) &&
                !x.at.isAfter(done.at),
          );
    }

    final mark = marks
        .where(
          (r) =>
              !r.at.isAfter(done.at) &&
              resolveProject(r.j['project_id'] as String) == done.scope &&
              sameRow(r),
        )
        .lastOrNull
        ?.j['promise'];
    return mark is Map ? mark : null;
  }

  /// 片付いていない「AIに任せた」項目と置き場（進行中のプロジェクトの並び順、プロジェクト未定は最後）。
  /// 本体のHOMEの「AIに任せた」と同じく、進行中のプロジェクトとプロジェクト未定の本人の行動だけを数える。
  List<({String scope, NowItemRef item})> get delegatedItems => [
    for (final p in orderedProjects)
      if (!p.merged && p.lifecycle == 'active')
        for (final i in p.nowItems)
          if (i.delegated) (scope: p.id, item: i),
    for (final i in unassignedItems)
      if (i.action && i.delegated) (scope: unassignedScope, item: i),
  ];

  /// 反映を待っている、この項目への「頼まれたこと」の依頼（付ける・相手を変える・外す）。
  String? promiseRequestIdFor(String itemKey) => _outstandingPromises[itemKey];

  /// この項目の最新の「頼まれたこと」の記録のID（外した記録を含む）。記録がなければnull。
  String? latestPromiseIdFor(String itemKey) =>
      _latestMarkOf(_promiseRecords, itemKey);

  /// 反映を待っている、この項目への「AIに任せる」の依頼（付ける・変える・外す）。
  String? delegationRequestIdFor(String itemKey) =>
      _outstandingDelegations[itemKey];

  /// この項目の最新の「AIに任せる」の記録のID（外した記録を含む）。記録がなければnull。
  String? latestDelegationIdFor(String itemKey) =>
      _latestMarkOf(_delegationRecords, itemKey);

  /// 質問に答える依頼を今送れるか。完了・解決の報告や、新しいプロジェクトの次の一手にする依頼の反映を待つ間は、
  /// 送っても断るので、答えを書かせない。
  bool questionAnswerable(NowItemRef item) =>
      answerRequestIdFor(item.key) == null &&
      itemRequestIdFor(item.key) == null &&
      projectCreationTaking(item) == null;

  /// 本人の答えを待っている、任されたAIからの質問（聞いた日の古い順。本体のHOMEの「AIからの質問」と同じ範囲）。
  /// AIは休止中のプロジェクトの任された項目も受け取れるので、[delegatedItems]と違って休止中のプロジェクトも含める。
  /// 答え・取り下げを依頼済みのものと、今は答えられないもの（[questionAnswerable]）は含めない。
  List<({String scope, NowItemRef item})> get waitingQuestions =>
      [
        for (final r in [
          for (final p in orderedProjects)
            if (!p.merged && p.lifecycle == 'paused')
              for (final i in p.nowItems) (scope: p.id, item: i),
          ...delegatedItems,
        ])
          if (questionWaiting(r.item) && questionAnswerable(r.item)) r,
      ]..sort((a, b) {
        final day = a.item.question!.askedOn.compareTo(b.item.question!.askedOn);
        return day != 0
            ? day
            : a.item.question!.askId.compareTo(b.item.question!.askId);
      });

  /// 反映を待っている、この項目のAIからの質問への答え・取り下げの依頼。
  String? answerRequestIdFor(String itemKey) => _outstandingAnswers[itemKey];

  /// この項目の最新の質問・答えの記録のID。記録がなければnull。
  String? latestQuestionIdFor(String itemKey) =>
      _latestMarkOf(_questionRecords, itemKey);

  /// 反映を待っている、この項目への選択肢の依頼（並べる・直す・外す）。
  String? optionsRequestIdFor(String itemKey) => _outstandingOptions[itemKey];

  /// この項目の最新の選択肢の記録のID（外した記録・決めた記録を含む）。記録がなければnull。
  String? latestOptionsIdFor(String itemKey) =>
      _latestMarkOf(_optionsRecords, itemKey);

  /// [text]に名前か呼び名が出てくる登録した人のうち、「次に話すこと」がある人と件数（登録の並び順）。
  List<({HubPerson person, int count})> agendaPeopleIn(String text) => [
    for (final person in orderedPeople)
      if (agendaFor(person.id).length case final count
          when count > 0 && mentionsPerson(text, person))
        (person: person, count: count),
  ];

  /// 反映を待っている、この項目への「次に話すこと」の依頼（付ける・相手を変える・外す）。
  String? agendaRequestIdFor(String itemKey) => _outstandingAgendas[itemKey];

  /// 反映を待っている「続いていない定例をそのままにする」依頼の受付ID。なければnull。
  String? roundKeepRequestIdFor(String itemKey) =>
      _outstandingRoundKeeps[itemKey];

  /// この項目の最新の「次に話すこと」の記録のID（外した記録を含む）。記録がなければnull。
  String? latestAgendaIdFor(String itemKey) =>
      _latestMarkOf(_agendaRecords, itemKey);

  /// 反映を待っている、この項目への取りかかり中の依頼（付ける・ひとことを書き直す・外す）。
  String? progressRequestIdFor(String itemKey) => _outstandingProgress[itemKey];

  /// この項目の最新の取りかかり中の記録のID（外した記録を含む）。記録がなければnull。
  String? latestProgressIdFor(String itemKey) =>
      _latestMarkOf(_progressRecords, itemKey);

  /// 反映を待っている、この項目への「いつかやる」の依頼（移す・そのまま・戻す）。
  String? somedayRequestIdFor(String itemKey) => _outstandingSomedays[itemKey];

  /// 「いつかやる」から元の欄へ戻すよう頼んで（いまやる）、反映を待っている項目か。
  bool comingBack(String itemKey) =>
      _outstandingSomedayMoves[itemKey] == _SomedayMove.back;

  /// この項目の最新の「いつかやる」の記録のID（戻した記録を含む）。記録がなければnull。
  String? latestSomedayIdFor(String itemKey) =>
      _latestMarkOf(_somedayRecords, itemKey);

  /// この項目の最新の手間の目安の記録のID（外した記録を含む）。記録がなければnull。
  String? latestEffortIdFor(String itemKey) =>
      _latestMarkOf(_effortRecords, itemKey);

  /// この項目の最新の期日・見直す日の記録のID（外した記録を含む）。記録がなければnull。
  String? latestScheduleIdFor(String itemKey) =>
      _latestMarkOf(_scheduleRecords, itemKey);

  /// 定例の回を片付ける依頼の反映状況。本体は次の回の期日を付けるので、NOWの項目の期日が依頼した回から動いたら反映済みとする。
  /// 受け付けた後に作られたNOWが同じ期日のまま（後から同じ期日を付け直した）なら、待たない。
  void _occurrenceRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? next,
    DateTime? receivedAt,
  ) {
    final key = m['item_key'] as String,
        unassigned = m['project_id'] == unassignedScope,
        project = projects[m['project_id']];
    // プロジェクト未定の行動は、プロジェクト未定の項目一覧から探す。
    final current =
        (unassigned ? unassignedItems : project?.nowItems ?? const [])
            .where((i) => i.key == key)
            .firstOrNull;
    if (item.state == 'waiting') {
      _outstandingSchedules[key] = item.id;
      _outstandingRounds.add(key);
    } else if (item.state == 'accepted') {
      final generated = unassigned
          ? unassignedItemsGeneratedAt
          : project?.nowItemsGeneratedAt;
      if (current != null &&
          current.due == m['due'] &&
          (generated == null ||
              receivedAt == null ||
              generated.isBefore(receivedAt))) {
        _outstandingSchedules[key] = item.id;
        _outstandingRounds.add(key);
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      } else {
        item.detail =
            '繰り返しの回をMac miniが反映しました。${next == null ? '' : '次の期日は $next です。'}';
      }
    }
  }
}
