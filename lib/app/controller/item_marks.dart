part of '../controller.dart';

/// 項目の印の依頼（期日と見直す日・手間の目安・手順・先に済ませること・場所と道具の札と札の語彙・
/// いつかやるとその見直し・連絡待ち・次に話すこと・取りかかり中・定例の今回の完了と見送り・節目への振り分け）。
/// 項目への依頼に共通の前提確認（本体の対応・対象・依頼済み・反映待ち）と種類ごとの定義は`item_mark_requests.dart`。
extension HubControllerItemMarks on HubController {
  /// NOWの項目に期日・次に見直す日を付ける（両方nullで外す）依頼を保存する。
  /// [projectId]が[unassignedScope]なら、プロジェクト未定の本人が追加した行動に付ける。
  /// [seen]は本人が画面で見ていた日付。期日だけを選ぶ操作のように、選んでいない見直す日も一緒に送るときに渡す。
  /// 読み直した今の日付と違えば依頼しない（別の端末で付けた日付を、知らずに消さない）。
  Future<CaptureResult> requestItemSchedule(
    String projectId,
    String itemKey,
    String? due,
    String? reviewAfter, {
    bool withRepeat = false,
    RepeatRule? repeat,
    bool withFirmness = false,
    String? firmness,
    ({String? due, String? reviewAfter})? seen,
  }) {
    if (repeat != null && (!withRepeat || due == null)) {
      throw StateError('繰り返しには期日が必要です。');
    }
    if (firmness != null && (!withFirmness || due == null)) {
      throw StateError('「必ず」「目安」には期日が必要です。');
    }
    if (firmness != null && !dueFirmnesses.contains(firmness)) {
      throw StateError('「必ず」「目安」を選び直してください。');
    }
    return _requestItemMark(
      _markSchedule,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (seen != null &&
            (found.due != seen.due || found.reviewAfter != seen.reviewAfter)) {
          throw StateError('この項目の日付が変わっていました。新しい日付を確かめてから、もう一度選んでください。');
        }
        // 繰り返しを送らない依頼では、本体は今の繰り返しを保つ（期日を外すと繰り返しも外れる）。
        final nextRepeat = withRepeat
            ? repeat
            : (due == null ? null : found.repeat);
        // 必ず・目安も、送らなければ今のまま（期日を外すと外れる）。
        final nextFirmness = due == null
            ? null
            : withFirmness
            ? firmness
            : found.firmness;
        if (found.due == due &&
            found.reviewAfter == reviewAfter &&
            found.repeat == nextRepeat &&
            (found.due == null ? null : found.firmness) == nextFirmness) {
          throw StateError('日付は変わっていません。');
        }
        if (withFirmness && !parsed.intakeFeatures.firmness) {
          throw StateError('Mac miniの本体が期日の「必ず」「目安」に対応していません。本体を更新してください。');
        }
        if (withRepeat && !parsed.intakeFeatures.repeat) {
          throw StateError('Mac miniの本体が繰り返しに対応していません。本体を更新してください。');
        }
        // 曜日を知らない本体は、曜日を付けた繰り返しを断る。
        if (repeat?.weekdays != null && !parsed.intakeFeatures.repeatWeekdays) {
          throw StateError('Mac miniの本体が繰り返しの曜日の指定に対応していません。本体を更新してください。');
        }
      },
      // 依頼する日付を含め、同じ内容の再試行だけを同じ操作として扱う。引き継いだ日付は項目のキーに記録がないため、
      // 現在の日付のIDも含める。
      key: (parsed, found) =>
          '${found.scheduleId ?? '-'}/${due ?? '-'}/${reviewAfter ?? '-'}${withRepeat ? '/${repeat == null ? 'none' : '${repeat.unit}${repeat.every}${repeat.weekdays == null ? '' : '-${repeat.weekdays!.join()}'}'}' : ''}${withFirmness ? '/${firmness ?? 'none'}' : ''}',
      save: (service, operation, item) => service.saveItemSchedule(
        operation,
        projectId,
        item,
        due,
        reviewAfter,
        withRepeat: withRepeat,
        repeat: repeat,
        withFirmness: withFirmness,
        firmness: firmness,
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
    return _requestItemMark(
      _markEffort,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.effort == effort) throw StateError('手間の目安は変わっていません。');
      },
      key: (parsed, found) => '${found.effort ?? '-'}/${effort ?? 'none'}',
      save: (service, operation, item) =>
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
      throw StateError(
        '手順は$itemStepsMin〜$itemStepsMax個、それぞれ1行・$actionTextChars文字以内で入力してください。',
      );
    }
    return _requestItemMark(
      _markSteps,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.section != 'next') {
          throw StateError('手順は「次の一手」の項目だけに付けられます。');
        }
        if (found.steps != seen) {
          throw StateError('この項目の手順は、別の端末などで変わっています。今の手順を確かめてから操作してください。');
        }
        if (found.steps == steps) {
          throw StateError(steps == null ? '外す手順はありません。' : '手順は変わっていません。');
        }
      },
      // 変更前後を含め、同じ内容の再試行だけを同じ操作にする。
      key: (parsed, found) =>
          digest(jsonEncode([found.steps?.toJson(), steps?.toJson()])),
      save: (service, operation, item) =>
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
    late List<ItemAfterRef>? refs;
    return _requestItemMark(
      _markBlocks,
      projectId,
      itemKey,
      before: (parsed) {
        if (projectId == unassignedScope) {
          throw StateError('先に済ませることは、プロジェクトの項目に付けられます。');
        }
      },
      check: (parsed, found) {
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
              '先に済ませる項目は、もう片付いているか外しています（反映待ちを含む）。残っている項目を選んでください。',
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
        refs = after == null ? null : next;
      },
      key: (parsed, found) => digest(
        jsonEncode([
          found.after?.id,
          after == null ? null : [for (final a in after) '${a.scope}/${a.key}'],
        ]),
      ),
      save: (service, operation, item) =>
          service.saveItemBlocks(operation, projectId, item, refs),
    );
  }

  /// 場所・道具の札を、[contexts]の全体に置き換える依頼。nullなら外す。札は本人が選び、AIは付けない。
  /// [seen]は本人が見ていた札。全体を置き換えるので、読み直した今の札と違えば依頼しない（下の資料なども同じ）。
  Future<CaptureResult> requestItemContexts(
    String projectId,
    String itemKey,
    List<String>? contexts, {
    required List<String> seen,
  }) {
    if (contexts != null && !validContextTags(contexts)) {
      throw StateError('札を選び直してください（$contextTagsMax個まで）。');
    }
    return _requestItemMark(
      _markContexts,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (!listEquals(found.contexts, seen)) {
          throw StateError('この項目の札は、別の端末などで変わっています。今の札を確かめてから、もう一度選んでください。');
        }
        if (listEquals(found.contexts, contexts ?? const <String>[])) {
          throw StateError('札は変わっていません。');
        }
      },
      key: (parsed, found) => digest(jsonEncode([found.contexts, contexts])),
      save: (service, operation, item) =>
          service.saveItemContexts(operation, projectId, item, contexts),
    );
  }

  /// 取りかかるときに見る資料を、[references]の全体に置き換える依頼。nullなら外す。資料は本人が選び、AIは付けない。
  /// [seen]は本人が見ていた資料。
  Future<CaptureResult> requestItemReferences(
    String projectId,
    String itemKey,
    List<ItemReference>? references, {
    required List<ItemReference> seen,
  }) {
    late ({int max, int titleMaxChars, int urlMaxChars}) limits;
    return _requestItemMark(
      _markReferences,
      projectId,
      itemKey,
      before: (parsed) {
        limits = parsed.intakeFeatures.itemReferenceLimits!;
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
      },
      check: (parsed, found) {
        if (!listEquals(found.references, seen)) {
          throw StateError('この項目に添えた資料は、別の端末などで変わっています。今の資料を確かめてから操作してください。');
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
      },
      key: (parsed, found) => digest(
        jsonEncode([
          found.references.map((r) => r.toJson()).toList(),
          references?.map((r) => r.toJson()).toList(),
        ]),
      ),
      save: (service, operation, item) => service.saveItemReferences(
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
  Future<CaptureResult> requestContextVocabulary(
    List<String> items, {
    required List<String> seen,
  }) {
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
        if (!listEquals(parsed.contextVocabulary, seen)) {
          throw StateError('札の一覧は、別の端末などで変わっています。今の一覧を確かめてから操作してください。');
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
  /// 移した日と見直した日は端末の今日（本体と同じ1日の区切りで数える）にする。AIは移さず、本人の操作だけを送る。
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
    return _requestItemMark(
      _markSomeday,
      projectId,
      itemKey,
      // 移すのは「いつかやる」でない項目だけ、見直す・戻すのは「いつかやる」の項目だけ。
      current: (found) =>
          !found.resolved &&
          (action == 'move' ? !found.someday : found.someday),
      check: (parsed, found) {
        if (action == 'move' && found.waiting) {
          throw StateError('返事待ちの項目は「いつかやる」へ移せません。先に返事待ちの印を外してください。');
        }
        if (action == 'move' && found.promised) {
          throw StateError(
            '頼まれたことは「いつかやる」へ移せません。返せないなら相手に伝えて、先に「頼まれたこと」の印を外してください。',
          );
        }
        if (action == 'move' && found.delegated) {
          throw StateError('AIに任せた項目は「いつかやる」へ移せません。先に「AIに任せる」の印を外してください。');
        }
        if (action == 'keep' && found.somedayReviewed == today) {
          throw StateError('今日すでに見直しています。');
        }
      },
      // 完了・解決の報告が先に反映されると、本体は依頼を断る。連絡待ちの依頼とも重ねない。
      waitFor: (parsed) =>
          parsed.itemRequestIdFor(itemKey) != null ||
              parsed.waitRequestIdFor(itemKey) != null
          ? _otherPendingMessage
          : null,
      key: (parsed, found) => '${found.somedayId ?? '-'}/$action/$today',
      save: (service, operation, item) =>
          service.saveItemSomeday(operation, projectId, item, switch (action) {
            'move' => (since: today, reviewed: today),
            'keep' => (since: item.somedaySince!, reviewed: today),
            _ => null,
          }),
    );
  }

  /// アイデアを「いつかやる」に置く（add）・見直した（keep）・始めた（start）・やめた（drop）・しまったものを戻す（reopen）、
  /// 休止中のプロジェクトを見直した（[target]がprojectでkeep）ことを依頼する。判断した日は端末の今日。
  /// 始めた・やめたアイデアは「しまったアイデア」になり、アイデアの一覧から外れる。対応する本体では、
  /// 「いつかやる」に置いていないアイデアもそのまましまえる。
  /// [resume]は休止中のプロジェクトの次に再開を考える日（`on`がnullなら外す）。省くと、先の日付はそのまま残り、日が来ていれば外れる。
  Future<CaptureResult> requestSomedayReview(
    String target,
    String targetId,
    String action, {
    ({String? on})? resume,
    DateTime? now,
  }) {
    if (!const ['idea', 'project'].contains(target) ||
        !somedayReviewActions.contains(action) ||
        (target == 'project' && action != 'keep') ||
        (resume != null && target != 'project')) {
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
          if (parsed.projectStatusRequestIdFor(targetId) != null) {
            throw StateError('このプロジェクトの状態変更は依頼済みです。「反映待ち」で確かめてください。');
          }
          if (resume != null) {
            HubController._checkResume(parsed, resume.on, today);
          }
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
        // 今日見直した後でも、再開を考える日を決める・変える・外す依頼は送れる。日が来た後の「そのまま」も、日を外すので送れる。
        if (action == 'keep' &&
            entry?.reviewed == today &&
            (resume == null
                ? !(entry?.resumeDue(today) ?? false)
                : resume.on == entry?.resumeOn)) {
          throw StateError('今日すでに見直しています。');
        }
        if (parsed.somedayReviewRequestIdFor(target, targetId) != null) {
          throw StateError('この「いつかやる」は依頼済みです。「反映待ち」で確かめてください。');
        }
        return 'someday-review/$target/$targetId/$action/$today/${entry?.reviewed ?? '-'}${closed ? '/closed:${parsed.closedIdeas[targetId]!.on}' : ''}${resume != null ? '/resume:${entry?.resumeOn ?? '-'}' : ''}';
      },
      (service, parsed, operation) => service.saveSomedayReview(
        operation,
        target,
        targetId,
        action,
        today,
        resume: resume,
      ),
    );
  }

  /// 連絡待ちの印を依頼する。[since]（頼んだ日）がnullなら印を外す。[who]（相手）は任意。
  /// 相手の名前はVaultに残る（同期先とバックアップにも入る）。ホーム画面のウィジェットと通知には出さない。
  /// [seen]は本人が見ていた印（付いていなければnull）。
  Future<CaptureResult> requestItemWait(
    String projectId,
    String itemKey, {
    String? who,
    String? since,
    required WaitMark? seen,
  }) {
    if ((since != null && !validScheduleDate(since)) ||
        (who != null && (since == null || !validWaitWho(who)))) {
      throw StateError('相手と頼んだ日を確認してください。');
    }
    return _requestItemMark(
      _markWait,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.waitMark != seen) {
          throw StateError(
            'この項目の返事待ちは、別の端末などで変わっています。今の相手と頼んだ日を確かめてから操作してください。',
          );
        }
        if (since == null
            ? !found.waiting
            : found.waitingSince == since && found.waitingWho == who) {
          throw StateError('返事待ちは変わっていません。');
        }
        if (since != null && found.someday) {
          throw StateError('「いつかやる」の項目には返事待ちの印を付けられません。先に元の欄へ戻してください。');
        }
      },
      waitFor: (parsed) => parsed.somedayRequestIdFor(itemKey) != null
          ? 'この項目の「いつかやる」の依頼が反映されるまで待ってから依頼してください。'
          : HubControllerItemMarkRequests._resolutionPending(parsed, itemKey),
      key: (parsed, found) =>
          '${found.waitingId ?? '-'}/${since ?? 'none'}/${who ?? '-'}',
      save: (service, operation, item) => service.saveItemWait(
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
    return _requestItemMark(
      _markAgenda,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.agendaPerson == person) {
          throw StateError('話す相手は変わっていません。');
        }
        if (person != null && !parsed.people.containsKey(person)) {
          throw StateError('話す相手が登録されていません。人の一覧を確認してください。');
        }
      },
      key: (parsed, found) => '${found.agendaId ?? '-'}/${person ?? 'none'}',
      save: (service, operation, item) =>
          service.saveItemAgenda(operation, projectId, item, person),
    );
  }

  /// 「頼まれたこと」の印を依頼する。[since]（頼まれた日）がnullなら印を外す。相手は登録した人の[person]か、
  /// 登録していない人の名前[who]のどちらか1つ。返すと言った日は期日（[requestItemSchedule]）で付ける。
  /// 相手は人の画面とこの端末にだけ示し、NOW.md（別AIへ渡すcontext）には載らない。[seen]は本人が見ていた印（付いていなければnull）。
  Future<CaptureResult> requestItemPromise(
    String projectId,
    String itemKey, {
    String? since,
    String? person,
    String? who,
    required PromiseMark? seen,
  }) {
    if (since == null
        ? person != null || who != null
        : !validScheduleDate(since) ||
              since.compareTo(hubToday()) > 0 ||
              (person == null) == (who == null) ||
              (person != null && !personIdPattern.hasMatch(person)) ||
              (who != null && !validWaitWho(who))) {
      throw StateError('頼んだ相手と頼まれた日を確認してください（頼まれた日は今日まで）。');
    }
    late int whoMax;
    return _requestItemMark(
      _markPromise,
      projectId,
      itemKey,
      before: (parsed) {
        whoMax = parsed.intakeFeatures.promiseLimits!.whoMaxChars;
        if (who != null && who.length > whoMax) {
          throw StateError('頼んだ相手の名前は$whoMax文字以内にしてください。');
        }
      },
      check: (parsed, found) {
        if (found.promiseMark != seen) {
          throw StateError(
            'この項目の「頼まれたこと」は、別の端末などで変わっています。今の頼んだ人と日を確かめてから操作してください。',
          );
        }
        if (since == null
            ? !found.promised
            : found.promised &&
                  found.promiseSince == since &&
                  found.promisePerson == person &&
                  found.promiseWho == who) {
          throw StateError(
            since == null ? 'この項目は「頼まれたこと」ではありません。' : '頼まれたことは変わっていません。',
          );
        }
        if (since != null && !found.promised && found.someday) {
          throw StateError('「いつかやる」の項目には「頼まれたこと」の印を付けられません。先に元の欄へ戻してください。');
        }
        if (person != null &&
            person != found.promisePerson &&
            !parsed.people.containsKey(person)) {
          throw StateError('頼んだ相手が登録されていません。人の一覧を確認するか、名前で指定してください。');
        }
      },
      waitFor: (parsed) => parsed.somedayRequestIdFor(itemKey) != null
          ? 'この項目の「いつかやる」の依頼が反映されるまで待ってから依頼してください。'
          : HubControllerItemMarkRequests._resolutionPending(parsed, itemKey),
      key: (parsed, found) =>
          '${found.promiseId ?? '-'}/${since ?? 'none'}/${person ?? '-'}/${who == null ? '-' : digest(who).substring(0, 16)}',
      save: (service, operation, item) => service.saveItemPromise(
        operation,
        projectId,
        item,
        since == null ? null : (since: since, person: person, who: who),
        whoMaxChars: whoMax,
      ),
    );
  }

  /// 「AIに任せる」の印を依頼する。[since]（任せた日）がnullなら印を外す（自分でやる）。[to]（相手のAI）と[note]（頼むときのひとこと）は任意。
  /// 印を付けても作業は自動では始まらない。ひとことはNOW.mdと整理用のモデルへ渡す資料に載らず、MCPのcontexthub_delegatedで任されたAIに渡る。
  /// [seen]は本人が見ていた印（付いていなければnull）。
  Future<CaptureResult> requestItemDelegation(
    String projectId,
    String itemKey, {
    String? since,
    String? to,
    String? note,
    required DelegationMark? seen,
  }) {
    if (since == null
        ? to != null || note != null
        : !validScheduleDate(since) || since.compareTo(hubToday()) > 0) {
      throw StateError('任せた日を確認してください（今日まで）。');
    }
    late ({int toMaxChars, int noteMaxChars, int staleDays}) limits;
    return _requestItemMark(
      _markDelegation,
      projectId,
      itemKey,
      before: (parsed) {
        limits = parsed.intakeFeatures.delegationLimits!;
        if ((to != null && !validDelegationText(to, limits.toMaxChars)) ||
            (note != null && !validDelegationText(note, limits.noteMaxChars))) {
          throw StateError(
            '相手は${limits.toMaxChars}文字、ひとことは${limits.noteMaxChars}文字までの1行で入力してください。',
          );
        }
      },
      check: (parsed, found) {
        if (found.delegationMark != seen) {
          throw StateError('この項目のAIへの任せ方は、別の端末などで変わっています。今の内容を確かめてから操作してください。');
        }
        if (since == null
            ? !found.delegated
            : found.delegated &&
                  found.delegationSince == since &&
                  found.delegationTo == to &&
                  found.delegationNote == note) {
          throw StateError(
            since == null ? 'この項目はAIに任せていません。' : 'AIへの任せ方は変わっていません。',
          );
        }
        if (since != null && !found.delegated && found.someday) {
          throw StateError('「いつかやる」の項目はAIに任せられません。先に元の欄へ戻してください。');
        }
      },
      waitFor: (parsed) => parsed.somedayRequestIdFor(itemKey) != null
          ? 'この項目の「いつかやる」の依頼が反映されるまで待ってから依頼してください。'
          : HubControllerItemMarkRequests._resolutionPending(parsed, itemKey),
      // ひとことは長いので要約する。
      key: (parsed, found) =>
          '${found.delegationId ?? '-'}/${since ?? 'none'}/${digest(jsonEncode([to, note])).substring(0, 16)}',
      save: (service, operation, item) => service.saveItemDelegation(
        operation,
        projectId,
        item,
        since == null ? null : (since: since, to: to, note: note),
        toMaxChars: limits.toMaxChars,
        noteMaxChars: limits.noteMaxChars,
      ),
    );
  }

  /// 任されたAIからの質問に答える（[answer]がnullなら質問を取り下げる）。[askId]は画面に出していた質問のID。
  /// 答えは任されたAIが次に一覧（MCPのcontexthub_delegated）を読んだときに受け取る。NOW.mdと整理用のモデルには載らない。
  /// [seen]は本人が見ていた答え（まだ答えていなければnull）。
  Future<CaptureResult> requestItemAnswer(
    String projectId,
    String itemKey,
    String askId,
    String? answer, {
    required String? seen,
  }) {
    late ({int answerMaxChars, int answerMaxLines}) limits;
    String? text;
    return _requestItemMark(
      _markAnswer,
      projectId,
      itemKey,
      before: (parsed) {
        limits = parsed.intakeFeatures.questionLimits!;
        if (answer == null) return;
        text = parseQuestionAnswer(
          answer,
          maxChars: limits.answerMaxChars,
          maxLines: limits.answerMaxLines,
        );
        if (text == null) {
          throw StateError(
            '答えは${limits.answerMaxChars}文字・${limits.answerMaxLines}行までで入力してください。',
          );
        }
      },
      check: (parsed, found) {
        final question = found.question;
        if (question == null || question.askId != askId) {
          throw StateError('この質問は、別の質問に変わっています。今の質問を確かめてください。');
        }
        if (question.answer != seen) {
          throw StateError('この質問には、別の端末などで答えています。今の答えを確かめてから操作してください。');
        }
        if (answer == null && !question.open) {
          throw StateError('取り消せるのは、答えていない質問だけです。');
        }
        if (answer != null && question.answer == text) {
          throw StateError('答えは変わっていません。');
        }
      },
      key: (parsed, found) =>
          '$askId/${text == null ? 'dismiss' : digest(text!).substring(0, 16)}',
      save: (service, operation, item) => service.saveItemAnswer(
        operation,
        projectId,
        item,
        text,
        maxChars: limits.answerMaxChars,
        maxLines: limits.answerMaxLines,
      ),
    );
  }

  /// 未解決に選択肢を並べる（[options]は変更後の並びの全体）よう依頼する。nullなら選択肢を外す。
  /// 選択肢はNOW.mdと整理用のモデルへ渡す資料に載らない（NOWには件数だけ）。決めるときは[requestItemResolution]の`chosen`で送る。
  /// [seen]は本人が見ていた並び。
  Future<CaptureResult> requestItemOptions(
    String projectId,
    String itemKey,
    List<ItemOption>? options, {
    required List<ItemOption> seen,
  }) {
    if (projectId == unassignedScope) {
      throw StateError('プロジェクト未定の行には選択肢を並べられません。');
    }
    late ({
      int min,
      int max,
      int labelMaxChars,
      int noteMaxChars,
      int reasonMaxChars,
      int undecidedDays,
    })
    limits;
    return _requestItemMark(
      _markOptions,
      projectId,
      itemKey,
      before: (parsed) {
        limits = parsed.intakeFeatures.optionsLimits!;
        if (options != null &&
            !validOptionList(
              options,
              min: limits.min,
              max: limits.max,
              labelMax: limits.labelMaxChars,
              noteMax: limits.noteMaxChars,
            )) {
          throw StateError(
            '選択肢は${limits.min}〜${limits.max}個、名前は${limits.labelMaxChars}文字、良い点・気になる点は${limits.noteMaxChars}文字までの1行で、同じ名前を重ねずに入力してください。',
          );
        }
      },
      check: (parsed, found) {
        if (found.section != 'open') {
          throw StateError('選択肢を並べられるのは「まだ決めていないこと」の項目だけです。');
        }
        if (!listEquals(found.options, seen)) {
          throw StateError('この項目の選択肢は、別の端末などで変わっています。今の選択肢を確かめてから操作してください。');
        }
        if (options == null
            ? !found.choosing
            : listEquals(found.options, options)) {
          throw StateError(
            options == null ? 'この項目には選択肢が並んでいません。' : '選択肢は変わっていません。',
          );
        }
      },
      key: (parsed, found) => options == null
          ? 'none'
          : digest(jsonEncode([for (final o in options) o.toJson()])).substring(0, 16),
      save: (service, operation, item) => service.saveItemOptions(
        operation,
        projectId,
        item,
        options,
        min: limits.min,
        max: limits.max,
        labelMaxChars: limits.labelMaxChars,
        noteMaxChars: limits.noteMaxChars,
      ),
    );
  }

  /// 次の一手の「取りかかり中」の印を依頼する。[progress]は変更後の全体（始めた日とひとこと）で、nullなら印を外す。
  /// [expected]は本人が画面で見た印（なければnull）。読み直した項目の印と違えば送らず、本体にも添えて、
  /// 別の端末で書き直したひとことを古い表示から上書きしない。
  Future<CaptureResult> requestItemProgress(
    String projectId,
    String itemKey, {
    required ProgressMark? progress,
    required ProgressMark? expected,
  }) {
    if (progress == expected) throw StateError('取りかかり中は変わっていません。');
    late int noteMax;
    // 今は手を動かせない項目には新しく付けない（付いている印のひとことの書き直しと、外すのは送れる）。本体と同じ。
    final adding = progress != null && expected == null;
    return _requestItemMark(
      _markProgress,
      projectId,
      itemKey,
      before: (parsed) {
        noteMax = parsed.intakeFeatures.progressLimits!.noteMaxChars;
        if (progress != null &&
            (!validScheduleDate(progress.since) ||
                progress.since.compareTo(hubToday()) > 0 ||
                (progress.note != null &&
                    !validProgressNote(progress.note, noteMax)))) {
          throw StateError('始めた日とひとことを確認してください（ひとことは1行・$noteMax文字まで）。');
        }
      },
      current: (found) => !found.resolved && found.section == 'next',
      check: (parsed, found) {
        if (found.progressMark != expected) {
          throw StateError('取りかかり中の印が別の端末で変わっています。表示を確認してから操作してください。');
        }
        if (!adding) return;
        if (found.waiting) {
          throw StateError('返事待ちの項目は取りかかり中にできません。返事が来たら返事待ちを外してください。');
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
      },
      // 完了・解決の報告や「いつかやる」の依頼が先に反映されると、本体は取りかかり中の依頼を断る。
      // 新しく付けるときは、連絡待ち・先に済ませることの依頼の反映も待つ。
      waitFor: (parsed) {
        if (parsed.itemRequestIdFor(itemKey) != null ||
            parsed.somedayRequestIdFor(itemKey) != null) {
          return _otherPendingMessage;
        }
        if (adding &&
            (parsed.waitRequestIdFor(itemKey) != null ||
                parsed.blocksRequestIdFor(itemKey) != null)) {
          return 'この項目への返事待ち・先に済ませることの依頼が反映されるまで待ってから依頼してください。';
        }
        return null;
      },
      // ひとことは長いので要約する。
      key: (parsed, found) =>
          '${found.progressId ?? '-'}/${progress == null ? 'none' : '${progress.since}/${progress.note == null ? '-' : digest(progress.note!).substring(0, 16)}'}',
      save: (service, operation, item) => service.saveItemProgress(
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
  /// [seenDue]は本人が見ていた回の期日。読み直した今の回と違えば依頼しない（ほかの端末で片付けた後に、次の回まで片付けない）。
  Future<CaptureResult> requestItemOccurrence(
    String projectId,
    String itemKey,
    String action, {
    required String? seenDue,
  }) {
    if (!occurrenceActions.contains(action)) {
      throw StateError('項目と操作を確認してください。');
    }
    return _requestItemMark(
      _markOccurrence,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.due != seenDue) {
          throw StateError(
            'この繰り返しの期日が変わっていました（ほかの端末で片付けたときなど）。新しい期日を確かめてから、もう一度押してください。',
          );
        }
      },
      current: (found) => found.repeating,
      // 確認した回（期日）と日付の記録を含め、同じ回への同じ操作の再試行だけを同じ操作として扱う。
      key: (parsed, found) => '${found.due}/$action/${found.scheduleId ?? '-'}',
      save: (service, operation, item) =>
          service.saveItemOccurrence(operation, projectId, item, action),
    );
  }

  /// 続いていない定例を「そのまま」にする依頼を保存する（間隔も繰り返しも変えない）。
  Future<CaptureResult> requestItemRoundKeep(String projectId, String itemKey) {
    return _requestItemMark(
      _markRoundKeep,
      projectId,
      itemKey,
      current: (found) => found.repeating,
      waitFor: (parsed) => parsed.scheduleRequestIdFor(itemKey) != null
          ? _scheduleRequestedMessage
          : HubControllerItemMarkRequests._resolutionPending(parsed, itemKey),
      // 同じ回の並びのまま押し直したときだけ、同じ操作として扱う（新しい回の後に選び直したら別の依頼）。
      key: (parsed, found) => found.scheduleId ?? '-',
      save: (service, operation, item) =>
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
    return _requestItemMark(
      _markMilestone,
      projectId,
      itemKey,
      check: (parsed, found) {
        if (found.milestoneId == milestone) {
          throw StateError(
            milestone == null ? 'この項目は節目に入っていません。' : '既にこの節目に入っています。',
          );
        }
        if (milestone != null) {
          final target = parsed
              .milestonesOf(projectId)
              ?.milestones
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
      },
      key: (parsed, found) =>
          '${found.milestoneMarkId ?? '-'}/${milestone ?? 'none'}',
      save: (service, operation, item) =>
          service.saveItemMilestone(operation, projectId, item, milestone),
    );
  }
}
