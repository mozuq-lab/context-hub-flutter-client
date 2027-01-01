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
                      !validExclusionLine(j['reason'], j['not_doing_line']) ||
                      j['project_id'] is! String ||
                      j['input_id'] is! String ||
                      !inputIdPattern.hasMatch(j['input_id'])
                : j['reason'] != null ||
                      j['note'] != null ||
                      j['not_doing_line'] != null)) {
          throw const FormatException();
        }
        // 統合元のプロジェクトで付けた記録は、統合先の項目の記録として読む。
        final id = j['id'] as String, key = _settledItemKey(j);
        _resolutionTimes[id] = at;
        if (j['action'] == 'reopen') _reopenIds.add(id);
        if (j['source_event_id'] case final String event
            when event.startsWith('action-done:')) {
          _doneInputs[event.substring('action-done:'.length)] = id;
        }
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
                          (r['note'] != null &&
                              !validExclusionNote(r['note'])) ||
                          !validExclusionLine(r['reason'], r['not_doing_line'])
                    : r['action'] != null ||
                          r['reason'] != null ||
                          r['note'] != null ||
                          r['not_doing_line'] != null))) ||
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
    // 本人が付けた「頼まれたこと」の印。旧版の一覧と印のない項目にはない。相手は登録した人のIDか名前のどちらか1つ。
    final promise = i['promise'];
    if (promise != null &&
        (promise is! Map ||
            promise['id'] is! String ||
            !RegExp(r'^PROM-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(promise['id']) ||
            !validScheduleDate(promise['since']) ||
            !promise.keys.every(
              (k) => const {'id', 'since', 'person', 'who'}.contains(k),
            ) ||
            (promise['person'] == null) == (promise['who'] == null) ||
            (promise['person'] != null &&
                (promise['person'] is! String ||
                    !personIdPattern.hasMatch(promise['person']))) ||
            (promise['who'] != null && !validWaitWho(promise['who'])))) {
      throw const FormatException();
    }
    // 本人が付けた「AIに任せる」の印。旧版の一覧と印のない項目にはない。
    final delegation = i['delegation'];
    if (delegation != null &&
        (delegation is! Map ||
            delegation['id'] is! String ||
            !RegExp(r'^DELEG-[0-9A-HJKMNP-TV-Z]{26}$')
                .hasMatch(delegation['id']) ||
            !validScheduleDate(delegation['since']) ||
            !delegation.keys.every(
              (k) => const {'id', 'since', 'to', 'note'}.contains(k),
            ) ||
            (delegation['to'] != null &&
                !validDelegationText(delegation['to'], delegationToChars)) ||
            (delegation['note'] != null &&
                !validDelegationText(
                  delegation['note'],
                  delegationNoteChars,
                )))) {
      throw const FormatException();
    }
    // 本人が未解決に並べた選択肢。旧版の一覧と選択肢のない項目にはない。
    final rawOptions = i['options'];
    final options = <ItemOption>[];
    if (rawOptions != null) {
      if (rawOptions is! Map ||
          rawOptions['id'] is! String ||
          !RegExp(r'^OPT-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(rawOptions['id']) ||
          !validScheduleDate(rawOptions['since']) ||
          !rawOptions.keys.every((k) => const {'id', 'since', 'list'}.contains(k)) ||
          rawOptions['list'] is! List) {
        throw const FormatException();
      }
      for (final o in rawOptions['list'] as List) {
        if (o is! Map ||
            !o.keys.every((k) => const {'label', 'pros', 'cons'}.contains(k)) ||
            o['label'] is! String ||
            (o['pros'] != null && o['pros'] is! String) ||
            (o['cons'] != null && o['cons'] is! String)) {
          throw const FormatException();
        }
        options.add(
          ItemOption(
            o['label'] as String,
            pros: o['pros'] as String?,
            cons: o['cons'] as String?,
          ),
        );
      }
      // 文字数の上限は本体の一覧（item_options）で変わりうるので、ここでは数と名前の重なりだけを確かめる。
      if (!validOptionList(options, labelMax: 1000, noteMax: 1000)) {
        throw const FormatException();
      }
    }
    // 本人が振り分けたプロジェクトの節目。旧版の一覧と振り分けのない項目にはない。
    final milestone = i['milestone'];
    if (milestone != null &&
        (milestone is! Map ||
            milestone.length != 2 ||
            milestone['id'] is! String ||
            !itemMilestoneIdPattern.hasMatch(milestone['id']) ||
            milestone['milestone'] is! String ||
            !milestoneIdPattern.hasMatch(milestone['milestone']))) {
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
      exclusionLine: r is Map ? r['not_doing_line'] as String? : null,
      scheduleId: sc is Map ? sc['id'] as String : null,
      due: sc is Map ? sc['due'] as String? : null,
      reviewAfter: sc is Map ? sc['review_after'] as String? : null,
      repeat: repeat,
      // 期日の重み（必ず・目安）。知らない値は重みなしとして読む（項目一覧全体は捨てない）。
      firmness:
          sc is Map &&
              sc['due'] != null &&
              dueFirmnesses.contains(sc['firmness'])
          ? sc['firmness'] as String
          : null,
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
      promiseId: promise is Map ? promise['id'] as String : null,
      promiseSince: promise is Map ? promise['since'] as String : null,
      promisePerson: promise is Map ? promise['person'] as String? : null,
      promiseWho: promise is Map ? promise['who'] as String? : null,
      delegationId: delegation is Map ? delegation['id'] as String : null,
      delegationSince: delegation is Map ? delegation['since'] as String : null,
      delegationTo: delegation is Map ? delegation['to'] as String? : null,
      delegationNote: delegation is Map ? delegation['note'] as String? : null,
      // 任されたAIからの質問。形が合わないときは質問だけを出さない。
      question: ItemQuestion.tryParse(i['question']),
      optionsId: rawOptions is Map ? rawOptions['id'] as String : null,
      optionsSince: rawOptions is Map ? rawOptions['since'] as String : null,
      options: options,
      milestoneMarkId: milestone is Map ? milestone['id'] as String : null,
      milestoneId: milestone is Map ? milestone['milestone'] as String : null,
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
      // 作業したAIの名指し。形が合わないときは名指しだけを出さない。
      worked: r == null ? ItemWorked.tryParse(i['worked']) : null,
      // 項目についてのメモ（片付いた項目にも残る）。形が合わないときはメモだけを出さない。
      notes: ItemNotes.tryParse(i['notes']),
      title: itemTitleOf(i['title']),
      related: r == null ? _relatedOf(i['related']) : const [],
    );
  }

  /// 項目一覧の`related`（この項目に触れていると、AIが推定したメモ）。形の合わないものと、原文の届いていないメモは飛ばす。
  List<NowItemHint> _relatedOf(Object? raw) => [
    if (raw is List)
      for (final r in raw.take(50))
        if (r case {'input_id': final String id, 'quote': final String quote}
            when _inputs.containsKey(id) && quote.trim().isNotEmpty)
          NowItemHint(inputId: id, quote: quote, at: _inputs[id]!.at),
  ];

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
        project.folds.addAll(_readFolds(path, j['folds']));
        project.proposals.addAll(ListedProposal.parseAll(j['proposals']));
        project.declined.addAll(DeclinedCandidate.parseAll(j['declined']));
        project.declinedTotal = DeclinedCandidate.totalOf(j['declined_total']);
        try {
          // 書いていないとき・対応前の本体では欄がない。
          if (JsonRecord(j).optRecord('current') case final current?) {
            project.ownCurrent = ProjectCurrent.from(current);
          }
          if (JsonRecord(j).optRecord('current_draft') case final draft?) {
            project.currentDraft = CurrentDraft.from(draft);
          }
        } catch (error) {
          // 現在地だけを読めないときも、項目の操作は止めない。
          _problem(path, error);
        }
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
        _joinTwinRows(project, j['items'] as List);
        _joinEditedRows(project);
      } catch (_) {
        project.nowItems.clear();
        project.folds.clear();
        project.proposals.clear();
        project.declined.clear();
        project.declinedTotal = null;
        _problem(path);
      }
    }
  }

  /// 本体が「未解決」の欄の行の頭に付ける区分の語のうち、決めることではない読み取りに付くもの。
  static const _readingLabels = ['未確認: ', '過去の報告との差異（矛盾・時点差は未確認）: '];

  /// 本体が「次の一手」「未解決」の欄の行の頭に付ける区分の語（付かない行もある）。
  static const _rowLabels = [
    ..._readingLabels,
    '未解決: ',
    '提案・判断待ち: ',
    actionLabel,
    questionLabel,
    '',
  ];

  /// 「次の一手」「未解決」の行の、文（頭に区分の語が付くことがある）と、もとのメモ。
  static final _sourcedRow = RegExp(
    r'^(.+?) \[(IN-[0-9A-HJKMNP-TV-Z]{26})\]\(',
  );

  /// 自分で足したやること・決めることの行[raw]の、もとの入力ID。ほかの行ではnull。
  static String? _ownRowInput(String raw) =>
      switch (_sourcedRow.firstMatch(raw)) {
        final row?
            when row[1]!.startsWith(actionLabel) ||
                row[1]!.startsWith(questionLabel) =>
          row[2],
        _ => null,
      };

  /// 項目一覧が、NOWと同じ回か、それより後に作られたか（NOWを手で直したプロジェクトでは、本体は項目一覧だけを書き直す）。
  static bool _listedAfterNow(HubProject project) =>
      switch ((project.nowItemsGeneratedAt, project.generatedAt)) {
        (final listed?, final now?) => !listed.isBefore(now),
        (final listed, _) => listed != null,
      };

  /// 文を直した、自分で足したやること・決めることの行を、入力IDで項目に結び付けて、項目一覧の文で出す。
  ///
  /// NOWに直す前の文が残っている間（NOWを手で直したプロジェクトと、項目一覧が先に届いたとき）も、操作できるようにする。
  static void _joinEditedRows(HubProject project) {
    if (!_listedAfterNow(project)) return;
    for (final section in const ['next', 'open']) {
      final rows = project.sections[section]!,
          joined = {for (final e in rows) ?e.itemKey};
      for (final entry in rows) {
        if (entry.itemKey != null) continue;
        final input = _ownRowInput(entry.raw),
            item = project.nowItems
                .where(
                  (i) =>
                      i.action &&
                      !i.resolved &&
                      i.section == section &&
                      i.inputId == input,
                )
                .firstOrNull;
        if (item != null && joined.add(item.key)) {
          entry
            ..itemKey = item.key
            ..text = item.display;
        }
      }
    }
  }

  /// 項目一覧では、もう「やらない」にした・片付けた・やることにした・移したことになっているのに、NOWに残っている行を外す。
  /// [taken]は、やることにした行（根拠の入力IDと本文の組）、[moved]は、移した行動の入力ID。
  ///
  /// 項目一覧が先に届いたときのほか、NOWを手で直したプロジェクトでは、本体が項目一覧だけを書き直すので、残ったままになる。
  /// 項目に結び付かないので、出しても何も操作できない。
  void _hideSettledRows(Set<String> taken, Set<String> moved) {
    String shown(String inputId, String text) => '$inputId\n${_nowText(text)}';
    final gone = {
      for (final ref in taken)
        if (ref.indexOf('\n') case final at)
          shown(ref.substring(0, at), ref.substring(at + 1)),
    };
    for (final project in projects.values) {
      if (project.nowItemsGeneratedAt == null) continue;
      for (final section in const ['next', 'open']) {
        final settled = {
          ...gone,
          // 断った候補と同じメモの同じ文は、本体が「提案」にも「未解決」にも載せない。
          if (section == 'open')
            for (final d in project.declined) shown(d.inputId, d.text),
          for (final i in project.nowItems)
            if (i.resolved && i.section == section) shown(i.inputId, i.text),
        },
            // 自分で足したものは、文を直した後に片付けていても、入力IDで分かる。
            own = {
          ...moved,
          if (_listedAfterNow(project))
            for (final i in project.nowItems)
              if (i.resolved && i.action && i.section == section) i.inputId,
        };
        if (settled.isEmpty && own.isEmpty) continue;
        project.sections[section]!.removeWhere((entry) {
          final row = entry.itemKey == null
              ? _sourcedRow.firstMatch(entry.raw)
              : null;
          if (row == null) return false;
          final text = row[1]!, input = row[2]!;
          return own.contains(_ownRowInput(entry.raw)) ||
              _rowLabels.any(
                (label) =>
                    text.startsWith(label) &&
                    settled.contains('$input\n${text.substring(label.length)}'),
              );
        });
      }
    }
  }

  /// 同じメモの同じ文が、確かめていない現在地と決めることの両方に抜き出されると、NOWには区分の語だけが違う2行が載り、
  /// 項目一覧には先の1件だけが載る（項目キーが同じため）。結び付かない行を残すと何も操作できないので、1行にまとめる。
  /// 決めることの行を残し、項目もその区分の語で読む。[raws]は項目一覧の`items`（[HubProject.nowItems]と同じ並び）。
  void _joinTwinRows(HubProject project, List<Object?> raws) {
    final rows = project.sections['open']!;
    for (final entry in rows.where((e) => e.itemKey == null).toList()) {
      for (final (at, item) in project.nowItems.indexed) {
        if (item.resolved || item.section != 'open' || item.action) continue;
        final rest =
                '${item.display.substring(item.label.length)} [${item.inputId}](',
            label = [..._readingLabels, '未解決: ', '提案・判断待ち: ', '']
                .where(
                  (l) => l != item.label && entry.raw.startsWith('$l$rest'),
                )
                .firstOrNull;
        if (label == null) continue;
        final twin = rows.where((e) => e.itemKey == item.key).firstOrNull;
        if (twin != null &&
            (_readingLabels.contains(label) ||
                !_readingLabels.contains(item.label))) {
          rows.remove(entry);
        } else {
          rows.remove(twin);
          entry.itemKey = item.key;
          project.nowItems[at] = _nowItemRef({
            ...raws[at] as Map<String, dynamic>,
            'label': label,
          });
        }
        break;
      }
    }
  }

  /// 反映を待っている、このプロジェクトの現在地の依頼（最後の1件）。
  PendingProjectCurrent? pendingCurrentOf(String projectId) =>
      _pendingCurrents[projectId];

  /// 現在地を書いた後に届いた、このプロジェクトの記録（メモと作業要約）の数。
  int recordsSinceCurrent(String projectId, ProjectCurrent current) => _units
      .where(
        (u) =>
            u.root.kind != 'action' &&
            u.related.contains(projectId) &&
            (u.root.at?.isAfter(current.writtenAt) ?? false),
      )
      .length;

  /// 現在地の依頼の反映状況。受け付けた記録より後に作り直した項目一覧が届けば反映済みとする
  /// （その後に別の端末などで書き直されていることもある）。
  void _currentRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    List<String> lines,
    String? recordId,
  ) {
    // 受け付けた後に統合されたプロジェクトの現在地は、統合先に載る。
    final projectId = resolveProject(m['project_id'] as String),
        project = projects[projectId];
    void wait() => _pendingCurrents[projectId] = PendingProjectCurrent(
      requestId: item.id,
      lines: lines,
      state: item.state,
      at: item.at,
    );
    if (item.state == 'waiting') return wait();
    if (item.state != 'accepted') return;
    final listed = project?.nowItemsGeneratedAt;
    if (recordId == null ||
        listed == null ||
        listed.isBefore(ulidTime(recordId.substring(4)))) {
      wait();
      item.detail = 'Mac miniが受け取り済み。現在地の同期を待っています。';
      return;
    }
    item.detail =
        project!.ownCurrent?.id == recordId ||
            (lines.isEmpty && project.ownCurrent == null)
        ? '現在地をMac miniが反映しました。'
        : '現在地をMac miniが反映しました（その後に書き直されています）。';
  }

  /// 反映を待っている、この項目への片付けた（または元に戻す・外す・「やらない」にする）報告。「提案」の行のキーでも引ける。
  String? itemRequestIdFor(String itemKey) => _outstandingItems[itemKey];

  /// 片付けた・外した項目への依頼で、反映を待っているもの。trueは元に戻す依頼、falseは片付けた・外した依頼（一覧が、受け取りの
  /// 知らせより先に届いたとき）。なければnull。
  bool? returningItem(String itemKey) => itemRequestIdFor(itemKey) == null
      ? null
      : _outstandingItemActions[itemKey] == 'reopen';

  /// 完了にした・決まったことにした報告を送って、反映を待っているか（外す・元に戻す・繰り返しをやめるは含まない）。
  bool itemSettling(NowItemRef item) =>
      _outstandingItemActions[item.key] == 'resolve' && !item.repeating;

  /// [itemRequestIdFor]の依頼を、画面に出す名前（「完了」「決まった」など）。依頼していなければnull。
  String? itemRequestNameFor(NowItemRef item) =>
      switch (_outstandingItemActions[item.key]) {
        null => null,
        'reopen' => '「元の欄に戻す」',
        'exclude' => '「外す」',
        'decline' => '「やらない」',
        _ when item.repeating => '「繰り返しをやめる」',
        _ => settledQuestion(item) ? '「決まった」' : '完了',
      };

  /// 片付けたときに「決まった」と示す項目（決める問い）か。ほかは「完了」と示す。「未確認」の次の一手は、欄は「まだ決めていないこと」でも、
  /// 決めることではない。
  bool settledQuestion(NowItemRef item) =>
      item.section == 'open' && !unverifiedNext(item);

  /// 置き場（プロジェクトIDかプロジェクト未定）の項目一覧。読めない・ない置き場はnull。
  List<NowItemRef>? itemsOf(String scope) => scope == unassignedScope
      ? (unassignedItemsGeneratedAt == null ? null : unassignedItems)
      : projects[scope]?.nowItemsGeneratedAt == null
      ? null
      : projects[scope]!.nowItems;

  /// 行動[item]の元の行（移す前の行動・行動にする前のAIの行）を、新しい順にさかのぼる（本体のactionSourcesと同じ）。
  /// 移すたびに入力が変わり、項目一覧にはすぐ前の行しか載らないので、それより前は、行動の原文から引く。
  Iterable<ActionSource> actionSources(NowItemRef item) sync* {
    final seen = <String>{};
    var from = switch ((item.fromInputId, item.fromText)) {
      (final input?, final text?) => ActionSource(
        inputId: input,
        text: text,
        key: item.fromKey,
      ),
      _ => null,
    };
    while (from != null && seen.add(from.inputId)) {
      yield from;
      from = _isAction(from.inputId)
          ? HubRepositoryUnassigned._actionSourceOf(
              _inputs[from.inputId]!.metadata['meta'],
            )
          : null;
    }
  }

  /// 入力[inputId]が、本人が足した行動・問いか（入力1件が1項目になる）。原文が届いていなければ、AIの行の入力として扱う（本体と同じ）。
  bool _isAction(String? inputId) => _inputs[inputId]?.kind == 'action';

  /// 行動[item]が、前に見た行と同じものか。文を直すと項目キーが、移すと入力も変わるので、元の行をさかのぼって比べる
  /// （本体のlocatePrerequisiteと同じ）。前に見た行は、項目キー[keys]と、行動ならその入力ID[action]、AIの行なら入力IDと文[row]で指す。
  bool sameAction(
    NowItemRef item,
    Set<String> keys, {
    String? action,
    (String?, String)? row,
  }) =>
      item.action &&
      (item.inputId == action ||
          actionSources(item).any(
            (f) =>
                keys.contains(f.key) ||
                f.inputId == action ||
                (f.inputId, f.text) == row,
          ));

  /// 先の項目を一覧から探す（本体のlocatePrerequisiteと同じ）。統合したプロジェクトの項目は統合先の項目として、キー、同じ行動
  /// （ほかの置き場へ移した行動も探す。[sameAction]）、同じ欄・同じ本文が1件だけ（先の項目が本人の行動なら使わない）、の順に探す。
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
    final input = ref.inputId, ofAction = _isAction(input);
    for (final s in [
      scope,
      ...[
        unassignedScope,
        ...projects.keys,
      ].where((s) => s != scope),
    ]) {
      final moved = itemsOf(s)
          ?.where(
            (i) => sameAction(
              i,
              {ref.itemKey, key},
              action: ofAction ? input : null,
              row: (input, ref.text),
            ),
          )
          .firstOrNull;
      if (moved != null) return (scope: s, key: moved.key, item: moved);
    }
    // AIの行は、根拠が変わっても同じ文の行をたどる。本人の行動は、文が同じでもAIの行とは別の項目なので、見当たらないものとする。
    final same = [
      if (!ofAction)
        for (final i in own ?? const <NowItemRef>[])
          if (i.section == ref.section && i.text == ref.text) i,
    ];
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
      project.warnings.add(HubProject.notMade);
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
      project.lastMovedAt = timestamp(m['last_moved_at']);
      project.nowRecordId = recordId(path);
      if (region == null ||
          m['project'] != project.id ||
          m['generated_hash'] != 'sha256:${digest(region.auto)}') {
        project.warnings.add(HubProject.changedWarning);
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
          final row = line.startsWith('- ') ? line.substring(2) : line;
          final item = NowEntry(
            line.replaceFirst(RegExp(r'^[-*]\s+'), '').trim(),
            raw: row,
            // AIが読み取った行には必ず出典が付く。出典のない行だけを本人の行として読む。
            own:
                section == 'current' &&
                projectCurrentRow.hasMatch(row) &&
                !row.contains(RegExp(r'\[IN-[0-9A-HJKMNP-TV-Z]{26}\]\(')),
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

  /// 依頼の見出しに出す、項目の文（画面の行と同じく、「本人が追加: 」などの区分の語を付けない）。
  /// 見つからないのは、置き場を移した・文面を直した・もとのメモが訂正されたなどで、項目の一覧から外れたとき。
  String _itemTitle(String projectId, String key) => switch (_itemOf(
    projectId,
    key,
  )) {
    final item? => clip(item.shown, 80),
    null => 'いまの一覧にない項目',
  };

  NowItemRef? _itemOf(String projectId, String key) =>
      (projectId == unassignedScope
              ? unassignedItems
              : projects[projectId]?.nowItems ?? const <NowItemRef>[])
          .where((i) => i.key == key)
          .firstOrNull;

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
    if (!waiting) return;
    (outstanding ?? _outstandingItems)[key] = item.id;
    if (outstanding == null && m['action'] is String) {
      _outstandingItemActions[key] = m['action'] as String;
    }
    if (m.containsKey('someday')) {
      _outstandingSomedayMoves[key] = _SomedayMove.of(m);
    }
  }

  /// AIからの質問への答え・取り下げの反映状況。受領結果の`questionId`は質問そのもののIDなので、記録の時刻では確かめず、
  /// 項目一覧の質問が頼んだ状態になっているか、受け付けた後に項目一覧が作り直されていれば反映済みとする。
  void _answerRequest(IntakeStatus item, _IntakeRead read) {
    final m = read.m,
        key = m['item_key'] as String,
        unassigned = m['project_id'] == unassignedScope,
        project = projects[m['project_id']];
    if (item.state == 'waiting') {
      _outstandingAnswers[key] = item.id;
    } else if (item.state == 'accepted') {
      final question =
          (unassigned ? unassignedItems : project?.nowItems ?? const [])
              .where((i) => i.key == key)
              .firstOrNull
              ?.question;
      final generated = unassigned
          ? unassignedItemsGeneratedAt
          : project?.nowItemsGeneratedAt;
      final shown =
          question != null &&
          question.askId == m['question_id'] &&
          (m['action'] == 'dismiss'
              ? question.state == 'dismissed'
              : question.answer ==
                    parseQuestionAnswer(
                      read.doc.body,
                      maxChars: 10000,
                      maxLines: 1000,
                    ));
      final received = read.received;
      if (shown ||
          (generated != null &&
              received != null &&
              !generated.isBefore(received))) {
        item.detail = m['action'] == 'dismiss'
            ? '「答えなくてよい」を、Mac miniが反映しました。'
            : '質問への答えをMac miniが反映しました。';
      } else {
        _outstandingAnswers[key] = item.id;
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      }
    }
  }

  /// 「片付いたかも」の見送りの反映状況。NOWの項目一覧からその候補が消えていれば反映済みとする。
  /// 見送りの依頼[m]が、「片付いたかも」へのものか（falseなら「関係ありそうなメモ」へのもの）。[answerId]は、受け取られた後の、見送りの
  /// 記録のID。まだなら、いまの一覧にどちらで出ているかで決める。
  bool _hintAnswered(Map<String, dynamic> m, [String? answerId]) {
    final input = m['input_id'] as String,
        item = projects[resolveProject(m['project_id'] as String)]?.nowItems
            .where((i) => i.key == m['item_key'])
            .firstOrNull;
    if (answerId == null || !(_droppedRelations?.contains(answerId) ?? false)) {
      if (item?.hints.any((h) => h.inputId == input) ?? false) return true;
      if (item?.related.any((h) => h.inputId == input) ?? false) return false;
    }
    return _doneHint(answerId, input);
  }

  /// 受け取られた見送り[answerId]が、「片付いたかも」へのものか（falseなら「関係ありそうなメモ」へのもの）。
  bool doneHintAnswered(String answerId) =>
      _doneHint(answerId, _answerReads[answerId]?.m['input_id']);

  /// 本体は、つながりの記録に見送りの印を残す。記録が古くなって消えた後は、メモ[input]の読み取りに「片付いたかも」が1つもなければ、
  /// つながりへの答えとする。つながりの記録を書かない本体には、「片付いたかも」しかない。
  bool _doneHint(String? answerId, Object? input) {
    final dropped = _droppedRelations;
    if (dropped == null) return true;
    if (dropped.contains(answerId)) return false;
    final read = _receiptsByRoot[input] ?? const [];
    return read.isEmpty ||
        read.any(
          (r) => switch (r['result']) {
            {'resolution_hints': [_, ...]} => true,
            _ => false,
          },
        );
  }

  /// 「関係ない」と見送られたつながり（本体の`item-relations.json`）の、見送りの記録のID。記録がないか、読めなければnull。
  static Set<String>? _readDroppedRelations(String? raw) {
    if (raw == null) return null;
    try {
      return {
        for (final r in JsonRecord.versioned(raw).records('relations'))
          ?r.optStr('dismissal_id'),
      };
    } catch (_) {
      return null;
    }
  }

  void _hintDismissRequest(IntakeStatus item, Map<String, dynamic> m) {
    final key = m['item_key'] as String, input = m['input_id'] as String;
    final shown =
        projects[m['project_id']]?.nowItems
            .where((i) => i.key == key)
            .firstOrNull
            ?.hinted(input) ??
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
