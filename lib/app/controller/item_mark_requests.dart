part of '../controller.dart';

/// 項目の印の依頼の種類ごとの定義。本体が対応しているか、同じ種類の依頼が反映を待っているか、
/// 操作キーに含める項目の最新の記録IDを持つ。前提の確かめは[HubControllerItemMarkRequests._requestItemMark]が共通の順で行う。
class _ItemMarkRequest {
  const _ItemMarkRequest({
    required this.kind,
    required this.requested,
    required this.requestedMessage,
    this.supported,
    this.unsupportedMessage = '',
    this.latest,
  });

  /// 操作キーの先頭（`schedule`など）。
  final String kind;

  /// 本体がこの依頼に対応しているか。nullなら確かめない（期日は対応表より前からある依頼）。
  final bool Function(HubRepository parsed)? supported;
  final String unsupportedMessage;

  /// この項目への同じ種類の依頼のうち、反映を待っているものの受付ID（なければnull）。
  final String? Function(HubRepository parsed, String itemKey) requested;
  final String requestedMessage;

  /// 外した記録も含む、この項目の最新の記録ID。nullなら操作キーに含めない（定例の回と「そのまま」は、確かめた回で決める）。
  /// 付ける→外す→同じ内容を付ける、で前の操作と混ざらないよう、操作キーに含める。
  final String? Function(HubRepository parsed, String itemKey)? latest;
}

const _staleMessage = '現状が更新されています。表示を確認してから操作してください。';
const _resolutionPendingMessage = 'この項目の完了・解決の報告が反映されるまで待ってから依頼してください。';
const _otherPendingMessage = 'この項目への別の依頼が反映されるまで待ってから依頼してください。';
const _scheduleRequestedMessage = 'この項目の日付は依頼済みです。「反映待ち」で確かめてください。';

/// 片付いていない項目（多くの印の依頼の対象）。
bool _openItem(NowItemRef found) => !found.resolved;

/// 期日と見直す日（と繰り返し）。対応表より前からある依頼なので、本体の対応は確かめない。
final _markSchedule = _ItemMarkRequest(
  kind: 'schedule',
  requested: (p, k) => p.scheduleRequestIdFor(k),
  requestedMessage: _scheduleRequestedMessage,
  latest: (p, k) => p.latestScheduleIdFor(k),
);

/// 手間の目安。
final _markEffort = _ItemMarkRequest(
  kind: 'effort',
  supported: (p) => p.intakeFeatures.effort,
  unsupportedMessage: 'Mac miniの本体が手間の目安に対応していません。本体を更新してください。',
  requested: (p, k) => p.effortRequestIdFor(k),
  requestedMessage: 'この項目の手間の目安は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestEffortIdFor(k),
);

/// 手順。
final _markSteps = _ItemMarkRequest(
  kind: 'steps',
  supported: (p) => p.intakeFeatures.steps,
  unsupportedMessage: 'Mac miniの本体が手順に対応していません。本体を更新してください。',
  requested: (p, k) => p.stepsRequestIdFor(k),
  requestedMessage: 'この項目の手順は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestStepsIdFor(k),
);

/// 先に済ませること。
final _markBlocks = _ItemMarkRequest(
  kind: 'blocks',
  supported: (p) => p.intakeFeatures.blocks,
  unsupportedMessage: 'Mac miniの本体が先に済ませることに対応していません。本体を更新してください。',
  requested: (p, k) => p.blocksRequestIdFor(k),
  requestedMessage: 'この項目の先に済ませることは依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestBlocksIdFor(k),
);

/// 場所・道具の札。
final _markContexts = _ItemMarkRequest(
  kind: 'contexts',
  supported: (p) => p.intakeFeatures.contexts,
  unsupportedMessage: 'Mac miniの本体が場所・道具の札に対応していません。本体を更新してください。',
  requested: (p, k) => p.contextsRequestIdFor(k),
  requestedMessage: 'この項目の札は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestContextIdFor(k),
);

/// 次の一手に添える資料。
final _markReferences = _ItemMarkRequest(
  kind: 'item-references',
  supported: (p) => p.intakeFeatures.itemReferences,
  unsupportedMessage: 'Mac miniの本体が次の一手に資料を添えることに対応していません。本体を更新してください。',
  requested: (p, k) => p.itemReferencesRequestIdFor(k),
  requestedMessage: 'この項目の資料は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestItemReferenceIdFor(k),
);

