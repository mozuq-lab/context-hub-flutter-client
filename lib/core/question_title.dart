import 'models.dart';
import 'parser.dart' show clip, plainText, sourceExcerpt;
import 'repository.dart';

/// 対象が前の文にありそうな言い回し。項目の照合・報告に使う原文とは分ける。
final _fragment = RegExp(
  r'^(?:あと[、 ]*|また[、 ]*)?(?:これ|それ|あれ|この|その|あの|両方|もっと|もう少し|いい感じに|どうにか|どうする|どうしたら|変えたい|直したい|見直したい|改善したい)',
);

/// もとの文の後半しかない読み取りに、同じメモの直前の文を補う。本人が足した問い・
/// 別の読み取り・本人が編集し直したメモは使わない。行の見出しだけで、項目の照合には使わない。
String? questionTitle(HubRepository repo, NowItemRef item) {
  if (item.section != 'open' ||
      item.action ||
      item.resolved ||
      repo.openReading(item)) {
    return null;
  }
  final shown = item.shown.trim();
  if (!_fragment.hasMatch(shown) ||
      (item.title != null && !_fragment.hasMatch(item.title!))) {
    return null;
  }
  final record = repo.inputRecord(item.inputId), policy = repo.secretPolicy;
  if (record == null ||
      record.origin != 'user-note' ||
      record.kind != 'memo' ||
      record.pending ||
      record.warnings.isNotEmpty ||
      !policy.usable ||
      repo.organizeSkipped(item.inputId) ||
      repo.correctionRequestIdForInput(item.inputId) != null ||
      (repo.correctionChainOf(record.id)?.last ?? record) != record) {
    return null;
  }

  // 抜粋の境目やMarkdownの印で秘密情報の一部だけが残らないよう、先に全文を確かめる。
  final memo = policy.redactLines(plainText(policy.redact(record.body)));
  final original = policy.redactLines(policy.redact(shown));
  final phrase = original.replaceFirst(RegExp(r'[。！？?]+$'), '');
  final at = memo.indexOf(phrase);
  // 一致しない・複数の箇所にあるときは言い換えを避け、もとの文と抜粋を区別する。
  if (at <= 0 || memo.lastIndexOf(phrase) != at) {
    final excerpt = sourceExcerpt(memo, original, size: 64);
    return excerpt.isEmpty || excerpt == original
        ? null
        : '$original（メモより「$excerpt」）';
  }

  final before = memo.substring(0, at).trimRight();
  final parts = before
      .split(RegExp(r'[。！？\n]+'))
      .where((s) => s.trim().isNotEmpty);
  if (parts.isEmpty) return null;
  final nearby = parts.last.trim();

  // 直前に「対象を」と書いた希望と、明記された2つの対象に対する「それぞれ」のずれ。
  // 対象を切り分けられない場合は言い換えず、元の文の抜粋と分かる形にする。
  final target = RegExp(r'^([^、,。！？]{2,35})を[、,]?$').firstMatch(nearby);
  if (target != null &&
      RegExp(r'^(?:いい感じに|もっと|もう少し)?(?:変えたい|改善したい|よくしたい)$').hasMatch(phrase)) {
    return '${target[1]}をどう改善するか';
  }
  final pair = RegExp(r'[「『]([^「『」』]{1,30})[」』]と[「『]([^「『」』]{1,30})[」』]')
      .firstMatch(nearby);
  final shifted = RegExp(
    r'^(?:あと[、 ]*)?それぞれの([^、。]{1,20})が(?:ちょっと|少し)?(?:ずれている|ズレている)$',
  ).firstMatch(phrase);
  if (pair != null &&
      shifted != null &&
      RegExp('[「『]').allMatches(nearby).length == 2) {
    return '『${pair[1]}』と『${pair[2]}』の${shifted[1]}のずれをどう直すか';
  }
  final quote = memo
      .substring(before.lastIndexOf(nearby), at)
      .replaceAll(RegExp(r'\s+'), ' ');
  final context = quote.length <= 48
      ? quote
      : '…${quote.substring(clip(quote, quote.length - 47).length)}';
  return 'メモより「$context${clip(original, 48)}${original.length > 48 ? '…' : ''}」';
}
