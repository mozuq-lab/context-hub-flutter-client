import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/repository.dart';
import '../storage/capture_service.dart';
import 'notice.dart';
import 'parts.dart';

/// 保存の結果を確かめられなかった依頼の案内。「取り消す」は出さず、「反映待ち」で確かめてもらう。
const unsavedNotice = '保存できたか確かめられません。「反映待ち」で確かめてください。';

/// 取り消そうとした依頼を、Mac miniが既に受け取っていたときの案内。
const takenNotice = 'Mac miniが既に受け取っているため、取り消せません。反映されてから、もう一度操作して直してください。';

/// 取り消せた後に行うこと（書いた文を欄へ戻すなど）。書いた文をどうしたかを返すと、既定の案内の代わりに、
/// 「取り消しました。」に続けて出す。
///
/// 一部だけ取り消せたとき・取り消せたかを確かめられなかったときも、書いた文を失わないように呼ぶ。
/// 取り消す間にVaultが切り替わっていても呼ぶので、中では、操作を始めたときのVaultのものだけに触る。
typedef Undone = FutureOr<String?> Function();

/// 取り消せた後の案内。[restored]は、[Undone]が返した「書いた文をどうしたか」。
String undoneNotice(String restored) => '取り消しました。$restored';

/// 取り消せたかを確かめられなかった依頼があるときの案内。まだ残っていることも、Mac miniが先に受け取っていることもあるので、
/// 確かめてから送り直してもらう。[taken]は、一緒に取り消そうとして、確かに取り消せなかった依頼の理由。
/// [switched]なら、もう別のVaultを開いている。
String unsureNotice(
  WithdrawUnsureError error,
  String? restored, {
  String? taken,
  bool switched = false,
}) {
  final written = restored != null && restored.isNotEmpty,
      open = switched ? '元のVaultを開いて、' : '';
  if (taken != null) {
    return '取り消せなかった依頼があります: $taken\nほかの依頼は、取り消せたか、まだ確かめられません。'
        '${restored ?? ''}$open「反映待ち」で確かめてください。';
  }
  return '${HubController.message(error)}取り消せたか、まだ確かめられません。${restored ?? ''}'
      '${written ? '送り直すのは、$open「反映待ち」から消えたのを見てからにしてください。取り消しが間に合わなかったときは、そこでお知らせします。' : '$open「反映待ち」で確かめてください。'}';
}

/// 「取り消す」の付いた案内を出しておく時間。読んでから押せるよう、ふつうの案内（4〜10秒）より長くする。
const undoNoticeDuration = Duration(seconds: 12);

/// 項目を欄から外す報告（完了・解決・外す）の相手。Mac miniが受け取った後でも、「元に戻す」で戻せる。
typedef ReportedItem = ({String scope, String itemKey, String shown});

ReportedItem reportedItem(String scope, NowItemRef item) =>
    (scope: scope, itemKey: item.key, shown: item.shown);

/// 完了・解決・外す・元に戻すを送った後の案内（[action]は依頼の種類、[reason]は外した理由）。
///
/// 反映を待っていることは「反映待ち」にいつも出ているので、ここでは操作の結果だけを短く言う。
String settledNotice(NowItemRef item, String action, {String? reason}) {
  final shown = '「${clip(item.shown, 40)}」',
          // AIの読み違いなどではなく、本人がやらない（決めなくてよい）と決めたもの。
          plain =
          reason == null || reason == 'outdated';
  return switch (action) {
    'resolve' when item.repeating => '$shownの繰り返しをやめました。',
    'resolve' when item.section == 'next' => '$shownを完了にしました。',
    'resolve' => '$shownを、決まったことにしました。',
    'exclude' when item.section == 'open' && plain => '$shownを、決めなくてよいことにしました。',
    'exclude' when plain => '$shownを、やらないことにしました。',
    'exclude' =>
      '$shownを外しました。${switch (reason) {
        'misread' => '反映されると、AIがメモを読み直します。',
        'wrong-project' => '反映されると、AIがメモの行き先を見直します。',
        _ => '',
      }}',
    _ => '$shownを元の欄に戻すよう依頼しました。反映されると戻ります。',
  };
}

