part of '../controller.dart';

/// 項目の印の依頼（期日と見直す日・手間の目安・手順・先に済ませること・場所と道具の札と札の語彙・
/// いつかやるとその見直し・連絡待ち・次に話すこと・取りかかり中・定例の今回の完了と見送り）。
extension HubControllerItemMarks on HubController {
  /// 期日・手間の目安・定例の回を依頼する項目。見つからなければnull。
  /// [projectId]が[unassignedScope]なら、プロジェクトを決めずに本人が追加した行動だけを対象にする（AIの行には付けない）。
  static NowItemRef? _recordTarget(
    HubRepository parsed,
    String projectId,
    String itemKey,
  ) {
    if (projectId == unassignedScope) {
      if (!parsed.intakeFeatures.unassignedRecords) {
        throw StateError(
          'Mac miniの本体がプロジェクト未定の行動の期日・手間の目安に対応していません。本体を更新してください。',
        );
      }
      return HubController._refuseTaken(
        parsed,
        parsed.unassignedItems
            .where((i) => i.key == itemKey && i.action)
            .firstOrNull,
      );
    }
    // 定義だけ先に同期された統合済みのプロジェクトには、古いNOWの項目が残っていても依頼しない（本体が断る）。
    if (parsed.projects[projectId] case final owner?) {
      HubController._refuseMerged(parsed, owner);
    }
    return HubController._refuseTaken(
      parsed,
      parsed.projects[projectId]?.nowItems
          .where((i) => i.key == itemKey)
          .firstOrNull,
    );
  }

