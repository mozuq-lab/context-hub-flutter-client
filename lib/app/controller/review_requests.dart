part of '../controller.dart';

/// 見せた後で候補が変わっていたときに、送らずに出す案内。
const _changedCandidate = '見ている間に、候補か根拠のメモが変わりました。確かめてから、もう一度選んでください。';

/// 候補（プロジェクト案・知識・方針）の採用・却下・まとめて却下と、採用した方針の「まだ有効」。
extension HubControllerReviewRequests on HubController {
  /// 候補[id]への答えを用意する。読み直して、見せた中身のままでなければ断る。
  ///
  /// [seen]は、答えを押した行に見せていた中身（[ReviewRepositoryGroups.shownAs]）。押したときに読み直しの途中だと、終わるのを待つ間に
  /// 開いている一覧が新しくなるので、行を描いたときのものを渡す。渡さなければ、いま開いている一覧の中身と比べる
  /// （用意した後に、確かめる画面で中身を見せるとき）。
  Future<ReviewConfirmation> prepareReview(
    String id, {
    AdoptionTarget? target,
    bool retiring = false,
    Set<String> exclude = const {},
    String? seen,
  }) async {
    final vaultTarget = location, old = repository, epoch = _epoch;
    if (vaultTarget == null ||
        old == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError('先にVaultを読み直してください。');
    }
    final fresh = await _readAll(vaultTarget);
    if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
    repository = HubRepository(fresh);
    _changed();
    final candidate = review?.byId(id), shown = review?.shownAs(id);
    if (candidate == null ||
        shown == null ||
        (seen ?? old.review.shownAs(id)) != shown ||
        !(retiring ? candidate.retirable : candidate.rejectable)) {
      throw StateError(_changedCandidate);
    }
    if ((retiring
            ? review!.retirementRequestIdFor(id)
            : review!.requestIdFor(id)) !=
        null) {
      throw StateError('この候補の依頼は保存済みです。「反映待ち」で確かめてください。');
    }
    if (target != null && !retiring) review!.validateTarget(target);
    // まとめて判断する案。本人が外した案（[exclude]）は含めず、確認待ちに残す。
    final covers = retiring
        ? const <ReviewCandidate>[]
        : [
            for (final member in review!.groupMembers(candidate))
              if (!exclude.contains(member.id)) member,
          ];
    _refuseBlockedGroup(candidate, covers);
    return ReviewConfirmation(
      candidate,
      shown,
      vaultTarget.identity,
      epoch,
      target: target,
      retiring: retiring,
      covers: covers,
    );
  }

  /// 名前か別名が同じ案の採用が反映を待っている間は、まとめた判断を依頼しない。
  /// 採用でプロジェクトができると、名前か別名が同じ案が古い案になり、その案を含むまとめた依頼の全体を本体が受け付けられなくなる。
  void _refuseBlockedGroup(
    ReviewCandidate candidate,
    List<ReviewCandidate> covers,
  ) {
    final blocker = review!.groupBlocker(candidate, covers);
    if (blocker != null) {
      throw StateError(
        '「${blocker.title}」をプロジェクトにする依頼が反映されるまで、名前か別名が同じ案は、まとめて決められません。同期後に確かめるか、その案を外して決めてください。',
      );
    }
  }

