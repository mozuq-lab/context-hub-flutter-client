import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../dialogs/area_dialog.dart';
import '../dialogs/project_definition_dialog.dart';
import '../dialogs/project_merge_dialog.dart';
import '../dialogs/project_status_dialog.dart';
import '../labels.dart';
import '../markdown_view.dart';
import '../notice.dart';
import '../parts.dart';
import '../reference_shelf.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// プロジェクトへの操作（NOWの競合の片付け・状態・名前と別名・統合・領域・作業記録の下書き）と、経緯・資料の画面を開く操作。
extension HubProjectActions on HubViewState {
  Future<void> resolveConflict(HubProject project, NowConflict conflict) async {
    if (!await confirmAction(
      'まとめをAIの版に戻す',
      '${conflict.manualLines.isEmpty ? '' : '手で変えた${conflict.manualLines.length}行を、このプロジェクトのメモとして保存してから、'}'
          'Mac miniが最新のメモからまとめを作り直します。自動で作られる部分の外に書いたメモは残ります。'
          '置き換える前のまとめの全文は、本体の記録に残ります。',
      'AIの版に戻す',
    )) {
      return;
    }
    try {
      final result = await c.requestConflictResolve(
        project.id,
        conflict.nowHash,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? 'AIの版に戻す依頼を保存しました。Mac miniで処理されると反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// プロジェクトの状態を変える。[initial]を渡すと、その状態にすることだけを聞く（渡さなければ、画面で選ぶ）。
  ///
  /// 送れたら、変えた状態を返す。残っている項目の操作だけを送れて、状態は変えられなかったときは空の文字、何も送らなければnull。
  ///
  /// 保存できなかったときは、書いたことと選んだことを残し、もう一度開くと続きから始められる。途中で画面を移っても最後まで送り、
  /// 結果はアプリの土台の文脈で知らせる。
  Future<String?> changeStatus(HubProject project, {String? initial}) async {
    final hash = project.definitionHash;
    if (hash == null) return null;
    final draft = widget.session.status(
      c.location?.identity,
      project.id,
      initial,
    );
    final root = Navigator.of(context, rootNavigator: true).context,
        controller = c;
    final features = repo.intakeFeatures;
    // 休止・完了にするときに行き先を選べる、残っている次の一手・未解決。ほかの依頼が反映待ちの項目は数だけ示す。
    final open = [
      for (final i in project.nowItems)
        if (!i.resolved &&
            (i.section == 'next' || i.section == 'open') &&
            !repo.takenOver(i.inputId, i.text))
          i,
    ];
    // ほかの依頼が反映待ちの項目と、新しいプロジェクトへ引き継ぐ依頼をした行は、完了・移す依頼が断られるため選ばせない。
    bool waiting(NowItemRef i) =>
        repo.itemRequestIdFor(i.key) != null ||
        repo.scheduleRequestIdFor(i.key) != null ||
        repo.effortRequestIdFor(i.key) != null ||
        repo.contextsRequestIdFor(i.key) != null ||
        repo.itemReferencesRequestIdFor(i.key) != null ||
        repo.stepsRequestIdFor(i.key) != null ||
        repo.waitRequestIdFor(i.key) != null ||
        repo.agendaRequestIdFor(i.key) != null ||
        repo.promiseRequestIdFor(i.key) != null ||
        repo.delegationRequestIdFor(i.key) != null ||
        repo.answerRequestIdFor(i.key) != null ||
        repo.optionsRequestIdFor(i.key) != null ||
        repo.progressRequestIdFor(i.key) != null ||
        repo.somedayRequestIdFor(i.key) != null ||
        repo.blocksRequestIdFor(i.key) != null ||
        repo.roundKeepRequestIdFor(i.key) != null ||
        repo.correctionRequestIdForInput(i.inputId) != null ||
        repo.projectCreationTaking(i) != null;
    final leftovers = [
      for (final i in open)
        if (!waiting(i)) i,
    ];
    final moveTargets = !features.actionMoves
        ? const <({String id, String title})>[]
        : [
            for (final p in repo.actionableProjects)
              if (!p.merged &&
                  p.id != project.id &&
                  repo.projectMergeRequestIdFor(p.id) == null)
                (id: p.id, title: p.title),
            if (features.unassignedActions)
              (id: unassignedScope, title: 'プロジェクト未定'),
          ];
    final choice = await showDialog<ProjectStatusChoice>(
      context: context,
      builder: (_) => ProjectStatusDialog(
        project: project,
        draft: draft,
        outcomeSupported: features.projectOutcome != null,
        noteLimits: features.statusNote ? features.statusNoteLimits : null,
        resumeLimits: features.projectResume ? features.resumeLimits : null,
        initial: initial,
        fixed: initial != null,
        leftovers: leftovers,
        moveTargets: moveTargets,
        moveQuestions: features.actionQuestions,
        waitingItems: open.length - leftovers.length,
      ),
    );
    if (!root.mounted) return null;
    if (choice == null) {
      if (draft.written) notice(root, '書いたことは、残してあります。もう一度開くと、続きから書けます。');
      return null;
    }
    // 残っていた項目のうち、送れたもの。
    final sent = <CaptureResult>[];
    final title = clip(project.title, 40);

    /// 状態を変えられなかったことを、先に片付けられた件数と一緒に知らせる。
    void stopped(String why) {
      if (!root.mounted) return;
      notice(
        root,
        [
          if (sent.isNotEmpty) '残っていた${sent.length}件は片付けましたが、',
          why,
          if (draft.written) '書いたことは、残してあります。',
        ].join(),
      );
    }

    // 状態変更が断られる状態（呼び名の変更の反映待ちなど）なら、項目の操作も保存しない。
    try {
      controller.checkProjectStatus(
        project.id,
        hash,
        note: choice.note,
        resumeOn: choice.resumeOn,
      );
    } catch (e) {
      stopped(HubController.message(e));
      return null;
    }
    // 残っている項目の操作を先に保存する。1件でも保存できなければ、状態は変えずに止める（選び直せるように）。
    for (final MapEntry(key: itemKey, value: action) in choice.items.entries) {
      try {
        final result = action == 'resolve'
            ? await controller.requestItemResolution(
                project.id,
                itemKey,
                'resolve',
              )
            : await controller.requestMoveAction(
                project.id,
                itemKey,
                action.substring('move:'.length),
              );
        if (!result.saved) {
          stopped(
            '保存できたか確かめられない操作があるため、「$title」の状態は変えていません。「反映待ち」で確かめてから、もう一度選んでください。',
          );
          return sent.isEmpty ? null : '';
        }
        sent.add(result);
        // 送れたものは、もう選び直さない。
        draft.items.remove(itemKey);
      } catch (e) {
        stopped('「$title」の状態は変えていません（${HubController.message(e)}）。');
        return sent.isEmpty ? null : '';
      }
    }
    try {
      final result = await controller.requestProjectStatus(
        project.id,
        hash,
        choice.status,
        note: choice.note,
        resumeOn: choice.resumeOn,
      );
      if (!result.saved) {
        stopped('「$title」の状態を変えられたかは、確かめられません。「反映待ち」で確かめてください。');
        return sent.isEmpty ? null : '';
      }
      draft.clear();
      final said = switch (choice.status) {
        'paused' => '「$title」を休みにしました。',
        'done' => '「$title」を終わりにしました。',
        _ => '「$title」を、また始めます。',
      };
      if (root.mounted) {
        requestNotice(
          root,
          controller,
          result,
          sent.isEmpty ? said : '残っていた${sent.length}件を片付けて、$said',
          also: sent,
          undone:
              choice.note == null &&
                  choice.resumeOn == null &&
                  choice.items.isEmpty
              ? null
              : () {
                  draft.restore(
                    choice.status,
                    note: choice.note,
                    resumeOn: choice.resumeOn,
                    items: choice.items,
                  );
                  return '取り消しました。書いたことは、もう一度開くと残っています。';
                },
        );
      }
      return choice.status;
    } catch (e) {
      stopped('「$title」の状態は変えていません（${HubController.message(e)}）。');
      return sent.isEmpty ? null : '';
    }
  }

  Future<void> changeDefinition(HubProject project) async {
    final hash = project.definitionHash;
    if (hash == null) return;
    final next = await showDialog<ProjectDefinitionDraft>(
      context: context,
      builder: (_) => ProjectDefinitionDialog(
        project: project,
        outcomeLimits: repo.intakeFeatures.projectOutcome,
        notDoingLimits: repo.intakeFeatures.notDoingLimits,
        hints: repo.keywordHintsFor(project),
        onDismiss: repo.intakeFeatures.keywordHints
            ? (term) => dismissKeywordHint(project, term)
            : null,
      ),
    );
    if (next == null || !mounted) return;
    try {
      final result = await c.requestProjectDefinition(project.id, hash, next);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '${['呼び名・キーワード', if (next.outcome != null) '「どうなったら終わりか」', if (next.notDoing != null) 'やらないこと'].join('・').replaceFirst(RegExp(r'^呼び名・キーワード$'), '呼び名とキーワード')}の変更を依頼しました。Mac miniで処理されると反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// キーワードの候補の語を「候補にしない」依頼。保存できたらtrue。
  Future<bool> dismissKeywordHint(HubProject project, String term) async {
    try {
      final result = await c.requestKeywordHintDismiss(project.id, term);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '「$term」を候補にしないよう依頼しました。Mac miniで処理されると、どの端末でも出なくなります。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
      return result.saved;
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
      return false;
    }
  }

  /// ほかのプロジェクトへの統合を依頼する。統合先は本人が選び、両方の定義hashに結び付ける。
  Future<void> mergeProject(HubProject project) async {
    final hash = project.definitionHash;
    if (hash == null) return;
    final into = await showDialog<HubProject>(
      context: context,
      builder: (_) => ProjectMergeDialog(
        project: project,
        candidates: [
          for (final p in repo.orderedProjects)
            if (p.id != project.id && !p.merged && p.definitionHash != null) p,
        ],
      ),
    );
    final intoHash = into?.definitionHash;
    if (into == null || intoHash == null || !mounted) return;
    try {
      final result = await c.requestProjectMerge(
        project.id,
        hash,
        into.id,
        intoHash,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '統合を依頼しました。Mac miniで処理されると反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 統合の取り消しを依頼する。統合元は統合前の状態に戻る。
  Future<void> unmergeProject(HubProject project) async {
    final into = repo.projects[project.mergedInto];
    final hash = project.definitionHash, intoHash = into?.definitionHash;
    if (into == null || hash == null || intoHash == null) return;
    if (!await confirmAction(
          '統合を取り消す',
          '「${project.title}」を「${into.title}」から切り離し、統合前の状態に戻すよう依頼します。\n\n'
              '「${project.title}」を指定したメモ・完了報告・日付は、このプロジェクトのものとして読む形に戻ります。'
              '統合で「${into.title}」に足した呼び名とキーワードのうち、残っているものは外します。原文と記録は変わりません。',
          '取り消しを依頼',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestProjectMerge(
        project.id,
        hash,
        into.id,
        intoHash,
        unmerge: true,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '統合の取り消しを依頼しました。Mac miniで処理されると反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// プロジェクトの領域を選んで依頼する。語彙の一覧もここから変えられる。
  Future<void> changeArea(HubProject project) async {
    final hash = project.definitionHash;
    if (hash == null) return;
    final choice = await showDialog<({String? area})>(
      context: context,
      builder: (_) => AreaDialog(
        current: project.area,
        choices: () => repo.areasInUse,
        editVocabulary: editAreaVocabulary,
      ),
    );
    if (choice == null || !mounted) return;
    try {
      final result = await c.requestProjectArea(project.id, hash, choice.area);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '領域を依頼しました。Mac miniで処理されるとプロジェクト一覧に反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 領域の一覧（語彙と並び）を編集して、Vaultの好みとして依頼する。依頼したらtrue。
  Future<bool> editAreaVocabulary() async {
    final next = await showDialog<List<String>>(
      context: context,
      builder: (_) => AreaVocabularyDialog(
        current: repo.areaVocabulary,
        pending: repo.areaVocabularyPending,
      ),
    );
    if (next == null || !mounted) return false;
    try {
      final result = await c.requestAreaVocabulary(next);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '領域の一覧を依頼しました。Mac miniで処理されると、ほかの端末にも同じ一覧と並びが出ます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
      return result.saved;
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
      return false;
    }
  }

  /// 本体が生成するプロジェクトの経緯（HISTORY.md）を開く。
  void showHistory(HubProject project) =>
      showGenerated(project, project.history, '経緯', 'HISTORY.md', 'history');

  /// プロジェクトの資料棚を開く。本体が資料の一覧を書いていれば、名前を変える・外す・戻すができる画面にし、
  /// 一覧のない（古い）本体では、本体が生成する資料（REFERENCES.md）をそのまま示す。
  /// URLは押したときだけ外部のブラウザで開く（http・httpsだけ）。
  void showShelf(HubProject project) {
    if (repo.referenceIndex == null) {
      showGenerated(project, project.shelf, '資料', 'REFERENCES.md', 'shelf');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReferenceShelfPage(
          controller: c,
          projectId: project.id,
          title: project.title,
          onRecord: openRecordFrom,
          onGenerated: project.shelf == null
              ? null
              : () => showGenerated(
                  project,
                  project.shelf,
                  '資料',
                  'REFERENCES.md',
                  'shelf',
                ),
        ),
      ),
    );
  }

  /// プロジェクトごとの生成ビュー（経緯・資料）を開く。
  void showGenerated(
    HubProject project,
    HubDigest? history,
    String label,
    String fileName,
    String keyName,
  ) {
    if (history == null) return;
    // 本文と同じ読込の時刻を示す（開いたまま再読込しても、本文は開いたときのもの）。
    final loadedAt = repo.snapshot.loadedAt;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('${project.title}の$label')),
          body: ListView(
            key: Key('$keyName-view'),
            padding: pagePadding(context).copyWith(bottom: 48),
            children: [
              Text(
                '生成: ${timeLabel(history.generatedAt)} · 読み込み: ${timeLabel(loadedAt)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              for (final warning in history.warnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: NoticeBox(warning),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: SafeMarkdown(
                    key: Key('$keyName-body'),
                    text: history.body,
                    sourcePath: '10_projects/${project.id}/$fileName',
                    controller: c,
                    onRecord: open,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> dismissDraft(GitDraft draft) async {
    if (c.confirmComplete &&
        (!await confirmAction(
              'この下書きは送らない',
              '${draft.repo}のコミット${draft.commitCount}件から作った下書きを、メモにせずに片付けます。このコミットは、次からの下書きに入りません。',
              '送らない',
            ) ||
            !mounted)) {
      return;
    }
    try {
      final result = await c.requestGitDraftDismiss(draft.id, draft.hash);
      if (mounted) {
        requestNotice(context, c, result, '下書きを片付けました。このコミットは、次からの下書きに入りません。');
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