  /// NOWの項目に期日・次に見直す日を付ける（両方nullで外す）依頼を保存する。
  /// [projectId]が[unassignedScope]なら、プロジェクト未定の本人が追加した行動に付ける。
  Future<CaptureResult> requestItemSchedule(
    String projectId,
    String itemKey,
    String? due,
    String? reviewAfter, {
    bool withRepeat = false,
    RepeatRule? repeat,
  }) {
    if (repeat != null && (!withRepeat || due == null)) {
      throw StateError('繰り返しには期日が必要です。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        // 繰り返しを送らない依頼では、本体は今の繰り返しを保つ（期日を外すと繰り返しも外れる）。
        final nextRepeat = withRepeat
            ? repeat
            : (due == null ? null : found.repeat);
        if (found.due == due &&
            found.reviewAfter == reviewAfter &&
            found.repeat == nextRepeat) {
          throw StateError('日付は変わっていません。');
        }
        if (withRepeat && !parsed.intakeFeatures.repeat) {
          throw StateError('Mac miniの本体が繰り返しに対応していません。本体を更新してください。');
        }
        // 曜日を知らない本体は、曜日を付けた繰り返しを断る。
        if (repeat?.weekdays != null &&
            !parsed.intakeFeatures.repeatWeekdays) {
          throw StateError('Mac miniの本体が繰り返しの曜日の指定に対応していません。本体を更新してください。');
        }
        if (parsed.scheduleRequestIdFor(itemKey) != null) {
          throw StateError('この項目の日付は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は日付の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 依頼する日付と最新の日付記録を含め、同じ内容の再試行だけを同じ操作として扱う。
        // 項目の現在の日付のIDは外すと元に戻るため、付ける→外す→同じ日付を付ける、で過去の操作と混ざらないよう
        // 外した記録も含む最新の記録IDを使う（引き継いだ日付は項目のキーに記録がないため、現在の日付のIDも含める）。
        return 'schedule/$projectId/$itemKey/${parsed.latestScheduleIdFor(itemKey) ?? '-'}/${found.scheduleId ?? '-'}/${due ?? '-'}/${reviewAfter ?? '-'}${withRepeat ? '/${repeat == null ? 'none' : '${repeat.unit}${repeat.every}${repeat.weekdays == null ? '' : '-${repeat.weekdays!.join()}'}'}' : ''}';
      },
      (service, parsed, operation) => service.saveItemSchedule(
        operation,
        projectId,
        item,
        due,
        reviewAfter,
        withRepeat: withRepeat,
        repeat: repeat,
      ),
    );
  }

  /// 手間の目安を依頼する。[effort]がnullなら外す。
  Future<CaptureResult> requestItemEffort(
    String projectId,
    String itemKey,
    String? effort,
  ) {
    if (effort != null && !itemEfforts.contains(effort)) {
      throw StateError('手間の目安を選び直してください。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.effort) {
          throw StateError('Mac miniの本体が手間の目安に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.effort == effort) {
          throw StateError('手間の目安は変わっていません。');
        }
        if (parsed.effortRequestIdFor(itemKey) != null) {
          throw StateError('この項目の手間の目安は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は目安の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 日付と同じく、外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'effort/$projectId/$itemKey/${parsed.latestEffortIdFor(itemKey) ?? '-'}/${found.effort ?? '-'}/${effort ?? 'none'}';
      },
      (service, parsed, operation) =>
          service.saveItemEffort(operation, projectId, item, effort),
    );
  }

  /// 次の一手の手順を、[steps]の全体（手順と終えた数）に置き換える依頼。nullなら外す。手順は本人が書き、AIは作らない。
  /// 進める・戻すも全体を送る（[ItemSteps.done]を1つ増やす・減らす）。
  /// [seen]は本人が見ていた手順（なければnull）。読み直した今の手順と違えば依頼しない（古い表示から進み具合を巻き戻さない）。
  Future<CaptureResult> requestItemSteps(
    String projectId,
    String itemKey,
    ItemSteps? steps, {
    required ItemSteps? seen,
  }) {
    if (steps != null && ItemSteps.tryParse(steps.toJson()) == null) {
      throw StateError('手順は$itemStepsMin〜$itemStepsMax個、それぞれ1行・$actionTextChars文字以内で入力してください。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.steps) {
          throw StateError('Mac miniの本体が手順に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.section != 'next') {
          throw StateError('手順は「次の一手」の項目だけに付けられます。');
        }
        if (found.steps != seen) {
          throw StateError('この項目の手順は、別の端末などで変わっています。今の手順を確かめてから操作してください。');
        }
        if (found.steps == steps) {
          throw StateError(steps == null ? '外す手順はありません。' : '手順は変わっていません。');
        }
        if (parsed.stepsRequestIdFor(itemKey) != null) {
          throw StateError('この項目の手順は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は手順の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 外した記録も含む最新の記録IDと変更前後を含め、同じ内容の再試行だけを同じ操作にする。
        return 'steps/$projectId/$itemKey/${parsed.latestStepsIdFor(itemKey) ?? '-'}/${digest(jsonEncode([found.steps?.toJson(), steps?.toJson()]))}';
      },
      (service, parsed, operation) =>
          service.saveItemSteps(operation, projectId, item, steps),
    );
  }

  /// 次の一手・未解決の「先に済ませること」を、[after]の全体（先の項目。先に済ませる順）に置き換える依頼。nullなら外す。
  /// [seen]は本人が見ていた記録のID（なければnull）。読み直した今の記録と違えば依頼しない。
  Future<CaptureResult> requestItemBlocks(
    String projectId,
    String itemKey,
    List<({String scope, String key})>? after, {
    required String? seen,
  }) {
    if (after != null &&
        (after.isEmpty ||
            after.length > itemBlocksMax ||
            after.map((a) => a.key).toSet().length != after.length)) {
      throw StateError('先に済ませることは$itemBlocksMax件まで、重ねずに選んでください。');
    }
    late NowItemRef item;
    late List<ItemAfterRef>? refs;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.blocks) {
          throw StateError('Mac miniの本体が先に済ませることに対応していません。本体を更新してください。');
        }
        if (projectId == unassignedScope) {
          throw StateError('先に済ませることは、プロジェクトの項目に付けられます。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.after?.id != seen) {
          throw StateError(
            'この項目の先に済ませることは、別の端末などで変わっています。今の内容を確かめてから操作してください。',
          );
        }
        if (after == null && found.after == null) {
          throw StateError('外す先に済ませることはありません。');
        }
        final waiting = HubController.waitersOf(parsed, itemKey);
        final next = <ItemAfterRef>[];
        for (final a in after ?? const <({String scope, String key})>[]) {
          if (a.key == itemKey) {
            throw StateError('項目そのものは、先に済ませることにできません。');
          }
          if (a.scope != unassignedScope) {
            final owner = parsed.projects[a.scope];
            if (owner == null) {
              throw StateError('先に済ませる項目のプロジェクトが見つかりません。表示を確認してから選び直してください。');
            }
            HubController._refuseMerged(parsed, owner);
          }
          final target = parsed
              .itemsOf(a.scope)
              ?.where((i) => i.key == a.key)
              .firstOrNull;
          if (target == null ||
              (a.scope == unassignedScope && !target.action)) {
            throw StateError('先に済ませる項目が見つかりません。表示を確認してから選び直してください。');
          }
          if (target.resolved || parsed.itemRequestIdFor(a.key) != null) {
            throw StateError(
              '先に済ませる項目は、既に完了・解決しているか外しています（反映待ちを含む）。残っている項目を選んでください。',
            );
          }
          if (waiting.contains(a.key)) {
            throw StateError(
              '「${clip(target.text, 30)}」は、この項目を先に済ませることとして待っています。別の項目を選んでください。',
            );
          }
          next.add(
            ItemAfterRef(
              a.scope,
              a.key,
              target.section,
              target.text,
              target.inputId,
            ),
          );
        }
        if (after != null &&
            found.after != null &&
            listEquals(
              [
                for (final r in found.after!.items)
                  '${r.projectId}/${r.itemKey}',
              ],
              [for (final r in next) '${r.projectId}/${r.itemKey}'],
            )) {
          throw StateError('先に済ませることは変わっていません。');
        }
        if (parsed.blocksRequestIdFor(itemKey) != null) {
          throw StateError('この項目の先に済ませることは依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体はこの依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        refs = after == null ? null : next;
        return 'blocks/$projectId/$itemKey/${parsed.latestBlocksIdFor(itemKey) ?? '-'}/${digest(jsonEncode([
          found.after?.id,
          after == null ? null : [for (final a in after) '${a.scope}/${a.key}'],
        ]))}';
      },
      (service, parsed, operation) =>
          service.saveItemBlocks(operation, projectId, item, refs),
    );
  }

  /// 場所・道具の札を、[contexts]の全体に置き換える依頼。nullなら外す。札は本人が選び、AIは付けない。
  Future<CaptureResult> requestItemContexts(
    String projectId,
    String itemKey,
    List<String>? contexts,
  ) {
    if (contexts != null && !validContextTags(contexts)) {
      throw StateError('札を選び直してください（$contextTagsMax個まで）。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.contexts) {
          throw StateError('Mac miniの本体が場所・道具の札に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (listEquals(found.contexts, contexts ?? const <String>[])) {
          throw StateError('札は変わっていません。');
        }
        if (parsed.contextsRequestIdFor(itemKey) != null) {
          throw StateError('この項目の札は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は札の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'contexts/$projectId/$itemKey/${parsed.latestContextIdFor(itemKey) ?? '-'}/${digest(jsonEncode([found.contexts, contexts]))}';
      },
      (service, parsed, operation) =>
          service.saveItemContexts(operation, projectId, item, contexts),
    );
  }

  /// 取りかかるときに見る資料を、[references]の全体に置き換える依頼。nullなら外す。資料は本人が選び、AIは付けない。
  Future<CaptureResult> requestItemReferences(
    String projectId,
    String itemKey,
    List<ItemReference>? references,
  ) {
    late NowItemRef item;
    late ({int max, int titleMaxChars, int urlMaxChars}) limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.itemReferences) {
          throw StateError('Mac miniの本体が次の一手に資料を添えることに対応していません。本体を更新してください。');
        }
        limits = features.itemReferenceLimits!;
        if (references != null &&
            !validItemReferences(
              references,
              max: limits.max,
              titleMax: limits.titleMaxChars,
              urlMax: limits.urlMaxChars,
            )) {
          throw StateError(
            '資料を選び直してください（${limits.max}件まで、同じ資料を重ねず、名前は${limits.titleMaxChars}文字以内の1行）。',
          );
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        // 本体と同じく、新しく足したURLと、新しく付けた・変えた名前だけを調べる（設定を変えた後でも、今の資料は残せる）。
        final added = [
          for (final r in references ?? const <ItemReference>[])
            if (!found.references.any(r.sameTarget)) r,
        ];
        if (added.any(
          (r) => r.url != null && parsed.secretInReferenceTitle(r.url!),
        )) {
          throw StateError('URLに秘密情報らしい文字列（トークンなど）があります。その部分を除いたURLを添えてください。');
        }
        if ((references ?? const <ItemReference>[]).any(
          (r) =>
              r.title != null &&
              !found.references.any(
                (x) => x.sameTarget(r) && x.title == r.title,
              ) &&
              parsed.secretInReferenceTitle(r.title!),
        )) {
          throw StateError(referenceTitleSecretMessage);
        }
        if (listEquals(
          found.references,
          references ?? const <ItemReference>[],
        )) {
          throw StateError('資料は変わっていません。');
        }
        if (parsed.itemReferencesRequestIdFor(itemKey) != null) {
          throw StateError('この項目の資料は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は資料の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'item-references/$projectId/$itemKey/${parsed.latestItemReferenceIdFor(itemKey) ?? '-'}/${digest(jsonEncode([found.references.map((r) => r.toJson()).toList(), references?.map((r) => r.toJson()).toList()]))}';
      },
      (service, parsed, operation) => service.saveItemReferences(
        operation,
        projectId,
        item,
        references,
        max: limits.max,
        titleMax: limits.titleMaxChars,
        urlMax: limits.urlMaxChars,
      ),
    );
  }

  /// 場所・道具の札の語彙（札を選ぶときの一覧、並びも含む）を変える依頼。Vaultの好みに置き、すべての端末で同じ一覧を使う。
  /// 好みをそろえる設定とは関係なく送る。語彙から外した札は、付いている項目に残る。
  Future<CaptureResult> requestContextVocabulary(List<String> items) {
    if (items.length > contextVocabularyMax ||
        !items.every(validContextTag) ||
        items.toSet().length != items.length) {
      throw StateError('札は$contextVocabularyMax個まで、同じ札を重ねずに入力してください。');
    }
    late String payload;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.contexts) {
          throw StateError('Mac miniの本体が場所・道具の札に対応していません。本体を更新してください。');
        }
        if (listEquals(parsed.contextVocabulary, items)) {
          throw StateError('札の一覧は変わっていません。');
        }
        // 変えた日時は、知っている版（Vaultの版・反映待ちの版）より必ず後にする（遅れて届いた古い変更で巻き戻さないため）。
        final known = parsed.contextVocabularyAt;
        final now = DateTime.now().toUtc(),
            after = known?.add(const Duration(milliseconds: 1));
        payload = encodePreferencesPayload(_deviceName, {
          'contexts': (
            at: after != null && after.isAfter(now) ? after : now,
            value: {'items': items},
          ),
        });
        return 'contexts-vocabulary/${digest(jsonEncode([parsed.sharedPreferences['contexts']?.requestId, parsed.contextVocabularyAt?.toIso8601String(), items]))}';
      },
      (service, parsed, operation) =>
          service.savePreferences(operation, payload),
    );
  }

  /// 項目を「いつかやる」へ移す（[action]がmove）・見直したが今は始めない（keep）・元の欄へ戻す（back）依頼。
  /// 移した日と見直した日は端末の今日（本体と同じ暦日）にする。AIは移さず、本人の操作だけを送る。
  Future<CaptureResult> requestItemSomeday(
    String projectId,
    String itemKey,
    String action, {
    DateTime? now,
  }) {
    if (!const ['move', 'keep', 'back'].contains(action)) {
      throw StateError('項目と操作を確認してください。');
    }
    final today = hubToday(now);
    late NowItemRef item;
    late ({String since, String reviewed})? someday;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.someday) {
          throw StateError('Mac miniの本体が「いつかやる」に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (action == 'move' ? found.someday : !found.someday) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (action == 'move' && found.waiting) {
          throw StateError('連絡待ちの項目は「いつかやる」へ移せません。先に連絡待ちの印を外してください。');
        }
        if (action == 'keep' && found.somedayReviewed == today) {
          throw StateError('今日すでに見直しています。');
        }
        if (parsed.somedayRequestIdFor(itemKey) != null) {
          throw StateError('この項目の「いつかやる」は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は依頼を断る。連絡待ちの依頼とも重ねない。
        if (parsed.itemRequestIdFor(itemKey) != null ||
            parsed.waitRequestIdFor(itemKey) != null) {
          throw StateError('この項目への別の依頼が反映されるまで待ってから依頼してください。');
        }
        item = found;
        someday = switch (action) {
          'move' => (since: today, reviewed: today),
          'keep' => (since: found.somedaySince!, reviewed: today),
          _ => null,
        };
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'someday/$projectId/$itemKey/${parsed.latestSomedayIdFor(itemKey) ?? '-'}/${found.somedayId ?? '-'}/$action/$today';
      },
      (service, parsed, operation) =>
          service.saveItemSomeday(operation, projectId, item, someday),
    );
  }

  /// アイデアを「いつかやる」に置く（add）・見直した（keep）・始めた（start）・やめた（drop）・しまったものを戻す（reopen）、
  /// 休止中のプロジェクトを見直した（[target]がprojectでkeep）ことを依頼する。判断した日は端末の今日。
  /// 始めた・やめたアイデアは「しまったアイデア」になり、アイデアの一覧から外れる。対応する本体では、
  /// 「いつかやる」に置いていないアイデアもそのまましまえる。
  Future<CaptureResult> requestSomedayReview(
    String target,
    String targetId,
    String action, {
    DateTime? now,
  }) {
    if (!const ['idea', 'project'].contains(target) ||
        !somedayReviewActions.contains(action) ||
        (target == 'project' && action != 'keep')) {
      throw StateError('対象と操作を確認してください。');
    }
    final today = hubToday(now);
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.someday) {
          throw StateError('Mac miniの本体が「いつかやる」に対応していません。本体を更新してください。');
        }
        final entry = parsed.somedayEntries
            .where((e) => e.kind == target && e.id == targetId)
            .firstOrNull;
        if (target == 'idea' && parsed.ideaRecord(targetId) == null) {
          throw StateError('アイデアが見つかりません。表示を確認してから操作してください。');
        }
        if (target == 'project') {
          final project = parsed.projects[targetId];
          if (project == null || project.lifecycle != 'paused') {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
          HubController._refuseMerged(parsed, project);
        }
        final closing = action == 'start' || action == 'drop';
        final closed = target == 'idea' && parsed.closedIdea(targetId);
        if (!parsed.intakeFeatures.ideaClose) {
          if (action == 'reopen') {
            throw StateError('Mac miniの本体が、アイデアをしまう操作に対応していません。本体を更新してください。');
          }
          // 対応する前の本体では、始めた・やめたは「いつかやる」に置いたアイデアにだけ記録できる。
          // 置いていないアイデアへの依頼は、表示の後に一覧から外れたときにしか起きない。
          if (closing && entry == null) {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
        }
        // 置くのは一覧にないアイデアだけ、見直すのは一覧にあるものだけ。しまう（始めた・やめた）のはまだしまっていないアイデア、
        // 戻すのはしまったアイデアだけ。
        final stale = switch (action) {
          'add' => entry != null,
          'keep' => entry == null,
          'reopen' => !closed,
          _ => closed,
        };
        if (stale) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (action == 'keep' && entry?.reviewed == today) {
          throw StateError('今日すでに見直しています。');
        }
        if (parsed.somedayReviewRequestIdFor(target, targetId) != null) {
          throw StateError('この「いつかやる」は依頼済みです。保存と反映を確認してください。');
        }
        return 'someday-review/$target/$targetId/$action/$today/${entry?.reviewed ?? '-'}${closed ? '/closed:${parsed.closedIdeas[targetId]!.on}' : ''}';
      },
      (service, parsed, operation) => service.saveSomedayReview(
        operation,
        target,
        targetId,
        action,
        today,
      ),
    );
  }