  Future<CaptureResult> submitReview(
    ReviewConfirmation ticket,
    String action,
  ) async {
    final target = location;
    if (target == null ||
        ticket.epoch != _epoch ||
        ticket.identity != target.identity ||
        _disposed ||
        loading ||
        saving ||
        captureWarning != null ||
        error != null) {
      throw StateError('保存先と確認情報を再確認してください。');
    }
    saving = true;
    _changed();
    try {
      final fresh = await _readAll(target);
      if (ticket.epoch != _epoch || _disposed) {
        throw StateError('Vaultが切り替わりました。');
      }
      repository = HubRepository(fresh);
      _changed();
      final candidate = review?.byId(ticket.candidate.id);
      if (candidate == null ||
          review!.shownAs(candidate.id) != ticket.shown ||
          !(ticket.retiring
              ? candidate.retirable
              : action == 'reject'
              ? candidate.rejectable
              : candidate.actionable) ||
          candidate.candidateHash != ticket.candidate.candidateHash ||
          (ticket.retiring
                  ? review!.retirementRequestIdFor(candidate.id)
                  : review!.requestIdFor(candidate.id)) !=
              null) {
        throw StateError(_changedCandidate);
      }
      if (ticket.retiring != (action == 'retire')) {
        throw const FormatException('確認と操作が一致しません。');
      }
      if (ticket.target != null && !ticket.retiring) {
        review!.validateTarget(ticket.target!);
      }
      // まとめて判断する案は、確認の画面で示したものと同じ内容で、いまもこの案にまとめられる案でなければ依頼しない。
      final covers = <ReviewCandidate>[];
      if (!ticket.retiring) {
        final members = {
          for (final member in review!.groupMembers(candidate))
            member.id: member,
        };
        for (final shown in ticket.covers) {
          final member = members[shown.id];
          if (member == null || member.candidateHash != shown.candidateHash) {
            throw StateError(_changedCandidate);
          }
          covers.add(member);
        }
        _refuseBlockedGroup(candidate, covers);
      }
      // まとめた判断が反映を待っている間は、名前か別名が同じ案を採用しない。本体は同じ実行に届いた依頼を
      // IDの順に受け付けるので、後から依頼した採用が先に反映されると、まとめた依頼の全体が受け付けられなくなる。
      if (action == 'approve') {
        final waiting = review!.approveBlocker(candidate);
        if (waiting != null) {
          throw StateError(
            '「${waiting.title}」をまとめて決めた依頼が反映されるまで、名前か別名が同じこの案はプロジェクトにできません。同期後に確かめてください。',
          );
        }
      }
      // 同じ候補への同じ内容の依頼は、同じ操作として1回だけ保存する。本体が受け付けられなかった依頼の
      // 後の判断は、新しい操作として保存する（同じ操作のままでは、保存済みの依頼を確かめ直すだけになる）。
      final failed = ticket.retiring
          ? const <String>[]
          : review!.failedRequestIdsFor(candidate.id);
      final key =
          '${target.identity}/${candidate.id}/${ticket.retiring ? 'retire/${candidate.dependencies[candidate.targetPath]}' : candidate.candidateHash}${failed.isEmpty ? '' : '/after/${failed.join('+')}'}';
      final operation = _reviewOperations.putIfAbsent(
        key,
        () => const Uuid().v4(),
      );
      final service = ReviewService(access, target);
      return _collect(
        ticket.retiring
            ? await service.retire(operation, candidate)
            : await service.submit(
                operation,
                candidate,
                action,
                target: ticket.target,
                covers: covers,
              ),
      );
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
  }

  /// 確認待ちの方針・好み・知識の候補を、まとめて外す（却下）。1件ずつの判断と同じ依頼を、候補ごとに保存する。
  Future<BulkReviewResult> rejectReviewCandidates(
    List<ReviewCandidate> shown,
  ) => _decideCandidates([
    for (final item in shown) (item: item, target: null, folded: const []),
  ]);

  /// 確認待ちの候補を、まとめて方針にする（採用）。候補ごとに、本人の選んだ使う場所を渡す。
  /// ほぼ同じ内容として候補にまとめられていたものは、1件ずつの判断と同じく、方針にした後に外す。
  /// [seen]は、選んだときに見せていた一覧。見せた後に加わった候補を外さないよう、外すものはこの一覧から引く。
  Future<BulkReviewResult> approveReviewCandidates(
    List<(ReviewCandidate, AdoptionTarget)> chosen, {
    ReviewRepository? seen,
  }) => _decideCandidates([
    for (final (item, target) in chosen)
      (
        item: item,
        target: target,
        folded:
            (seen ?? review)?.policyMembers(item) ?? const <ReviewCandidate>[],
      ),
  ]);

  /// 候補をまとめて判断する。[target]（使う場所）があれば方針にし、なければ外す。
  ///
  /// 渡すのは、画面で本人に見せて決めた候補。見せた後に内容が変わった候補・判断できなくなった候補・依頼を保存済みの候補は飛ばす
  /// （[BulkReviewResult.skipped]）。保存を確かめられない依頼が出たら、そこで止める。1件を保存できなくても、残りの候補の依頼は
  /// 続ける（[BulkReviewResult.failed]）。保存済みの件数を必ず返す。
  Future<BulkReviewResult> _decideCandidates(
    List<
      ({
        ReviewCandidate item,
        AdoptionTarget? target,
        List<ReviewCandidate> folded,
      })
    >
    shown,
  ) async {
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        _disposed ||
        loading ||
        saving ||
        captureWarning != null ||
        error != null) {
      throw StateError('先にVaultを読み直してください。');
    }
    saving = true;
    _changed();
    var saved = 0, skipped = 0, failed = 0, unknown = false;
    String? problem;
    final sent = <String, CaptureResult>{};
    try {
      final fresh = await _readAll(target);
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      repository = HubRepository(fresh);
      _changed();
      // 保存を確かめられていない操作が残っている間は、新しい依頼を重ねない（ほかの依頼と同じ）。
      if (unconfirmed.isNotEmpty) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから依頼してください。');
      }
      final service = ReviewService(access, target), seen = <String>{};

      /// 1件の判断を依頼する。保存できたらtrue。
      Future<bool> decide(ReviewCandidate item, AdoptionTarget? place) async {
        if (!seen.add(item.id)) return false;
        final candidate = review?.byId(item.id);
        if (candidate == null ||
            candidate.kind == 'project' ||
            !candidate.actionable ||
            candidate.candidateHash != item.candidateHash ||
            review!.requestIdFor(candidate.id) != null) {
          skipped++;
          return false;
        }
        // 1件ずつの判断と同じ操作のキーにする（同じ内容の依頼を二重に保存しない）。
        final refused = review!.failedRequestIdsFor(candidate.id);
        final key =
            '${target.identity}/${candidate.id}/${candidate.candidateHash}${refused.isEmpty ? '' : '/after/${refused.join('+')}'}';
        final operation = _reviewOperations.putIfAbsent(
          key,
          () => const Uuid().v4(),
        );
        try {
          if (place != null) review!.validateTarget(place);
          final result = await service.submit(
            operation,
            candidate,
            place == null ? 'reject' : 'approve',
            target: place,
          );
          if (!result.saved) {
            unknown = true;
            return false;
          }
          _reviewOperations.remove(key);
          sent[candidate.id] = _collect(result);
          return true;
        } catch (e) {
          // 1件を保存できなくても、保存済みの件数を伝えられるように、残りの候補を続ける。
          failed++;
          problem ??= HubController.message(e);
          return false;
        } finally {
          if (epoch != _epoch || _disposed) {
            problem ??= 'Vaultが切り替わりました。';
          }
        }
      }

      bool stopped() => unknown || epoch != _epoch || _disposed;
      for (final (:item, target: place, :folded) in shown) {
        if (stopped()) break;
        if (!await decide(item, place)) continue;
        saved++;
        for (final member in folded) {
          if (stopped()) break;
          await decide(member, null);
        }
      }
      return BulkReviewResult(
        saved: saved,
        skipped: skipped,
        unknown: unknown,
        failed: failed,
        problem: problem,
        sent: sent,
      );
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
  }

