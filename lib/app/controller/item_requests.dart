part of '../controller.dart';

/// NOWの項目の完了・解決・誤りとして外す報告と、本人が足す行動（まとめて追加を含む）・行動を移す依頼。
extension HubControllerItemRequests on HubController {
  /// NOWの項目を完了・解決（resolve）、誤りとして外す（exclude）、または未解決へ戻す（reopen）報告を保存する。
  /// 誤りとして外すときは理由（[exclusionReasons]）を付け、一言（[note]）は任意。
  /// 何に決めたかは、並べた選択肢の名前（[chosen]）か、自分で書いた文（[decided]）のどちらか1つで残す。理由（[decisionReason]）は任意。
  Future<CaptureResult> requestItemResolution(
    String projectId,
    String itemKey,
    String action, {
    String? reason,
    String? note,
    String? notDoingLine,
    String? chosen,
    String? decided,
    String? decisionReason,
    String? checkOn,
    DecisionRepeat? keeping,
  }) {
    final exclude = action == 'exclude';
    if (checkOn != null &&
        (action != 'resolve' || projectId == unassignedScope)) {
      throw StateError('答え合わせの日は、プロジェクトの「まだ決めていないこと」を決まったことにするときだけ付けられます。');
    }
    // 「やらないと決めたこと」として外すときだけ、当たったやらないことの行を添える（本体と同じ）。
    if (!validExclusionLine(exclude ? reason : null, notDoingLine)) {
      throw StateError('外す理由と、当たるやらないことの行を確認してください。');
    }
    if (chosen == null && decided == null
        ? decisionReason != null
        : action != 'resolve' || chosen != null && decided != null) {
      throw StateError('項目と操作を確認してください。');
    }
    if (!['resolve', 'reopen', 'exclude'].contains(action) ||
        (exclude
            ? !exclusionReasons.contains(reason)
            : reason != null || note != null)) {
      throw StateError('項目と操作を確認してください。');
    }
    if (note != null && !validExclusionNote(note)) {
      throw StateError('一言は1行・$exclusionNoteChars文字以内で入力してください。');
    }
    late NowItemRef item;
    var reasonMax = decisionReasonChars;
    return _confirmedRequest(
      (parsed) {
        final unassigned = projectId == unassignedScope;
        if (unassigned && !parsed.intakeFeatures.unassignedItems) {
          throw StateError(
            'Mac miniの本体が、プロジェクト未定の行を片付けることに対応していません。本体を更新してください。',
          );
        }
        // 定義だけ先に同期された統合済みのプロジェクトには、古いNOWの項目が残っていても依頼しない（本体が断る）。
        if (parsed.projects[projectId] case final owner?) {
          HubController._refuseMerged(parsed, owner);
        }
        final found =
            (unassigned
                    ? parsed.unassignedItems
                    : parsed.projects[projectId]?.nowItems ??
                          const <NowItemRef>[])
                .where((i) => i.key == itemKey)
                .firstOrNull;
        // 戻せるのは欄から外れている項目だけ、完了・解決にする・外すのは欄にある項目だけ。
        if (found == null || (action != 'reopen') == found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        HubController._refuseTaken(parsed, found);
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目は報告済みです。「反映待ち」で確かめてください。');
        }
        // 「考え直す」が届く前に解決にすると、決め直したことが残らない。
        if (action == 'resolve' &&
            parsed.decisionReplyRequestFor(itemKey)?.action == 'revisit') {
          throw StateError('「考え直す」の返事が反映されるまで待ってから、決まったことにしてください。');
        }
        if (keeping != null) {
          // 別の端末で返事をした・似た相手の結論が変わったなら、表示が古い（続けると決め直したことになりうる）。
          final now = parsed.decisionRepeatFor(projectId, found);
          if (now == null ||
              now.decision.resolution != keeping.decision.resolution ||
              now.revisiting && !keeping.revisiting) {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
        }
        if (reason == outOfScopeReason) {
          if (!parsed.intakeFeatures.outOfScopeExclusion) {
            throw StateError(
              'Mac miniの本体が「やらないと決めたこと」として外すことに対応していません。本体を更新してください。',
            );
          }
          // 当たる行は、今のプロジェクトのやらないことにあるものだけ（別の端末で直したなら表示が古い）。
          // 本人が足した行動・プロジェクト未定の行は、「もう古い」としてだけ外せる（本体と同じ）。
          if (unassigned ||
              found.action ||
              !(parsed.projects[projectId]?.notDoing.contains(notDoingLine) ??
                  false)) {
            throw StateError('やらないことの行が見つかりません。プロジェクトの定義を確かめ直してください。');
          }
          // 定義の変更が反映待ちの間は、行が消えるかもしれないので送らない。
          if (parsed.projectDefinitionRequestIdFor(projectId) != null) {
            throw StateError('プロジェクトの定義の変更が反映待ちです。反映されてから選び直してください。');
          }
        }
        if (chosen != null) {
          if (!parsed.intakeFeatures.options) {
            throw StateError('Mac miniの本体が選択肢に対応していません。本体を更新してください。');
          }
          final limit = parsed.intakeFeatures.optionsLimits!.reasonMaxChars;
          if (decisionReason != null &&
              !validOptionText(decisionReason, limit)) {
            throw StateError('理由は$limit文字までの1行で入力してください。');
          }
          // 選んだ選択肢が今の並びにない（別の端末で直した）なら、表示が古い。
          if (!found.options.any((o) => o.label == chosen)) {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
          if (parsed.optionsRequestIdFor(itemKey) != null) {
            throw StateError('この項目の選択肢の依頼が反映されるまで待ってから決めてください。');
          }
          reasonMax = limit;
        }
        if (decided != null) {
          final limits = parsed.intakeFeatures.decidedLimits;
          if (!parsed.intakeFeatures.decided || limits == null) {
            throw StateError('Mac miniの本体が、決めたことを書いて残すことに対応していません。本体を更新してください。');
          }
          // 書けるのは、プロジェクトの「まだ決めていないこと」だけ（本体と同じ）。
          if (unassigned || found.section != 'open') {
            throw StateError('決めたことを書けるのは、プロジェクトの「まだ決めていないこと」だけです。');
          }
          if (!validDecidedText(decided, limits.maxChars)) {
            throw StateError('決めたことは${limits.maxChars}文字までの1行で入力してください。');
          }
          if (decisionReason != null &&
              !validOptionText(decisionReason, limits.reasonMaxChars)) {
            throw StateError('理由は${limits.reasonMaxChars}文字までの1行で入力してください。');
          }
          reasonMax = limits.reasonMaxChars;
        }
        if (checkOn != null) {
          final limits = parsed.intakeFeatures.decisionCheckLimits;
          if (!parsed.intakeFeatures.decisionChecks || limits == null) {
            throw StateError('Mac miniの本体が答え合わせに対応していません。本体を更新してください。');
          }
          if (found.section != 'open') {
            throw StateError('答え合わせの日は、プロジェクトの「まだ決めていないこと」を決まったことにするときだけ付けられます。');
          }
          if (!decisionCheckDateAllowed(checkOn, hubToday(), limits.maxDays)) {
            throw StateError('答え合わせの日は、明日から${limits.maxDays}日以内の日にしてください。');
          }
        }
        item = found;
        // 決めるときは選んだ名前か書いた文と、理由も含める。
        return '${_resolutionKey(parsed, projectId, itemKey, action, reason: reason, note: note, notDoingLine: notDoingLine)}${chosen != null
            ? '/${digest(jsonEncode([chosen, decisionReason])).substring(0, 16)}'
            : decided != null
            ? '/decided:${digest(jsonEncode([decided, decisionReason])).substring(0, 16)}'
            : ''}${checkOn != null ? '/check:$checkOn' : ''}';
      },
      (service, parsed, operation) => service.saveItemResolution(
        operation,
        projectId,
        item,
        action,
        reason: reason,
        note: note,
        notDoingLine: notDoingLine,
        chosen: chosen,
        decided: decided,
        decisionReason: decisionReason,
        reasonMaxChars: reasonMax,
        checkOn: checkOn,
      ),
    );
  }

  /// 項目への報告の、同じ内容を見分けるキー。最新の解決・再開記録を含め、解決→再開→解決のように同じ操作を繰り返しても
  /// 過去の操作と混ざらないようにする。外す操作は理由と一言も含め、内容を変えた依頼を同じ操作として扱わない。
  String _resolutionKey(
    HubRepository parsed,
    String scope,
    String itemKey,
    String action, {
    String? reason,
    String? note,
    String? notDoingLine,
  }) => [
    'item/$scope/$itemKey/$action/${parsed.latestResolutionIdFor(itemKey) ?? '-'}',
    if (action == 'exclude')
      digest(
        '$reason\n${note ?? ''}${notDoingLine == null ? '' : '\n$notDoingLine'}',
      ),
  ].join('/');

  /// 決めたことの答え合わせに答える（よかった・まずかった・まだ分からない）。[checkOn]は「まだ分からない」の次に確かめる日。
  /// [note]は保存の前に秘密情報らしい文字列を確かめたひとこと（任意）。「まずかった」で元の問いを未解決に戻すのは、
  /// 続けて[requestItemResolution]の`reopen`で依頼する（本体と同じく別の依頼）。
  Future<CaptureResult> requestDecisionCheck(
    String resolutionId,
    String outcome, {
    String? note,
    String? checkOn,
  }) {
    if (!decisionCheckOutcomes.contains(outcome) ||
        (outcome == 'unsure') != (checkOn != null)) {
      throw StateError('答え合わせの答えを確認してください。');
    }
    late DecisionCheckView view;
    var noteMax = 200;
    return _confirmedRequest(
      (parsed) {
        final limits = parsed.intakeFeatures.decisionCheckLimits;
        if (!parsed.intakeFeatures.decisionChecks || limits == null) {
          throw StateError('Mac miniの本体が答え合わせに対応していません。本体を更新してください。');
        }
        noteMax = limits.noteMaxChars;
        if (note != null && !validDecisionCheckNote(note, noteMax)) {
          throw StateError('ひとことは1行・$noteMax文字以内で入力してください。');
        }
        if (checkOn != null &&
            !decisionCheckDateAllowed(checkOn, hubToday(), limits.maxDays)) {
          throw StateError('次に確かめる日は、明日から${limits.maxDays}日以内の日にしてください。');
        }
        final found = [
          for (final v in parsed.dueDecisionChecks('9999-12-31'))
            if (v.record.resolution == resolutionId) v,
        ].firstOrNull;
        // 答えた・未解決に戻した（別の端末で操作した）答え合わせには答えない。
        if (found == null) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.decisionCheckRequestIdFor(resolutionId) != null) {
          throw StateError('この答え合わせは答えを保存済みです。「反映待ち」で確かめてください。');
        }
        if (parsed.itemRequestIdFor(found.itemKey) != null) {
          throw StateError('この項目への報告が反映されるまで待ってから答えてください。');
        }
        view = found;
        // 最後の記録（「まだ分からない」で延ばした後なら延ばした記録）に結び付け、同じ答え合わせに二重に答えない。
        // 答え・ひとこと・日も含め、内容を変えた答えを同じ操作として扱わない。
        return 'decision-check/$resolutionId/${found.record.id}/${digest(jsonEncode([outcome, note, checkOn])).substring(0, 16)}';
      },
      (service, parsed, operation) => service.saveDecisionCheck(
        operation,
        view.scope,
        view.itemKey,
        resolutionId,
        outcome,
        note: note,
        checkOn: checkOn,
        noteMaxChars: noteMax,
      ),
    );
  }

