part of '../repository.dart';

/// プロジェクト未定のメモ・行動と、本人が足した行動・移した行動・引き取った提案の読み取り。
extension HubRepositoryUnassigned on HubRepository {
  /// プロジェクト未定のメモの1行（メモの本文か提案）の項目。項目一覧がない・行が載っていなければnull。
  NowItemRef? unassignedRow(String inputId, String text) => unassignedItems
      .where((i) => i.inputId == inputId && i.text == text)
      .firstOrNull;

  /// プロジェクトを決めずに本人が追加した行動のうち、片付いていないもの（追加した順）。対応前の本体では空。
  /// 本人が連絡待ちの印を付けた行動（[unassignedWaitingActions]）と、「いつかやる」へ移した行動は含めない。
  List<NowItemRef> get unassignedOwnActions => [
    for (final i in unassignedItems)
      if (i.action && !i.resolved && !i.waiting && !i.someday) i,
  ];

  /// プロジェクトを決めずに本人が追加した行動のうち、連絡待ちの印を付けたもの（追加した順）。
  List<NowItemRef> get unassignedWaitingActions => [
    for (final i in unassignedItems)
      if (i.action && i.waiting) i,
  ];

  /// プロジェクト未定の次の一手として数える件数（本人が追加した行動と、その反映待ち）。AIの読み取りの行と、連絡待ちの行動は数えない。
  int get unassignedActionCount =>
      unassignedOwnActions.length + unassignedPendingActions.length;

  /// プロジェクト未定の行のうち、本人が完了・却下したもの（新しい報告順）。
  List<NowItemRef> get closedUnassigned => [
    for (final i in unassignedItems)
      if (i.resolved) i,
  ];