  /// 連絡待ちの印を依頼する。[since]（頼んだ日）がnullなら印を外す。[who]（相手）は任意。
  /// 相手の名前はVaultに残る（同期先とバックアップにも入る）。ホーム画面のウィジェットと通知には出さない。
  Future<CaptureResult> requestItemWait(
    String projectId,
    String itemKey, {
    String? who,
    String? since,
  }) {
    if ((since != null && !validScheduleDate(since)) ||
        (who != null && (since == null || !validWaitWho(who)))) {
      throw StateError('相手と頼んだ日を確認してください。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.wait) {
          throw StateError('Mac miniの本体が連絡待ちに対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (since == null
            ? !found.waiting
            : found.waitingSince == since && found.waitingWho == who) {
          throw StateError('連絡待ちは変わっていません。');
        }
        if (parsed.waitRequestIdFor(itemKey) != null) {
          throw StateError('この項目の連絡待ちは依頼済みです。保存と反映を確認してください。');
        }
        if (since != null && found.someday) {
          throw StateError('「いつかやる」の項目には連絡待ちの印を付けられません。先に元の欄へ戻してください。');
        }
        if (parsed.somedayRequestIdFor(itemKey) != null) {
          throw StateError('この項目の「いつかやる」の依頼が反映されるまで待ってから依頼してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は連絡待ちの依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 日付と同じく、外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'wait/$projectId/$itemKey/${parsed.latestWaitIdFor(itemKey) ?? '-'}/${found.waitingId ?? '-'}/${since ?? 'none'}/${who ?? '-'}';
      },
      (service, parsed, operation) => service.saveItemWait(
        operation,
        projectId,
        item,
        since == null ? null : (who: who, since: since),
      ),
    );
  }

  /// 「次に話すこと」の印を依頼する。[person]は話す相手（登録した人のID）で、nullなら印を外す。
  /// 相手は人の画面とこの端末にだけ示し、NOW.md（別AIへ渡すcontext）には載らない。
  Future<CaptureResult> requestItemAgenda(
    String projectId,
    String itemKey,
    String? person,
  ) {
    if (person != null && !personIdPattern.hasMatch(person)) {
      throw StateError('話す相手を確認してください。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.agenda) {
          throw StateError('Mac miniの本体が「次に話すこと」に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.agendaPerson == person) {
          throw StateError('話す相手は変わっていません。');
        }
        if (person != null && !parsed.people.containsKey(person)) {
          throw StateError('話す相手が登録されていません。人の一覧を確認してください。');
        }
        if (parsed.agendaRequestIdFor(itemKey) != null) {
          throw StateError('この項目の「次に話すこと」は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は「次に話すこと」の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'agenda/$projectId/$itemKey/${parsed.latestAgendaIdFor(itemKey) ?? '-'}/${found.agendaId ?? '-'}/${person ?? 'none'}';
      },
      (service, parsed, operation) =>
          service.saveItemAgenda(operation, projectId, item, person),
    );
  }

  /// 次の一手の「取りかかり中」の印を依頼する。[progress]は変更後の全体（始めた日とひとこと）で、nullなら印を外す。
  /// [expected]は本人が画面で見た印（なければnull）。読み直した項目の印と違えば送らず、本体にも添えて、
  /// 別の端末で書き直したひとことを古い表示から上書きしない。
  Future<CaptureResult> requestItemProgress(
    String projectId,
    String itemKey, {
    required ({String since, String? note})? progress,
    required ({String since, String? note})? expected,
  }) {
    if (progress == expected) throw StateError('取りかかり中は変わっていません。');
    late NowItemRef item;
    late int noteMax;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.progress) {
          throw StateError('Mac miniの本体が取りかかり中に対応していません。本体を更新してください。');
        }
        noteMax = features.progressLimits!.noteMaxChars;
        if (progress != null &&
            (!validScheduleDate(progress.since) ||
                progress.since.compareTo(hubToday()) > 0 ||
                (progress.note != null &&
                    !validProgressNote(progress.note, noteMax)))) {
          throw StateError('始めた日とひとことを確認してください（ひとことは1行・$noteMax文字まで）。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved || found.section != 'next') {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        final current = found.progressing
            ? (since: found.progressSince!, note: found.progressNote)
            : null;
        if (current != expected) {
          throw StateError('取りかかり中の印が別の端末で変わっています。表示を確認してから操作してください。');
        }
        if (parsed.progressRequestIdFor(itemKey) != null) {
          throw StateError('この項目の取りかかり中は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告や「いつかやる」の依頼が先に反映されると、本体は取りかかり中の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null ||
            parsed.somedayRequestIdFor(itemKey) != null) {
          throw StateError('この項目への別の依頼が反映されるまで待ってから依頼してください。');
        }
        // 今は手を動かせない項目には新しく付けない（付いている印のひとことの書き直しと、外すのは送れる）。本体と同じ。
        if (progress != null && current == null) {
          if (found.waiting) {
            throw StateError('連絡待ちの項目は取りかかり中にできません。返事が来たら連絡待ちを外してください。');
          }
          if (found.someday) {
            throw StateError('「いつかやる」の項目は取りかかり中にできません。先に元の欄へ戻してください。');
          }
          if (found.after != null &&
              !blockSettled([
                for (final a in found.after!.items) parsed.prerequisiteState(a),
              ])) {
            throw StateError('先に済ませることが残っている項目は取りかかり中にできません。');
          }
          if (parsed.waitRequestIdFor(itemKey) != null ||
              parsed.blocksRequestIdFor(itemKey) != null) {
            throw StateError(
              'この項目への連絡待ち・先に済ませることの依頼が反映されるまで待ってから依頼してください。',
            );
          }
        }
        item = found;
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。ひとことは長いので要約する。
        final to = progress == null
            ? 'none'
            : '${progress.since}/${progress.note == null ? '-' : digest(progress.note!).substring(0, 16)}';
        return 'progress/$projectId/$itemKey/${parsed.latestProgressIdFor(itemKey) ?? '-'}/${found.progressId ?? '-'}/$to';
      },
      (service, parsed, operation) => service.saveItemProgress(
        operation,
        projectId,
        item,
        progress,
        expected: expected,
        noteMaxChars: noteMax,
      ),
    );
  }

  /// 定例の項目の今の回を完了する（done）・見送る（skip）依頼を保存する。確認した回の期日を添え、本体が次の回へ進める。
  Future<CaptureResult> requestItemOccurrence(
    String projectId,
    String itemKey,
    String action,
  ) {
    if (!occurrenceActions.contains(action)) {
      throw StateError('項目と操作を確認してください。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.occurrence) {
          throw StateError('Mac miniの本体が定例の回の完了に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || !found.repeating) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.scheduleRequestIdFor(itemKey) != null) {
          throw StateError('この項目の日付は依頼済みです。保存と反映を確認してください。');
        }
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 確認した回（期日）と日付の記録を含め、同じ回への同じ操作の再試行だけを同じ操作として扱う。
        return 'occurrence/$projectId/$itemKey/${found.due}/$action/${found.scheduleId ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveItemOccurrence(operation, projectId, item, action),
    );
  }

  /// 続いていない定例を「そのまま」にする依頼を保存する（間隔も繰り返しも変えない）。
  Future<CaptureResult> requestItemRoundKeep(String projectId, String itemKey) {
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.roundKeep) {
          throw StateError('Mac miniの本体が定例の「そのまま」に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || !found.repeating) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.roundKeepRequestIdFor(itemKey) != null) {
          throw StateError('この定例の「そのまま」は依頼済みです。保存と反映を確認してください。');
        }
        if (parsed.scheduleRequestIdFor(itemKey) != null) {
          throw StateError('この項目の日付は依頼済みです。保存と反映を確認してください。');
        }
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 同じ回の並びのまま押し直したときだけ、同じ操作として扱う（新しい回の後に選び直したら別の依頼）。
        return 'round-keep/$projectId/$itemKey/${found.scheduleId ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveItemRoundKeep(operation, projectId, item),
    );
  }

  /// 次の一手・未解決を節目に振り分ける依頼。[milestone]は節目のIDで、nullなら外す。
  Future<CaptureResult> requestItemMilestone(
    String projectId,
    String itemKey,
    String? milestone,
  ) {
    if (!projectIdPattern.hasMatch(projectId)) {
      throw StateError('節目に入れられるのはプロジェクトの項目だけです。');
    }
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.itemMilestones) {
          throw StateError('Mac miniの本体が節目に対応していません。本体を更新してください。');
        }
        final found = _recordTarget(parsed, projectId, itemKey);
        if (found == null || found.resolved) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (found.milestoneId == milestone) {
          throw StateError(milestone == null ? 'この項目は節目に入っていません。' : '既にこの節目に入っています。');
        }
        if (milestone != null) {
          final target = parsed.milestonesOf(projectId)?.milestones
              .where((m) => m.id == milestone)
              .firstOrNull;
          if (target == null) {
            throw StateError('選んだ節目がありません。表示を確認してから操作してください。');
          }
          if (target.passed) {
            throw StateError('越えた節目には入れられません。');
          }
        }
        // 節目の並びの変更が反映される前に振り分けると、外した節目を指すことがある。
        if (parsed.milestonesRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトの節目の変更が反映されるまで待ってから依頼してください。');
        }
        if (parsed.itemMilestoneRequestIdFor(itemKey) != null) {
          throw StateError('この項目の節目は依頼済みです。保存と反映を確認してください。');
        }
        // 完了・解決の報告が先に反映されると、本体は節目の依頼を断る。
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目の完了・解決の報告が反映されるまで待ってから依頼してください。');
        }
        item = found;
        // 外した記録も含む最新の記録IDを含め、同じ内容の再試行だけを同じ操作にする。
        return 'item-milestone/$projectId/$itemKey/${parsed.latestItemMilestoneIdFor(itemKey) ?? '-'}/${found.milestoneMarkId ?? '-'}/${milestone ?? 'none'}';
      },
      (service, parsed, operation) =>
          service.saveItemMilestone(operation, projectId, item, milestone),
    );
  }
}