/// 「いつかやる」へ移す・見直す・戻す。
final _markSomeday = _ItemMarkRequest(
  kind: 'someday',
  supported: (p) => p.intakeFeatures.someday,
  unsupportedMessage: 'Mac miniの本体が「いつかやる」に対応していません。本体を更新してください。',
  requested: (p, k) => p.somedayRequestIdFor(k),
  requestedMessage: 'この項目の「いつかやる」は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestSomedayIdFor(k),
);

/// 連絡待ち。
final _markWait = _ItemMarkRequest(
  kind: 'wait',
  supported: (p) => p.intakeFeatures.wait,
  unsupportedMessage: 'Mac miniの本体が返事待ちに対応していません。本体を更新してください。',
  requested: (p, k) => p.waitRequestIdFor(k),
  requestedMessage: 'この項目の返事待ちは依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestWaitIdFor(k),
);

/// 次に話すこと。
final _markAgenda = _ItemMarkRequest(
  kind: 'agenda',
  supported: (p) => p.intakeFeatures.agenda,
  unsupportedMessage: 'Mac miniの本体が「次に話すこと」に対応していません。本体を更新してください。',
  requested: (p, k) => p.agendaRequestIdFor(k),
  requestedMessage: 'この項目の「次に話すこと」は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestAgendaIdFor(k),
);

/// 取りかかり中。
final _markProgress = _ItemMarkRequest(
  kind: 'progress',
  supported: (p) => p.intakeFeatures.progress,
  unsupportedMessage: 'Mac miniの本体が取りかかり中に対応していません。本体を更新してください。',
  requested: (p, k) => p.progressRequestIdFor(k),
  requestedMessage: 'この項目の取りかかり中は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestProgressIdFor(k),
);

/// 定例の今回の完了・見送り。日付の記録を進めるので、日付の依頼と重ねない。
final _markOccurrence = _ItemMarkRequest(
  kind: 'occurrence',
  supported: (p) => p.intakeFeatures.occurrence,
  unsupportedMessage: 'Mac miniの本体が繰り返しの回の完了に対応していません。本体を更新してください。',
  requested: (p, k) => p.scheduleRequestIdFor(k),
  requestedMessage: _scheduleRequestedMessage,
);

/// 続いていない定例の「そのまま」。
final _markRoundKeep = _ItemMarkRequest(
  kind: 'round-keep',
  supported: (p) => p.intakeFeatures.roundKeep,
  unsupportedMessage: 'Mac miniの本体が繰り返しの「そのまま」に対応していません。本体を更新してください。',
  requested: (p, k) => p.roundKeepRequestIdFor(k),
  requestedMessage: 'この繰り返しの「そのまま」は依頼済みです。「反映待ち」で確かめてください。',
);

/// 節目への振り分け。
final _markMilestone = _ItemMarkRequest(
  kind: 'item-milestone',
  supported: (p) => p.intakeFeatures.itemMilestones,
  unsupportedMessage: 'Mac miniの本体が節目に対応していません。本体を更新してください。',
  requested: (p, k) => p.itemMilestoneRequestIdFor(k),
  requestedMessage: 'この項目の節目は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestItemMilestoneIdFor(k),
);

/// 頼まれたこと。
final _markPromise = _ItemMarkRequest(
  kind: 'promise',
  supported: (p) => p.intakeFeatures.promise,
  unsupportedMessage: 'Mac miniの本体が「頼まれたこと」に対応していません。本体を更新してください。',
  requested: (p, k) => p.promiseRequestIdFor(k),
  requestedMessage: 'この項目の「頼まれたこと」は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestPromiseIdFor(k),
);

/// AIに任せる。
final _markDelegation = _ItemMarkRequest(
  kind: 'delegation',
  supported: (p) => p.intakeFeatures.delegation,
  unsupportedMessage: 'Mac miniの本体が「AIに任せる」に対応していません。本体を更新してください。',
  requested: (p, k) => p.delegationRequestIdFor(k),
  requestedMessage: 'この項目の「AIに任せる」は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestDelegationIdFor(k),
);

