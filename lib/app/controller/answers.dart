part of '../controller.dart';

/// AIの候補を「やらない」にする依頼と、Mac miniが受け取った答えを元に戻す依頼。
///
/// 受け取られる前の答えは、依頼を取り消す（[HubControllerOtherRequests.withdrawRequest]）。受け取られた後は、送った依頼から
/// 戻し方を求めて（[HubRepositoryReversals.reversalOf]）、逆の依頼を送る。
extension HubControllerAnswers on HubController {
  static const _changedList = '現状が更新されています。表示を確認してから操作してください。';

  /// AIの候補[candidates]を「やらない」にする。
  ///
  /// 本体が断れる候補は、1件の依頼にまとめる。断れないもの（AIの作業の記録で確認済みの次の一手と、対応前の本体の候補）は、
  /// 「もう古い」として1件ずつ外す。読み直した一覧に、もう当てはまらない候補は送らない（[BulkResult.skipped]）。
  /// 1件も送れなければ、理由を示して止める。
  Future<BulkResult<CandidateTarget>> requestCandidateDrop(
    Iterable<CandidateTarget> candidates,
  ) async {
    final sent = <CandidateTarget, CaptureResult>{}, held = <String, int>{};
    var skipped = 0, failed = 0, max = 1;
    String? problem;
    var declines = const <List<CandidateTarget>>[];
    var items = const <(CandidateTarget, NowItemRef)>[];
    String declineKey(List<CandidateTarget> targets) =>
        _candidateKey('decline', targets);
    String itemKey(HubRepository parsed, CandidateTarget t) =>
        _resolutionKey(parsed, t.scope, t.key, 'exclude', reason: 'outdated');
    final last = await _confirmedRequest(
      (parsed) {
        final plain = <CandidateTarget>[],
            old = <(CandidateTarget, NowItemRef)>[];
        for (final t in {...candidates}) {
          final item = parsed
              .itemsOf(t.scope)
              ?.where((i) => i.key == t.key)
              .firstOrNull;
          if (_dropProblem(parsed, t, item) case final why?) {
            problem ??= why;
            skipped++;
            if (why != _changedList) held.update(why, (n) => n + 1, ifAbsent: () => 1);
          } else if (item != null && !parsed.declinable(t.scope, item)) {
            old.add((t, item));
          } else {
            plain.add(t);
          }
        }
        if (plain.isEmpty && old.isEmpty) {
          throw StateError(problem ?? '候補を選んでください。');
        }
        max = parsed.intakeFeatures.candidateDeclinesMax ?? 1;
        declines = [
          for (var i = 0; i < plain.length; i += max)
            plain.sublist(i, min(i + max, plain.length)),
        ];
        items = old;
        return declines.isEmpty
            ? itemKey(parsed, old.first.$1)
            : declineKey(declines.first);
      },
      (service, parsed, _) => _saveEach(service, [
        for (final targets in declines)
          (
            key: declineKey(targets),
            save: (operation) =>
                service.saveCandidateDecline(operation, targets, max: max),
            done: (result) {
              for (final t in targets) {
                sent[t] = result;
              }
            },
            failed: () => failed += targets.length,
          ),
        for (final (t, item) in items)
          (
            key: itemKey(parsed, t),
            save: (operation) => service.saveItemResolution(
              operation,
              t.scope,
              item,
              'exclude',
              reason: 'outdated',
            ),
            done: (result) => sent[t] = result,
            failed: () => failed++,
          ),
      ], onProblem: (e) => problem ??= HubController.message(e)),
    );
    return BulkResult(
      saved: sent.length,
      skipped: skipped,
      failed: failed,
      unknown: !last.saved,
      problem: problem,
      held: held,
      sent: sent,
    );
  }

  /// 1回の確認で、依頼を続けて保存する。1件を保存できなくても残りを続け（理由は[onProblem]へ渡す）、保存を確かめられない依頼が
  /// 出たら、そこで止める。最後に保存した依頼を返す。1件も保存できなければ、最初の失敗を投げる。
  Future<CaptureResult> _saveEach(
    CaptureService service,
    List<
      ({
        String key,
        Future<CaptureResult> Function(String operation) save,
        void Function(CaptureResult result) done,
        void Function() failed,
      })
    >
    requests, {
    required void Function(Object error) onProblem,
  }) async {
    CaptureResult? last;
    (Object, StackTrace)? first;
    for (final r in requests) {
      final key = '${service.location.identity}/${r.key}',
          operation = _reviewOperations.putIfAbsent(
            key,
            () => const Uuid().v4(),
          );
      try {
        last = _collect(await r.save(operation));
      } catch (e, trace) {
        first ??= (e, trace);
        onProblem(e);
        r.failed();
        continue;
      }
      if (!last.saved) return last;
      _reviewOperations.remove(key);
      r.done(last);
    }
    if (last != null) return last;
    Error.throwWithStackTrace(first!.$1, first.$2);
  }

