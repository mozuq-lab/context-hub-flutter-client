import 'json_record.dart';
import 'parser.dart' show inputIdPattern, projectIdPattern;
import 'secrets.dart' show SecretPolicy;

/// 1つのメモに混ざった話を、話ごとに分ける（本体の`packages/core/src/memo-splits.ts`・`memo-blocks.ts`）。
/// 分けた話は元のメモの一部をそのまま写した新しいメモになり、元のメモは原文のまま残る（分けている間は件数・一覧では数えない）。
/// 記録は`90_system/memo-splits/MSP-*.json`に追記され、元のメモごとに最後の記録を有効とする。依頼は`memo-split`。

const mixedMemosPath = '90_system/mixed-memos.json';
final memoSplitFilePattern = RegExp(
  r'^90_system/memo-splits/(MSP-[0-9A-HJKMNP-TV-Z]{26})\.json$',
);
final memoSplitIdPattern = RegExp(r'^MSP-[0-9A-HJKMNP-TV-Z]{26}$');
const memoSplitActions = ['split', 'undo', 'keep'];

// ---- 本文をまとまりに切る（本体のmemoBlocksと同じ規則。test/rule_cases_test.dartで突き合わせる） ----

/// 話を分けるときのまとまり（段落・見出し・いちばん外側の箇条書き1つ）。位置はUTF-16の単位で、終わりは含まない。
/// [joined]は、上のまとまりと空行を挟まずに続いているか（画面では同じ話として始める）。
typedef MemoBlock = ({int start, int end, bool joined});

final _bullet = RegExp(
  r'^([ \t\u3000]*)(?:[-*+][ \t]+|[・•◦‣]|\d{1,3}(?:[.)][ \t]+|[）．][ \t\u3000]*))\S',
);
final _heading = RegExp(r'^#{1,6}[ \t]');
final _fence = RegExp(r'^[ \t]*(?:```|~~~)');

/// JavaScriptのtrimEndと同じ範囲の空白（DartのtrimRightはU+0085も除くため、本体と結果が変わる）。
final _tail = RegExp(
  '[\t\n\u000B\f\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+\$',
);
int _width(String indent) => indent.runes.fold(
  0,
  (n, c) =>
      n +
      (c == 0x09
          ? 4
          : c == 0x3000
          ? 2
          : 1),
);

List<MemoBlock> memoBlocks(String text) {
  final blocks = <MemoBlock>[];
  ({int start, int end, bool joined, int? bullet})? open;
  var gap = true, fenced = false;
  void close() {
    if (open case final o?) {
      blocks.add((start: o.start, end: o.end, joined: o.joined));
    }
    open = null;
  }

  for (var at = 0; at < text.length;) {
    final next = text.indexOf('\n', at),
        stop = next == -1 ? text.length : next,
        line = text.substring(at, stop),
        body = line.replaceFirst(_tail, '');
    if (!fenced && body.isEmpty) {
      close();
      gap = true;
      at = stop + 1;
      continue;
    }
    final end = at + body.length,
        fence = _fence.hasMatch(line),
        bullet = fenced ? null : _bullet.firstMatch(line),
        indent = bullet == null ? 0 : _width(bullet[1]!);
    final o = open;
    // 箇条書きの中の字下げした箇条書きは、上の箇条書きの続き。
    if (!fenced &&
        (o == null ||
            _heading.hasMatch(line) ||
            (bullet != null && (o.bullet == null || indent <= o.bullet!)))) {
      close();
      open = (
        start: at,
        end: end,
        joined: !gap,
        bullet: bullet == null ? null : indent,
      );
    } else if (body.isNotEmpty) {
      open = (start: o!.start, end: end, joined: o.joined, bullet: o.bullet);
    }
    if (fence) fenced = !fenced;
    gap = false;
    at = stop + 1;
  }
  close();
  return blocks;
}

// ---- 分け方 ----

/// 分ける話の1つ。[project]がnullならプロジェクト未定（AIが関連候補を推定する）。
typedef MemoSplitPart = ({int start, int end, String? project});

/// 分け方が本体の検査を通るか。通らなければ、直し方の文。[compose]は、保存する前のメモを分けて送るとき。
String? memoSplitProblem(
  String text,
  List<MemoSplitPart> parts, {
  required int max,
  SecretPolicy? secrets,
  bool compose = false,
}) {
  if (parts.isEmpty) return '分ける話の行き先を選んでください。';
  if (parts.length > max) {
    return '一度に分けられるのは$maxつまでです。近い話を「前のまとまりと一緒にする」でまとめてください。';
  }
  if (parts.length == 1 &&
      (compose ||
          text.substring(parts.single.start, parts.single.end).trim() ==
              text.trim())) {
    return '全部が1つの話になっています。別の話の「前のまとまりと一緒にする」を外してください。';
  }
  // 伏せ字は本文の文字列で見つけるので、途中で分けると伏せられなくなる（本体も断る）。
  final found = secrets != null && secrets.usable
      ? secrets.find(text)
      : SecretPolicy.builtin.find(text);
  if (found.any(
    (s) => parts.any(
      (p) => [p.start, p.end].any((at) => at > s.start && at < s.end),
    ),
  )) {
    return memoSplitMessages['secret'];
  }
  return null;
}