/// 任されたAIからの質問への答え・取り下げ。
final _markAnswer = _ItemMarkRequest(
  kind: 'answer',
  supported: (p) => p.intakeFeatures.questionAnswers,
  unsupportedMessage: 'Mac miniの本体がAIからの質問に対応していません。本体を更新してください。',
  requested: (p, k) => p.answerRequestIdFor(k),
  requestedMessage: 'この質問への答えは依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestQuestionIdFor(k),
);

/// 未解決に並べる選択肢。
final _markOptions = _ItemMarkRequest(
  kind: 'options',
  supported: (p) => p.intakeFeatures.options,
  unsupportedMessage: 'Mac miniの本体が選択肢に対応していません。本体を更新してください。',
  requested: (p, k) => p.optionsRequestIdFor(k),
  requestedMessage: 'この項目の選択肢は依頼済みです。「反映待ち」で確かめてください。',
  latest: (p, k) => p.latestOptionsIdFor(k),
);

/// 項目の印の依頼に共通の前提確認と保存。
extension HubControllerItemMarkRequests on HubController {
  /// 印を依頼する項目。見つからなければnull。
  /// [projectId]が[unassignedScope]なら、プロジェクトを決めずに本人が追加した行動だけを対象にする（AIの行には付けない）。
  static NowItemRef? _recordTarget(
    HubRepository parsed,
    String projectId,
    String itemKey,
  ) {
    if (projectId == unassignedScope) {
      if (!parsed.intakeFeatures.unassignedRecords) {
        throw StateError(
          'Mac miniの本体がプロジェクト未定の次の一手の期日・手間の目安に対応していません。本体を更新してください。',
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

  /// 完了・解決の報告の反映を待つ（多くの印の依頼の[_requestItemMark]の`waitFor`の既定）。
  static String? _resolutionPending(HubRepository parsed, String itemKey) =>
      parsed.itemRequestIdFor(itemKey) != null
      ? _resolutionPendingMessage
      : null;

  /// 項目の印を依頼する。Vaultを読み直してから、次の順に確かめ、通らなければ送らずに理由を示す。
  ///
  /// 1. 本体がこの依頼に対応しているか（[_ItemMarkRequest.supported]）
  /// 2. [before]: 本体の設定に照らした入力の確かめ
  /// 3. 対象の項目があり、[current]を満たすか（満たさなければ表示が古い）
  /// 4. [check]: 今の状態でこの印を付けられるか・印が変わるか
  /// 5. 同じ種類の依頼が反映を待っていないか（[_ItemMarkRequest.requested]）
  /// 6. [waitFor]: ほかの依頼の反映を待つか（既定は完了・解決の報告。本体は先に反映された報告の後の印を断る）
  ///
  /// 待っても付けられない理由（4）は、待てば済む理由（5・6）より先に示す。
  /// 操作キーは`種類/置き場/項目キー/最新の記録ID/[key]`（最新の記録IDは[_ItemMarkRequest.latest]があるときだけ）で、
  /// 同じ内容の再試行だけを同じ操作にする。
  Future<CaptureResult> _requestItemMark(
    _ItemMarkRequest mark,
    String projectId,
    String itemKey, {
    void Function(HubRepository parsed)? before,
    bool Function(NowItemRef found) current = _openItem,
    void Function(HubRepository parsed, NowItemRef found)? check,
    String? Function(HubRepository parsed)? waitFor,
    required String Function(HubRepository parsed, NowItemRef found) key,
    required Future<CaptureResult> Function(
      CaptureService service,
      String operation,
      NowItemRef item,
    )
    save,
  }) {
    late NowItemRef item;
    return _confirmedRequest((parsed) {
      if (mark.supported case final supported? when !supported(parsed)) {
        throw StateError(mark.unsupportedMessage);
      }
      before?.call(parsed);
      final found = _recordTarget(parsed, projectId, itemKey);
      if (found == null || !current(found)) throw StateError(_staleMessage);
      check?.call(parsed, found);
      if (mark.requested(parsed, itemKey) != null) {
        throw StateError(mark.requestedMessage);
      }
      final pending = waitFor == null
          ? _resolutionPending(parsed, itemKey)
          : waitFor(parsed);
      if (pending != null) throw StateError(pending);
      item = found;
      return [
        mark.kind,
        projectId,
        itemKey,
        if (mark.latest case final latest?) latest(parsed, itemKey) ?? '-',
        key(parsed, found),
      ].join('/');
    }, (service, parsed, operation) => save(service, operation, item));
  }
}