  /// 決めたことの一覧へ入れる・外す（[action]は`include`・`exclude`）。
  Future<CaptureResult> requestDecisionList(
    String projectId,
    String resolutionId,
    String action,
  ) {
    if (action != 'include' && action != 'exclude') {
      throw StateError('決めたことの操作を確認してください。');
    }
    return _confirmedRequest((parsed) {
      final list = _decisionListOf(parsed, projectId);
      final found = action == 'include'
          ? list.plain.any((d) => d.resolution == resolutionId)
          : list.decisions.any(
              (d) => d.resolution == resolutionId && d.redecidedOn == null,
            );
      if (!found) {
        throw StateError('現状が更新されています。表示を確認してから操作してください。');
      }
      if (parsed.decisionListRequestIdFor(resolutionId) != null) {
        throw StateError('この決めたことは依頼済みです。「反映待ち」で確かめてください。');
      }
      // 入れて外すを繰り返しても過去の操作と混ざらないよう、見ていた一覧に結び付ける。
      return 'decision-mark/$projectId/$resolutionId/$action/${parsed.decisions!.generatedAt}';
    }, (service, parsed, operation) => service.saveDecisionMark(
      operation,
      projectId,
      resolutionId,
      action,
    ));
  }

  /// 前に決めた問いと似ている未解決への返事（[action]は`revisit`・`different`・`keep`）。
  /// 「前の結論のまま」で解決にするのは、続けて[requestItemResolution]の`resolve`で依頼する（本体と同じく別の依頼）。
  Future<CaptureResult> requestDecisionReply(
    String projectId,
    String itemKey,
    String resolutionId,
    String action,
  ) {
    if (!decisionReplyActions.contains(action)) {
      throw StateError('決めたことの操作を確認してください。');
    }
    return _confirmedRequest((parsed) {
      _decisionListOf(parsed, projectId);
      final item = parsed.projects[projectId]?.nowItems
          .where((i) => i.key == itemKey)
          .firstOrNull;
      final repeat = item == null
          ? null
          : parsed.decisionRepeatFor(projectId, item);
      // 返事をした・片付けた・別の結論に変わった（別の端末で操作した）なら、表示が古い。
      if (repeat == null ||
          repeat.decision.resolution != resolutionId ||
          repeat.revisiting != (action == 'keep') && action != 'different') {
        throw StateError('現状が更新されています。表示を確認してから操作してください。');
      }
      if (parsed.decisionReplyRequestFor(itemKey) != null) {
        throw StateError('この問いへの返事は依頼済みです。「反映待ち」で確かめてください。');
      }
      if (parsed.itemRequestIdFor(itemKey) != null) {
        throw StateError('この項目への報告が反映されるまで待ってから答えてください。');
      }
      return 'decision-mark/$projectId/$resolutionId/$action/$itemKey/${parsed.decisions!.generatedAt}';
    }, (service, parsed, operation) => service.saveDecisionMark(
      operation,
      projectId,
      resolutionId,
      action,
      itemKey: itemKey,
    ));
  }

