part of '../repository.dart';

const AnswerReversal _reversalWaiting = (
      state: ReversalState.waiting,
      way: null,
    ),
    _reversalSent = (state: ReversalState.sent, way: null),
    _reversalBack = (state: ReversalState.back, way: null),
    _reversalChanged = (state: ReversalState.changed, way: null);
AnswerReversal _reversalReady(Reversal way) =>
    (state: ReversalState.ready, way: way);

/// 送った答えを、Mac miniが受け取った後に元へ戻す方法。種類ごとの戻し方は、受付の定義（`_IntakeKind.reverse`）に置く。
///
/// 受け取られる前の依頼は取り消せる（`HubController.withdrawRequest`）。受け取られた後は、逆の依頼を送って戻す。
extension HubRepositoryReversals on HubRepository {
  /// 依頼[requestId]の答えを、受け取られた後に戻せるか。戻す方法のない答え・対応前の本体・断られた依頼ではnull。
  AnswerReversal? reversalOf(String requestId) => _reversals[requestId]?.call();

  /// 戻すもの[way]の名前（項目の文・候補の題・決めたことの問い）。何件もまとめて戻すときと、一覧に見当たらないときはnull。
  String? reversalName(Reversal way) => switch (way) {
    ReopenItem(:final item) => item.shown,
    RestoreCandidates(candidates: [final t]) => _candidateText(t.scope, t.key),
    RestoreCandidates() => null,
    UndoAnswer(:final answerId) => _answerName(answerId),
  };

