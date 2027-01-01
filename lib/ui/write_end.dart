import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/memo_research.dart' show memoResearchMarker;
import '../storage/capture_service.dart' show CaptureResult;
import '../storage/draft_store.dart';
import 'notice.dart';
import 'parts.dart';
import 'undo.dart';

/// 「書く」の面を閉じたときの結果。
class WriteEnd {
  const WriteEnd({this.saved, this.tell, this.undone});

  /// 書いたものを残らず保存できたときの依頼（何件かに分けたときは、最後の1件）。
  final CaptureResult? saved;

  /// 閉じた後に、下の画面で出す案内。
  final void Function(BuildContext at)? tell;

  /// [saved]を取り消せた後に行うこと（書いた文を、書きかけへ戻す）。案内のほかからも取り消せるところ（「確認」の答え）で使う。
  final Undone? undone;
}

/// 書いた文を残して閉じるとき。
final writingKept = WriteEnd(tell: (at) => notice(at, keptNotice));

/// 書きかけ[key]に残して閉じるとき。端末のファイルに書き終わってから、どう残ったかを知らせる。
WriteEnd draftKept(DraftStore drafts, String key) => WriteEnd(
  tell: (at) async {
    final to = NoticeTarget(at), kept = await drafts.kept(key);
    to.say(
      !kept
          ? '端末に書き込めないので、書いたことは、アプリを開いている間だけ残ります。もう一度開くと、続きから書けます。'
          : drafts.crowded
          ? '$keptNotice書きかけが多いので、前のものは、アプリを開いている間だけ残ります。'
          : keptNotice,
    );
  },
);

/// 「書く」の面を開く（[builder]の中身は、`WriteFrame`で組み立てる）。閉じたら、その結果の案内を出して、結果を返す。
/// 保存している間に下の画面がなくなっても、移った先の画面で知らせる。
Future<WriteEnd?> openWriting(
  BuildContext context,
  WidgetBuilder builder,
) async {
  final to = NoticeTarget(context),
      end = await showDialog<WriteEnd>(
        context: context,
        barrierDismissible: false,
        useSafeArea: false,
        builder: builder,
      );
  if (end?.tell case final tell?) to.show(tell);
  return end;
}

/// [context]のある「書く」の面を、[end]を渡して閉じる。上に別の画面が重なっていれば、それは閉じずに、この面だけを外す。
void leaveWriting(BuildContext context, [WriteEnd? end]) {
  final route = ModalRoute.of<WriteEnd>(context);
  if (route == null || route.isCurrent) {
    Navigator.pop(context, end);
  } else if (route.isActive) {
    Navigator.removeRoute(context, route, end);
  }
}

/// 書きかけを端末に残さない設定で、書いたことのある面を閉じるときの、[askToLoseWriting]の訳。
const notKeptWriting = '書きかけを、この端末に残さない設定です。閉じると、書いたことは残りません。';

/// 端末に残さずに、次に「書く」を開いたときにだけ戻す文の名前（[HubController.keepWritten]の`what`）。[key]は書きかけの鍵。
String _writingName(String key) => 'write/$key';

/// [draft]を、端末に残さずに、次に「書く」を開いたときに戻すものに足す。前に足したものとつなげないときは、別に残す。
void keepWriting(
  HubController c,
  String? vault,
  String key,
  WritingDraft draft,
) {
  final name = _writingName(key),
      held = c.location?.identity == vault
          ? [...?c.takeWritten<List<WritingDraft>>(name)]
          : <WritingDraft>[];
  final both = held.isEmpty ? null : addWriting(held.last, draft);
  if (both != null) held.removeLast();
  c.keepWritten(vault, name, [...held, both ?? draft]);
}

/// [keepWriting]で残したものを、残した順に取り出す。
List<WritingDraft> takeWriting(HubController c, String key) => [
  ...?c.takeWritten<List<WritingDraft>>(_writingName(key)),
];

/// [draft]の前に、先に書いた文[before]を足したもの。つなげないときはnullを返し、1つずつ出す。
WritingDraft? addWriting(WritingDraft before, WritingDraft draft) {
  // やることや問答に別の文を混ぜない。メモでも、後の書きかけの行き先や資料の印を引き継げないものは分ける。
  if (before.way != null ||
      draft.way != null ||
      before.kind != draft.kind ||
      before.project != draft.project ||
      before.happenedOn != draft.happenedOn ||
      before.reference != draft.reference ||
      before.referenceTitle != draft.referenceTitle ||
      before.attachmentName != null ||
      draft.attachmentName != null ||
      // 最初の「調べて」の印は、つなぐと、後の文まで調べる文に入るか、途中へずれて効かなくなる。
      memoResearchMarker(before.text) != null ||
      memoResearchMarker(draft.text) != null) {
    return null;
  }
  final both = joinWriting(before.text, draft.text);
  return both.length > DraftStore.maxChars ? null : draft.withText(both);
}

/// 取り消した依頼に書いてあった文[draft]を、書きかけ[key]へ戻す（[Undone]の中身）。文をどうしたかを返す。
///
/// [vault]は、書いたときのVault。次の文を書き始めていれば、消さずに、その前に足す。書く画面を開いている間・書きかけを残さない設定・
/// 前の書きかけを読めないとき・保存を確かめていない書きかけがあるとき・長さや書き方の違いでつなげないときは、端末のファイルには書かずに、次に開いた
/// ときに戻す。[place]は、戻す先の名前（書いていたところと違うときに渡す）。
Future<String> putBackWriting(
  HubController c, {
  required String? vault,
  required String? key,
  required WritingDraft draft,
  String? place,
}) async {
  final file = draft.attachmentName == null ? '' : 'ファイルは、選び直してください。',
      kept = place == null ? wordsKept : '書いたことは、「$place」に残っています。';
  if (key == null) return '書いたことは、残っていません。';
  String keep() {
    keepWriting(c, vault, key, draft);
    return '$kept$file';
  }

  if (c.composing || !await c.drafts.enabled()) return keep();
  final now = await c.drafts.read(key);
  if (c.drafts.unreadable || draft.text.length > DraftStore.maxChars) {
    return keep();
  }
  if (now == null) {
    await c.drafts.write(key, draft);
    return '$kept$file';
  }
  final both = now.operationId == null ? addWriting(draft, now) : null;
  if (both == null) return keep();
  await c.drafts.write(key, both);
  return '書いたことは、${place == null ? '' : '「$place」の'}書きかけの前に足しました。$file';
}

/// 2つの文を、間を1行空けてつなぐ。
String joinWriting(String first, String second) => first.trim().isEmpty
    ? second
    : second.trim().isEmpty
    ? first
    : '${first.trimRight()}\n\n$second';