/// 項目への依頼を保存した結果を案内し、保存できていれば「取り消す」を付ける。
///
/// 取り消せるのは最後に出した案内の1件だけ（案内は次の案内に置き換わる）。それより前の依頼は「反映待ち」から取り消す。
/// [reported]は、項目を欄から外す報告のときに渡す（受け取られた後は「元に戻す」を聞く）。
/// [also]は、同じ操作で先に保存した依頼。「取り消す」で一緒に取り消す。
/// [undone]は、取り消せた後に行うこと。
void requestNotice(
  BuildContext context,
  HubController c,
  CaptureResult result,
  String saved, {
  ReportedItem? reported,
  List<CaptureResult> also = const [],
  Undone? undone,
}) {
  if (!result.saved) {
    notice(context, unsavedNotice);
    return;
  }
  if (!c.access.withdrawSupported) {
    notice(context, saved);
    return;
  }
  // 押すまでに画面が移っていることがあるため、画面の部品ではなく、アプリの土台の文脈で続ける。
  final root = Navigator.of(context, rootNavigator: true).context;
  final vault = c.location?.identity;
  final requests = [result.requestId, for (final r in also) r.requestId];
  var used = false;
  final shown = notice(
    context,
    saved,
    duration: undoNoticeDuration,
    action: (
      label: '取り消す',
      onPressed: () {
        // 同じ文は「…」の一覧にも出るため、2回押せないようにする。
        if (used || !root.mounted) return;
        used = true;
        guarded(root, () => _undo(root, c, vault, requests, reported, undone));
      },
    ),
  );
  // 次の操作を始めたら、この「取り消す」は下げる（保存を待つ間に、次の操作のつもりで前の操作を取り消さないように）。
  void next() {
    if (used || !c.saving) return;
    used = true;
    shown.close();
  }

  c.addListener(next);
  shown.closed.whenComplete(() => c.removeListener(next));
}

Future<void> _undo(
  BuildContext context,
  HubController c,
  String? vault,
  List<String> requests,
  ReportedItem? reported,
  Undone? undone,
) async {
  // 自動の読み込みなどと重なったら、終わるのを待ってから取り下げる。
  await c.whenIdle();
  if (!context.mounted || vaultSwitched(context, c, vault)) return;
  var withdrawn = 0, reportTaken = false;
  WithdrawUnsureError? unsure;
  // 確かに取り消せなかった失敗と、その依頼。
  Object? failure;
  String? failed;
  for (final (i, id) in requests.indexed) {
    // 前の依頼を取り消す間にVaultが切り替わっていたら、残りには触らない。
    if (i > 0 && vaultSwitched(context, c, vault)) {
      if (withdrawn > 0 || unsure != null) await undone?.call();
      return;
    }
    try {
      await c.withdrawRequest(id);
      withdrawn++;
    } catch (e) {
      if (e is WithdrawUnsureError) {
        unsure ??= e;
      } else if (failure == null) {
        (failure, failed) = (e, id);
      }
      // 項目を外す報告を取り消せなければ、一緒に送った依頼だけを取り消さない。
      if (reported != null && i == 0) {
        reportTaken = e is RequestTakenError;
        if (!context.mounted) return;
        break;
      }
    }
    if (!context.mounted) return;
  }
  // 取り消せていれば（消えたかもしれないときも）、読み直しの間にVaultが切り替わっていても、書いた文を戻して知らせる
  // （消したのに「止めました」と言わない）。
  final restored = withdrawn > 0 || unsure != null
      ? await undone?.call()
      : null;
  if (!context.mounted) return;
  if (failure == null && unsure == null) {
    notice(
      context,
      restored != null
          ? undoneNotice(restored)
          : reported == null
          ? '依頼を取り消しました。'
          : '取り消しました。「${clip(reported.shown, 40)}」は元の欄に戻りました。',
    );
    return;
  }
  if (unsure != null) {
    notice(
      context,
      unsureNotice(
        unsure,
        restored,
        taken: failure == null ? null : _whyLeft(failure),
        switched: c.location?.identity != vault,
      ),
    );
    return;
  }
  if (vaultSwitched(context, c, vault)) return;
  if (reported != null && reportTaken) {
    await _afterTaken(context, c, reported, vault);
    return;
  }
  final left = c.repository?.intake.where((s) => s.id == failed).firstOrNull;
  final reason =
      '${_whyLeft(failure!)}'
      '${failure is! RequestTakenError && left != null && c.canWithdraw(left) ? '「反映待ち」からも取り消せます。' : ''}';
  notice(
    context,
    withdrawn == 0
        ? reason
        : reported == null
        ? '一緒に送った依頼の一部だけを取り消しました。${restored ?? ''}残りの依頼: $reason'
        : '「${clip(reported.shown, 40)}」は元の欄に戻りましたが、一緒に送った依頼が残っています: $reason',
  );
}