  /// 今の決めたことの一覧。本体が対応していない・統合済み・一覧がないときは断る。
  ProjectDecisions _decisionListOf(HubRepository parsed, String projectId) {
    if (!parsed.intakeFeatures.decisions) {
      throw StateError('Mac miniの本体が決めたことの一覧に対応していません。本体を更新してください。');
    }
    if (parsed.projects[projectId] case final owner?) {
      HubController._refuseMerged(parsed, owner);
    }
    return parsed.decisionsFor(projectId) ??
        (throw StateError('現状が更新されています。表示を確認してから操作してください。'));
  }

  /// 本人が決めた行動を、プロジェクトの「次の一手」へ直接載せる依頼を保存する（モデルを通さない）。
  /// [projectId]が[unassignedScope]なら、プロジェクトを決めずにプロジェクト未定の次の一手へ載せる。
  /// [from]はAIが読み取った行（提案・作業要約の次の一手）を行動にするときの元の行。文面は本人が直したもの。
  /// [effort]と[contexts]は、追加と一緒に付ける手間の目安と場所・道具の札（本人が選んだときだけ）。
  /// [due]と[repeat]は、追加と一緒に付ける期日と定例の繰り返し（本人が選んだときだけ。繰り返しには期日が要る）。
  Future<CaptureResult> requestAction(
    String projectId,
    String text, {
    ActionSource? from,
    String? effort,
    List<String>? contexts,
    String? due,
    RepeatRule? repeat,
  }) async {
    final batch = await requestActions(
      projectId,
      [text],
      from: from,
      effort: effort,
      contexts: contexts,
      due: due,
      repeat: repeat,
    );
    return batch.last;
  }