  /// 候補をまとめて断る・戻す依頼の、同じ内容を見分けるキー。
  String _candidateKey(String action, List<CandidateTarget> targets) =>
      'candidates/$action/${digest(([for (final t in targets) '${t.scope}/${t.key}']..sort()).join('\n'))}';

  /// 読み直した一覧[parsed]で、候補[t]を「やらない」にできない理由。送ってよければnull。[item]は、その項目（「提案」の行ではnull）。
  static String? _dropProblem(
    HubRepository parsed,
    CandidateTarget t,
    NowItemRef? item,
  ) {
    final owner = parsed.projects[t.scope],
        proposal = owner?.proposals.where((p) => p.key == t.key).firstOrNull;
    if (owner != null &&
        (owner.mergeTarget != null ||
            parsed.projectMergeRequestIdFor(owner.id) != null)) {
      return '統合したプロジェクトの候補は、統合先で操作してください。';
    }
    if (item == null && proposal == null) return _changedList;
    if (item == null
        ? !parsed.intakeFeatures.candidateDeclines
        : t.scope == unassignedScope &&
              !parsed.intakeFeatures.unassignedItems) {
      return 'Mac miniの本体が、この候補を外すことに対応していません。本体を更新してください。';
    }
    if (parsed.candidateRequestFor(t.scope, t.key) != null ||
        parsed.itemRequestIdFor(t.key) != null) {
      return 'この候補への依頼は、もう送ってあります。「反映待ち」で確かめてください。';
    }
    if (parsed.takenOver(
      item?.inputId ?? proposal!.inputId,
      item?.text ?? proposal!.text,
    )) {
      return 'この行は既に「やることにする」を押しています。次の一手を確認してください。';
    }
    if (item == null) return null;
    if (item.action || item.resolved) return _changedList;
    // 断ると、待っている側から見て先の項目が見当たらなくなる（本体も断る）。
    return switch (parsed.declinable(t.scope, item)
        ? parsed.dependentsOf(t.scope, item)
        : const <({String scope, NowItemRef item})>[]) {
      [(scope: _, item: final after), ...] =>
        '「${clip(after.shown, 40)}」の「先に済ませること」に選んである候補なので、先にその設定を外してください。',
      _ => null,
    };
  }

