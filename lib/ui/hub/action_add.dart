import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/action_dialog.dart';
import '../notice.dart';
import '../save_checks.dart';

/// 次の一手を追加できるか（読み込んだ本体が行動の追加に対応し、追加先が1つはある）。
/// メモを書く画面のリンクやキーボード操作など、画面の外の入口を出すかどうかに使う。
bool canAddAction(HubController c) {
  final repo = c.repository;
  if (repo == null || !repo.intakeFeatures.actions) return false;
  return repo.intakeFeatures.unassignedActions ||
      repo.projects.values.any((p) => p.active && !p.merged);
}

/// 本人が決めた行動を次の一手に追加する。[project]を渡すとそのプロジェクトに決まり、渡さないと進行中のプロジェクトから選ぶ。
/// 本体が対応していれば、プロジェクトを決めない「プロジェクト未定」も選べる（[unassigned]なら最初からそれを選ぶ）。
/// [from]はAIが読み取った行（提案・作業要約の次の一手・プロジェクト未定の行）を行動にするときの元の行。
/// AIの行を行動にするときは、元の行のプロジェクトのほかに「プロジェクト未定」も選べる。
/// [initialProject]は、選べるプロジェクトのうち最初から選んでおくもの（表示中のプロジェクトなど。[unassigned]より優先する）。
/// [initialTexts]は、[project]を渡したときに最初から入れておく行（起きた懸念の備えなど）。
/// [typed]は、1行で足す欄に書いてあった文。前に保存できずに残った内容があれば、その後ろに続けて入れる。
///
/// 対応した本体なら、次の一手の代わりに未解決（決めたい問い）へも足せる。[question]なら最初からそちらを選んでおく。
///
/// 新しく足す行動（[from]がない）は、1行に1件でまとめて追加でき、対応した本体なら期日と繰り返し・手間の目安・札を一緒に付けられる。
/// 書いた行は失わない。秘密情報の確認から戻ったときは同じ内容で画面を開き直し、保存できなかった行は
/// 端末のメモリに残して（[HubController.keepActionDraft]）、次に追加の画面を開いたときに戻す（[project]を渡して開いたときは、
/// そのプロジェクトに足そうとしたものだけ）。
///
/// 書いた内容をここで預かった（保存したか、次に開いたときに戻すよう残した）らtrue、開かなかった・やめたならfalse。
Future<bool> showActionAdd(
  BuildContext context,
  HubController c, {
  HubProject? project,
  ActionSource? from,
  bool unassigned = false,
  String? initialProject,
  List<String>? initialTexts,
  String? typed,
  bool question = false,
}) async {
  final repo = c.repository;
  if (repo == null) return false;
  final choices = project != null
      ? [project]
      : repo.actionableProjects.where((p) => !p.merged).toList();
  final allowUnassigned =
      repo.intakeFeatures.unassignedActions &&
      (project == null || from != null);
  if (choices.isEmpty && !allowUnassigned) {
    notice(context, '足せる進行中のプロジェクトがありません。');
    return false;
  }
  // 保存を確かめられていない操作があると、依頼は保存できない。書いてから断られないよう、画面を開く前に知らせる。
  if (c.unconfirmed.isNotEmpty) {
    notice(context, '保存できたか確かめていない操作があります。「反映待ち」で確かめてから足してください。');
    return false;
  }
  // AIの行を引き取るときは、元の行に付いていた期日・手間の目安・札を本体が写すので、ここでは選ばせない。
  final features = repo.intakeFeatures;
  // 古い本体では、プロジェクト未定の行動に付けられないもの・できないことを、追加の前に知らせる。
  final limits = [
    if (!features.unassignedRecords) '期日は付けられません',
    if (from == null && !features.actionMoves) '後からプロジェクトへは移せません',
  ];
  // 保存できずに残った内容（新しく足す行動だけ）は、次に開いたときに戻せるよう端末のメモリに残す。文を渡して開いたとき（懸念の備えなど）は、
  // 前に残した内容を出さないので、それには触らずに、別に残す。
  final keepDraft = from == null,
      kept = keepDraft && initialTexts == null
      ? c.keptActionDraft(project?.id)
      : null;
  var draft = initialTexts != null && from == null && project != null
      ? (
          projectId: project.id,
          texts: initialTexts,
          effort: null,
          contexts: null,
          due: null,
          repeat: null,
          firmness: null,
          question: false,
        )
      : kept;
  var restored = kept != null;
  final vault = c.location?.identity, to = NoticeTarget(context);
  if (from == null && initialTexts == null && typed != null) {
    draft = (
      projectId:
          draft?.projectId ??
          project?.id ??
          (allowUnassigned ? unassignedScope : initialProject ?? ''),
      texts: [
        ...?draft?.texts,
        if (!(draft?.texts.contains(typed) ?? false)) typed,
      ],
      effort: draft?.effort,
      contexts: draft?.contexts,
      due: draft?.due,
      repeat: draft?.repeat,
      firmness: draft?.firmness,
      question: draft?.question ?? question,
    );
  }
  while (true) {
    if (!context.mounted) return false;
    final initial = draft, wasRestored = restored;
    final value = await showDialog<ActionDraft>(
      context: context,
      // 書きかけの行を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => ActionDialog(
        projects: choices,
        from: from,
        allowUnassigned: allowUnassigned,
        unassigned: unassigned || choices.isEmpty,
        initialProject: initialProject,
        initial: initial,
        restored: wasRestored,
        unassignedLimits: limits,
        effortChoice: from == null && features.actionEffort,
        contextChoices: from == null && features.actionContexts
            ? repo.contextVocabulary
            : null,
        dueChoice: from == null && features.actionDue,
        repeatChoice: from == null && features.actionRepeat,
        weekdayChoice:
            from == null && features.actionRepeat && features.repeatWeekdays,
        firmnessChoice: from == null && features.actionFirmness,
        multiple: from == null,
        questionChoice:
            from == null &&
            initialTexts == null &&
            features.actionQuestions &&
            choices.isNotEmpty,
        question: question,
      ),
    );
    if (!context.mounted) return false;
    if (value == null) {
      // やめたときは、残してあった内容も捨てる。
      if (kept != null) c.dropActionDraft(kept);
      return false;
    }
    // 秘密情報らしい文字列は、1件ずつ追加したときと同じになるよう、行ごとに確かめる。
    final texts = await checkSecretLinesBeforeSave(
      context,
      value.texts,
      secrets: repo.secretPolicy,
    );
    if (!context.mounted) return false;
    if (texts == null) {
      // 戻って直す。同じ内容で開き直す。
      draft = value;
      restored = false;
      continue;
    }
    if (texts.toSet().length != texts.length ||
        !texts.every(validActionText)) {
      notice(
        context,
        '伏せ字にすると、文面が$actionTextChars文字を超えるか、同じ文面の行ができます。文面を直してください。',
      );
      draft = value;
      restored = false;
      continue;
    }
    ActionDraft rest(List<String> left) => (
      projectId: value.projectId,
      texts: left,
      effort: value.effort,
      contexts: value.contexts,
      due: value.due,
      repeat: value.repeat,
      firmness: value.firmness,
      question: value.question,
    );
    // 戻した内容は、足した分を除いた残りに替える。
    ActionDraft? keep(List<String> left) {
      if (kept != null) c.dropActionDraft(kept, vault: vault);
      if (!keepDraft || left.isEmpty) return null;
      final draft = rest(left);
      c.keepActionDraft(draft, vault: vault);
      return draft;
    }

    final section = value.question ? '「まだ決めていないこと」' : '次の一手';
    final where = value.projectId == unassignedScope
        ? 'Mac miniで処理されるとプロジェクト未定の一覧に反映されます。'
        : value.question
        ? 'Mac miniで処理されると「まだ決めていないこと」に載ります。${texts.length == 1 && features.options ? '載ったら、選択肢を並べる案内を出します。' : ''}'
        : 'Mac miniで処理されると現状に反映されます。';
    try {
      final result = await c.requestActions(
        value.projectId,
        texts,
        from: from,
        effort: value.effort,
        contexts: value.contexts,
        due: value.due,
        repeat: value.repeat,
        firmness: value.firmness,
        question: value.question,
      );
      // 問いを1つ足したら、未解決に載ったときに「選択肢を並べる」を案内する（載るまでは選択肢の依頼を送れない）。
      if (value.question && result.total == 1 && result.last.saved) {
        c.offerOptionsWhenReflected(value.projectId, result.last.requestId);
      }
      final total = result.total, saved = result.saved, missing = total - saved;
      // 保存を確認できなかった1件は、「反映待ち」で確かめる。それより後の、保存していない行を残す。
      final unconfirmed = result.error == null && missing > 0 ? 1 : 0,
          left = texts.sublist(saved + unconfirmed);
      final others = keep(left);
      // 保存を確認できなかった1件は、「反映待ち」でその操作を破棄したときに、入力欄へ戻せるよう覚えておく。
      if (keepDraft && unconfirmed == 1) {
        c.keepUnconfirmedAction(
          result.last.operationId,
          rest([texts[saved]]),
          rest: others,
          vault: vault,
        );
      }
      const reopen = 'もう一度「次の一手を足す」（「次の一手」やプロジェクトの画面では「くわしく足す」）を開くと、入力欄に戻ります。';
      to.say(
        missing == 0
            ? total == 1
                  ? '$sectionに足しました。$where'
                  : '$sectionに$total件を足しました。$where'
            : total == 1
            ? '保存できたか確かめられません。「反映待ち」で確かめてください。${keepDraft && result.last.missing ? '保存できていなければ、そこで破棄すると、$reopen' : ''}'
            : result.error != null
            ? '$total件のうち$saved件を保存しました。残りの$missing件は保存できませんでした（${HubController.message(result.error!)}）。$reopen'
            : '$total件のうち$saved件を保存しました。次の1件は保存できたか確かめられません。「反映待ち」で確かめてください。${left.isEmpty ? '' : '残りの${left.length}件は保存していません。確認の後で、$reopen'}',
      );
    } catch (e) {
      // 1件も保存していない。書いた内容は残し、次に開いたときに戻す。
      keep(texts);
      to.say(
        '${HubController.message(e)}${keepDraft ? ' 書いた内容は、もう一度「次の一手を足す」（「次の一手」やプロジェクトの画面では「くわしく足す」）を開くと戻ります。' : ''}',
      );
      return keepDraft;
    }
    return true;
  }
}
