part of '../repository.dart';

const AnswerReversal _reversalWaiting = (
      state: ReversalState.waiting,
      way: null,
    ),
    _reversalSent = (state: ReversalState.sent, way: null),
    _reversalBack = (state: ReversalState.back, way: null);
AnswerReversal _reversalReady(Reversal way) =>
    (state: ReversalState.ready, way: way);

/// 送った答えを、Mac miniが受け取った後に元へ戻す方法。種類ごとの戻し方は、受付の定義（`_IntakeKind.reverse`）に置く。
///
/// 受け取られる前の依頼は取り消せる（`HubController.withdrawRequest`）。受け取られた後は、逆の依頼を送って戻す。
extension HubRepositoryReversals on HubRepository {
  /// 依頼[requestId]の答えを、受け取られた後に戻せるか。戻す方法のない種類・対応前の本体・断られた依頼ではnull。
  AnswerReversal? reversalOf(String requestId) => _reversals[requestId]?.call();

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

  /// 答えの記録[answerId]を、いま取り消せるか。取り消せない種類・対応前の本体・その後に変わった答えではnull。
  ///
  /// 本体が受け取った答えは、一覧の同期を待たずに取り消せる。その後に変わったかは、この端末で分かるものだけを確かめる
  /// （最後は本体が確かめて、理由を付けて断る）。
  AnswerReversal? answerReversal(String answerId) {
    final way = UndoAnswer(answerId);
    if (!intakeFeatures.undoes(way.kind.code)) return null;
    if (_outstandingUndos.containsKey(answerId)) return _reversalSent;
    if (answerUndos.containsKey(answerId)) return _reversalBack;
    return _undoable(way) ? _reversalReady(way) : null;
  }

  /// 送った答え[read]の、受領結果にある記録を取り消せるか。
  AnswerReversal? _answerReversal(_IntakeRead read) => switch (read.recordId) {
    final id? => answerReversal(id),
    _ => null,
  };

  bool _undoable(UndoAnswer way) {
    final id = way.answerId;
    if (way.kind.dropped) return true;
    if (way.kind == AnswerKind.check) {
      final answer = decisionChecks.where((c) => c.id == id).firstOrNull;
      // 取り消した答えと、取り消しで足した記録を除いて、最後の答えだけを取り消せる（本体と同じ）。
      return answer == null ||
          !_reopenIds.contains(answer.resolution) &&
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
    final read = _answerReads[id], item = read == null ? null : _answered(read);
    return item != null &&
        !item.resolved &&
        switch (way.kind) {
          AnswerKind.waitReply => item.waiting,
          // 片付けた後に期日が動いていなければ戻せる（一覧の同期を待っている間は、まだ分からない）。
          AnswerKind.round =>
            _outstandingSchedules[item.key] == read!.item.id ||
                item.due == read.nextDue,
          _ => true,
        };
  }

  /// 答えた項目の、いまの行。やることにした・ほかへ移した行動もたどる。見当たらなければnull。
  NowItemRef? _answered(_IntakeRead read) {
    final place = read.place;
    if (place == null) return null;
    return _itemOf(_placeNow(place.scope), place.key) ??
        [
          for (final scope in [unassignedScope, ...projects.keys])
            ...?itemsOf(scope),
        ].where((i) => i.fromKey == place.key).firstOrNull;
  }

  /// 項目[item]の繰り返しの回を片付けて、次の期日が[due]になった答えの記録のID。依頼がもう残っていなければnull。
  String? _roundAnswer(NowItemRef item, Object? due) {
    final found = [
      for (final MapEntry(key: id, value: read) in _answerReads.entries)
        if (AnswerKind.of(id) == AnswerKind.round &&
            read.nextDue == due &&
            _answered(read)?.key == item.key)
          id,
    ]..sort();
    return found.lastOrNull;
  }

  /// 答えを取り消す依頼の、元の依頼（なければ、取り消す依頼そのもの）。何についての答えかを引く。
  _IntakeRead _answerOf(_IntakeRead undo) =>
      _answerReads[undo.m['answer_id']] ?? undo;

  /// 答えを取り消す依頼の見出し。
  String _answerUndoTitle(_IntakeRead read) {
    final id = read.m['answer_id'] as String, kind = AnswerKind.of(id);
    if (kind.dropped) {
      final candidate = review.byId(answeredCandidateId(id)),
          what = kind == AnswerKind.project
              ? '作らないことにしたプロジェクト案'
              : candidate?.kind == 'knowledge'
              ? '外した知識の候補'
              : '外した方針の候補';
      return '$whatを元に戻す: ${candidate?.title ?? 'いまの一覧にない候補'}';
    }
    final about = switch (kind) {
          AnswerKind.hint => '「片付いたかも」の答え',
          AnswerKind.waitReply => '「返事が来たかも」の答え',
          AnswerKind.round => '片付けた繰り返しの回',
          _ => '答え合わせの答え',
        },
        item = _answered(_answerOf(read)),
        check = decisionChecks.where((c) => c.id == id).firstOrNull;
    return '$aboutを元に戻す: ${item != null
        ? clip(item.shown, 80)
        : check != null
        ? clip(plainInline(check.text), 80)
        : 'いまの一覧にない項目'}';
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
      }
      if (item.state != 'waiting' && item.state != 'accepted') continue;
      if (item.state == 'accepted' && _undoListed(id, read)) {
        item.detail = switch (AnswerKind.of(id)) {
          AnswerKind.policy ||
          AnswerKind.project => '候補を、もう一度「確認」に並べました。',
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
    final kind = AnswerKind.of(id), place = _answerOf(read).place;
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
    if (outstanding != null) {
      return outstanding != read.item.id &&
              _outstandingItemActions[key] == 'reopen'
          ? _reversalSent
          : _reversalWaiting;
    }
    final scope = _placeNow(m['project_id'] as String),
        item = itemsOf(scope)?.where((i) => i.key == key).firstOrNull,
        latest = _latestResolutions[key];
    if (item == null) return null;
    return !item.resolved ||
            latest != null && latest.compareTo(read.recordId!) > 0
        ? _reversalBack
        : _reversalReady(ReopenItem(scope, item));
  }

  /// 「やらない」にした候補の戻し方。まとめて送ったもののうち、いま戻せるものを戻す。
  AnswerReversal? _restoreReversal(_IntakeRead read) {
    if (read.m['action'] == 'restore') return null;
    final ready = <CandidateTarget>[];
    var sent = false, listed = false;
    for (final t in _candidateTargets(read.m['candidates'])) {
      if (read.skipped.contains(t)) continue;
      if (candidateRequestFor(t.scope, t.key) case final request?) {
        if (!request.restore) return _reversalWaiting;
        sent = true;
      } else if (declinedIn(t.scope).any((d) => d.key == t.key && !d.gone)) {
        ready.add(t);
      } else {
        listed |= _candidateListed(t);
      }
    }
    return ready.isNotEmpty
        ? _reversalReady(RestoreCandidates(ready))
        : sent
        ? _reversalSent
        : listed
        ? _reversalBack
        : null;
  }
}
