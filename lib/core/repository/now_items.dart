part of '../repository.dart';

/// NOWの項目（次の一手・未解決）と、完了・外す報告、先に済ませることの先の項目の読み取り。
extension HubRepositoryNowItems on HubRepository {
  /// 完了・解決の報告と、誤りとして外した記録を読む。依頼の反映を確かめる時刻、項目ごとの最新の記録ID、
  /// 今も有効な「外す」記録（メモとプロジェクトの関連を本体と同じに読むために使う）を控える。
  void _readResolutions() {
    final resolution = RegExp(
      r'^90_system/item-resolutions/(RES-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = resolution.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        final exclude = j['action'] == 'exclude';
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            !['resolve', 'reopen', 'exclude'].contains(j['action']) ||
            j['item_key'] is! String ||
            at == null ||
            (exclude
                ? !exclusionReasons.contains(j['reason']) ||
                      (j['note'] != null && !validExclusionNote(j['note'])) ||
                      j['project_id'] is! String ||
                      j['input_id'] is! String ||
                      !inputIdPattern.hasMatch(j['input_id'])
                : j['reason'] != null || j['note'] != null)) {
          throw const FormatException();
        }
        // 統合元のプロジェクトで付けた記録は、統合先の項目の記録として読む。
        final id = j['id'] as String, key = _settledItemKey(j);
        _resolutionTimes[id] = at;
        if (j['action'] == 'reopen') _reopenIds.add(id);
        final last = _latestResolutions[key];
        if (last == null || id.compareTo(last) > 0) {
          _latestResolutions[key] = id;
          if (exclude) {
            _exclusions[key] = (
              id: id,
              projectId: j['project_id'] as String,
              inputId: j['input_id'] as String,
              reason: j['reason'] as String,
              at: at,
            );
          } else {
            _exclusions.remove(key);
          }
        }
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// 統合元のプロジェクトで付けた記録の項目キーを、統合先でのキーに読み替える（本体のretargetItemRecordと同じ作り方）。
  /// 項目キーはプロジェクトIDを含むので、記録に残した欄・根拠の入力・本文から求め直す。
  /// 統合していないプロジェクトの記録と、欄・根拠・本文のない記録はそのまま。
  /// 統合を取り消した後の読み替え（本体のsettleItemRecordsの後半）は行わない。
  String _settledItemKey(Map<String, dynamic> j) {
    final project = j['project_id'], key = j['item_key'] as String;
    if (project is! String || project == unassignedScope) return key;
    final target = resolveProject(project),
        section = j['section'],
        input = j['input_id'],
        text = j['text'];
    if (target == project ||
        section is! String ||
        input is! String ||
        text is! String) {
      return key;
    }
    return digest('$target\n$section\n$input\n$text');
  }

  /// 項目一覧の1件を読む。形式に合わなければFormatException。プロジェクトの項目一覧と「プロジェクト未定」の項目一覧で共通。
  NowItemRef _nowItemRef(Object? raw) {
    final i = raw as Map<String, dynamic>,
        r = i['resolution'],
        sc = i['schedule'];
    if (i['key'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(i['key']) ||
        !['next', 'open'].contains(i['section']) ||
        i['label'] is! String ||
        i['text'] is! String ||
        i['input_id'] is! String ||
        !inputIdPattern.hasMatch(i['input_id']) ||
        (r != null &&
            (r is! Map ||
                r['id'] is! String ||
                !RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(r['id']) ||
                // 誤りとして外した項目だけが、理由と一言を持つ。
                (r['action'] == 'exclude'
                    ? !exclusionReasons.contains(r['reason']) ||
                          (r['note'] != null && !validExclusionNote(r['note']))
                    : r['action'] != null ||
                          r['reason'] != null ||
                          r['note'] != null))) ||
        (sc != null &&
            (sc is! Map ||
                sc['id'] is! String ||
                !RegExp(r'^SCH-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(sc['id']) ||
                (sc['due'] != null && !validScheduleDate(sc['due'])) ||
                (sc['review_after'] != null &&
                    !validScheduleDate(sc['review_after'])) ||
                (sc['due'] == null && sc['review_after'] == null) ||
                (sc['repeat'] != null && sc['due'] == null)))) {
      throw const FormatException();
    }
    // 本人が追加した行動（本体の入力の種類action）。fromは行動にした元の行。旧版の一覧にはない。
    final act = i['action'], from = act is Map ? act['from'] : null;
    // 本人が付けた手間の目安。旧版の一覧と目安のない項目にはない。
    // 新しい本体が段階を足しても項目一覧全体は捨てず、知らない段階は目安なしとして読む。
    final rawEffort = i['effort'],
        effort = itemEfforts.contains(rawEffort) ? rawEffort as String : null;
    // 本人が付けた場所・道具の札。旧版の一覧と札のない項目にはない。
    final rawContexts = i['contexts'];
    if (rawContexts != null &&
        (rawContexts is! List ||
            !validContextTags([
              for (final t in rawContexts)
                if (t is String) t else '',
            ]))) {
      throw const FormatException();
    }
    // 本人が添えた資料。旧版の一覧と資料のない項目にはない。
    final rawReferences = i['references'];
    final references = rawReferences is List
        ? [for (final r in rawReferences) ItemReference.tryParse(r)]
        : const <ItemReference?>[];
    if (rawReferences != null &&
        (rawReferences is! List ||
            references.contains(null) ||
            !validItemReferences(references.cast<ItemReference>()))) {
      throw const FormatException();
    }
    // 本人が付けた手順（効いている記録のIDと、手順・終えた数）。旧版の一覧と手順のない項目にはない。
    final rawSteps = i['steps'];
    final steps = rawSteps is Map
        ? ItemSteps.tryParse({'items': rawSteps['items'], 'done': rawSteps['done']})
        : null;
    if (rawSteps != null &&
        (steps == null ||
            rawSteps.length != 3 ||
            rawSteps['id'] is! String ||
            !RegExp(
              r'^STP-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(rawSteps['id']))) {
      throw const FormatException();
    }
    // 本人が付けた「先に済ませること」。旧版の一覧と付けていない項目にはない。
    final after = _itemAfterOf(i['after']);
    if (i['after'] != null && after == null) throw const FormatException();
    // 本人が付けた連絡待ちの印。旧版の一覧と印のない項目にはない。
    final wait = i['waiting'];
    // 本人が付けた「次に話すこと」の印。旧版の一覧と印のない項目にはない。
    final agenda = i['agenda'];
    if (agenda != null &&
        (agenda is! Map ||
            agenda.length != 2 ||
            agenda['id'] is! String ||
            !RegExp(r'^AGD-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(agenda['id']) ||
            agenda['person'] is! String ||
            !personIdPattern.hasMatch(agenda['person']))) {
      throw const FormatException();
    }
    // 本人が付けた取りかかり中の印。旧版の一覧と印のない項目にはない。
    final progress = i['progress'];
    if (progress != null &&
        (progress is! Map ||
            progress.keys.any(
              (k) => !const ['id', 'since', 'updated', 'note'].contains(k),
            ) ||
            progress['id'] is! String ||
            !RegExp(
              r'^PROG-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(progress['id']) ||
            !validScheduleDate(progress['since']) ||
            !validScheduleDate(progress['updated']) ||
            (progress['note'] != null &&
                (progress['note'] is! String ||
                    (progress['note'] as String).isEmpty ||
                    (progress['note'] as String).length > 200)))) {
      throw const FormatException();
    }
    // 本人が「いつかやる」へ移した記録。旧版の一覧と移していない項目にはない。
    final someday = i['someday'];
    if ((someday != null &&
            (someday is! Map ||
                someday['id'] is! String ||
                !RegExp(
                  r'^SMD-[0-9A-HJKMNP-TV-Z]{26}$',
                ).hasMatch(someday['id']) ||
                !validScheduleDate(someday['since']) ||
                !validScheduleDate(someday['reviewed']))) ||
        (wait != null &&
            (wait is! Map ||
                wait['id'] is! String ||
                !RegExp(
                  r'^WAIT-[0-9A-HJKMNP-TV-Z]{26}$',
                ).hasMatch(wait['id']) ||
                !validScheduleDate(wait['since']) ||
                (wait['who'] != null && !validWaitWho(wait['who'])))) ||
        (rawEffort != null && rawEffort is! String) ||
        (act != null && act is! Map) ||
        (from != null &&
            (from is! Map ||
                from['input_id'] is! String ||
                !inputIdPattern.hasMatch(from['input_id']) ||
                from['text'] is! String ||
                (from['text'] as String).isEmpty ||
                (from['text'] as String).length > 2000 ||
                (from['key'] != null &&
                    (from['key'] is! String ||
                        !RegExp(r'^[a-f0-9]{64}$').hasMatch(from['key'])))))) {
      throw const FormatException();
    }
    // 曜日の指定は、本体がrepeatの外（scheduleのweekdays）に書く（曜日を知らない版のアプリがrepeatを読めるように）。
    final repeat = sc is Map && sc['repeat'] != null
        ? RepeatRule.parse(sc['repeat'], listedWeekdays: sc['weekdays'])
        : null;
    final hints = <NowItemHint>[];
    final rawHints = i['hints'];
    if (rawHints != null) {
      if (rawHints is! List) throw const FormatException();
      for (final h in rawHints) {
        if (h is! Map ||
            h['input_id'] is! String ||
            !inputIdPattern.hasMatch(h['input_id']) ||
            h['quote'] is! String ||
            (h['quote'] as String).isEmpty) {
          throw const FormatException();
        }
        // 同じメモからの候補は1件だけにする（本体は重ねて書かない）。
        if (hints.any((x) => x.inputId == h['input_id'])) continue;
        hints.add(
          NowItemHint(
            inputId: h['input_id'] as String,
            quote: h['quote'] as String,
            at: timestamp(h['at']),
          ),
        );
      }
    }
    return NowItemRef(
      key: i['key'],
      section: i['section'],
      label: i['label'],
      text: i['text'],
      inputId: i['input_id'],
      resolutionId: r is Map ? r['id'] as String : null,
      resolvedAt: r is Map ? timestamp(r['at']) : null,
      exclusionReason: r is Map ? r['reason'] as String? : null,
      exclusionNote: r is Map ? r['note'] as String? : null,
      scheduleId: sc is Map ? sc['id'] as String : null,
      due: sc is Map ? sc['due'] as String? : null,
      reviewAfter: sc is Map ? sc['review_after'] as String? : null,
      repeat: repeat,
      hints: r == null ? hints : const [],
      action: act is Map,
      fromInputId: from is Map ? from['input_id'] as String : null,
      fromText: from is Map ? from['text'] as String : null,
      fromKey: from is Map ? from['key'] as String? : null,
      effort: effort,
      contexts: rawContexts is List ? List<String>.from(rawContexts) : const [],
      references: references.cast<ItemReference>(),
      steps: steps,
      waitingId: wait is Map ? wait['id'] as String : null,
      waitingSince: wait is Map ? wait['since'] as String : null,
      waitingWho: wait is Map ? wait['who'] as String? : null,
      agendaId: agenda is Map ? agenda['id'] as String : null,
      agendaWith: agenda is Map ? agenda['person'] as String : null,
      progressId: progress is Map ? progress['id'] as String : null,
      progressSince: progress is Map ? progress['since'] as String : null,
      progressUpdated: progress is Map ? progress['updated'] as String : null,
      progressNote: progress is Map ? progress['note'] as String? : null,
      somedayId: someday is Map ? someday['id'] as String : null,
      somedaySince: someday is Map ? someday['since'] as String : null,
      somedayReviewed: someday is Map ? someday['reviewed'] as String : null,
      after: after,
      // 定例の続き具合。形が合わないときは続き具合だけを出さない（項目一覧の全体は捨てない）。
      rounds: ItemRounds.tryParse(i['rounds']),
    );
  }

  /// 項目一覧の`after`（本体のnowItemSchemaと同じ形）。形が合わなければnull。
  static ItemAfter? _itemAfterOf(Object? raw) {
    if (raw is! Map ||
        raw.length != 2 ||
        raw['id'] is! String ||
        !RegExp(r'^BLK-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(raw['id']) ||
        raw['items'] is! List) {
      return null;
    }
    final list = raw['items'] as List;
    if (list.isEmpty || list.length > itemBlocksMax) return null;
    final items = <ItemAfterRef>[];
    for (final a in list) {
      if (a is! Map ||
          a.length != 5 ||
          a['input_id'] is! String ||
          !RegExp(r'^IN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(a['input_id']) ||
          a['project_id'] is! String ||
          (a['project_id'] != unassignedScope &&
              !projectIdPattern.hasMatch(a['project_id'])) ||
          a['item_key'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(a['item_key']) ||
          !['next', 'open'].contains(a['section']) ||
          a['text'] is! String) {
        return null;
      }
      items.add(
        ItemAfterRef(
          a['project_id'] as String,
          a['item_key'] as String,
          a['section'] as String,
          a['text'] as String,
          a['input_id'] as String,
        ),
      );
    }
    return ItemAfter(raw['id'] as String, items);
  }

  /// 本体がNOWと同時に書く項目一覧を読み、NOWの各行に項目キーを結び付ける。
  void _readNowItems() {
    // 期日・見直す日の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な日付は項目一覧のscheduleを使う）。
    final schedule = RegExp(
      r'^90_system/item-schedules/(SCH-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = schedule.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            (j['due'] != null && !validScheduleDate(j['due'])) ||
            (j['review_after'] != null &&
                !validScheduleDate(j['review_after'])) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _scheduleTimes[id] = at;
        final last = _latestSchedules[key];
        if (last == null || id.compareTo(last) > 0) _latestSchedules[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 手間の目安の記録。依頼の反映を確かめる時刻だけを読む（有効な目安は項目一覧のeffortを使う）。
    final effort = RegExp(
      r'^90_system/item-efforts/(EFF-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = effort.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            (j['effort'] != null && !itemEfforts.contains(j['effort'])) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _effortTimes[id] = at;
        final last = _latestEfforts[key];
        if (last == null || id.compareTo(last) > 0) _latestEfforts[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 場所・道具の札の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な札は項目一覧のcontextsを使う）。
    final contextRecord = RegExp(
      r'^90_system/item-contexts/(CTX-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = contextRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), t = j['contexts'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('contexts') ||
            (t != null &&
                (t is! List ||
                    !validContextTags([
                      for (final x in t)
                        if (x is String) x else '',
                    ]))) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _contextTimes[id] = at;
        final last = _latestContexts[key];
        if (last == null || id.compareTo(last) > 0) _latestContexts[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 次の一手に添えた資料の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な資料は項目一覧のreferencesを使う）。
    final itemReferenceRecord = RegExp(
      r'^90_system/item-references/(IREF-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = itemReferenceRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), list = j['references'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('references') ||
            (list != null &&
                (list is! List ||
                    list.map(ItemReference.tryParse).contains(null))) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _itemReferenceTimes[id] = at;
        final last = _latestItemReferences[key];
        if (last == null || id.compareTo(last) > 0) {
          _latestItemReferences[key] = id;
        }
      } catch (_) {
        _problem(e.key);
      }
    }
    // 手順の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な手順は項目一覧のstepsを使う）。
    final stepsRecord = RegExp(
      r'^90_system/item-steps/(STP-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = stepsRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), v = j['steps'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('steps') ||
            (v != null && ItemSteps.tryParse(v) == null) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _stepTimes[id] = at;
        final last = _latestSteps[key];
        if (last == null || id.compareTo(last) > 0) _latestSteps[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 先に済ませることの記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（効いている記録は項目一覧のafterを使う）。
    final blocksRecord = RegExp(
      r'^90_system/item-blocks/(BLK-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = blocksRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), v = j['after'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('after') ||
            (v != null &&
                (v is! List || v.isEmpty || v.length > itemBlocksMax)) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _blockTimes[id] = at;
        final last = _latestBlocks[key];
        if (last == null || id.compareTo(last) > 0) _latestBlocks[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 連絡待ちの記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な印は項目一覧のwaitingを使う）。
    final waitRecord = RegExp(
      r'^90_system/item-waits/(WAIT-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = waitRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), w = j['waiting'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('waiting') ||
            (w != null && (w is! Map || !validScheduleDate(w['since']))) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _waitTimes[id] = at;
        final last = _latestWaits[key];
        if (last == null || id.compareTo(last) > 0) _latestWaits[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 「次に話すこと」の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な印は項目一覧のagendaを使う）。
    final agendaRecord = RegExp(
      r'^90_system/item-agendas/(AGD-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = agendaRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), who = j['person'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('person') ||
            (who != null && (who is! String || !personIdPattern.hasMatch(who))) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _agendaTimes[id] = at;
        final last = _latestAgendas[key];
        if (last == null || id.compareTo(last) > 0) _latestAgendas[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 続いていない定例を「そのまま」にした記録。依頼の反映を確かめる時刻だけを読む（続き具合は項目一覧のroundsを使う）。
    final roundKeepRecord = RegExp(
      r'^90_system/item-round-keeps/(RKP-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = roundKeepRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            at == null) {
          throw const FormatException();
        }
        _roundKeepTimes[j['id'] as String] = at;
      } catch (_) {
        _problem(e.key);
      }
    }
    // 取りかかり中の記録。依頼の反映を確かめる時刻と、項目ごとの最新の記録IDだけを読む（有効な印は項目一覧のprogressを使う）。
    final progressRecord = RegExp(
      r'^90_system/item-progress/(PROG-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = progressRecord.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']), g = j['progress'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['item_key'] is! String ||
            !j.containsKey('progress') ||
            (g != null && (g is! Map || !validScheduleDate(g['since']))) ||
            at == null) {
          throw const FormatException();
        }
        final id = j['id'] as String, key = j['item_key'] as String;
        _progressTimes[id] = at;
        final last = _latestProgress[key];
        if (last == null || id.compareTo(last) > 0) _latestProgress[key] = id;
      } catch (_) {
        _problem(e.key);
      }
    }
    for (final project in projects.values) {
      final path = '90_system/now-items/${project.id}.json',
          raw = snapshot.files[path];
      if (raw == null) continue;
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['project'] != project.id ||
            j['items'] is! List) {
          throw const FormatException();
        }
        final items = <NowItemRef>[];
        for (final raw in j['items'] as List) {
          items.add(_nowItemRef(raw));
        }
        project.nowItems.addAll(items);
        project.nowItemsGeneratedAt = timestamp(j['generated_at']);
        // NOWの行は「ラベル+本文 [入力ID](出典)…」の形。生の行が表示文と入力IDの組で始まる未解決の項目だけに結び付ける。
        for (final section in ['next', 'open']) {
          for (final entry in project.sections[section]!) {
            final match = items.where(
              (i) =>
                  !i.resolved &&
                  i.section == section &&
                  entry.references.contains(_inputs[i.inputId]?.id) &&
                  entry.raw.startsWith('${i.display} [${i.inputId}]('),
            );
            entry.itemKey = match.length == 1 ? match.single.key : null;
          }
        }
      } catch (_) {
        project.nowItems.clear();
        _problem(path);
      }
    }
  }

  /// 反映を待っている、この項目への完了・解決（または再開）の報告。
  String? itemRequestIdFor(String itemKey) => _outstandingItems[itemKey];

  /// 置き場（プロジェクトIDかプロジェクト未定）の項目一覧。読めない・ない置き場はnull。
  List<NowItemRef>? itemsOf(String scope) => scope == unassignedScope
      ? (unassignedItemsGeneratedAt == null ? null : unassignedItems)
      : projects[scope]?.nowItemsGeneratedAt == null
      ? null
      : projects[scope]!.nowItems;

  /// 先の項目を一覧から探す（本体のlocatePrerequisiteと同じ）。統合したプロジェクトの項目は統合先の項目として、
  /// キー、行動に引き取った元の行のキー（ほかの置き場へ移した行動も探す）、同じ欄・同じ本文が1件だけ、の順に探す。
  NowItemRef? findPrerequisite(ItemAfterRef ref) => _locatePrerequisite(ref).item;

  ({String scope, String key, NowItemRef? item}) _locatePrerequisite(
    ItemAfterRef ref,
  ) {
    final scope = ref.projectId == unassignedScope
        ? ref.projectId
        : resolveProject(ref.projectId);
    // 統合先でのキー（本体のitemKeyと同じ作り方）。根拠の入力がない旧版の一覧では読み替えない。
    final key = scope != ref.projectId && ref.inputId != null
        ? digest('$scope\n${ref.section}\n${ref.inputId}\n${ref.text}')
        : ref.itemKey;
    final own = itemsOf(scope);
    final direct = own?.where((i) => i.key == key).firstOrNull;
    if (direct != null) return (scope: scope, key: direct.key, item: direct);
    for (final s in [
      scope,
      ...[
        unassignedScope,
        ...projects.keys,
      ].where((s) => s != scope),
    ]) {
      final moved = itemsOf(s)
          ?.where((i) => i.fromKey == ref.itemKey || i.fromKey == key)
          .firstOrNull;
      if (moved != null) return (scope: s, key: moved.key, item: moved);
    }
    final same = (own ?? const <NowItemRef>[])
        .where((i) => i.section == ref.section && i.text == ref.text)
        .toList();
    return same.length == 1
        ? (scope: scope, key: same.single.key, item: same.single)
        : (scope: scope, key: key, item: null);
  }

  /// 先の項目のいまの置き場（統合先・移した先）。見当たらなければ記録の置き場を統合先へ読み替えたもの。
  String prerequisiteScope(ItemAfterRef ref) => _locatePrerequisite(ref).scope;

  /// 先の項目の今の状態（本体のprerequisiteStateと同じ）。一覧に見当たらないときは、本人の完了・外す記録から決める。
  PrerequisiteState prerequisiteState(ItemAfterRef ref) {
    final found = _locatePrerequisite(ref), item = found.item;
    if (item != null) {
      if (!item.resolved) return PrerequisiteState.open;
      return item.excluded ? PrerequisiteState.dropped : PrerequisiteState.done;
    }
    final last = _latestResolutions[found.key];
    if (last == null || _reopenIds.contains(last)) {
      return PrerequisiteState.missing;
    }
    return _exclusions[found.key]?.id == last
        ? PrerequisiteState.dropped
        : PrerequisiteState.done;
  }

  /// 反映を待っている、この項目へのこのメモからの「片付いたかも」の見送り。
  String? hintDismissRequestIdFor(String itemKey, String inputId) =>
      _outstandingHintDismissals['$itemKey/$inputId'];

  /// この項目の最新の解決・再開記録のID。記録がなければnull。
  String? latestResolutionIdFor(String itemKey) => _latestResolutions[itemKey];

  /// 項目の元のメモが、本人がそのプロジェクトを指定して保存したものか。
  /// そうでなければ、プロジェクトとの関連はAIの推定（「別のプロジェクトの話」として外すと関連も外れる）。
  /// 統合したプロジェクトを指定したメモは、統合先を指定したものとして扱う（本体と同じ）。
  bool itemOwnedByProject(String projectId, NowItemRef item) {
    final given = _unitBySource[item.inputId]?.root.metadata['project'];
    return given is String && resolveProject(given) == projectId;
  }

  /// 本体がNOWの新版を退避していれば、止まっている状態と手で変えた行を求める。
  void _readNowConflict(
    HubProject project,
    String raw,
    Map<String, dynamic> meta,
    String current,
  ) {
    final pattern = RegExp(
      '^90_system/conflicts/NOW\\.${RegExp.escape(project.id)}\\.[0-9A-HJKMNP-TV-Z]{26}\\.md\$',
    );
    final files = _files.keys.where((p) => pattern.hasMatch(p)).toList()
      ..sort();
    if (files.isEmpty) return;
    String? base;
    try {
      final baseline =
          jsonDecode(
                snapshot.files['90_system/now-generated/${project.id}.json'] ??
                    'null',
              )
              as Map<String, dynamic>?;
      final auto = baseline?['auto'];
      if (baseline != null &&
          baseline['schema_version'] == 1 &&
          baseline['project'] == project.id &&
          auto is String &&
          baseline['generated_hash'] == meta['generated_hash'] &&
          meta['generated_hash'] == 'sha256:${digest(auto)}') {
        base = auto;
      }
    } catch (_) {
      // 基準がない旧版の本体では、最新の退避と比べる。
    }
    final generated = base == null;
    if (base == null) {
      final latest = snapshot.files[files.last]!;
      try {
        final body = parseMarkdown(latest).body;
        base = autoRegion(body)?.auto ?? body;
      } catch (_) {
        base = latest;
      }
    }
    project.nowConflict = NowConflict(
      latestPath: files.last,
      count: files.length,
      nowHash: digest(raw),
      manualLines: manualLinesOf(current, base),
      comparedWithGenerated: !generated,
    );
  }

  /// 反映待ちの「NOWを生成版に戻す」依頼。
  String? conflictRequestIdFor(String projectId) =>
      _outstandingConflicts[projectId];

  void _readNow(HubProject project) {
    final path = '10_projects/${project.id}/NOW.md', raw = snapshot.files[path];
    if (raw == null) {
      project.warnings.add('現状が未生成です。AIの読み取り後に表示されます。');
      return;
    }
    try {
      final doc = parseMarkdown(raw),
          m = doc.meta,
          region = autoRegion(doc.body);
      project.generatedAt = timestamp(m['generated_at']);
      project.lastEvidenceAt = timestamp(m['last_evidence_at']);
      // 定例の回を最後に完了した日時。完了した回のないプロジェクトと、この欄を知らない本体のNOWにはない。
      project.lastOccurrenceAt = timestamp(m['last_occurrence_at']);
      project.nowRecordId = recordId(path);
      if (region == null ||
          m['project'] != project.id ||
          m['generated_hash'] != 'sha256:${digest(region.auto)}') {
        project.warnings.add('現状の整合性を確認できません。手動変更や同期競合の可能性があります。');
      }
      if (region != null) {
        project.notes =
            '${region.before.replaceFirst(RegExp(r'^（手動領域:[^\n]*）\s*'), '')}\n${region.after}'
                .trim();
        const sections = {
          '現在地': 'current',
          '次の一手': 'next',
          '未解決': 'open',
          '提案': 'proposals',
        };
        String? section;
        for (final line in region.auto.split('\n')) {
          final heading = RegExp(r'^#{1,2}\s+(.+)$').firstMatch(line);
          if (heading != null) {
            section = sections[heading[1]];
            continue;
          }
          if (section == null || line.trim().isEmpty) continue;
          final item = NowEntry(
            line.replaceFirst(RegExp(r'^[-*]\s+'), '').trim(),
            raw: line.startsWith('- ') ? line.substring(2) : line,
          );
          item.text = item.text.replaceAllMapped(
            RegExp(
              r'\[(IN-[0-9A-HJKMNP-TV-Z]{26})\]\(([^)]+)\)(?:[ \t]*\[([^\]\n]*)\])?',
            ),
            (match) {
              final input = _inputs[match[1]], href = Uri.tryParse(match[2]!);
              final resolved = href == null
                  ? ''
                  : Uri.parse(
                      'file:///$path',
                    ).resolveUri(href).path.substring(1);
              if (input == null || resolved != input.path) {
                item.warnings.add('出典の原文を確認できません。');
                _problem(path);
                return match[0]!;
              }
              item.references.add(input.id);
              if (input.origin == 'ai-self-report') {
                item.warnings.add('AI自己報告・未検証');
              }
              if ((match[3] ?? '').contains('帰属候補')) {
                item.warnings.add('プロジェクトとの関連は候補です');
              }
              return '';
            },
          ).trim();
          project.sections[section]!.add(item);
        }
      }
      project.references.addAll(
        project.sections.values
            .expand((v) => v)
            .expand((item) => item.references)
            .toSet(),
      );
      _readNowConflict(project, raw, m, region?.auto ?? doc.body);
      records[recordId(path)] = HubRecord(
        sourceId: project.id,
        path: path,
        title: project.title,
        body: doc.body,
        kind: 'project',
        origin: 'ai-generated',
        source: 'ContextHub',
        at: project.generatedAt,
        generatedAt: project.generatedAt,
        status: 'organized',
        references: project.references,
        warnings: project.warnings,
        metadata: m,
      );
    } catch (_) {
      project.nowRecordId = null;
      project.warnings.add('現状の形式・整合性を確認できません。');
      _problem(path);
    }
  }

  /// 本体が重ねている読み直し（item-rereads）の関連候補と要約。本体のappliedRereadと同じ条件で、
  /// 同じ根拠・同じ処理記録に対する読み直しのうち、もとになった「外す」記録がすべて今も有効なものだけを使う。
  /// その後に外す記録が増えても、次の読み直しが保存されるまでは今の読み直しを使う。なければnull。
  ({Object? candidates, DateTime at, Object? summary, Object? category})?
  _appliedReread(
    HubRecord root,
    HubRecord latest,
    Map<String, dynamic> receipt,
    String evidenceHash,
  ) {
    final path = '90_system/item-rereads/${root.sourceId}.json',
        raw = snapshot.files[path];
    // 訂正がまだ整理されていない間は、訂正を含めた整理を待つ。
    if (raw == null || receipt['input_id'] != latest.sourceId) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final at = timestamp(j['reread_at']), ids = j['resolution_ids'];
      if (j['schema_version'] != 1 ||
          j['input_id'] != root.sourceId ||
          !['reread', 'failed'].contains(j['status']) ||
          ids is! List ||
          ids.isEmpty ||
          ids.any((id) => id is! String) ||
          at == null) {
        throw const FormatException();
      }
      if (j['status'] != 'reread') return null;
      final result = j['result'];
      if (result is! Map) throw const FormatException();
      final organized = timestamp(receipt['organized_at']);
      if (organized == null ||
          j['latest_input_id'] != latest.sourceId ||
          j['evidence_hash'] != evidenceHash ||
          j['receipt_organized_at'] != receipt['organized_at']) {
        return null;
      }
      // 今の処理記録より後に外した、読み直しを求める記録（読み違い、AIが推定した関連への「別のプロジェクトの話」）。
      final wanted = {
        for (final x in _exclusions.values)
          if (x.inputId == root.sourceId &&
              !x.at.isBefore(organized) &&
              (x.reason == 'misread' ||
                  (x.reason == 'wrong-project' &&
                      resolveProject(x.projectId) !=
                          (root.metadata['project'] is String
                              ? resolveProject(
                                  root.metadata['project'] as String,
                                )
                              : null))))
            x.id,
      };
      if (!ids.every(wanted.contains)) return null;
      return (
        candidates: result['project_candidates'],
        at: at,
        summary: result['summary'],
        category: result['category'],
      );
    } catch (_) {
      _problem(path);
      return null;
    }
  }

  String _itemTitle(String projectId, String key) {
    final item =
        (projectId == unassignedScope
                ? unassignedItems
                : projects[projectId]?.nowItems ?? const <NowItemRef>[])
            .where((i) => i.key == key)
            .firstOrNull;
    return clip(item?.display ?? key.substring(0, 12), 80);
  }

  /// 完了・解決の報告の反映状況。記録の作成後にNOWが再生成され、同期されていれば反映済みとする。
  /// 期日・見直す日の依頼にも使う（記録の時刻と反映待ちの置き場所だけが異なる）。
  void _itemRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId, {
    Map<String, DateTime>? times,
    Map<String, String>? outstanding,
    String what = '報告',
  }) {
    final key = m['item_key'] as String, project = projects[m['project_id']];
    var waiting = false;
    if (item.state == 'accepted') {
      final at = (times ?? _resolutionTimes)[recordId],
          generated = m['project_id'] == unassignedScope
              ? unassignedItemsGeneratedAt
              : project?.nowItemsGeneratedAt;
      if (at == null || generated == null || generated.isBefore(at)) {
        waiting = true;
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      } else {
        item.detail = '$whatをMac miniが反映しました。';
      }
    } else if (item.state == 'waiting') {
      waiting = true;
    }
    if (waiting) (outstanding ?? _outstandingItems)[key] = item.id;
  }

  /// 「片付いたかも」の見送りの反映状況。NOWの項目一覧からその候補が消えていれば反映済みとする。
  void _hintDismissRequest(IntakeStatus item, Map<String, dynamic> m) {
    final key = m['item_key'] as String, input = m['input_id'] as String;
    final shown =
        projects[m['project_id']]?.nowItems
            .where((i) => i.key == key)
            .firstOrNull
            ?.hints
            .any((h) => h.inputId == input) ??
        false;
    if (item.state == 'waiting' || (item.state == 'accepted' && shown)) {
      _outstandingHintDismissals['$key/$input'] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '見送りをMac miniが反映しました。';
    }
  }
}
