part of '../controller.dart';

/// 1日の締めと明日へのひとことを消す依頼、週次レビューの「見直した」報告と途中の進み具合。
extension HubControllerDayWeek on HubController {
  /// [on]の日を締める依頼。[note]は明日へのひとこと（なければnull）。同じ日を締め直すと、最後の締めがその日の締めになる。
  Future<CaptureResult> requestDayClose(String on, String? note) {
    final text = note == null ? null : normalizeDayNote(note);
    if (text != null && !validDayNote(text)) {
      throw StateError('「明日の自分へ」は$dayNoteLines行・$dayNoteChars文字以内で入力してください。');
    }
    return _confirmedRequest((parsed) {
      if (!parsed.intakeFeatures.dayClose) {
        throw StateError('Mac miniの本体が1日の締めに対応していません。本体を更新してください。');
      }
      final today = hubToday(),
          back = parsed.intakeFeatures.dayCloseLimits!.backDays;
      if (on.compareTo(addScheduleDays(today, 1)) > 0 ||
          on.compareTo(addScheduleDays(today, -back)) < 0) {
        throw StateError('締める日は、今日から$back日前までの日を選んでください。');
      }
      if (parsed.dayCloseRequestId != null) {
        throw StateError('1日の締めは依頼済みです。「反映待ち」で確かめてください。');
      }
      // 締め直しは、最後の締めの記録IDを含めて別の操作にする（同じ内容で締め直す再試行だけを同じ操作にする）。
      return 'day-close/$on/${parsed.dayCloseOn(on)?.id ?? '-'}/${digest(text ?? '')}';
    }, (service, parsed, operation) => service.saveDayClose(operation, on, text));
  }

  /// 月・年（[period]）のひとことを残す依頼。空なら、前に書いたひとことを消す。整理用のAIには渡さない。
  /// [seen]は、書く前に見ていたひとことの記録ID（なければnull）。別の端末で書き直した後なら、上書きしないよう断る。
  Future<CaptureResult> requestPeriodNote(
    String period,
    String? note, {
    required String? seen,
  }) {
    final text = note == null ? null : normalizeDayNote(note);
    return _confirmedRequest((parsed) {
      final limits = parsed.intakeFeatures.periodReview;
      if (!parsed.intakeFeatures.periods || limits == null) {
        throw StateError('Mac miniの本体が月と年のふりかえりに対応していません。本体を更新してください。');
      }
      if (text != null && !validPeriodNote(text, limits)) {
        throw StateError(
          'ひとことは${limits.noteMaxLines}行・${limits.noteMaxChars}文字以内で入力してください。',
        );
      }
      if (period.compareTo(hubToday().substring(0, period.length)) > 0) {
        throw StateError('まだ始まっていない月・年には、ひとことを残せません。');
      }
      if (parsed.pendingPeriodNotes.containsKey(period)) {
        throw StateError('この期間のひとことは依頼済みです。「反映待ち」で確かめてください。');
      }
      if (parsed.lastPeriodNoteIds[period] != seen) {
        throw StateError('別の端末でひとことが書き直されています。今のひとことを確かめてください。');
      }
      final current = parsed.periodNotes[period];
      if (current == text) throw StateError('ひとことは今のままです。');
      // 書き直しは、最後の記録IDを含めて別の操作にする（同じ内容の再試行だけを同じ操作にする）。
      return 'period-note/$period/${parsed.lastPeriodNoteIds[period] ?? '-'}/${digest(text ?? '')}';
    }, (service, parsed, operation) => service.savePeriodNote(operation, period, text));
  }

  /// 表示中の明日へのひとことを消す依頼。締めの記録は残る。
  Future<CaptureResult> requestDayDismiss(String closeId) => _confirmedRequest(
    (parsed) {
      if (!parsed.intakeFeatures.dayClose) {
        throw StateError('Mac miniの本体が1日の締めに対応していません。本体を更新してください。');
      }
      if (parsed.currentDayNote?.id != closeId) {
        throw StateError('「明日の自分へ」は、別の端末などで変わっています。表示を確かめてください。');
      }
      if (parsed.dayCloseRequestId != null) {
        throw StateError('1日の締めは依頼済みです。「反映待ち」で確かめてください。');
      }
      return 'day-dismiss/$closeId';
    },
    (service, parsed, operation) => service.saveDayDismiss(operation, closeId),
  );

  /// 週次レビューを終えた（見直した）と報告する依頼。見直した日は端末の今日（本体と同じ1日の区切りで数える）。
  /// AIは報告せず、本人が最後の段で押したときだけ送る。反映されると、端末の途中の進み具合は使わなくなる。
  Future<CaptureResult> requestWeeklyReview({DateTime? now}) {
    final today = hubToday(now);
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.weeklyReview) {
          throw StateError('Mac miniの本体が週次レビューに対応していません。本体を更新してください。');
        }
        if (parsed.weeklyReviewRequestId != null) {
          throw StateError('見直したことは報告済みです。「反映待ち」で確かめてください。');
        }
        if (parsed.weeklyReview?.lastReviewOn == today) {
          throw StateError('今日の見直しは記録済みです。');
        }
        return 'weekly-review/$today/${parsed.weeklyReview?.lastReviewId ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveWeeklyReview(operation, today),
    );
  }

  // ---- 週次レビューの途中の進み具合（端末ごと・Vaultごと。Vaultには書かない） ----
  // settings.jsonの`weeklyReview`に、Vaultのidentityごとの見終えた段と始めた日、始めた時点の最後の見直しの記録IDを保存する。
  static const _maxWeeklyVaults = 6;

  /// 続きから再開できる進み具合。始めた後に別の端末やCLIで見直しを報告していれば（最後の見直しが変わっていれば）null。
  /// 始めてから見直しの間隔（7日）以上たった進み具合も使わない（中身が変わった段を飛ばさないよう、最初からやり直す）。
  WeeklyProgress? get weeklyProgress {
    final stored = WeeklyProgress.fromJson(_weekly[location?.identity ?? '']);
    final review = repository?.weeklyReview;
    if (stored == null || review == null) return stored;
    if (waitingDays(stored.started, hubToday()) >= review.intervalDays) {
      return null;
    }
    return stored.base == (review.lastReviewId ?? '') ? stored : null;
  }

  /// 「見直す」の段[step]（[weekStepNames]のどれか）を見終えたことを、端末に残す。保存できなくても画面の操作は続けられる。
  Future<void> markWeekSeen(String step) async {
    final target = location;
    if (target == null || repository == null || !weekStepNames.contains(step)) {
      return;
    }
    await _loadSeen();
    if (repository == null || location?.identity != target.identity) return;
    final current = weeklyProgress;
    _weekly.remove(target.identity);
    _weekly[target.identity] = WeeklyProgress(
      seen: {...?current?.seen, step},
      started: current?.started ?? hubToday(),
      base: repository!.weeklyReview?.lastReviewId ?? '',
    ).toJson();
    while (_weekly.length > _maxWeeklyVaults) {
      _weekly.remove(_weekly.keys.first);
    }
    _changed();
    try {
      await _writeSettings();
    } catch (_) {
      // 進み具合は補助なので、保存できなくても週次レビューは続けられる。
    }
  }
}
