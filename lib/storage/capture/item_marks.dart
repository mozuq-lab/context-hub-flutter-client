part of '../capture_service.dart';

/// NOWの項目に付ける印（期日・手間・手順・札・いつかやる・連絡待ち・次に話すこと・取りかかり中・定例の回・先に済ませること）。
extension CaptureServiceItemMarks on CaptureService {
  /// NOWの項目に期日・次に見直す日を付ける依頼。変更後の全体を送り、両方nullで外す。
  Future<CaptureResult> saveItemSchedule(
    String operationId,
    String projectId,
    NowItemRef item,
    String? due,
    String? reviewAfter, {
    bool withRepeat = false,
    RepeatRule? repeat,
    bool withFirmness = false,
    String? firmness,
  }) => _serial(() async {
    // 繰り返しを送らない依頼では、本体は今の繰り返しを保つ（期日を外したときは繰り返しも外れる）。
    final nextRepeat = withRepeat ? repeat : (due == null ? null : item.repeat);
    // 必ず・目安も同じ（送らなければ今のまま、nullで外す。期日を外すと外れる）。
    final nextFirmness = due == null
        ? null
        : withFirmness
        ? firmness
        : item.firmness;
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (due != null && !validScheduleDate(due)) ||
        (reviewAfter != null && !validScheduleDate(reviewAfter)) ||
        (repeat != null &&
            (!withRepeat || due == null || !repeat.wellFormed)) ||
        (firmness != null &&
            (!withFirmness ||
                due == null ||
                !dueFirmnesses.contains(firmness))) ||
        (due == item.due &&
            reviewAfter == item.reviewAfter &&
            nextRepeat == item.repeat &&
            nextFirmness == (item.due == null ? null : item.firmness))) {
      throw const FormatException('項目と日付を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-schedule',
      'project_id': projectId,
      'item_key': item.key,
      'due': due,
      'review_after': reviewAfter,
      if (withRepeat)
        'repeat': repeat == null
            ? null
            : {
                ...repeat.toJson(),
                // 曜日のない毎週を送ると、本体は今の曜日を保つ（曜日を知らない古いアプリが毎週のまま送り返しても
                // 曜日が消えないように）。曜日を付けた項目から曜日を外すときだけ、nullで外すことを明示する。
                // 曜日の付いた項目は曜日に対応した本体だけが書くので、この欄を知らない本体には送らない。
                if (repeat.weekdays == null && item.repeat?.weekdays != null)
                  'weekdays': null,
              },
      // 必ず・目安を知らない本体には送らない（呼ぶ側が本体の対応を確かめる）。
      if (withFirmness) 'firmness': firmness,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目に手間の目安を付ける依頼。[effort]は変更後の目安で、nullで外す。
  Future<CaptureResult> saveItemEffort(
    String operationId,
    String projectId,
    NowItemRef item,
    String? effort,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (effort != null && !itemEfforts.contains(effort)) ||
        effort == item.effort) {
      throw const FormatException('項目と手間の目安を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-effort',
      'project_id': projectId,
      'item_key': item.key,
      'effort': effort,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手の手順を、[steps]の全体（手順と終えた数）に置き換える依頼。nullで外す。
  /// 進める・戻すも全体を送るので、同じ依頼が重なっても本体の結果は同じになる。
  Future<CaptureResult> saveItemSteps(
    String operationId,
    String projectId,
    NowItemRef item,
    ItemSteps? steps,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        item.section != 'next' ||
        (steps != null && ItemSteps.tryParse(steps.toJson()) == null) ||
        (steps == null && item.steps == null) ||
        steps == item.steps) {
      throw const FormatException('項目と手順を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-steps',
      'project_id': projectId,
      'item_key': item.key,
      'steps': steps?.toJson(),
      // 本人が見ていた手順。別の端末で先に進めていれば本体が断り、古い表示から進み具合を巻き戻さない。
      'expected': item.steps?.toJson(),
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目の場所・道具の札を、[contexts]の全体に置き換える依頼。nullで外す。
  Future<CaptureResult> saveItemContexts(
    String operationId,
    String projectId,
    NowItemRef item,
    List<String>? contexts,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (contexts != null && !validContextTags(contexts)) ||
        (contexts == null && item.contexts.isEmpty) ||
        (contexts != null &&
            contexts.length == item.contexts.length &&
            contexts.indexed.every((e) => item.contexts[e.$1] == e.$2))) {
      throw const FormatException('項目と場所・道具の札を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-contexts',
      'project_id': projectId,
      'item_key': item.key,
      'contexts': contexts,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目に添える資料を、[references]の全体に置き換える依頼。nullで外す。
  Future<CaptureResult> saveItemReferences(
    String operationId,
    String projectId,
    NowItemRef item,
    List<ItemReference>? references, {
    int max = itemReferencesMax,
    int titleMax = referenceTitleChars,
    int urlMax = itemReferenceUrlChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (references != null &&
            !validItemReferences(
              references,
              max: max,
              titleMax: titleMax,
              urlMax: urlMax,
            )) ||
        (references == null && item.references.isEmpty) ||
        (references != null &&
            references.length == item.references.length &&
            references.indexed.every((e) => item.references[e.$1] == e.$2))) {
      throw const FormatException('項目と資料を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-references',
      'project_id': projectId,
      'item_key': item.key,
      'references': references?.map((r) => r.toJson()).toList(),
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目を「いつかやる」へ移す・見直した（そのまま）・戻す依頼。[someday]は変更後の全体
  /// （移した日と、最後に見直した日。見直していなければ移した日と同じ）で、nullで元の欄へ戻す。
  Future<CaptureResult> saveItemSomeday(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String reviewed})? someday,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (someday == null && !item.someday) ||
        (someday != null &&
            (!validScheduleDate(someday.since) ||
                !validScheduleDate(someday.reviewed) ||
                someday.reviewed.compareTo(someday.since) < 0 ||
                // 連絡待ちの項目は移さない（本体も断る）。
                (!item.someday && item.waiting) ||
                (item.someday &&
                    (item.somedaySince != someday.since ||
                        item.somedayReviewed == someday.reviewed))))) {
      throw const FormatException('項目と「いつかやる」の日付を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-someday',
      'project_id': projectId,
      'item_key': item.key,
      'someday': someday == null
          ? null
          : {
              'since': someday.since,
              if (someday.reviewed != someday.since)
                'reviewed': someday.reviewed,
            },
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目に連絡待ちの印を付ける依頼。[waiting]は変更後の全体（相手は任意）で、nullで外す。
  Future<CaptureResult> saveItemWait(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String? who, String since})? waiting,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (waiting == null && !item.waiting) ||
        (waiting != null &&
            (!validScheduleDate(waiting.since) ||
                (waiting.who != null && !validWaitWho(waiting.who)) ||
                (item.waiting &&
                    item.waitingSince == waiting.since &&
                    item.waitingWho == waiting.who)))) {
      throw const FormatException('項目と連絡待ちを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-wait',
      'project_id': projectId,
      'item_key': item.key,
      'waiting': waiting == null
          ? null
          : {if (waiting.who != null) 'who': waiting.who, 'since': waiting.since},
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決に「次に話すこと」の印を付ける依頼。[person]は話す相手（登録した人のID）で、nullで外す。
  /// 相手が登録から外されていても外す依頼は送れる。付けるときの相手の確認は本体が行う。
  Future<CaptureResult> saveItemAgenda(
    String operationId,
    String projectId,
    NowItemRef item,
    String? person,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (person == null
            ? item.agendaPerson == null
            : !personIdPattern.hasMatch(person) ||
                  item.agendaPerson == person)) {
      throw const FormatException('項目と話す相手を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-agenda',
      'project_id': projectId,
      'item_key': item.key,
      'person': person,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決に「頼まれたこと」の印を付ける依頼。[promise]は変更後の全体（頼まれた日と、登録した人のIDか名前のどちらか）で、
  /// nullで外す。相手の名前はVaultに残る（同期先とバックアップにも入る）。付けるときの相手の確認は本体が行う。
  Future<CaptureResult> saveItemPromise(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String? person, String? who})? promise, {
    int whoMaxChars = waitWhoChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (promise == null
            ? !item.promised
            : !validScheduleDate(promise.since) ||
                  (promise.person == null) == (promise.who == null) ||
                  (promise.person != null &&
                      !personIdPattern.hasMatch(promise.person!)) ||
                  (promise.who != null &&
                      (!validWaitWho(promise.who) ||
                          promise.who!.length > whoMaxChars)))) {
      throw const FormatException('項目と頼んだ相手を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-promise',
      'project_id': projectId,
      'item_key': item.key,
      'promise': promise == null
          ? null
          : {
              'since': promise.since,
              if (promise.person != null) 'person': promise.person,
              if (promise.who != null) 'who': promise.who,
            },
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決に「AIに任せる」の印を付ける依頼。[delegation]は変更後の全体（任せた日・相手のAI・ひとこと）で、nullで外す。
  /// 印を付けても作業は自動では始まらない。エージェントはMCPのcontexthub_delegatedで任された項目を読む。
  Future<CaptureResult> saveItemDelegation(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String? to, String? note})? delegation, {
    int toMaxChars = delegationToChars,
    int noteMaxChars = delegationNoteChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (delegation == null
            ? !item.delegated
            : !validScheduleDate(delegation.since) ||
                  (delegation.to != null &&
                      !validDelegationText(delegation.to, toMaxChars)) ||
                  (delegation.note != null &&
                      !validDelegationText(delegation.note, noteMaxChars)))) {
      throw const FormatException('項目と任せる内容を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-delegation',
      'project_id': projectId,
      'item_key': item.key,
      'delegation': delegation == null
          ? null
          : {
              'since': delegation.since,
              if (delegation.to != null) 'to': delegation.to,
              if (delegation.note != null) 'note': delegation.note,
            },
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 任されたAIからの質問に答える依頼。[answer]は整えた答え（[parseQuestionAnswer]）で本文に入れ、nullなら質問を取り下げる。
  Future<CaptureResult> saveItemAnswer(
    String operationId,
    String projectId,
    NowItemRef item,
    String? answer, {
    int maxChars = questionAnswerChars,
    int maxLines = questionAnswerLines,
  }) => _serial(() async {
    final question = item.question;
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        question == null ||
        (answer == null
            ? !question.open
            : answer !=
                      parseQuestionAnswer(
                        answer,
                        maxChars: maxChars,
                        maxLines: maxLines,
                      ) ||
                  answer == question.answer)) {
      throw const FormatException('質問と答えを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-answer',
      'project_id': projectId,
      'item_key': item.key,
      'question_id': question.askId,
      'action': answer == null ? 'dismiss' : 'answer',
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode([fields, answer])),
      fields,
      answer ?? '',
    );
  });

  /// 未解決に選択肢を並べる依頼。[options]は変更後の並びの全体（2〜4個）で、nullで外す。決めるときは[saveItemResolution]の`chosen`で送る。
  Future<CaptureResult> saveItemOptions(
    String operationId,
    String projectId,
    NowItemRef item,
    List<ItemOption>? options, {
    int min = itemOptionsMin,
    int max = itemOptionsMax,
    int labelMaxChars = optionLabelChars,
    int noteMaxChars = optionNoteChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        item.section != 'open' ||
        (options == null
            ? !item.choosing
            : !validOptionList(
                options,
                min: min,
                max: max,
                labelMax: labelMaxChars,
                noteMax: noteMaxChars,
              ))) {
      throw const FormatException('項目と選択肢を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-options',
      'project_id': projectId,
      'item_key': item.key,
      'options': options == null ? null : [for (final o in options) o.toJson()],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手に「取りかかり中」の印を付ける依頼。[progress]は変更後の全体（始めた日と任意のひとこと）で、nullで外す。
  /// [expected]は本人が見た今の印（なければnull）。本体は今の印と違えば断る（別の端末で書き直したひとことを上書きしない）。
  Future<CaptureResult> saveItemProgress(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String? note})? progress, {
    required ({String since, String? note})? expected,
    int noteMaxChars = progressNoteChars,
  }) => _serial(() async {
    bool valid(({String since, String? note})? v) =>
        v == null ||
        (validScheduleDate(v.since) &&
            (v.note == null || validProgressNote(v.note, noteMaxChars)));
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        item.section != 'next' ||
        !valid(progress) ||
        !valid(expected) ||
        progress == expected) {
      throw const FormatException('項目と取りかかり中の印を確認してください。');
    }
    Map<String, String>? shape(({String since, String? note})? v) => v == null
        ? null
        : {'since': v.since, if (v.note != null) 'note': v.note!};
    final fields = <String, dynamic>{
      'operation': 'item-progress',
      'project_id': projectId,
      'item_key': item.key,
      'progress': shape(progress),
      'expected': shape(expected),
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 定例の今の回（[due]）を完了する（done）・見送る（skip）依頼。本体が次の回の期日を付ける。
  Future<CaptureResult> saveItemOccurrence(
    String operationId,
    String projectId,
    NowItemRef item,
    String action,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !item.repeating ||
        !occurrenceActions.contains(action)) {
      throw const FormatException('項目と操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-occurrence',
      'project_id': projectId,
      'item_key': item.key,
      'action': action,
      'due': item.due,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 続いていない定例を「そのまま」にする依頼。間隔も繰り返しも変えず、本体はこの後の回だけで続いていないかを判断し直す。
  Future<CaptureResult> saveItemRoundKeep(
    String operationId,
    String projectId,
    NowItemRef item,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !item.repeating) {
      throw const FormatException('項目と操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-round-keep',
      'project_id': projectId,
      'item_key': item.key,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決の「先に済ませること」を、[after]の全体（先の項目。先に済ませる順）に置き換える依頼。nullで外す。
  /// 付けられるのはプロジェクトの項目だけ。先の項目は本体が置き場とキーで探し、見当たらなければ断る。
  Future<CaptureResult> saveItemBlocks(
    String operationId,
    String projectId,
    NowItemRef item,
    List<ItemAfterRef>? after,
  ) => _serial(() async {
    final keys = [for (final a in after ?? const <ItemAfterRef>[]) a.itemKey];
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (after != null &&
            (after.isEmpty ||
                after.length > itemBlocksMax ||
                keys.toSet().length != keys.length ||
                keys.contains(item.key) ||
                !after.every(
                  (a) =>
                      (a.projectId == unassignedScope ||
                          projectIdPattern.hasMatch(a.projectId)) &&
                      RegExp(r'^[a-f0-9]{64}$').hasMatch(a.itemKey),
                ))) ||
        (after == null && item.after == null)) {
      throw const FormatException('項目と先に済ませることを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-blocks',
      'project_id': projectId,
      'item_key': item.key,
      'after': after == null ? null : [for (final a in after) a.toRequest()],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決をプロジェクトの節目に振り分ける依頼。[milestone]は節目のIDで、nullで外す。
  /// 節目はプロジェクトのものなので、プロジェクト未定の行動には付けない。
  Future<CaptureResult> saveItemMilestone(
    String operationId,
    String projectId,
    NowItemRef item,
    String? milestone,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (milestone == null
            ? item.milestoneId == null
            : !milestoneIdPattern.hasMatch(milestone) ||
                  item.milestoneId == milestone)) {
      throw const FormatException('項目と節目を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-milestone',
      'project_id': projectId,
      'item_key': item.key,
      'milestone': milestone,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