  /// 保存できずに残った、次の一手の追加の内容のうち、いちばん新しいもの。[projectId]を渡すと、そのプロジェクトに足そうとしたものだけ。
  ActionDraft? keptActionDraft([String? projectId]) =>
      _actionDrafts[location?.identity]
          ?.where((d) => projectId == null || d.projectId == projectId)
          .lastOrNull;

  /// 保存できずに残った[draft]を、前に残したものに触らずに残す。[vault]は書いたときのVaultで、渡さなければ、いまのVault（送る間に
  /// 切り替わったとき、ほかのVaultの画面に出さない）。
  void keepActionDraft(ActionDraft draft, {String? vault}) {
    if (vault ?? location?.identity case final of?) {
      _actionDrafts.putIfAbsent(of, () => []).add(draft);
    }
  }

  /// 残してある[draft]（[keptActionDraft]で出したもの）を捨てる。
  void dropActionDraft(ActionDraft draft, {String? vault}) =>
      _actionDrafts[vault ?? location?.identity]?.remove(draft);

  /// 保存を確かめられなかった追加の1件を覚える（[operationId]を破棄したときに、[draft]を追加の画面へ戻す）。[rest]は、一緒に書いて、
  /// 送らずに[keepActionDraft]で残した行。
  void keepUnconfirmedAction(
    String operationId,
    ActionDraft draft, {
    ActionDraft? rest,
    String? vault,
  }) {
    if (vault ?? location?.identity case final of?) {
      _unconfirmedActions[of] = (
        operationId: operationId,
        draft: draft,
        rest: rest,
      );
    }
  }

