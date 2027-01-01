import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart' show NowItemRef;
import '../core/rebase.dart' show LinesEdit;
import '../core/repository.dart';
import '../storage/capture_service.dart' show CaptureResult;
import 'notice.dart';
import 'parts.dart' show FormNote, showForm;
import 'save_checks.dart';
import 'undo.dart';

/// 保存できたか確かめていない操作が残っていて、いまは書いても送れないときの知らせ。
const uncertainFirst = '保存できたか確かめていない操作があります。「反映待ち」で確かめてから、もう一度開いてください。';

/// 送る前の確かめの結果。[value]は送る内容（伏せ字にしたもの、またはそのまま）、[problem]は、このままでは送れない訳。
/// どちらもなければ、「戻って直す」を選んだ。
typedef Checked<T> = ({T? value, String? problem});

/// 文を1つだけ書く内容[written]の、送る前の確かめ。書いた文[words]に秘密情報らしい文字列があれば知らせる。伏せ字にしたら、[put]で入れ
/// 替える。伏せ字にして長くなり、[fits]でなくなったら、[over]を訳にする。書いていなければ、そのまま送る。
Future<Checked<T>> checkWords<T>(
  BuildContext context,
  HubController c,
  T written,
  String? words, {
  required T Function(String words) put,
  required bool Function(String words) fits,
  required String over,
}) async {
  if (words == null) return (value: written, problem: null);
  final checked = await checkSecretsBeforeSave(
    context,
    words,
    secrets: c.repository?.secretPolicy,
  );
  if (checked == null) return (value: null, problem: null);
  return fits(checked)
      ? (value: put(checked), problem: null)
      : (value: null, problem: over);
}

/// 今の内容[now]が、書いたときに見ていた[seen]からも、書いた[next]からも変わっているときに、[sendWritten]の`since`に添える文
/// （書いた方を欄に残すので、別の端末などで書き直された方は、ここに出す）。
String rewrittenElsewhere(
  String label,
  String? seen,
  String? next,
  String? now,
) => now == null || now == seen || now == next ? '' : '$label: $now';

/// 項目[item]の、いまの記録。一覧になければ（片付いた・文が変わったなど）、画面を開いたときのもの。
NowItemRef latestItem(HubController c, String scope, NowItemRef item) =>
    c.repository?.itemsOf(scope)?.where((i) => i.key == item.key).firstOrNull ??
    item;

/// 1行に1つずつ書く内容に、見ていた行にはない、書いた行があるか（外しただけ・並べ替えただけなら、ない。[sendWritten]の`hasWords`）。
bool newWords(LinesEdit edit) =>
    edit.next.any((line) => !edit.seen.contains(line));