  /// 「やらない」にした候補[candidates]を、元の一覧へ戻す。
  Future<CaptureResult> requestCandidateRestore(
    List<CandidateTarget> candidates,
  ) {
    var targets = const <CandidateTarget>[];
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.candidateDeclines) {
          throw StateError('Mac miniの本体が、候補を戻すことに対応していません。本体を更新してください。');
        }
        targets = [
          for (final t in {...candidates})
            if (parsed.candidateRequestFor(t.scope, t.key) == null &&
                (parsed.declinedCut(t.scope) ||
                    parsed.declinedIn(t.scope).any((d) => d.key == t.key)))
              t,
        ].take(parsed.intakeFeatures.candidateDeclinesMax!).toList();
        if (targets.isEmpty) throw StateError(_changedList);
        return _candidateKey('restore', targets);
      },
      (service, parsed, operation) => service.saveCandidateDecline(
        operation,
        targets,
        restore: true,
        max: parsed.intakeFeatures.candidateDeclinesMax!,
      ),
    );
  }

  /// 反映された答え[answers]を、取り消す依頼を保存する。読み直して、もう取り消せない答えは送らない。1件も送れなければ、理由を投げる。
  Future<BulkResult<UndoAnswer>> requestAnswerUndos(
    List<UndoAnswer> answers,
  ) async {
    final sent = <UndoAnswer, CaptureResult>{}, held = <String, int>{};
    var skipped = 0, failed = 0;
    String? problem;
    var ready = const <UndoAnswer>[];
    String keyOf(UndoAnswer answer) => 'answer-undo/${answer.answerId}';
    final last = await _confirmedRequest(
      (parsed) {
        final left = <UndoAnswer>[];
        for (final answer in answers) {
          if (_undoProblem(parsed, answer) case final why?) {
            problem ??= why;
            skipped++;
            held.update(why, (n) => n + 1, ifAbsent: () => 1);
          } else {
            left.add(answer);
          }
        }
        if (left.isEmpty) throw StateError(problem ?? '元に戻す答えを選んでください。');
        ready = left;
        return keyOf(left.first);
      },
      (service, parsed, _) => _saveEach(service, [
        for (final answer in ready)
          (
            key: keyOf(answer),
            save: (operation) =>
                service.saveAnswerUndo(operation, answer.answerId),
            done: (result) => sent[answer] = result,
            failed: () => failed++,
          ),
      ], onProblem: (e) => problem ??= HubController.message(e)),
    );
    return BulkResult(
      saved: sent.length,
      skipped: skipped,
      failed: failed,
      unknown: !last.saved,
      problem: problem,
      held: held,
      sent: sent,
    );
  }

  /// 読み直した一覧[parsed]で、答え[answer]を取り消せない理由。送ってよければnull。
  static String? _undoProblem(HubRepository parsed, UndoAnswer answer) {
    if (!parsed.intakeFeatures.undoes(answer.kind.code)) {
      return 'Mac miniの本体が、この答えを元に戻すことに対応していません。本体を更新してください。';
    }
    return switch (parsed.answerReversal(answer.answerId)?.state) {
      ReversalState.ready => null,
      ReversalState.sent => 'この答えを元に戻す依頼は、もう送ってあります。「反映待ち」で確かめてください。',
      ReversalState.back => 'この答えは、もう元に戻っています。',
      _ => 'この答えの後に変わったため、ここからは戻せません。今の様子を確かめてください。',
    };
  }

  /// 受け取られた答えを、元に戻す依頼を保存する（1つの答えで送ったもの全部）。1件も送れなければ、理由を投げる。
  Future<BulkResult<Reversal>> requestReversals(List<Reversal> ways) async {
    final sent = <Reversal, CaptureResult>{}, undos = <UndoAnswer>[];
    (Object, StackTrace)? first;
    String? problem;
    var unknown = false, saved = 0, skipped = 0, failed = 0;
    var held = const <String, int>{};
    void refused(Object e, StackTrace trace, int count) {
      first ??= (e, trace);
      problem ??= HubController.message(e);
      failed += count;
    }

    for (final way in ways) {
      if (unknown) break;
      // 候補を戻す依頼は、何件かを1つにまとめてある。
      var count = 1;
      try {
        final CaptureResult result;
        switch (way) {
          case ReopenItem(:final scope, :final item):
            result = await requestItemResolution(scope, item.key, 'reopen');
          case RestoreCandidates(:final candidates):
            count = candidates.length;
            result = await requestCandidateRestore(candidates);
          case UndoAnswer():
            undos.add(way);
            continue;
        }
        if (result.saved) {
          sent[way] = result;
          saved += count;
        } else {
          unknown = true;
        }
      } catch (e, trace) {
        refused(e, trace, count);
      }
    }
    // まとめて外した候補などは件数が多いので、1回の確認で続けて送る。
    if (undos.isNotEmpty && !unknown) {
      try {
        final result = await requestAnswerUndos(undos);
        sent.addAll(result.sent);
        saved += result.saved;
        unknown = result.unknown;
        skipped = result.skipped;
        held = result.held;
        failed += result.failed;
        problem ??= result.problem;
      } catch (e, trace) {
        refused(e, trace, undos.length);
      }
    }
    if (first case (final error, final trace)?
        when sent.isEmpty && !unknown) {
      Error.throwWithStackTrace(error, trace);
    }
    return BulkResult(
      saved: saved,
      skipped: skipped,
      failed: failed,
      unknown: unknown,
      problem: problem,
      held: held,
      sent: sent,
    );
  }

  /// 受け取られた答え（依頼[requests]）が反映されたら、「元に戻す」を案内する。[about]は、何についての答えか。
  void offerReversalWhenReflected(List<String> requests, String about) =>
      _reversalOffer = (requests: requests, about: about);

  /// 「元に戻す」の案内のために、反映を待っている答えがあるか。
  bool get hasReversalOffer => _reversalOffer != null;

  /// 待っていた答えが反映されていれば（断られたときも）待つのをやめ、いま戻せるなら返す。
  ({List<String> requests, String about})? takeReversalOffer() {
    final offer = _reversalOffer, repo = repository;
    if (offer == null || repo == null) return null;
    final now = reversalStateOf([
      for (final id in offer.requests) repo.reversalOf(id),
    ]);
    if (now == ReversalState.waiting) return null;
    _reversalOffer = null;
    return now == ReversalState.ready ? offer : null;
  }
}