  /// 反映された答えを取り消した記録を読む。読めない記録は注意に出し、その答えは取り消していないものとして扱う（本体と同じ）。
  void _readAnswerUndos() {
    for (final e in _files.entries) {
      final match = answerUndoPathPattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final record = JsonRecord.decode(e.value);
        if (newerSchema(record.raw)) {
          _noteNewer(e.key);
          continue;
        }
        answerUndos[match[1]!] = AnswerUndo.read(record, match[1]!);
      } catch (error) {
        _problem(e.key, error);
      }
    }
  }

  /// 取り消しが間に合わなかった依頼（先に受け取られていて、依頼のファイルはもうない）を、受領記録[raw]から読む。
  /// 「取り消した依頼」と、項目の「これまでの動き」から戻せるようにする。読めない記録は、戻す操作を出さないだけにする。
  void _readTakenAnswer(String requestId, String raw) {
    try {
      final ack = jsonDecode(raw) as Map;
      // 「もう済んでいる」を選んだ「提案」の行は、受領結果では、ふつうの行動の追加と見分けられない。同時に付いた完了の記録で見分ける。
      if (ack case {
        'schema_version': 1,
        'operation': 'capture',
        'status': 'accepted',
        'request_id': final String id,
        'result': {'inputId': final String input},
      } when id == requestId) {
        _reversals[requestId] = () =>
            _doneInputs.containsKey(input) ? _doneActionReversal(input) : null;
        return;
      }
      final kind = _intakeKindByOperation[ack['operation']];
      if (kind?.reverse == null ||
          ack['schema_version'] != 1 ||
          ack['status'] != 'accepted' ||
          ack['request_id'] != requestId) {
        return;
      }
      final r = ack['result'] as Map,
          operation = ack['operation'] as String,
          answer = kind!.record!(operation, r);
      if (answer == null) return;
      final read =
          _IntakeRead({
              'operation': operation,
              'action': r['action'],
              'project_id': r['projectId'],
              'item_key': r['itemKey'],
              'candidates': r['candidates'],
            }, MarkdownDocument(const {}, ''))
            ..recordId = answer
            ..taken = true
            ..nextDue = r['nextDue'] as String?
            ..item = IntakeStatus(
              id: requestId,
              path: 'Input/$requestId.md',
              title: '',
              operation: operation,
              state: 'accepted',
            );
      if (answerIdPattern.hasMatch(answer)) _answerReads[answer] = read;
      _reversals[requestId] = () => kind.reverse!(this, read);
    } catch (_) {}
  }

  /// 依頼のファイルがもう残っていない答え[read]が、置き場[scope]の一覧にまだ反映されていないか（受領記録が、一覧より先に届いた間）。
  /// ファイルが残っていれば、反映待ちの記録で分かる。
  bool _unlisted(_IntakeRead read, String scope) =>
      read.taken &&
      !_listedSince(
        scope,
        ulidTime(read.recordId!.substring(read.recordId!.indexOf('-') + 1)),
      );

  /// 答えの記録[answerId]を、いま取り消せるか。対応前の本体と、取り消せる答えではないIDではnull。
  ///
  /// 本体が受け取った答えは、一覧の同期を待たずに取り消せる。その後に変わったかは、この端末で分かるものだけを確かめる
  /// （最後は本体が確かめて、理由を付けて断る）。
  AnswerReversal? answerReversal(String answerId) {
    if (!answerIdPattern.hasMatch(answerId)) return null;
    final way = UndoAnswer(answerId);
    if (!intakeFeatures.undoes(way.kind.code)) return null;
    if (_outstandingUndos.containsKey(answerId)) return _reversalSent;
    if (answerUndos.containsKey(answerId)) return _reversalBack;
    return _undoable(way) ? _reversalReady(way) : _reversalChanged;
  }

  /// 送った[kind]の答え[read]を、取り消せるか。
  AnswerReversal? _answerReversal(_IntakeRead read, AnswerKind kind) =>
      read.item.state == 'waiting'
      ? intakeFeatures.undoes(kind.code)
            ? _reversalWaiting
            : null
      : switch (read.recordId) {
          final id? => answerReversal(id),
          _ => null,
        };

  /// 答えの後に、取り消せなくなる変更がないか（本体が断る理由のうち、この端末で分かるもの）。
  bool _undoable(UndoAnswer way) {
    final id = way.answerId;
    // 並べ直せない候補・採用した候補として断られた答えは、何度送っても同じになる。
    if (_refusedUndos.contains(id)) return false;
    if (way.kind.dropped) return _offerable(id);
    if (way.kind == AnswerKind.check) return _lastCheck(id);
    final read = _answerReads[id], item = read == null ? null : _answered(read);
    return item != null &&
        !item.resolved &&
        switch (way.kind) {
          // 「片付いたかも」は、メモから読み取った行に付く。やることにした・移した行には、もう出ない。「関係ありそうなメモ」は、
          // 引き取った後や、片付けて戻した後の項目にも、また出る。
          AnswerKind.hint =>
            !doneHintAnswered(id) ||
                item.key == read!.place!.key && !_reopenedSince(item, read),
          AnswerKind.waitReply => item.waiting,
          // 片付けた後に期日が動いていなければ戻せる。日付を変える依頼や、次の回を片付ける依頼を送ってあれば、待つ。
          _ => switch (_outstandingSchedules[item.key]) {
            final sent? => sent == read!.item.id,
            null =>
              _unlisted(read!, read.place!.scope) ||
                  item.due == read.nextDue && !_rescheduled(item),
          },
        };
  }

  /// 「片付いたかも」に答えた[read]のメモを読み取った後に、項目[item]を片付けて、元の欄へ戻しているか。
  /// 本体は、最後に戻したより前に読み取ったメモからは、もう出さない。
  bool _reopenedSince(NowItemRef item, _IntakeRead read) {
    final last = _latestResolutions[item.key];
    if (!_reopenIds.contains(last)) return false;
    final organized = [
      for (final r in _receiptsByRoot[read.m['input_id']] ?? const [])
        ?timestamp(r['organized_at']),
    ]..sort();
    // どのメモかが分からない（依頼のファイルがもう残っていない）答えでは、答えた時刻で比べる。読み取りは、その前に済んでいる。
    return !(organized.lastOrNull ?? ulidTime(read.recordId!.substring(4)))
        .isAfter(_resolutionTimes[last]!);
  }

  /// 外した候補（答え[id]）を、いまも同じ中身で並べ直せるか。もとのメモを直した・同じ名前のプロジェクトができた候補は、もう選べない。
  /// まとめて外したプロジェクト案は、1つでも並べ直せれば戻せる。
  bool _offerable(String id) {
    final lead = review.byId(answeredCandidateId(id));
    if (lead == null) return true;
    return [
      lead,
      if (lead.kind == 'project')
        for (final other in lead.duplicates) ?review.byId(other),
    ].any(
      (c) =>
          // 外したときの中身で並べ直すので、候補のファイルが後から変わっていても差し支えない。記録がこの端末にそろっていない候補
          // （判断の記録だけが遅れているなど）は、その後に変わったかが分からないので、本体に確かめてもらう。
          c.warnings.every(
            (w) =>
                w.startsWith('元候補が変更・欠損しています') ||
                w == ReviewCandidate.unsyncedWarning,
          ) &&
          !(c.kind == 'project' && _projectNamed([c.title, ...c.aliases])),
    );
  }

  /// [names]のどれかと同じ名前（IDか別名を含む）のプロジェクトがあるか（本体のoverlappingProjectと同じ比べ方）。
  bool _projectNamed(List<String> names) {
    final wanted = {for (final n in names) normalizeProjectName(n)}..remove('');
    return projects.values.any(
      (p) => [
        p.id,
        p.title,
        ...p.aliases,
      ].any((n) => wanted.contains(normalizeProjectName(n))),
    );
  }

  /// 答え合わせの答え[id]が、その決めごとの最後の答えで、決めごとがいまも生きているか。
  bool _lastCheck(String id) {
    final answer = decisionChecks.where((c) => c.id == id).firstOrNull;
    // 記録がまだ届いていなければ、後から変わったかは分からない。
    if (answer == null) return true;
    return _checkStands(answer) &&
        _outstandingDecisionChecks[answer.resolution] == null &&
        // 取り消した答えと、取り消しで足した記録を除いて、最後の答えだけを取り消せる（本体と同じ）。
        decisionChecks
                .lastWhere(
                  (c) =>
                      c.resolution == answer.resolution &&
                      c.undoes == null &&
                      !answerUndos.containsKey(c.id),
                )
                .id ==
            id;
  }

  /// 項目[item]の期日が、本人が付け直したものか（回を片付けて進んだものなら、受付IDは付かない）。
  bool _rescheduled(NowItemRef item) {
    for (var record = _itemRecordById[item.scheduleId]; record != null;) {
      final event = record['source_event_id'];
      // 後の回を取り消して戻した期日は、付け直したものではない。
      if (event == null || undoneAnswerOf(event) != null) return false;
      final copied = HubRepositoryItemDetail._takeOverSource(record);
      if (copied == null) return true;
      record = _itemRecordById[copied];
    }
    return false;
  }

  /// 答えた項目の、いまの行。やることにした・ほかへ移した・文を直した行動もたどる（[sameAction]）。見当たらなければnull。
  NowItemRef? _answered(_IntakeRead read) {
    final place = read.place;
    if (place == null) return null;
    final here = _itemOf(_placeNow(place.scope), place.key);
    if (here != null) return here;
    // 入力IDは、記録に残っているものを使う。
    final input = _itemInputs[place.key] as String?,
        action = _isAction(input) ? input : null;
    for (final scope in [unassignedScope, ...projects.keys]) {
      for (final i in itemsOf(scope) ?? const <NowItemRef>[]) {
        if (sameAction(i, {place.key}, action: action)) return i;
      }
    }
    return null;
  }

  /// 答えの記録[id]が、何についての答えか。いまの一覧に見当たらなければnull。[undo]は、答えを取り消す依頼（元の依頼がもう
  /// 残っていないときは、その受領結果から引く）。
  String? _answerName(String id, [_IntakeRead? undo]) {
    if (AnswerKind.of(id).dropped) {
      return review.byId(answeredCandidateId(id))?.title;
    }
    final read = _answerReads[id] ?? undo,
        item = read == null ? null : _answered(read),
        check = decisionChecks.where((c) => c.id == id).firstOrNull;
    return item?.shown ?? (check == null ? null : plainInline(check.text));
  }

  /// 項目[item]の繰り返しの回を片付けて、日付の記録[schedule]（次の期日）が付いた答えの記録のID。依頼がもう残っていなければnull。
  String? _roundAnswer(NowItemRef item, Map<String, dynamic> schedule) {
    // 本体は、答えの記録と次の期日の記録のIDを同時に作る。同じ期日へ何度か進んだ項目（片付けて、戻して、また片付けた）では、
    // いちばん近いものを選ぶ。
    DateTime made(String id) => ulidTime(id.substring(id.indexOf('-') + 1));
    final at = made(schedule['id'] as String);
    var nearest = const Duration(minutes: 1);
    String? answer;
    for (final MapEntry(key: id, value: read) in _answerReads.entries) {
      if (AnswerKind.of(id) != AnswerKind.round ||
          read.nextDue != schedule['due'] ||
          _answered(read)?.key != item.key) {
        continue;
      }
      final apart = made(id).difference(at).abs();
      if (apart < nearest) (nearest, answer) = (apart, id);
    }
    return answer;
  }

  /// 答えを取り消す依頼の、元の依頼（なければ、取り消す依頼そのもの）。何についての答えかを引く。
  _IntakeRead _answerOf(_IntakeRead undo) =>
      _answerReads[undo.m['answer_id']] ?? undo;

  /// 答えを取り消す依頼の見出し。
  String _answerUndoTitle(_IntakeRead read) {
    final id = read.m['answer_id'] as String,
        kind = AnswerKind.of(id),
        name = _answerName(id, read);
    final what = switch (kind) {
      AnswerKind.project => '作らないことにしたプロジェクト案',
      AnswerKind.policy =>
        review.byId(answeredCandidateId(id))?.kind == 'knowledge'
            ? '外した知識の候補'
            : '外した方針の候補',
      AnswerKind.hint when !doneHintAnswered(id) => '「関係ありそうなメモ」の答え',
      AnswerKind.hint => '「片付いたかも」の答え',
      AnswerKind.waitReply => '「返事が来たかも」の答え',
      AnswerKind.round => '片付けた繰り返しの回',
      AnswerKind.check => '答え合わせの答え',
    };
    return '$whatを元に戻す: ${name == null
        ? kind.dropped
              ? 'いまの一覧にない候補'
              : 'いまの一覧にない項目'
        : clip(name, 80)}';
  }

  /// 答えを取り消す依頼の見出しと反映状況。取り消した記録が届き、変わる一覧が作り直されていれば反映済みとする。
  void _answerUndoRequests(List<_IntakeRead> reads) {
    for (final read in reads) {
      final item = read.item, id = read.m['answer_id'] as String;
      item.title = _answerUndoTitle(read);
      if (read.refusal case final error?) {
        item.detail = clip(
          _refusalDetail(this, error, scope: _answerOf(read).place?.scope),
          300,
        );
        if (error['reason'] case {'cause': 'stale' || 'adopted'}) {
          _refusedUndos.add(id);
        }
      }
      if (item.state != 'waiting' && item.state != 'accepted') continue;
      if (item.state == 'accepted' && _undoListed(id, read)) {
        item.detail = switch (AnswerKind.of(id)) {
          AnswerKind.policy ||
          AnswerKind.project => '候補を、もう一度「確認」に並べました。',
          AnswerKind.hint when !doneHintAnswered(id) =>
            '「関係ありそうなメモ」に、また出すようにしました。',
          AnswerKind.hint => '「片付いたかも」を、また出すようにしました。',
          AnswerKind.waitReply => '「返事が来たかも」を、また出すようにしました。',
          AnswerKind.round =>
            '繰り返しの回を、片付ける前に戻しました。${read.nextDue == null ? '' : '期日は ${read.nextDue} です。'}',
          AnswerKind.check => '答え合わせを、答える前に戻しました。',
        };
        continue;
      }
      _outstandingUndos[id] = item.id;
      // 期日が戻るまで、この項目の日付の操作を止める（先に日付を変えると、本体が取り消しを断る）。
      if (AnswerKind.of(id) == AnswerKind.round) {
        if (_answered(_answerOf(read)) case final round?) {
          _outstandingSchedules[round.key] = item.id;
        }
      }
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      }
    }
  }

  /// 答え[id]を取り消した記録が届き、変わる一覧が作り直されているか。
  bool _undoListed(String id, _IntakeRead read) {
    final undo = answerUndos[id];
    if (undo == null) return false;
    // 答えた後に別の置き場へ移した項目では、本体は、いまの置き場の一覧を作り直す。
    final kind = AnswerKind.of(id), place = read.place ?? _answerOf(read).place;
    return switch (kind) {
      AnswerKind.policy || AnswerKind.project =>
        review.generatedAt?.isBefore(undo.at) == false,
      AnswerKind.hint ||
      AnswerKind.round => place == null || _listedSince(place.scope, undo.at),
      // 「返事が来たかも」の一覧は、中身が変わらなければ書き直されない。答え合わせは、記録から並べる。
      AnswerKind.waitReply || AnswerKind.check => true,
    };
  }

  /// 置き場[scope]の、いまの名前。統合したプロジェクトは統合先。
  String _placeNow(String scope) =>
      scope == unassignedScope ? scope : resolveProject(scope);

  /// 片付けた・外した項目の戻し方。その後に戻したもの（もう一度片付けたものも）は、前の答えとしては戻っている。
  AnswerReversal? _reopenReversal(_IntakeRead read) {
    final m = read.m;
    if (m['action'] == 'reopen') return null;
    final key = m['item_key'] as String, outstanding = itemRequestIdFor(key);
    if (outstanding != null || read.item.state == 'waiting') {
      return outstanding != read.item.id &&
              _outstandingItemActions[key] == 'reopen'
          ? _reversalSent
          : _reversalWaiting;
    }
    final scope = _placeNow(m['project_id'] as String);
    if (_unlisted(read, scope)) return _reversalWaiting;
    final item = itemsOf(scope)?.where((i) => i.key == key).firstOrNull,
        latest = _latestResolutions[key];
    if (item == null) return _reversalChanged;
    return !item.resolved ||
            latest != null && latest.compareTo(read.recordId!) > 0
        ? _reversalBack
        : _reversalReady(ReopenItem(scope, item));
  }

  /// 「もう済んでいる」を選んだ「提案」の行の戻し方。引き取った行動を、次の一手へ戻す。ほかの行動の追加ではnull。
  AnswerReversal? _doneReversal(_IntakeRead read) {
    final m = read.m;
    if (!_actionCaptureOf(m) || m['done'] != true) return null;
    final input = read.capturedInputId;
    if (read.item.state == 'waiting' || input == null) return _reversalWaiting;
    final place = m['project'] as String? ?? unassignedScope;
    return _doneActionReversal(input) ??
        (_listedSince(place, ulidTime(input.substring(3)))
            ? _reversalChanged
            : _reversalWaiting);
  }

  /// 引き取ると同時に完了にした行動（入力[input]）の戻し方。一覧に見当たらなければnull。
  AnswerReversal? _doneActionReversal(String input) {
    for (final scope in [unassignedScope, ...projects.keys]) {
      for (final item in itemsOf(scope) ?? const <NowItemRef>[]) {
        if (!item.action || item.inputId != input) continue;
        if (itemRequestIdFor(item.key) != null) {
          return _outstandingItemActions[item.key] == 'reopen'
              ? _reversalSent
              : _reversalWaiting;
        }
        final latest = _latestResolutions[item.key];
        return item.resolved &&
                (latest == null || latest == _doneInputs[input])
            ? _reversalReady(ReopenItem(scope, item))
            : _reversalBack;
      }
    }
    return null;
  }

  /// 「やらない」にした候補の戻し方。まとめて送ったもののうち、いま戻せるものを戻す。
  AnswerReversal? _restoreReversal(_IntakeRead read) {
    if (read.m['action'] == 'restore') return null;
    if (read.item.state == 'waiting') return _reversalWaiting;
    final ready = <CandidateTarget>[];
    var sent = false, back = false;
    for (final t in _candidateTargets(read.m['candidates'])) {
      if (read.skipped.containsKey(t)) continue;
      if (candidateRequestFor(t.scope, t.key) case final request?) {
        if (!request.restore) return _reversalWaiting;
        sent = true;
        continue;
      }
      if (_unlisted(read, t.scope)) return _reversalWaiting;
      final declined = declinedIn(t.scope).where((d) => d.key == t.key);
      if (declined.isEmpty) {
        if (_candidateListed(t)) {
          back = true;
        } else if (declinedCut(t.scope)) {
          ready.add(t);
        }
      } else if (declined.first.id != read.recordId) {
        // 元に戻した後に、もう一度「やらない」にした候補。その答えのほうから戻す。
        back = true;
      } else if (!declined.first.gone) {
        ready.add(t);
      }
    }
    return ready.isNotEmpty
        ? _reversalReady(RestoreCandidates(ready))
        : sent
        ? _reversalSent
        : back
        ? _reversalBack
        : _reversalChanged;
  }
}