  /// 本体が書く「プロジェクト未定の次の一手」の一覧を読む。原文が届いているメモだけを使う。
  void _readUnassignedActions() {
    const path = HubRepository.unassignedActionsPath;
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final memos = j['memos'], total = j['total_memos'];
      if (j['schema_version'] != 1 ||
          timestamp(j['generated_at']) == null ||
          memos is! List ||
          memos.length > 200 ||
          total is! int ||
          total < memos.length) {
        throw const FormatException();
      }
      final seen = <String>{};
      for (final m in memos) {
        if (m is! Map) throw const FormatException();
        final id = m['input_id'],
            text = m['text'],
            own = m['own_words'],
            task = m['task'],
            suggestions = m['suggestions'],
            at = timestamp(m['occurred_at']);
        if (id is! String ||
            !inputIdPattern.hasMatch(id) ||
            !seen.add(id) ||
            text is! String ||
            text.trim().isEmpty ||
            own is! bool ||
            task is! bool ||
            at == null ||
            suggestions is! List ||
            suggestions.length > 10 ||
            !suggestions.every((s) => s is String && s.trim().isNotEmpty)) {
          throw const FormatException();
        }
        // 原文が届いていないメモは開いて確かめられないので、届いてから載せる。
        final input = _inputs[id];
        if (input == null || input.kind == 'correction') continue;
        // 訂正が届いたメモは、一覧が訂正を反映するまで載せない（本体も、訂正の反映を待つメモを載せない）。
        // 本人の言葉として載っている行は訂正前の一覧のもので、AIの要約の行は訂正の整理が済むまで古い。
        final unit = _unitBySource[id];
        if (unit != null &&
            unit.chain.length > 1 &&
            (own || unit.receipt?['input_id'] != unit.chain.last.sourceId)) {
          continue;
        }
        unassignedMemos.add(
          UnassignedMemo(
            inputId: id,
            at: at,
            text: text.trim(),
            ownWords: own,
            task: task,
            suggestions: [for (final s in suggestions) (s as String).trim()],
          ),
        );
      }
      unassignedTotal = total;
    } catch (_) {
      unassignedMemos.clear();
      unassignedTotal = 0;
      _problem(path);
    }
  }

  /// 本体が書く「プロジェクト未定」の行の項目一覧を読む。原文が届いているメモの行だけを使う。
  void _readUnassignedItems() {
    final path = '90_system/now-items/$unassignedScope.json',
        raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['schema_version'] != 1 ||
          j['project'] != unassignedScope ||
          j['items'] is! List) {
        throw const FormatException();
      }
      final items = [for (final raw in j['items'] as List) _nowItemRef(raw)];
      final seen = <String>{};
      for (final item in items) {
        if (!seen.add(item.key)) throw const FormatException();
        final input = _inputs[item.inputId];
        if (input == null || input.kind == 'correction') continue;
        unassignedItems.add(item);
      }
      unassignedFolds.addAll(_readFolds(path, j['folds']));
      unassignedDeclined.addAll(DeclinedCandidate.parseAll(j['declined']));
      // 一覧全体を読めたときだけ作成日時を使う（壊れた一覧で依頼を「反映した」と扱わない）。
      unassignedItemsGeneratedAt = timestamp(j['generated_at']);
    } catch (_) {
      unassignedItems.clear();
      unassignedFolds.clear();
      unassignedDeclined.clear();
      unassignedItemsGeneratedAt = null;
      _problem(path);
    }
  }

  /// 本人が追加する未解決（決めたい問い）の`meta`か。
  static bool _questionMeta(Object? meta) =>
      meta is Map && meta['action_section'] == 'open';

  /// 行動の`meta`が本体の検査（assertActionMeta）と同じ形か。元の行の参照と、未解決に足す区分のどちらか・両方だけを許す。
  static bool _validActionMeta(Object? meta) =>
      meta == null ||
      (meta is Map &&
          (!meta.containsKey('action_section') || _questionMeta(meta)) &&
          (_actionSourceOf(meta) != null ||
              (_questionMeta(meta) && meta.length == 1)));

  /// 行動の追加に添えた「もう済んでいる」（`done`）の形か。「提案」の行（キーのない元の行）を引き取るときだけ添えられる。
  static bool _validActionDone(Map<String, dynamic> m) =>
      !m.containsKey('done') ||
      m['done'] == true &&
          !_questionMeta(m['meta']) &&
          switch (_actionSourceOf(m['meta'])) {
            final from? => from.key == null,
            null => false,
          };

  /// 行動の元の行の参照（本体のassertActionMetaと同じ形）。形が合わなければnull。
  static ActionSource? _actionSourceOf(Object? meta) {
    if (meta is! Map ||
        meta.keys.any(
          (k) => !const [
            'action_section',
            'action_from_input',
            'action_from_text',
            'action_from_key',
          ].contains(k),
        )) {
      return null;
    }
    final input = meta['action_from_input'],
        text = meta['action_from_text'],
        key = meta['action_from_key'];
    if (input is! String ||
        !inputIdPattern.hasMatch(input) ||
        text is! String ||
        text.isEmpty ||
        text.length > 2000 ||
        (key != null &&
            (key is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(key)))) {
      return null;
    }
    return ActionSource(inputId: input, text: text, key: key as String?);
  }

  /// プロジェクトの作成に添えた最初の次の一手の形（任意の`action_text`と、一緒にだけ送れる元の行）。
  static bool _validCreationAction(Map<String, dynamic> m) {
    final text = m['action_text'];
    final hasFrom = [
      'action_from_input',
      'action_from_text',
      'action_from_key',
    ].any(m.containsKey);
    if (text == null) return !m.containsKey('action_text') && !hasFrom;
    return validActionText(text) && (!hasFrom || _creationActionSource(m) != null);
  }

  /// プロジェクトの作成に添えた最初の次の一手が引き継ぐ元の行。指定がない・形式が合わないときはnull。
  static ActionSource? _creationActionSource(Map<String, dynamic> m) =>
      m.containsKey('action_from_input')
      ? _actionSourceOf({
          for (final k in [
            'action_from_input',
            'action_from_text',
            'action_from_key',
          ])
            if (m.containsKey(k)) k: m[k],
        })
      : null;

  /// この行を最初の次の一手として引き継ぐ、作成を依頼中の新しいプロジェクトの名前。なければnull。
  String? projectCreationTaking(NowItemRef item) => item.action
      ? _creationActionInputs[item.inputId]
      : _creationActionRefs['${item.inputId}\n${item.text}'];

  /// 行動の追加の反映状況。NOWの項目一覧に、受け付けた入力の項目が載れば反映済みとする。
  /// それまでは「反映待ち」としてプロジェクトの次の一手に示す（追加したのに一覧にない時間をなくす）。
  void _actionRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String text,
    String? inputId,
  ) {
    final question = _questionMeta(m['meta']);
    if (question && inputId != null) questionInputs[item.id] = inputId;
    final unassigned = m['project'] == null,
        project = unassigned ? null : projects[m['project']];
    // NOWの本文（NOW.md）に載った、または完了・誤りとして外した後なら反映済み。項目一覧だけに載った
    // （NOWの手編集で本文を作り直せなかった・同期の途中）ときは、行動が見えなくならないよう反映待ちのまま示す。
    // プロジェクト未定の行動は、プロジェクト未定の項目一覧に載れば反映済み（NOWの本文はない）。
    final shown =
        inputId != null &&
        (projects.values.any(
              (p) => p.nowItems.any(
                (i) =>
                    i.inputId == inputId &&
                    i.action &&
                    (i.resolved ||
                        p.sections[i.section]!.any((e) => e.itemKey == i.key)),
              ),
            ) ||
            unassignedItems.any((i) => i.inputId == inputId && i.action));
    final done = m['done'] == true;
    if (item.state == 'accepted') {
      item.detail = shown
          ? done
                ? 'Mac miniが、完了にしました。'
                : 'Mac miniが、${question ? '「まだ決めていないこと」' : '次の一手'}に足しました。'
          : 'Mac miniが受け取り済み。現状の同期を待っています。';
    }
    final from = m['meta'] == null ? null : _actionSourceOf(m['meta']);
    // 断られていない依頼の元の行（行動を移した依頼なら、移した元の行動の入力ID）。
    // 移す先のプロジェクトがこの端末にまだない依頼では、元の行動を隠さない（移した先にも反映待ちとして出せないため）。
    if (from != null &&
        (project != null || unassigned) &&
        const ['waiting', 'accepted'].contains(item.state)) {
      _actionFromInputs.add(from.inputId);
    }
    if ((project == null && !unassigned) ||
        shown ||
        !const ['waiting', 'accepted'].contains(item.state)) {
      return;
    }
    // 追加と一緒に頼んだ期日と繰り返し（本体が載せるまで、反映待ちの行に示す）。形の合わないものは示さない。
    final due = m['due'] is String && validScheduleDate(m['due'] as String)
        ? m['due'] as String
        : null;
    RepeatRule? repeat;
    if (due != null && _validRepeatRequest(m['repeat'])) {
      repeat = RepeatRule.parse(m['repeat']);
    }
    final pending = PendingAction(
      requestId: item.id,
      projectId: project?.id ?? unassignedScope,
      text: text,
      state: item.state,
      from: from,
      inputId: inputId,
      due: due,
      repeat: repeat,
      firmness: due != null && dueFirmnesses.contains(m['firmness'])
          ? m['firmness'] as String
          : null,
      question: question,
    );
    // もう済んでいた候補は、やることの一覧には並べない（元の行だけを外す）。
    if (done) {
      _pendingDone.add(pending);
      _pendingActionStatus[item.id] = item;
      return;
    }
    (question ? project!.pendingQuestions : project?.pendingActions ?? unassignedPendingActions)
        .add(pending);
    _pendingActionStatus[item.id] = item;
  }

  /// NOWの「提案」の行を行動にするときの、元の行（根拠の入力IDと本文）。行の形が合わないときはnull。
  /// 本体はNOWへ本文を無害化（改行を空白に、HTMLコメントの開始を無効に）して載せ、元の本文で照合する。
  /// そのため項目一覧の「提案」か、処理記録から同じ表示になる本文を探し、1件に決まればそれを使う。処理記録がないときは表示の本文を使う。
  ActionSource? proposalSource(NowEntry entry) {
    final m = HubRepository._proposalRow.firstMatch(entry.raw);
    if (m == null) return null;
    final shown = m[1]!, id = m[2]!;
    // 項目一覧には、本体が照合する元の文がそのまま載っている。
    final listed = {
      for (final p in projects.values)
        for (final row in p.proposals)
          if (row.inputId == id && _nowText(row.text) == shown) row.text,
    };
    if (listed.length == 1 && listed.single.length <= 2000) {
      return ActionSource(inputId: id, text: listed.single);
    }
    final candidates = <String>{};
    for (final r in _receiptsByRoot[id] ?? const <Map<String, dynamic>>[]) {
      final result = r['result'];
      if (result is! Map) continue;
      if (result['summary'] case final String s) candidates.add(s);
      if (result['next_action_suggestions'] case final List list) {
        candidates.addAll(list.whereType<String>());
      }
      if (result['extracted'] case final Map extracted) {
        for (final section in ['current', 'next']) {
          if (extracted[section] case final List list) {
            for (final v in list) {
              if (v is Map && v['text'] is String) candidates.add(v['text']);
            }
          }
        }
      }
    }
    final found = candidates.where((t) => _nowText(t) == shown).toList();
    final text = found.length == 1
        ? found.single
        : found.isEmpty && !shown.contains('&lt;!--')
        ? shown
        : null;
    if (text == null || text.length > 2000) return null;
    return ActionSource(inputId: id, text: text);
  }

  /// AIが[item]の文を、処理記録の[section]（current・next・open）として抜き出しているか。
  bool _extractedAs(NowItemRef item, String section) =>
      (_receiptsByRoot[item.inputId] ?? const []).any((r) {
        final result = r['result'];
        final extracted = result is Map ? result['extracted'] : null;
        final list = extracted is Map ? extracted[section] : null;
        return list is List &&
            list.any((v) => v is Map && v['text'] == item.text);
      });

  /// 「未確認」の読み取りのうち、AIが次の一手として抜き出したものか（現在地にも同じ文があるときも、次の一手として扱う）。
  /// 本体は、現在地と次の一手のどちらから抜き出した「未確認」も未解決の欄へ載せ、項目一覧にはどちらかを書かないため、処理記録で見分ける。
  bool unverifiedNext(NowItemRef item) =>
      item.section == 'open' &&
      !item.action &&
      item.label == '未確認: ' &&
      _extractedAs(item, 'next');

  /// 未解決の欄に載っていても、決めることではない、AIの読み取りか。
  /// 確かめていない現在地（「未確認」のうち、現在地としてだけ抜き出したもの）と、前の作業要約の現在地にだけある文が当たる。
  /// 処理記録がまだ届いていない行は、何の文か分からないので、隠さずに決めることとして扱う。
  bool openReading(NowItemRef item) =>
      item.section == 'open' &&
      !item.action &&
      (item.label == '未確認: '
          ? _extractedAs(item, 'current') && !_extractedAs(item, 'next')
          : item.label.startsWith('過去の報告との差異'));

  /// 反映待ちの行動の元にした行（作業要約の次の一手・未解決・「提案」）を、それぞれの欄から外す。
  /// 未解決は、項目キーで指して引き取った行と、キーのない「提案」の行から引き取るのを待っている間の、同じメモ・同じ文面の写し
  /// （AIが未確認の次の一手としても抜き出した行）のうち、本人が印を付けていない行を外す。反映した後は本体の一覧に従う
  /// （本体のmergeProposalCopiesは、アプリが読まない印も見て残すかを決めるため）。
  /// 本体も反映するとどのプロジェクトのNOWからも外すため、反映待ちの間に二重に並べたり数えたりしない。
  void _hideTakenOver() {
    final moved = _hideMovedActions();
    // 反映済みの行動の元の行も外す。同期の順で、行動の載った一覧（プロジェクト未定など）だけが先に届き、
    // 元の行のNOWがまだ古いときに、二重に並べたり数えたりしないため。
    final taken = _takenRefs;
    _hideSettledRows(taken, moved);
    if (taken.isEmpty) return;
    final keys = _takenKeys,
        pending = {
          for (final a in _allPendingActions)
            if (a.from case final from?) '${from.inputId}\n${from.text}',
        };
    bool marked(NowItemRef i) =>
        i.scheduled ||
        i.effort != null ||
        i.contexts.isNotEmpty ||
        i.waitingSince != null ||
        i.somedaySince != null ||
        i.progressSince != null ||
        i.steps != null ||
        i.after != null ||
        // 「次に話すこと」の印も、本体（mergeProposalCopies）と同じく印として数える。
        i.agendaId != null ||
        i.promiseId != null ||
        i.delegationId != null ||
        i.question != null;
    for (final p in projects.values) {
      for (final section in const ['next', 'open']) {
        p.sections[section]!.removeWhere((e) {
          final item = e.itemKey == null
              ? null
              : p.nowItems.where((i) => i.key == e.itemKey).firstOrNull;
          if (item == null ||
              item.action ||
              !taken.contains('${item.inputId}\n${item.text}')) {
            return false;
          }
          return section == 'next' ||
              keys.contains(item.key) ||
              (pending.contains('${item.inputId}\n${item.text}') &&
                  !marked(item));
        });
      }
      p.sections['proposals']!.removeWhere((e) {
        final from = proposalSource(e);
        return from != null && taken.contains('${from.inputId}\n${from.text}');
      });
    }
  }

  /// 別の置き場へ移した行動（本人が追加した行動）を、元の置き場から外す。
  /// 本体は移した元の行動を一覧から外すが、移す依頼の反映待ちの間と、移した先の一覧だけが先に同期されたときに、
  /// 二重に並べたり数えたりしないため。行動は入力1件が1項目なので、入力IDで判定する（本体と同じ）。
  /// 移した後は、元の行動の追加の依頼が「反映待ち」に戻らないようにする（元の行動は一覧から外れるため）。
  /// 元の行の根拠の入力ID（移した行動と、AIの行から引き取った行動）を返す。
  Set<String> _hideMovedActions() {
    // 本体と同じく、同期済みの行動の入力の元の行も含める（本体のCLIで移した行動や、移した後にさらに移した行動）。
    final sources = [
      for (final r in _inputs.values)
        if (r.kind == 'action') ?_actionSourceOf(r.metadata['meta']),
    ];
    // 引き取ったAIの行は、行動をほかへ移した後や、一覧から消えた後も、引き取ったものとして覚えておく（本体も隠し続ける）。
    _movedRefs.addAll([for (final f in sources) '${f.inputId}\n${f.text}']);
    final moved = <String>{
      ..._actionFromInputs,
      for (final from in sources) from.inputId,
      for (final i in [
        for (final p in projects.values) ...p.nowItems,
        ...unassignedItems,
      ])
        if (i.action && i.fromInputId != null) i.fromInputId!,
    };
    if (moved.isEmpty) return moved;
    bool gone(NowItemRef i) => i.action && moved.contains(i.inputId);
    // 外す行動が引き取った元の行（AIの行）は、引き取ったものとして覚えておく（本体も元の行を隠し続ける）。
    for (final i in [
      for (final p in projects.values) ...p.nowItems,
      ...unassignedItems,
    ]) {
      if (gone(i) && i.fromInputId != null && i.fromText != null) {
        _movedRefs.add('${i.fromInputId}\n${i.fromText}');
      }
    }
    for (final p in projects.values) {
      final keys = {
        for (final i in p.nowItems)
          if (gone(i)) i.key,
      };
      if (keys.isNotEmpty) {
        for (final section in const ['next', 'open']) {
          p.sections[section]!.removeWhere((e) => keys.contains(e.itemKey));
        }
        p.nowItems.removeWhere((i) => keys.contains(i.key));
      }
    }
    unassignedItems.removeWhere(gone);
    for (final list in [
      for (final p in projects.values) ...[
        p.pendingActions,
        p.pendingQuestions,
      ],
      unassignedPendingActions,
    ]) {
      list.removeWhere((a) {
        if (a.inputId == null || !moved.contains(a.inputId)) return false;
        _pendingActionStatus[a.requestId]?.detail =
            'Mac miniが、${a.question ? '「まだ決めていないこと」' : '次の一手'}に足しました。';
        return true;
      });
    }
    _pendingDone.removeWhere((a) {
      if (a.inputId == null || !moved.contains(a.inputId)) return false;
      _pendingActionStatus[a.requestId]?.detail = 'Mac miniが、完了にしました。';
      return true;
    });
    return moved;
  }

  /// 同じ文[text]のやることを、もう自分で足してあるか（反映を待っているものと、片付けたものを含む）。
  bool ownActionAdded(String text) {
    final same = text.trim();
    return _allPendingActions.any(
          (a) => !a.question && a.text.trim() == same,
        ) ||
        [
          for (final p in projects.values) ...p.nowItems,
          ...unassignedItems,
        ].any((i) => i.action && i.text.trim() == same);
  }

  /// 反映待ちの追加（次の一手・未解決・プロジェクト未定）のすべて。
  Iterable<PendingAction> get _allPendingActions => [
    for (final p in projects.values) ...[
      ...p.pendingActions,
      ...p.pendingQuestions,
    ],
    ...unassignedPendingActions,
    ..._pendingDone,
  ];

  /// 行動にした行（反映待ちの行動の元と、どの置き場の行動にも記録された元の行）の、根拠の入力IDと本文の組。
  Set<String> get _takenRefs => {
    ..._movedRefs,
    ..._creationActionRefs.keys,
    for (final a in _allPendingActions)
      if (a.from case final from?) '${from.inputId}\n${from.text}',
    for (final i in [
      for (final p in projects.values) ...p.nowItems,
      ...unassignedItems,
    ])
      if (i.fromInputId != null && i.fromText != null)
        '${i.fromInputId}\n${i.fromText}',
  };

  /// 行動にした行の、根拠の入力IDと本文の組（改行でつなぐ）。まとめて確かめるときに使う（1行だけなら[takenOver]）。
  Set<String> get takenOverRefs => _takenRefs;

  /// 行動にした行のうち、項目キーで指した行のキー（反映待ちの行動と、どの置き場の行動にも記録された元の行）。
  Set<String> get _takenKeys => {
    for (final a in _allPendingActions)
      ?a.from?.key,
    for (final i in [
      for (final p in projects.values) ...p.nowItems,
      ...unassignedItems,
    ])
      ?i.fromKey,
  };

  /// 項目[itemKey]を引き取った（ほかのプロジェクトへ移した・やることにした）、反映待ちの追加の依頼ID。なければnull。
  String? movingRequestIdFor(String itemKey) => _allPendingActions
      .where((a) => a.from?.key == itemKey)
      .firstOrNull
      ?.requestId;

  /// 反映待ちの行動の元にした行か（どのプロジェクトの行動でも、プロジェクト未定の行動でも、
  /// 同じ行は本人が引き取ったものとして扱う。本体と同じ）。
  bool pendingActionFrom(String inputId, String text) =>
      _allPendingActions.any((a) => a.from?.inputId == inputId && a.from?.text == text);

  /// 行動にした行か（反映待ちの行動の元か、どの置き場の行動の元の行として記録されているか）。
  bool takenOver(String inputId, String text) =>
      _takenRefs.contains('$inputId\n$text');
}