/// 書く欄のある小さな画面（[form]。`HubAlertDialog`で作り、書いた内容を渡して閉じる）を開き、書いた内容を送って、結果を「取り消す」と
/// 一緒に知らせる。保存できたら、送った内容を返す（やめた・保存できていなければnull）。
///
/// 書いた内容は、送り終えるか、本人が「やめる」を押すまで残す。送れなければ、訳を添えて、同じ内容のまま開き直す（そのまま閉じても、
/// 送ろうとした内容は残す）。保存している間に元の画面を離れたとき・保存できたかを確かめられなかったとき・送った依頼を取り消したときは、
/// 次に開いたときに戻す（[name]で見分ける。書くものの種類と相手。端末のメモリにだけ残す）。
///
/// [form]は開くたびに呼ぶので、中では、そのときの最新の記録から作る（渡されるのは、前に書いた内容）。今の内容を書き直す画面では、
/// 書いたときに見ていた内容も一緒に残し（`Edit`）、書き直した欄だけを、最新の内容に重ねて出す（`core/rebase.dart`。その間に別の端末で
/// 変えた欄を、知らずに戻さない）。送る依頼にも、見ていた内容を渡して、違っていれば断らせる。
/// [check]は、送る前の確かめ（秘密情報らしい文字列など）。[saved]は、送った内容から作る、結果の案内。
/// [hasWords]は、足した文か書き直した文を含むか。含まない内容（外すだけ・並べ替えるだけ・日付だけなど）は、送れなくても開き直さず、
/// 訳だけを知らせる。取り消した後に、次に開いたときにも戻さない（取り消したのに、また外した形で出てしまう）。
/// [since]は、前に書いた内容を戻したときの知らせに添える文（その後に、別の端末などで変わったことなど）。
/// [also]は、同じ内容から先に保存した依頼（「取り消す」で一緒に取り消す）。
/// [reported]は、項目を欄から外す報告のときの、その項目の文（[requestNotice]）。
Future<T?> sendWritten<T extends Object>(
  BuildContext context,
  HubController c, {
  required String name,
  required Widget Function(T? written) form,
  required Future<CaptureResult> Function(T value) send,
  required String Function(T value) saved,
  FutureOr<Checked<T>> Function(BuildContext context, T written)? check,
  bool Function(T written)? hasWords,
  String Function(T written)? since,
  List<CaptureResult> Function()? also,
  String? reported,
}) async {
  if (c.unconfirmed.isNotEmpty) {
    notice(context, uncertainFirst);
    return null;
  }
  final to = NoticeTarget(context),
      vault = c.location?.identity,
      // 書いている間に窓の幅が変わって、元の画面の部品がなくなっても、続けられるようにする。
      root = Navigator.of(
        context,
        rootNavigator: true,
      ).context;
  void keep(T written, {bool undone = false, String? operation}) =>
      c.keepWritten(vault, name, (
        written: written,
        undone: undone,
        operation: operation,
      ));
  // 送れなかった内容。
  T? written, unsent;
  String? note;
  var late = false;
  if (c.takeWritten<KeptForm<T>>(name) case final kept?
      when kept.operation == null ||
          await c.operationState(kept.operation!) == null) {
    written = kept.written;
    note =
        '${kept.undone ? '取り消した' : '送れなかった'}内容を戻しました。${since?.call(kept.written) ?? ''}';
  }
  while (true) {
    if (!root.mounted) return null;
    final before = written, left = unsent, page = form(before);
    var lost = false;
    final next = await showForm<T>(
      root,
      (_) => before == null
          ? page
          : FormNote(
              note,
              late: late,
              onLose: left == null ? null : () => lost = true,
              child: page,
            ),
    );
    if (next == null || !root.mounted) {
      if (left != null && !lost) {
        keep(left);
        to.say(keptNotice);
      }
      return null;
    }
    written = next;
    if (left != null) unsent = next;
    note = null;
    late = true;
    var value = next;
    if (check != null) {
      final checked = await check(root, next);
      if (checked.value case final ok?) {
        value = ok;
      } else {
        note = checked.problem;
        continue;
      }
    }
    final words = hasWords?.call(next) ?? true;
    try {
      await c.whenIdle();
      if (c.location?.identity != vault) {
        throw StateError('Vaultが切り替わったため、送っていません。');
      }
      final result = await send(value);
      if (words && !result.saved) keep(next, operation: result.operationId);
      to.show(
        (at) => requestNotice(
          at,
          c,
          result,
          saved(value),
          reported: reported,
          also: also?.call() ?? const [],
          undone: !words
              ? null
              : () {
                  keep(value, undone: true);
                  return wordsKept;
                },
        ),
      );
      return result.saved ? value : null;
    } catch (e) {
      if (!words) {
        to.failure(e);
        return null;
      }
      final why = HubController.message(e),
          moved = c.location?.identity != vault;
      if (!context.mounted || moved || c.repository == null) {
        keep(next);
        to.say('$why${moved ? '書いたことは、元のVaultで、もう一度開くと残っています。' : keptNotice}');
        return null;
      }
      unsent = next;
      note = '$why${since?.call(next) ?? ''}';
    }
  }
}

/// 送った依頼を、開いた画面の外（一覧の行など）から取り消したときに、書いた内容[written]を、次に[sendWritten]（[name]）で開いたときに
/// 戻す。取り消した案内に添える文を返す。
String keepUndone(HubController c, String? vault, String name, Object written) {
  c.keepWritten(vault, name, (written: written, undone: true, operation: null));
  return wordsKept;
}
