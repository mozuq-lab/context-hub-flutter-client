import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../dialogs/action_dialog.dart';
import '../notice.dart';
import '../save_checks.dart';

/// 次の一手を追加できるか（読み込んだ本体が行動の追加に対応し、追加先が1つはある）。
/// 右下のボタン・サイドバー・キーボード操作など、画面の外の入口を出すかどうかに使う。
bool canAddAction(HubController c) {
  final repo = c.repository;
  if (repo == null || !repo.intakeFeatures.actions) return false;
  return repo.intakeFeatures.unassignedActions ||
      repo.actionableProjects.any((p) => !p.merged);
}

/// 本人が決めた行動を次の一手に追加する。[project]を渡すとそのプロジェクトに決まり、渡さないと進行中のプロジェクトから選ぶ。
/// 本体が対応していれば、プロジェクトを決めない「プロジェクト未定」も選べる（[unassigned]なら最初からそれを選ぶ）。
/// [from]はAIが読み取った行（提案・作業要約の次の一手・プロジェクト未定の行）を行動にするときの元の行。
/// AIの行を行動にするときは、元の行のプロジェクトのほかに「プロジェクト未定」も選べる。
/// [initialProject]は、選べるプロジェクトのうち最初から選んでおくもの（表示中のプロジェクトなど。[unassigned]より優先する）。
///
/// 新しく足す行動（[from]がない）は、1行に1件でまとめて追加でき、対応した本体なら期日と繰り返し・手間の目安・札を一緒に付けられる。
Future<void> showActionAdd(
  BuildContext context,
  HubController c, {
  HubProject? project,
  ActionSource? from,
  bool unassigned = false,
  String? initialProject,
}) async {
  final repo = c.repository;
  if (repo == null) return;
  final choices = project != null
      ? [project]
      : repo.actionableProjects.where((p) => !p.merged).toList();
  final allowUnassigned =
      repo.intakeFeatures.unassignedActions &&
      (project == null || from != null);
  if (choices.isEmpty && !allowUnassigned) {
    notice(context, '追加できる進行中のプロジェクトがありません。');
    return;
  }
  // AIの行を引き取るときは、元の行に付いていた期日・手間の目安・札を本体が写すので、ここでは選ばせない。
  final features = repo.intakeFeatures;
  final value = await showDialog<ActionDraft>(
    context: context,
    builder: (_) => ActionDialog(
      projects: choices,
      from: from,
      allowUnassigned: allowUnassigned,
      unassigned: unassigned || choices.isEmpty,
      initialProject: initialProject,
      effortChoice: from == null && features.actionEffort,
      contextChoices: from == null && features.actionContexts
          ? repo.contextVocabulary
          : null,
      dueChoice: from == null && features.actionDue,
      repeatChoice: from == null && features.actionRepeat,
      multiple: from == null,
    ),
  );
  if (value == null || !context.mounted) return;
  // 秘密情報らしい文字列は、追加する行をまとめて確かめる（伏せ字にしても行の数は変わらない）。
  final checked = await checkSecretsBeforeSave(
    context,
    value.texts.join('\n'),
    secrets: repo.secretPolicy,
  );
  if (checked == null || !context.mounted) return;
  final texts = checked.split('\n');
  if (texts.length != value.texts.length ||
      texts.toSet().length != texts.length ||
      !texts.every(validActionText)) {
    notice(
      context,
      '伏せ字にすると、文面が$actionTextChars文字を超えるか、同じ文面の行ができます。文面を直してください。',
    );
    return;
  }
  final where = value.projectId == unassignedScope
      ? 'Mac miniで処理されるとプロジェクト未定の一覧に反映されます。'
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
    );
    if (!context.mounted) return;
    final rest = result.total - result.saved;
    notice(
      context,
      rest == 0
          ? result.total == 1
                ? '次の一手への追加を保存しました。$where'
                : '次の一手${result.total}件の追加を保存しました。$where'
          : result.total == 1
          ? '保存結果を確認できません。保存と反映から同じ操作を確認してください。'
          : result.last.saved
          ? '${result.total}件のうち${result.saved}件を保存しました。残りの$rest件は保存できませんでした。次の一手を確かめてから、足りない分を追加してください。'
          : '${result.total}件のうち${result.saved}件を保存しました。次の1件は保存結果を確認できず、残りは保存していません。保存と反映を確認してから、足りない分を追加してください。',
    );
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