String _whyLeft(Object failure) => failure is RequestTakenError
    ? takenNotice
    : HubController.message(failure);

/// 操作を始めたとき（[vault]）からVaultが切り替わっていたら、別のVaultへ依頼を書かずに知らせる。
bool vaultSwitched(BuildContext context, HubController c, String? vault) {
  if (c.location?.identity == vault) return false;
  notice(
    context,
    'Vaultが切り替わったため、ここで止めました。元のVaultを開いて、「反映待ち」かプロジェクトの画面から直してください。',
  );
  return true;
}

/// 項目を外す報告が受け取られた後。反映されていれば戻すかを聞き、まだなら反映を待って案内する。
Future<void> _afterTaken(
  BuildContext context,
  HubController c,
  ReportedItem reported,
  String? vault,
) async {
  final item = c.settledItem(reported.scope, reported.itemKey);
  if (item == null) {
    c.offerReopenWhenReflected(reported);
    notice(
      context,
      'Mac miniが既に受け取っているため、反映を待っています。反映されたら、ここに「元に戻す」を出します。',
      duration: undoNoticeDuration,
      // 反映が先に届いたら、この案内が消えるのを待たずに置き換える。
      automatic: true,
    );
    return;
  }
  if (!item.resolved) {
    notice(context, 'この項目は、もう元の欄に戻っています。');
    return;
  }
  final note = reopenNote(c.repository!, reported.scope, item);
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      title: const Text('元に戻す'),
      onClose: () => Navigator.pop(dialog, false),
      content: SizedBox(
        width: 520,
        child: Text(
          '${item.shown}\n\nMac miniが既に受け取っているため、依頼は取り消せません。代わりに、この項目を元の欄へ戻すよう依頼しますか。$note',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('undo-reopen'),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('戻す'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    await reopenReported(context, c, reported, vault: vault);
  }
}

/// 反映された項目を、元の欄へ戻すよう依頼する。[vault]は案内を出したときのVault。
Future<void> reopenReported(
  BuildContext context,
  HubController c,
  ReportedItem reported, {
  required String? vault,
}) => guarded(context, () async {
  await c.whenIdle();
  if (!context.mounted || vaultSwitched(context, c, vault)) return;
  final result = await c.requestItemResolution(
    reported.scope,
    reported.itemKey,
    'reopen',
  );
  if (context.mounted) {
    requestNotice(
      context,
      c,
      result,
      '「${clip(reported.shown, 40)}」を元の欄に戻すよう依頼しました。反映されると戻ります。',
    );
  }
});

/// 読み違いなどとして外した項目を戻すときに、一緒に元へ戻ること（読み直し・関連の変更）。ほかの項目では空。
String reopenNote(HubRepository repo, String scope, NowItemRef item) =>
    switch (item.exclusionReason) {
      'misread' => '「読み違い」として外したときの、メモの読み直しも元に戻ります。',
      'wrong-project'
          when scope != unassignedScope &&
              !repo.itemOwnedByProject(scope, item) =>
        '「別のプロジェクトの話」として外したときの、メモの読み直しと、このプロジェクトとの関連の変更も元に戻ります。',
      _ => '',
    };