/// 断られた理由の文（場合分けは、本体の`memoSplitMessage`と同じ）。
const memoSplitMessages = {
  'missing': '分けるメモが見つかりません。同期の後に読み直して、確かめてください。',
  'kind': '話ごとに分けられるのはメモだけです（AIの作業の記録・足したやること・気づきへの答えは分けられません）。',
  'changed': 'メモの本文が、分け方を選んだときから変わっています。読み直して、いまの本文で分け直してください。',
  'reference': '資料にしているメモは分けられません。資料から外してから分けてください（ファイルを添えたメモは分けられません）。',
  'part': 'このメモは、別のメモを分けてできたものです。もとのメモの「分けるのをやめる」から、分け直してください。',
  'already': 'このメモは既に話ごとに分けています。分け直すときは、先に分けるのをやめてください。',
  'range': '分ける範囲が本文と合いません。まとまりを選び直してください。',
  'secret': '秘密情報らしい文字列の途中では分けられません（分けると伏せられなくなるため）。前後のまとまりを同じ話にしてください。',
  'not-split': 'このメモは、いまは分けていません。読み直して確かめてください。',
};

// ---- 記録 ----

/// 分け方の記録1件。[parts]はsplitのとき、分けたメモの入力IDと行き先（本文に出てくる順）。
typedef MemoSplitRecord = ({
  String id,
  String inputId,
  String action,
  List<({String inputId, String? project})> parts,
});

MemoSplitRecord readMemoSplitRecord(JsonRecord r, String id) {
  r.requireVersion(1);
  r.check('id', r.str('id') == id, 'ファイル名の記録IDと違います');
  final action = r.oneOf('action', memoSplitActions);
  return (
    id: id,
    inputId: r.str('input_id', pattern: inputIdPattern),
    action: action,
    parts: [
      if (action == 'split')
        for (final p in r.records('parts', nonEmpty: true))
          (
            inputId: p.str('input_id', pattern: inputIdPattern),
            project: p.optStr('project_id', pattern: projectIdPattern),
          ),
    ],
  );
}

/// 今の分け方（本体の`memoSplitState`と同じ）。
class MemoSplitState {
  MemoSplitState([List<MemoSplitRecord> records = const []]) {
    final latest = <String, MemoSplitRecord>{};
    for (final r in [...records]..sort((a, b) => a.id.compareTo(b.id))) {
      latest[r.inputId] = r;
      ids.add(r.id);
    }
    for (final r in latest.values) {
      if (r.action != 'split') {
        kept.add(r.inputId);
        continue;
      }
      splits[r.inputId] = r;
      for (final p in r.parts) {
        parts[p.inputId] = r;
      }
    }
    for (final r in records) {
      for (final p in r.parts) {
        if (!parts.containsKey(p.inputId)) withdrawn[p.inputId] = r.inputId;
      }
    }
  }

  /// 分けている元のメモ→その記録、数えている分けたメモ→その記録。
  final Map<String, MemoSplitRecord> splits = {}, parts = {};

  /// 分けるのをやめたメモ→元のメモ（数えない）。
  final Map<String, String> withdrawn = {};

  /// 「このままでいい」と答えた、または分けるのをやめた元のメモ（「混ざっているかも」に出さない）。
  final Set<String> kept = {};

  /// 読んだ記録のID。
  final Set<String> ids = {};

  /// 件数・一覧で数えない入力か（元の入力で判断する）。分けている元のメモと、有効な記録に名前のない分けたメモ。
  bool hides(String rootId, {required bool fromSplit}) =>
      splits.containsKey(rootId) || (fromSplit && !parts.containsKey(rootId));
}

/// 「複数の話が混ざっているかもしれません」のメモ1件（2つ以上のプロジェクトに結び付いたメモ。本体が選ぶ）。
typedef MixedMemo = ({
  String inputId,
  String text,
  DateTime at,
  List<String> projects,
});

/// 本体の一覧を読む。[total]は、一覧の上限で切る前の件数。
({int total, List<MixedMemo> memos}) readMixedMemos(JsonRecord r) {
  r.requireVersion(1);
  return (
    total: r.integer('total', min: 0),
    memos: [
      for (final m in r.records('memos'))
        (
          inputId: m.str('input_id', pattern: inputIdPattern),
          text: m.str('text'),
          at: m.time('occurred_at'),
          projects: [
            for (final (i, p) in m.list('projects').indexed)
              p is String && projectIdPattern.hasMatch(p)
                  ? p
                  : m.fail('projects[$i]'),
          ],
        ),
    ],
  );
}
