part of '../guided.dart';

// モデルが書いたまとめの検証と、保存するメモの本文（まとめ＋問答の記録）・metaの組み立て。

/// まとめの出力（JSON）を検証し、目的ごとの見出しのMarkdownにする。
String guidedSummary(GuidedPurpose purpose, String raw) {
  final Object? value;
  try {
    value = jsonDecode(raw);
  } on FormatException {
    throw const FormatException('JSONとして読めませんでした。');
  }
  if (value is! Map) throw const FormatException('JSONのobjectではありません。');
  // 保存するメモは本人のメモとして扱われる。AIの言葉が問答の記録や本人の入力、見出しに
  // 見えないよう、記録用の記号と見出しを拒んで作り直させる（問いの検証と同じ扱い）。
  void check(String heading, String text) {
    if (_markers.any(text.contains) || text.contains('問答の記録')) {
      throw FormatException('「$heading」に「→」「（選択）」「（自由入力）」「問答の記録」を使わないでください。');
    }
    if (text.startsWith('#')) {
      throw FormatException('「$heading」を見出し（#）で始めないでください。');
    }
  }

  final parts = <String>[];
  for (final s in purpose.sections) {
    final item = value[s.key];
    if (s.list) {
      final lines = [
        if (item is List)
          for (final e in item.take(10))
            if (_oneLine(e).isNotEmpty) _oneLine(e),
      ];
      if (lines.any((l) => l.length > 300)) {
        throw FormatException('「${s.heading}」の項目が長すぎます。');
      }
      for (final l in lines) {
        check(s.heading, l);
      }
      if (lines.isNotEmpty) {
        parts.add('## ${s.heading}\n${lines.map((l) => '- $l').join('\n')}');
      }
    } else {
      // 段落は1行に寄せる（改行で見出しや記録の行を作らせない）。
      final text = _oneLine(item);
      if (text.length > 1200) throw FormatException('「${s.heading}」が長すぎます。');
      check(s.heading, text);
      if (text.isEmpty && s.required) {
        throw FormatException('「${s.heading}」が空です。');
      }
      if (text.isNotEmpty) parts.add('## ${s.heading}\n$text');
    }
  }
  final text = parts.join('\n\n');
  if (text.length > guidedSummaryChars) {
    throw FormatException(
      'まとめ全体が$guidedSummaryChars字を超えています（${text.length}字）。',
    );
  }
  return text;
}

/// 問答の記録。AIの選択肢から選んだ答えと本人の言葉を区別し、このメモの原文として残す。
String guidedLog(
  GuidedSession s, {
  bool redact = false,
  SecretPolicy secrets = SecretPolicy.builtin,
}) {
  // 伏せるときは、きっかけ・問い・回答を1件ずつ伏せる。
  String show(String text) => redact ? secrets.redact(text) : text;
  final b = StringBuffer('## 問答の記録\n')
    ..write('選んで深掘り（${s.purpose.label}）で作成。選択肢はAIが作り、本人が選んだ。「」内は本人の入力。');
  if (s.seed.isNotEmpty) b.write('\nきっかけ: 「${show(_oneLine(s.seed))}」');
  for (final (i, step) in s.steps.indexed) {
    b.write(
      '\n${i + 1}. ${show(step.question.text)} → ${show(step.answer.display)}',
    );
  }
  return b.toString();
}

/// 保存するメモの本文。本人が直したまとめのあとに問答の記録を付ける。
/// [redact]なら、秘密情報らしい文字列を伏せ字にした本文を返す。
String guidedBody(
  String summary,
  GuidedSession s, {
  bool redact = false,
  SecretPolicy secrets = SecretPolicy.builtin,
}) {
  final head = redact ? secrets.redact(summary.trim()) : summary.trim();
  final log = guidedLog(s, redact: redact, secrets: secrets);
  final body = head.isEmpty ? log : '$head\n\n$log';
  if (!redact) return body;
  // 部分ごとに伏せたあと、組み立てた本文にもう一度当てる。まず1行ずつ（問答の記録の1行は
  // 問いと答えを並べるので、部分をまたぐ値がありうる）。保存前の確認は本文全体で探すので、
  // それでも残る（改行をまたぐ）一致があれば、全体を伏せる（伏せ字が後ろまで広がることがある）。
  final lines = secrets.redactLines(body);
  return secrets.find(lines).isEmpty ? lines : secrets.redact(lines);
}

/// メモに付けるmeta。本体の入力形式（キー100字・値2000字の文字列）に合わせる。
Map<String, String> guidedMeta(GuidedSession s) => {
  'capture_mode': 'guided',
  'guided_purpose': s.purpose.key,
  'guided_questions': '${s.steps.length}',
  'guided_model': (s.models.isEmpty ? {guidedModel} : s.models).join(','),
  'guided_context': s.contextLabel,
  'guided_context_project': ?s.contextProject,
};