  /// 採用した方針を「まだ有効」と確かめたことを、表示中の内容のhashに結び付けてInputへ依頼する。
  /// 古い本体はこの依頼を知らず受け付けられないため、本体が対応を書き出しているときだけ依頼する。
  Future<CaptureResult> requestPolicyKeep(
    String candidateId,
    String expectedHash,
  ) async {
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError('保存先と確認情報を先に確認してください。');
    }
    saving = true;
    _changed();
    try {
      final fresh = await _readAll(target);
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      final parsed = HubRepository(fresh);
      repository = parsed;
      _changed();
      if (!parsed.intakeFeatures.policyKeep) {
        throw StateError('Mac miniの本体がまだ「まだ有効」の記録に対応していません。本体を更新してください。');
      }
      final candidate = review?.byId(candidateId);
      if (candidate == null ||
          !candidate.keepable ||
          candidate.dependencies[candidate.targetPath] != expectedHash) {
        throw StateError('方針の内容が変更されています。表示を確認してから操作してください。');
      }
      if (review!.policyKeepRequestIdFor(candidateId) != null ||
          review!.retirementRequestIdFor(candidateId) != null) {
        throw StateError('この方針の依頼は保存済みです。「反映待ち」で確かめてください。');
      }
      // 確かめた内容と、前回確かめた日時を含める。保存結果が不明なまま押し直しても同じ操作として1回だけ保存する。
      final key =
          '${target.identity}/policy-keep/${candidate.id}/$expectedHash/${candidate.policyReview?.confirmedAt?.toIso8601String() ?? '-'}';
      final operation = _reviewOperations.putIfAbsent(
        key,
        () => const Uuid().v4(),
      );
      return _collect(
        await ReviewService(access, target).keep(operation, candidate),
      );
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
  }
}