  /// 書いたこと（[text]）を、送れないまま画面がなくなったので残す。[vault]は書いたときのVault、[what]は何を書いていたか
  /// （`project-current/<プロジェクトID>`など）。
  void keepWritten(String? vault, String what, Object text) =>
      _written[(vault, what)] = text;

  /// [keepWritten]で残したもの。1回だけ出す（続きを書くかやめるかは、開いた画面で決める）。
  T? takeWritten<T>(String what) =>
      _written.remove((location?.identity, what)) as T?;

  /// 操作[operationId]を破棄すると、足そうとした行を追加の画面へ戻せるか（端末のメモリにだけ覚えるので、アプリを開き直した後は戻せない）。
  bool restoresAction(String operationId) =>
      _unconfirmedActions[location?.identity]?.operationId == operationId;

  /// 破棄した操作が、覚えてある追加の1件なら、その行を戻す。一緒に書いた残りの行がまだあれば、その先頭に入れる（別に書いた行とは
  /// 混ぜない。期日などが違うことがある）。
  void _restoreUnconfirmedAction(String operationId) {
    final identity = location?.identity, kept = _unconfirmedActions[identity];
    if (kept == null || kept.operationId != operationId) return;
    _unconfirmedActions.remove(identity);
    final drafts = _actionDrafts[identity] ?? const <ActionDraft>[],
        rest = kept.rest,
        at = rest == null ? -1 : drafts.indexOf(rest);
    if (at < 0) return keepActionDraft(kept.draft);
    final draft = kept.draft;
    drafts[at] = (
      projectId: draft.projectId,
      texts: [
        ...draft.texts,
        for (final t in drafts[at].texts)
          if (!draft.texts.contains(t)) t,
      ],
      effort: draft.effort,
      contexts: draft.contexts,
      due: draft.due,
      repeat: draft.repeat,
      firmness: draft.firmness,
      question: draft.question,
    );
  }

