import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../dialogs/action_dialog.dart';
import '../dialogs/action_form.dart';
import '../notice.dart';
import '../write_end.dart';

/// 次の一手を足せるか（読み込んだ本体が行動の追加に対応し、足す先が1つはある）。
/// キーボード操作やアイコンの長押しなど、画面の外の入口を出すかどうかに使う。
bool canAddAction(HubController c) {
  final repo = c.repository;
  if (c.workSwitching || repo == null || !repo.intakeFeatures.actions) {
    return false;
  }
  return repo.intakeFeatures.unassignedActions ||
      repo.projects.values.any((p) => p.active && !p.merged);
}

/// 自分で決めたことを、次の一手（か、「まだ決めていないこと」）に足す面を開く。
///
/// [project]を渡すとそのプロジェクトに決まり、渡さないと、進行中のプロジェクトと「プロジェクト未定」（本体が対応しているとき）から選ぶ。
/// [initialProject]は、はじめに選んでおくプロジェクト（表示中のものなど）。渡さなければ「プロジェクト未定」を選んでおく。
/// [from]は、AIが読み取った行（候補・作業の報告の次の一手など）をやることにするときの元の行。1件だけを足す。
/// [question]なら、「まだ決めていないこと」を選んでおく。
/// [initialTexts]は、はじめから入れておく行（決めたことの続き・起きた懸念の備えなど）。
/// [typed]は、1行で足す欄に書いてあった文。前に足せずに残した内容があれば、その後ろに続ける。
///
/// 書いた行は失わない。足せなかったときは、面を開いたまま訳を出す。残したまま閉じた内容は端末に残り（[HubController.keepLines]）、
/// 次に開いたときに戻す（[project]を渡して開いたときは、そのプロジェクトに足そうとしたものだけ）。
///
/// 書いた内容をここで預かった（足したか、次に開いたときに戻すよう残した）らtrue、やめたか、開かなかったならfalse。
Future<bool> showActionAdd(
  BuildContext context,
  HubController c, {
  HubProject? project,
  ActionSource? from,
  String? initialProject,
  List<String>? initialTexts,
  String? typed,
  bool question = false,
}) async {
  final repo = c.repository;
  if (repo == null) return false;
  final choices = ActionChoices.of(
    repo,
    project: project,
    from: from,
    question: initialTexts == null,
  );
  if (!choices.any) {
    notice(context, '足せる進行中のプロジェクトがありません。');
    return false;
  }
  // 保存を確かめられていない操作があると、足せない。書いてから断られないよう、開く前に知らせる。
  if (c.unconfirmed.isNotEmpty) {
    notice(context, uncertainBefore);
    return false;
  }
  // 残してある内容は、開いた面に出す（「やめる」で消える）。文を渡して開いたとき（懸念の備えなど）は、混ぜずに残しておく。
  final taking = from == null ? null : await _taking(c, from),
      left = from == null && initialTexts == null
          ? await c.leftLines(projectId: project?.id)
          : null,
      kept = left == null || left.lines.texts.isEmpty ? null : left.lines;
  if (!context.mounted) return false;
  final ActionDraft start = (
    projectId:
        kept?.projectId ?? project?.id ?? initialProject ?? unassignedScope,
    texts: [
      if (from != null) taking ?? takenText(from),
      ...?kept?.texts,
      ...?initialTexts,
      if (typed != null && !(kept?.texts.contains(typed) ?? false)) typed,
    ],
    effort: kept?.effort,
    contexts: kept?.contexts,
    due: kept?.due,
    repeat: kept?.repeat,
    firmness: kept?.firmness,
    question: kept?.question ?? question,
  );
  final end = await openWriting(
    context,
    (_) => ActionDialog(
      controller: c,
      choices: choices,
      start: start,
      restored: kept != null || taking != null,
      kept: kept == null ? null : left?.key,
    ),
  );
  return end != null && !(from != null && end == writingKept);
}

/// AIの行[from]をやることにするときに、前に書いて、まだ足せていない文。
Future<String?> _taking(HubController c, ActionSource from) async {
  final kept = c.takeWritten<KeptForm<String>>(takingName(from)),
      operation = kept?.operation;
  // 確かめられなかった依頼が、保存できていた。
  if (operation != null && await c.operationState(operation) != null) {
    return null;
  }
  return kept?.written;
}
