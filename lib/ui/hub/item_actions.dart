import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/calendar.dart';
import '../../core/due_load.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/rebase.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../dialogs/blocks_dialog.dart';
import '../dialogs/contexts_dialog.dart';
import '../dialogs/effort_dialog.dart';
import '../dialogs/exclude_dialog.dart';
import '../dialogs/item_references_dialog.dart';
import '../dialogs/project_create_dialog.dart';
import '../dialogs/schedule_dialog.dart';
import '../dialogs/settle_dialog.dart';
import '../dialogs/steps_dialog.dart';
import '../dialogs/wait_dialog.dart';
import '../notice.dart';
import '../open_outside.dart';
import '../send_written.dart';
import '../undo.dart';
import '../parts.dart';
import 'action_add.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_row.dart' show nextDate;
import 'session.dart' show AnswerSent;

/// 次の一手・まだ決めていないことの項目への操作（完了・外す・期日・手間・札・手順・返事待ち・先に済ませること・
/// 足すと移す）。
extension HubItemActions on HubViewState {
  /// 項目を片付ける報告をする。プロジェクトの「まだ決めていないこと」を決まったことにするときは、本体が対応していれば、決めたこと・
  /// 理由・答え合わせの日を聞く（送れたら、「今回の答え」に残すものを返す）。
  Future<Object?> reportItem(HubProject project, NowItemRef item) async {
    final features = repo.intakeFeatures;
    if (item.section == 'open' &&
        !item.repeating &&
        project.id != unassignedScope &&
        (features.decided || features.decisionChecks)) {
      return settleItem(project, item);
    }
    final label = item.repeating
        ? '繰り返しをやめる'
        : item.section == 'next'
        ? '完了にする'
        : '決まったことにする';
    // 次の一手の完了は1回で送り、間違えたら案内の「取り消す」で戻す（設定で、先に確かめるようにもできる）。繰り返しをやめる・問いを
    // 決まったことにする操作は、いつも確かめる。
    if ((item.section != 'next' || item.repeating || c.confirmComplete) &&
        !await confirmAction(
          label,
          '${item.shown}\n\nこの項目を、片付けたことへ移すよう依頼します。元のメモは変わりません。',
          label,
        )) {
      return null;
    }
    if (!mounted) return null;
    try {
      final result = await c.requestItemResolution(
        project.id,
        item.key,
        'resolve',
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          settledNotice(item, 'resolve'),
          reported: item.shown,
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
    return null;
  }

  /// 片付けた・外した項目を、元の欄へ戻す。メモの読み直しなど、一緒に戻ることがあるときだけ、先に確かめる。
  Future<void> reopenItem(String scope, NowItemRef item) => sendReversals(
    context,
    c,
    [ReopenItem(scope, item)],
    item.shown,
    vault: c.location?.identity,
  );

  /// プロジェクトの問いを、決まったことにする（[chosen]は、並べた選択肢から選んだもの）。送れたら、「今回の答え」に残すものを返す。
  Future<AnswerSent?> settleItem(
    HubProject project,
    NowItemRef item, {
    ItemOption? chosen,
  }) => settleQuestion(
    context,
    c,
    project,
    item,
    chosen: chosen,
    draft: widget.session.settling(
      c.location?.identity,
      project.id,
      item.key,
      chosen?.label,
    ),
  );

  /// 手間の目安を選んで依頼する。目安は本人が選び、AIは推測しない。[projectId]は項目の置き場（プロジェクト未定もある）。
  Future<void> effortItem(String projectId, NowItemRef item) async {
    final choice = await showDialog<({String? effort})>(
      context: context,
      builder: (_) => EffortDialog(item: item),
    );
    if (choice == null || !mounted) return;
    try {
      final result = await c.requestItemEffort(
        projectId,
        item.key,
        choice.effort,
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '手間の目安を依頼しました。Mac miniで処理されると現状と一覧に反映されます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 場所・道具の札を選んで依頼する。札は本人が選び、AIは付けない。語彙の一覧もここから変えられる。
  /// [projectId]は項目の置き場（プロジェクト未定もある）。
  Future<void> contextsItem(String projectId, NowItemRef item) async {
    final choice = await showDialog<({List<String>? contexts})>(
      context: context,
      builder: (_) => ContextsDialog(
        item: item,
        vocabulary: () => repo.contextVocabulary,
        editVocabulary: editContextVocabulary,
      ),
    );
    if (choice == null || !mounted) return;
    try {
      final result = await c.requestItemContexts(
        projectId,
        item.key,
        choice.contexts,
        seen: item.contexts,
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '場所・道具の札を依頼しました。Mac miniで処理されると現状と一覧に反映されます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 取りかかるときに見る資料を、選んで添える・外す。資料は本人が選び、AIは付けない。
  /// [projectId]は項目の置き場（プロジェクト未定もある）。選べるのはその置き場の資料と、URL。
  Future<void> referencesItem(String projectId, NowItemRef item) async {
    final limits = repo.intakeFeatures.itemReferenceLimits;
    final shelf = projectId == unassignedScope
        ? repo.unassignedReferences
        : repo.referencesFor(projectId);
    NowItemRef now() => currentItem(projectId, item.key) ?? item;
    await sendWritten<ReferencesEdit>(
      context,
      c,
      name: 'references/$projectId/${item.key}',
      form: (written) => ItemReferencesDialog(
        item: now(),
        initial: written == null
            ? null
            : rebaseReferences(
                written.seen.references,
                written.next,
                now().references,
              ),
        shelf: [for (final e in shelf) (inputId: e.inputId, label: e.label)],
        labelOf: itemReferenceInputLabel,
        max: limits?.max ?? itemReferencesMax,
        titleMax: limits?.titleMaxChars ?? referenceTitleChars,
        urlMax: limits?.urlMaxChars ?? itemReferenceUrlChars,
        secretIn: repo.secretInReferenceTitle,
      ),
      hasWords: (edit) => newItemReferenceUrls(edit.seen, edit.next),
      send: (edit) => c.requestItemReferences(
        projectId,
        item.key,
        edit.next.isEmpty ? null : edit.next,
        seen: edit.seen.references,
      ),
      saved: (_) => '見る資料の変更を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  /// 名前のない記録の資料に示す文。資料の一覧の文、なければ記録の題名、Vaultに見つからなければその旨。
  String itemReferenceInputLabel(String inputId) =>
      repo.referenceEntryOf(inputId)?.label ??
      repo.itemOriginOf(inputId)?.title ??
      '見つからない記録（$inputId）';

  /// 添えた資料を開く。記録は記録の画面で、URLは本人の操作で外部のブラウザーで開く（中身は取得しない）。
  Future<void> openItemReference(ItemReference r) async {
    if (r.inputId case final id?) {
      final record = repo.itemOriginOf(id);
      if (record == null) {
        notice(context, 'この記録はVaultに見つかりません。同期を確かめてください。');
        return;
      }
      open(record.id);
      return;
    }
    await openWebPage(context, c, r.url!);
  }

  /// 場所・道具の札の一覧（語彙）を編集して、Vaultの好みとして依頼する。依頼したらtrue。
  Future<bool> editContextVocabulary() async =>
      await sendWritten<LinesEdit>(
        context,
        c,
        name: 'vocabulary/contexts',
        form: (written) => ContextVocabularyDialog(
          current: repo.contextVocabulary,
          pending: repo.contextVocabularyPending,
          initial: written == null
              ? null
              : rebaseLines(written.seen, written.next, repo.contextVocabulary),
        ),
        hasWords: newWords,
        send: (edit) => c.requestContextVocabulary(edit.next, seen: edit.seen),
        saved: (_) => '札の一覧を依頼しました。Mac miniで処理されると、ほかの端末にも同じ一覧が出ます。',
      ) !=
      null;

  /// 次の一手を手順に分ける・直す・外す依頼。手順は本人が書き、AIは作らない。
  Future<void> stepsItem(String projectId, NowItemRef item) async {
    NowItemRef now() => currentItem(projectId, item.key) ?? item;
    List<String> lines(ItemSteps? steps) => steps?.items ?? const [];
    await sendWritten<StepsEdit>(
      context,
      c,
      name: 'steps/$projectId/${item.key}',
      form: (written) => StepsDialog(
        item: now(),
        initial: written == null
            ? null
            : rebaseLines(
                lines(written.seen.steps),
                lines(written.next),
                lines(now().steps),
              ),
      ),
      hasWords: (edit) =>
          newWords((seen: lines(edit.seen.steps), next: lines(edit.next))),
      since: (edit) => rewrittenElsewhere(
        '今の手順',
        lines(edit.seen.steps).join(' / '),
        null,
        now().steps?.items.join(' / '),
      ),
      send: (edit) => c.requestItemSteps(
        projectId,
        item.key,
        edit.next,
        seen: edit.seen.steps,
      ),
      saved: (edit) =>
          _stepsSent(edit.next == null ? '手順を外す依頼をしました' : '手順を依頼しました'),
    );
  }

  String _stepsSent(String done) => '$done。Mac miniで処理されると現状と一覧に反映されます。';

  /// 今の手順を終えた（[delta]が1）・1つ戻す（-1）依頼。手順の全体を送る。
  Future<void> moveStep(String projectId, NowItemRef item, int delta) async {
    final steps = item.steps;
    if (steps == null) return;
    final done = steps.done + delta;
    if (done < 0 || done > steps.items.length) return;
    await sendSteps(
      projectId,
      item,
      ItemSteps(steps.items, done),
      delta > 0 ? '手順を進める依頼をしました' : '手順を1つ戻す依頼をしました',
    );
  }

  Future<void> sendSteps(
    String projectId,
    NowItemRef item,
    ItemSteps? steps,
    String done,
  ) async {
    try {
      final result = await c.requestItemSteps(
        projectId,
        item.key,
        steps,
        seen: item.steps,
      );
      told.show((at) => requestNotice(at, c, result, _stepsSent(done)));
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 連絡待ちの印（相手・頼んだ日）を依頼する。見直す日を変えたときは、続けて日付も依頼する（見直す日は期日と同じ記録）。
  /// [projectId]は項目の置き場（プロジェクト未定もある）。
  Future<void> waitItem(String projectId, NowItemRef item) async {
    NowItemRef now() => currentItem(projectId, item.key) ?? item;
    final vault = c.location?.identity;
    CaptureResult? wait, schedule;
    // 返事待ちを保存した後に、見直す日を送れなかった訳。
    String? unsent;
    await sendWritten<WaitEdit>(
      context,
      c,
      name: 'wait/$projectId/${item.key}',
      form: (written) => WaitDialog(
        item: now(),
        initial: written == null ? null : rebaseWait(written, now()),
        suggestions: waitingWhoSuggestions(),
      ),
      hasWords: (edit) =>
          edit.next.wait.who != null &&
          edit.next.wait.who != edit.seen.waitMark?.who,
      since: (edit) => rewrittenElsewhere(
        '今の相手',
        edit.seen.waitMark?.who,
        edit.next.wait.who,
        now().waitMark?.who,
      ),
      send: (edit) async {
        final (:seen, :next) = edit;
        if (next.wait != seen.waitMark) {
          wait = await c.requestItemWait(
            projectId,
            item.key,
            who: next.wait.who,
            since: next.wait.since,
            seen: seen.waitMark,
          );
        }
        // 1件目を保存している間に画面を移っても、続けて送る。
        if (next.reviewAfter != seen.reviewAfter && (wait?.saved ?? true)) {
          try {
            if (c.location?.identity != vault) {
              throw StateError('Vaultが切り替わりました。');
            }
            if (repo.scheduleRequestIdFor(item.key) != null) {
              throw StateError(
                '日付の依頼が反映待ちのため、見直す日は送りませんでした。反映後に「期日を変える」から付けてください。',
              );
            }
            // 見直す日は今の日付の記録に重ねる（期日と繰り返しは保つ）。期日は、書いている間に別の端末で変わっていることがあるため、
            // 読み直した項目のものを使う。
            final due = now().due;
            schedule = await c.requestItemSchedule(
              projectId,
              item.key,
              due,
              next.reviewAfter,
              seen: (due: due, reviewAfter: seen.reviewAfter),
            );
          } catch (e) {
            if (wait == null) rethrow;
            unsent = HubController.message(e);
          }
        }
        // 後から保存した依頼を先に渡し、保存を確かめられなければその旨を示す。
        return (schedule ?? wait)!;
      },
      also: () => [if (schedule != null) ?wait],
      saved: (_) => unsent != null
          ? '返事待ちは依頼しましたが、見直す日は送れませんでした: $unsent'
          : wait != null
          ? '返事待ちを依頼しました。Mac miniで処理されると現状と一覧に反映されます。'
          : '見直す日を依頼しました。Mac miniで処理されると現状と一覧に反映されます。',
    );
  }

  /// 一覧の行（本人が追加した行動・AIが読み取った行）から、新しいプロジェクトの作成を依頼する。
  /// 行は、作ったプロジェクトの最初の次の一手として引き継ぐ（付けていた期日などは本体が写し、元の行は元の一覧から外れる）。
  Future<void> newProjectFrom(NowItemRef item) async {
    // 今日の3つに選んでいたら、選んだままにする（引き継いだ先の行に当たる。[locatePick]）。
    await showProjectCreate(
      context,
      c,
      actionFrom: ActionSource(
        inputId: item.inputId,
        text: item.text,
        key: item.key,
      ),
    );
  }

  /// 本人が追加した行動を、別の置き場（進行中のプロジェクト・プロジェクト未定）へ移すよう依頼する。
  /// [fromScope]は今の置き場。移す先は本人が選び、付けていた日付・手間の目安などは移した先へ引き継ぐ。
  Future<void> moveAction(String fromScope, NowItemRef item) async {
    final unassigned = repo.intakeFeatures.unassignedActions;
    final targets = [
      for (final p in repo.actionableProjects)
        if (!p.merged &&
            p.id != fromScope &&
            repo.projectMergeRequestIdFor(p.id) == null)
          (id: p.id, title: p.title),
      // プロジェクト未定に未解決の欄はないので、問いは移せない。
      if (fromScope != unassignedScope && unassigned && item.section == 'next')
        (id: unassignedScope, title: 'プロジェクト未定'),
    ];
    if (targets.isEmpty) {
      notice(context, '移せる進行中のプロジェクトがありません。');
      return;
    }
    final to = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        key: const Key('move-action-dialog'),
        titlePadding: closableTitlePadding,
        title: closableTitle(
          Text(fromScope == unassignedScope ? 'プロジェクトへ移す' : 'ほかのプロジェクトへ移す'),
          () => Navigator.of(dialog).pop(),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              '${item.shown}\n\n移す先を選んでください。${item.section == 'open' ? '移した先でも「まだ決めていないこと」に載ります。期日・見直す日・並べた選択肢・返事待ち・「いつかやる」は、移した先に引き継ぎます。' : '期日・見直す日・繰り返し・手間の目安・返事待ち・「いつかやる」は、移した先に引き継ぎます。'}「今日の3つ」に選んでいれば、選んだままです。元に戻すときは、移した先でもう一度移します。',
              style: const TextStyle(fontSize: 13, height: 1.6),
            ),
          ),
          for (final t in targets)
            SimpleDialogOption(
              key: Key('move-action-to-${t.id}'),
              onPressed: () => Navigator.of(dialog).pop(t.id),
              child: Text(t.title),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: TextButton(
                key: const Key('move-action-cancel'),
                onPressed: () => Navigator.of(dialog).pop(),
                child: const Text('やめる'),
              ),
            ),
          ),
        ],
      ),
    );
    if (to == null || !mounted) return;
    try {
      final result = await c.requestMoveAction(fromScope, item.key, to);
      told.say(
        result.saved
            ? '移す依頼を保存しました。Mac miniで処理されると、移した先に反映されます。'
            : unsavedNotice,
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 項目に付けた先の項目の、今の状態（先に済ませる順）。付けていなければ空。
  List<PrerequisiteState> prerequisiteStates(NowItemRef item) => [
    for (final a in item.after?.items ?? const <ItemAfterRef>[])
      repo.prerequisiteState(a),
  ];

  /// 先の項目が残っている（先待ち）。片付いた項目には付かない。
  bool blockedNow(NowItemRef item) =>
      item.after != null &&
      !item.resolved &&
      !blockSettled(prerequisiteStates(item));

  /// 先に済ませることを選んで依頼する（1〜3件、プロジェクトをまたいでよい）。[projectId]はプロジェクトの項目の置き場。
  Future<void> blocksItem(String projectId, NowItemRef item) async {
    final choices = [
      for (final (scope, i) in HubController.prerequisiteChoices(
        repo,
        projectId,
        item,
      ))
        (scope: scope, title: scopeTitle(scope), item: i),
    ];
    final max = repo.intakeFeatures.blocksMax ?? itemBlocksMax;
    final choice =
        await showDialog<({List<({String scope, String key})>? after})>(
          context: context,
          builder: (_) => BlocksDialog(
            item: item,
            choices: choices,
            max: max < itemBlocksMax ? max : itemBlocksMax,
            // 先の項目は、いまの置き場（統合先・移した先）で選んだ状態にする。記録に残した置き場のままだと、
            // 統合・移動の後に「先に済ませる項目が見つかりません」になる。
            current: [
              for (final a in item.after?.items ?? const <ItemAfterRef>[])
                if (repo.findPrerequisite(a) case final found?
                    when !found.resolved)
                  if (choices.where((c) => c.item.key == found.key).firstOrNull
                      case final choice?)
                    (scope: choice.scope, key: found.key),
            ],
          ),
        );
    if (choice == null || !mounted) return;
    try {
      final result = await c.requestItemBlocks(
        projectId,
        item.key,
        choice.after,
        seen: item.after?.id,
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          choice.after == null
              ? '先に済ませることを外す依頼を保存しました。Mac miniで処理されると現状に反映されます。'
              : '先に済ませることを依頼しました。Mac miniで処理されると、先の項目が片付くまで「待っているもの」に並びます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 返事待ちを外す（返事が来た）。完了と同じく1回で送り、間違えたら案内の「取り消す」で戻す。
  Future<void> unwaitItem(String projectId, NowItemRef item) async {
    if (c.confirmComplete &&
        (!await confirmAction(
              '返事待ちを外す',
              '${item.shown}\n\n返事待ちの印を外し、項目を元の欄へ戻すよう依頼します。',
              '外す',
            ) ||
            !mounted)) {
      return;
    }
    try {
      final result = await c.requestItemWait(
        projectId,
        item.key,
        seen: item.waitMark,
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '「${clip(item.shown, 40)}」の返事待ちを外しました。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 連絡待ちの相手の候補。いま連絡待ちにしている項目の相手から作る（端末には保存しない）。
  List<String> waitingWhoSuggestions() {
    final names = <String>{};
    for (final p in repo.projects.values) {
      for (final i in p.nowItems) {
        if (i.waiting && i.waitingWho != null) names.add(i.waitingWho!);
      }
    }
    for (final i in repo.unassignedWaitingActions) {
      if (i.waitingWho != null) names.add(i.waitingWho!);
    }
    return (names.toList()..sort()).take(8).toList();
  }

  /// 繰り返しの項目を「もうやらない」とする前に、確かめる文。
  static const dropRepeating =
      'この繰り返しを終わらせて、一覧から外します。完了には数えません。今回の分だけを見送るときは「今回を見送る」を使ってください。';

  /// 項目を「もうやらない」「決めなくてよい」として外すよう依頼する。完了・解決には数えない。
  ///
  /// 自分で足した項目は、完了と同じく1回で送る（設定で、先に確かめるようにもできる。繰り返しの項目は、今回の分だけのつもりで
  /// 繰り返しごと終わらせないよう、いつも確かめる）。AIが読み取った項目は、読み違いなら読み直させられるよう、理由を選んでから送る。
  /// [reason]は、最初から選んでおく理由。
  Future<void> excludeItem(
    HubProject project,
    NowItemRef item, {
    String? reason,
  }) async {
    if (item.action) {
      final word = item.section == 'open' ? '決めなくてよい' : 'もうやらない';
      if ((c.confirmComplete || item.repeating) &&
          !await confirmAction(
            word,
            '${item.shown}\n\n${item.repeating ? dropRepeating : 'この項目を一覧から外すよう依頼します。完了には数えません。'}',
            word,
          )) {
        return;
      }
      if (mounted) {
        await _sendExclusion(project, item, (
          reason: 'outdated',
          note: null,
          line: null,
        ));
      }
      return;
    }
    // 前に書いた内容を戻すときも、いま押したボタンの理由を選んでおく（ひとことは残す）。
    var pressed = reason;
    await sendWritten<ExcludeInput>(
      context,
      c,
      name: 'exclude/${project.id}/${item.key}',
      form: (written) {
        final initial = written == null || pressed == null
            ? written
            : (reason: pressed!, note: written.note, line: written.line);
        pressed = null;
        return ExcludeDialog(
          item: item,
          owned: repo.itemOwnedByProject(project.id, item),
          initialReason: reason ?? 'outdated',
          initial: initial,
          // 本体が対応していて、プロジェクトにやらないことがあるときだけ「やらないと決めたこと」を選べる。
          // 手で書いた上限を超える行は送れない（本体が断る）ので選ばせない。
          // 定義の変更を依頼して反映待ちの間は、行が変わるかもしれないので選ばせない。
          notDoing:
              repo.intakeFeatures.outOfScopeExclusion &&
                  repo.projectDefinitionRequestIdFor(project.id) == null
              ? (repo.projects[project.id] ?? project).notDoing
                    .where(validNotDoingLine)
                    .toList()
              : const [],
        );
      },
      hasWords: (choice) => choice.note != null,
      send: (choice) => _requestExclusion(project, item, choice),
      saved: (choice) => settledNotice(item, 'exclude', reason: choice.reason),
      reported: item.shown,
    );
  }

  Future<CaptureResult> _requestExclusion(
    HubProject project,
    NowItemRef item,
    ExcludeInput choice,
  ) => c.requestItemResolution(
    project.id,
    item.key,
    'exclude',
    reason: choice.reason,
    note: choice.note,
    notDoingLine: choice.line,
  );

  Future<void> _sendExclusion(
    HubProject project,
    NowItemRef item,
    ExcludeInput choice,
  ) async {
    try {
      final result = await _requestExclusion(project, item, choice);
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          settledNotice(item, 'exclude', reason: choice.reason),
          reported: item.shown,
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 自分で決めたことを次の一手に足す（[showActionAdd]）。
  Future<bool> addAction({
    HubProject? project,
    ActionSource? from,
    bool question = false,
  }) => showActionAdd(
    context,
    c,
    project: project,
    from: from,
    question: question,
  );

  /// 期日・見直す日（と繰り返し）を依頼する。依頼を保存できたらtrue。[projectId]は項目の置き場（プロジェクト未定もある）。
  Future<bool> scheduleItem(String projectId, NowItemRef item) async {
    // 繰り返しに対応した本体にだけ、繰り返しを選ばせて送る（古い本体は知らない欄を断るため）。
    final repeatable = repo.intakeFeatures.repeat,
        firmable = repo.intakeFeatures.firmness;
    final value =
        await showDialog<
          ({
            String? due,
            String? reviewAfter,
            RepeatRule? repeat,
            String? firmness,
          })
        >(
          context: context,
          builder: (_) => ScheduleDialog(
            item: item,
            repeatSupported: repeatable,
            weekdaysSupported: repo.intakeFeatures.repeatWeekdays,
            firmnessSupported: firmable,
            load: dueLoadOf(repo, hubToday()),
            scope: projectId,
          ),
        );
    if (value == null || !mounted) return false;
    // 繰り返しを変えないときは送らない（本体は今の繰り返しを曜日ごと保つ）。
    final withRepeat = repeatable && value.repeat != item.repeat;
    // 必ず・目安も変えたときだけ送る（送らなければ本体は今のまま保つ。期日を外すと外れる）。
    final withFirmness =
        firmable &&
        value.due != null &&
        value.firmness != (item.due == null ? null : item.firmness);
    try {
      final result = await c.requestItemSchedule(
        projectId,
        item.key,
        value.due,
        value.reviewAfter,
        withRepeat: withRepeat,
        repeat: withRepeat ? value.repeat : null,
        withFirmness: withFirmness,
        firmness: withFirmness ? value.firmness : null,
        // 片方の日付だけを変えたときに、別の端末で変えたもう片方を、知らずに書き戻さないよう、止めて知らせる。
        seen: (due: item.due, reviewAfter: item.reviewAfter),
      );
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '日付を依頼しました。Mac miniで処理されると現状と一覧に反映されます。',
        ),
      );
      return result.saved;
    } catch (e) {
      tellFailure(e);
      return false;
    }
  }

  /// 定例の今の回を片付けられるか（行の丸・右の欄・今日の3つで共通）。日付の依頼が反映待ちの間は出さない。
  /// プロジェクト未定の行では、本人が追加した行動に、記録に対応した本体のときだけ。
  bool canCompleteRound(NowItemRef item, {bool unassigned = false}) =>
      item.repeating &&
      repo.intakeFeatures.occurrence &&
      repo.scheduleRequestIdFor(item.key) == null &&
      (!unassigned || (item.action && repo.intakeFeatures.unassignedRecords));

  /// 定例の今の回を完了にする・見送る。本体が次の回の期日を付け、項目は欄に残る。次の一手の完了と同じく1回で送る。
  Future<void> completeRound(
    String projectId,
    NowItemRef item,
    String action,
  ) async {
    if (c.confirmComplete) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => HubAlertDialog(
          title: Text(occurrenceActionLabels[action]!),
          onClose: () => Navigator.pop(dialog),
          content: SizedBox(
            width: 480,
            child: DialogScroll(
              child: Text(
                '${item.shown}\n\n期日 ${item.due}（${item.repeat!.label}）の回を${action == 'done' ? '完了にします' : '見送ります'}。'
                '項目は欄に残り、Mac miniで処理されると期日が次の回へ進みます。繰り返しをやめるときは、「ほか」の「繰り返しをやめる」を使ってください。',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('やめる'),
            ),
            FilledButton(
              key: Key('round-$action-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(occurrenceActionLabels[action]!),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      final result = await c.requestItemOccurrence(
        projectId,
        item.key,
        action,
        seenDue: item.due,
      );
      final today = hubToday(),
          next = nextOccurrenceDue(item.due!, item.repeat!, today);
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '「${clip(item.shown, 40)}」の今回を${action == 'done' ? '完了にしました' : '見送りました'}。次は${nextDate(next, today, weekday: true)}です。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 続いていない定例を「そのまま」にする（間隔も繰り返しも変えない）。週次レビューで見直す一覧に、次の回から数え直すまで出さない。
  Future<void> keepRound(String projectId, NowItemRef item) async {
    if (!await confirmAction(
          '繰り返しをそのままにする',
          '${item.shown}\n\n${item.rounds?.label ?? ''}\n\n間隔も繰り返しも変えずに続けます。これから後の回で、また続いていなければ見直す一覧に戻ります。'
              '間隔は、期日を変える画面で変えられます。やめるときは「繰り返しをやめる」を使ってください。',
          'そのままにする',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestItemRoundKeep(projectId, item.key);
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '繰り返しの「そのまま」を依頼しました。Mac miniで処理されると、見直す一覧から外れます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 「片付いたかも」がまだのときに、そのメモ（[hints]）からの候補を見送る。項目はそのまま残る。
  Future<void> dismissHints(
    HubProject project,
    NowItemRef item,
    List<NowItemHint> hints,
  ) async {
    if (c.confirmComplete &&
        (!await confirmAction(
              'まだ片付いていない',
              '${item.shown}\n\n根拠のメモ: ${hints.map((h) => '「${h.quote}」').join()}\n\nこのメモからの「片付いたかも」を見送るよう依頼します。項目は${item.section == 'next' ? '次の一手' : '「まだ決めていないこと」'}に残ります。',
              'まだ',
            ) ||
            !mounted)) {
      return;
    }
    final sent = <CaptureResult>[];
    for (final hint in hints) {
      try {
        final result = await c.requestHintDismiss(
          project.id,
          item.key,
          hint.inputId,
        );
        sent.add(result);
        if (!result.saved) break;
      } catch (e) {
        tellFailure(e, partly: sent.isEmpty ? '' : '一部だけ送りました。');
        return;
      }
    }
    told.show(
      (at) => requestNotice(
        at,
        c,
        sent.last,
        '「${clip(item.shown, 40)}」は、まだ片付いていないことにしました。',
        also: sent.sublist(0, sent.length - 1),
      ),
    );
  }

  /// 行動にできるAIの読み取りの行なら、その元の行。作業要約の次の一手・未解決（キー付きの未完了の項目）と「提案」の行が対象。
  /// 未解決は、本体が対応しているときだけ対象にする（AIが同じメモの同じ文面を提案と未確認の次の一手の両方に挙げたとき、本体が未解決の1行にまとめるため）。
  ActionSource? actionSourceOf(
    HubProject project,
    String section,
    NowEntry entry,
  ) {
    if (section == 'proposals') return repo.proposalSource(entry);
    if ((section != 'next' &&
            (section != 'open' || !repo.intakeFeatures.openActions)) ||
        entry.itemKey == null) {
      return null;
    }
    // 完了などの報告・日付や定例の回の依頼が反映待ちの項目は、行動にしない（受付の順で依頼が断られるため）。
    if (repo.itemRequestIdFor(entry.itemKey!) != null ||
        repo.scheduleRequestIdFor(entry.itemKey!) != null) {
      return null;
    }
    final item = project.nowItems
        .where((i) => i.key == entry.itemKey)
        .firstOrNull;
    if (item == null || item.action || item.resolved) return null;
    return ActionSource(inputId: item.inputId, text: item.text, key: item.key);
  }

  /// 期日を端末のカレンダーへ渡す。カレンダーはクラウドへ同期されることが多いため、伏せ字の規則を確かめられないときは渡さない。
  /// [projectId]と[projectTitle]は項目の置き場（プロジェクト未定の行動は[unassignedScope]と「プロジェクト未定」）。
  Future<void> addToCalendar(
    String projectId,
    String projectTitle,
    NowItemRef item,
  ) async {
    final secrets = repo.secretPolicy;
    if (secrets.problem case final problem?) {
      notice(context, problem);
      return;
    }
    final event = dueEvent(
      projectId,
      projectTitle,
      item,
      hide: secrets.redact,
      withText: repo.intakeFeatures.calendarTitles == 'item',
    );
    if (event == null || calendarOpening) return;
    // 続けて押しても作成画面を重ねて開かない。
    calendarOpening = true;
    try {
      await c.access.addToCalendar(event);
    } catch (_) {
      told.say('カレンダーを開けませんでした。端末にカレンダーのアプリがあるか確かめてください。');
    } finally {
      calendarOpening = false;
    }
  }
}