  /// 本人が決めた行動を、まとめて「次の一手」へ載せる（買い物のように、1行に1件で書いたもの）。
  /// 現状を1回だけ確かめ、1件ずつ別の依頼として保存する。手間の目安・札・期日・繰り返しは、どの行動にも同じものを付ける。
  /// [question]なら、次の一手でなく未解決（決めたい問い）に載せる。
  /// 保存を確認できない依頼が出たら、そこで止める（残りは保存しない）。[from]は1件のときだけ指定できる。
  /// [done]なら、「提案」の行[from]を引き取ると同時に、完了にする（もう済んでいたもの）。
  Future<ActionBatch> requestActions(
    String projectId,
    List<String> texts, {
    ActionSource? from,
    String? effort,
    List<String>? contexts,
    String? due,
    RepeatRule? repeat,
    String? firmness,
    bool question = false,
    bool done = false,
  }) async {
    if (done && (from == null || from.key != null || question)) {
      throw StateError('項目と操作を確認してください。');
    }
    if (question && (from != null || projectId == unassignedScope)) {
      throw StateError('「まだ決めていないこと」に足す問いは、プロジェクトを選んで書いてください。');
    }
    if (texts.isEmpty ||
        texts.length > actionBatchMax ||
        texts.toSet().length != texts.length ||
        (from != null && texts.length != 1)) {
      throw StateError('まとめて足せるのは、文面の違うもの$actionBatchMax件までです。');
    }
    if (!texts.every(validActionText)) {
      throw StateError('次の一手は1行・$actionTextChars文字以内で、前後に空白を付けずに入力してください。');
    }
    if ((effort != null && !itemEfforts.contains(effort)) ||
        (contexts != null && !validContextTags(contexts))) {
      throw StateError('手間の目安と札を選び直してください。');
    }
    if ((due != null && !validScheduleDate(due)) ||
        (repeat != null && due == null)) {
      throw StateError('期日と繰り返しを選び直してください（繰り返しには期日が要ります）。');
    }
    if (firmness != null &&
        (due == null || !dueFirmnesses.contains(firmness))) {
      throw StateError('「必ず」「目安」を選び直してください（期日が要ります）。');
    }
    // 同じ内容の再試行だけを同じ操作として扱う。保存できたら操作IDを外すので、同じ文面を改めて足すこともできる。
    String keyOf(String text) =>
        'action/$projectId/${digest(jsonEncode([text, from?.inputId, from?.text, from?.key, effort, contexts, due, repeat?.toJson(), ?firmness, if (question) 'open', if (done) 'done']))}';
    var saved = 0;
    Object? error;
    final last = await _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.actions) {
          throw StateError('Mac miniの本体が、次の一手を直接足すことに対応していません。本体を更新してください。');
        }
        if (done && !parsed.intakeFeatures.actionDone) {
          throw StateError(
            'Mac miniの本体が、この候補を1回で完了にすることに対応していません。本体を更新してください。',
          );
        }
        if (question && !parsed.intakeFeatures.actionQuestions) {
          throw StateError('Mac miniの本体が、「まだ決めていないこと」に直接足すことに対応していません。本体を更新してください。');
        }
        if ((effort != null && !parsed.intakeFeatures.actionEffort) ||
            (contexts != null && !parsed.intakeFeatures.actionContexts)) {
          throw StateError(
            'Mac miniの本体が、足すのと一緒に手間の目安や札を付けることに対応していません。本体を更新してください。',
          );
        }
        if ((due != null && !parsed.intakeFeatures.actionDue) ||
            (repeat != null && !parsed.intakeFeatures.actionRepeat)) {
          throw StateError(
            'Mac miniの本体が、足すのと一緒に期日や繰り返しを付けることに対応していません。本体を更新してください。',
          );
        }
        if (repeat?.weekdays != null && !parsed.intakeFeatures.repeatWeekdays) {
          throw StateError('Mac miniの本体が繰り返しの曜日の指定に対応していません。本体を更新してください。');
        }
        if (firmness != null && !parsed.intakeFeatures.actionFirmness) {
          throw StateError(
            'Mac miniの本体が、足すのと一緒に期日の「必ず」「目安」を付けることに対応していません。本体を更新してください。',
          );
        }
        // プロジェクト未定の置き場を指定したときは、プロジェクトを付けずに追加する（対応した本体だけが受け付ける）。
        final unassigned = projectId == unassignedScope;
        if (unassigned && !parsed.intakeFeatures.unassignedActions) {
          throw StateError('Mac miniの本体がプロジェクト未定の次の一手に対応していません。本体を更新してください。');
        }
        final owner = unassigned ? null : parsed.projects[projectId];
        if (!unassigned && owner == null) {
          throw StateError('プロジェクトが見つかりません。読み直して確かめてください。');
        }
        // 統合済みのプロジェクトには追加しない（本体が断る）。統合先へ追加してもらう。
        if (owner != null) HubController._refuseMerged(parsed, owner);
        // 元の行は、どのプロジェクトのNOW・プロジェクト未定の一覧にあってもよい（追加先と違う置き場から引き取れる）。
        final items = [
          for (final p in parsed.projects.values) ...p.nowItems,
          ...parsed.unassignedItems,
        ];
        if (from?.key case final key?) {
          final found = items.where((i) => i.key == key).firstOrNull;
          if (found == null ||
              found.resolved ||
              found.action ||
              (found.section != 'next' &&
                  (found.section != 'open' ||
                      !parsed.intakeFeatures.openActions)) ||
              found.inputId != from!.inputId ||
              found.text != from.text) {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
          // 完了・誤りとして外す報告が反映待ちの項目は、行動にしない（本体の扱いが決まっていないため）。
          if (parsed.itemRequestIdFor(key) != null) {
            throw StateError('この項目への報告が反映待ちです。「反映待ち」で確かめてください。');
          }
          // 日付・定例の回の依頼が反映待ちの項目も、先に行動になると依頼が断られるため、反映を待つ。
          if (parsed.scheduleRequestIdFor(key) != null) {
            throw StateError('この項目の日付の依頼が反映待ちです。「反映待ち」で確かめてください。');
          }
        } else if (from != null &&
            !parsed.projects.values.any(
              (p) => p.sections['proposals']!.any((e) {
                final shown = parsed.proposalSource(e);
                return shown?.inputId == from.inputId &&
                    shown?.text == from.text;
              }),
            )) {
          // 「提案」の行は、今のNOWにまだ載っているときだけ行動にする。
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (from != null && parsed.takenOver(from.inputId, from.text)) {
          throw StateError('この候補は、既に自分のやることにしたか、済んだものにしています。「反映待ち」と次の一手を確かめてください。');
        }
        if (from != null && parsed.decliningSource(from)) {
          throw StateError('この候補には「やらない」を送ってあります。「反映待ち」から取り消すと、「${done ? 'もう済んでいる' : 'やることにする'}」を選べます。');
        }
        return keyOf(texts.first);
      },
      (service, parsed, _) async {
        late CaptureResult result;
        for (final text in texts) {
          // 文面ごとの操作IDで、1件ずつ保存する（1件目は、確認で決めた操作IDと同じになる）。
          final key = '${service.location.identity}/${keyOf(text)}';
          final id = _reviewOperations.putIfAbsent(
            key,
            () => const Uuid().v4(),
          );
          try {
            result = await service.saveAction(
              id,
              projectId,
              text,
              from: from,
              effort: effort,
              contexts: contexts,
              due: due,
              repeat: repeat,
              firmness: firmness,
              question: question,
              done: done,
            );
          } catch (e) {
            // 1件も保存していなければ、失敗をそのまま伝える。途中の失敗は、保存できた件数と理由を一緒に伝える。
            if (saved == 0) rethrow;
            error = e;
            return result;
          }
          // 保存を確認できない依頼の後は、「反映待ち」で確かめるまで次を保存しない。
          if (!_collect(result).saved) return result;
          _reviewOperations.remove(key);
          saved++;
        }
        return result;
      },
    );
    return (saved: saved, total: texts.length, last: last, error: error);
  }

  /// 本人が追加した行動を、別の置き場（プロジェクト・プロジェクト未定）へ移す依頼を保存する。
  /// [fromScope]は今の置き場（プロジェクトのIDか[unassignedScope]）、[toScope]は移す先。
  /// 移す先に同じ文面の行動を足し、元の行動を元の行として指す（本体が記録を写し、元の行動を一覧から外す）。
  Future<CaptureResult> requestMoveAction(
    String fromScope,
    String itemKey,
    String toScope,
  ) {
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.actionMoves) {
          throw StateError('Mac miniの本体が項目を移す操作に対応していません。本体を更新してください。');
        }
        if ((fromScope == unassignedScope || toScope == unassignedScope) &&
            !features.unassignedActions) {
          throw StateError('Mac miniの本体がプロジェクト未定の次の一手に対応していません。本体を更新してください。');
        }
        if (fromScope == toScope) throw StateError('移す先が、いまの場所と同じです。');
        final source = fromScope == unassignedScope
            ? null
            : parsed.projects[fromScope];
        if (fromScope != unassignedScope && source == null) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (source != null) HubController._refuseMerged(parsed, source);
        if (toScope != unassignedScope) {
          final target = parsed.projects[toScope];
          if (target == null || !target.active) {
            throw StateError('移す先は進行中のプロジェクトを選んでください。');
          }
          HubController._refuseMerged(parsed, target);
        }
        final found = (source?.nowItems ?? parsed.unassignedItems)
            .where((i) => i.key == itemKey)
            .firstOrNull;
        if (found == null ||
            !found.action ||
            (found.section != 'next' &&
                (toScope == unassignedScope || !features.actionQuestions))) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.resolved) {
          throw StateError('片付けた項目は移せません。元に戻してから移してください。');
        }
        // ほかの依頼が反映待ちの行動は、反映を待ってから移す（移した後の元の行動には、本体が依頼を断るため）。
        if (parsed.itemRequestIdFor(itemKey) != null ||
            parsed.scheduleRequestIdFor(itemKey) != null ||
            parsed.effortRequestIdFor(itemKey) != null ||
            parsed.contextsRequestIdFor(itemKey) != null ||
            parsed.itemReferencesRequestIdFor(itemKey) != null ||
            parsed.stepsRequestIdFor(itemKey) != null ||
            parsed.waitRequestIdFor(itemKey) != null ||
            parsed.agendaRequestIdFor(itemKey) != null ||
            parsed.promiseRequestIdFor(itemKey) != null ||
            parsed.delegationRequestIdFor(itemKey) != null ||
            parsed.answerRequestIdFor(itemKey) != null ||
            parsed.optionsRequestIdFor(itemKey) != null ||
            parsed.progressRequestIdFor(itemKey) != null ||
            parsed.somedayRequestIdFor(itemKey) != null ||
            parsed.blocksRequestIdFor(itemKey) != null ||
            parsed.roundKeepRequestIdFor(itemKey) != null ||
            parsed.correctionRequestIdForInput(found.inputId) != null) {
          throw StateError('この項目への依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        if (parsed.takenOver(found.inputId, found.text) ||
            parsed.projectCreationTaking(found) != null) {
          throw StateError('この項目は既に移す依頼をしています。「反映待ち」で確かめてください。');
        }
        item = found;
        return 'move-action/$fromScope/$itemKey/$toScope';
      },
      (service, parsed, operation) => service.saveAction(
        operation,
        toScope,
        item.text,
        from: ActionSource(
          inputId: item.inputId,
          text: item.text,
          key: item.key,
        ),
        // 問いは、移した先でも未解決に載せる。
        question: item.section == 'open',
      ),
    );
  }
}
