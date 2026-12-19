import 'package:unorm_dart/unorm_dart.dart' as unicode;

/// プロジェクトのキーワードの候補（本体の`packages/core/src/project-keyword-hints.ts`）。
/// 本人がプロジェクトを決めたメモのうち、名前・別名・キーワードが本文に出てこないもの（手がかりのないメモ）に繰り返し出る語を、
/// 本体がモデルを使わずに拾い、`90_system/project-keyword-hints.json`に書く。アプリはその一覧を読んで「呼び名とキーワード」に出し、
/// 本人が「加える」（定義の変更）か「候補にしない」（`keyword-hint-dismiss`）を選ぶ。AIは候補を作らず、自動では加えない。

/// 本体が書く候補の一覧の置き場。
const keywordHintsPath = '90_system/project-keyword-hints.json';

/// 語の上限の文字数（本体と同じ）。
const keywordHintTermChars = 100;

/// 語を比べる形（本体のnormalizeNameと同じ。NFKC・前後の空白・小文字）。
String keywordTermKey(String term) => unicode.nfkc(term).trim().toLowerCase();

/// 「候補にしない」で送れる語か（本体のkeywordHintTermSchemaと同じ。1〜100文字、制御文字・行区切りなし、前後の空白なし）。
bool validKeywordHintTerm(String term) =>
    term.isNotEmpty &&
    term.runes.length <= keywordHintTermChars &&
    term.trim() == term &&
    !RegExp(r'[\p{Cc}\u2028\u2029]', unicode: true).hasMatch(term);

/// 候補の1語。[memos]は手がかりのないメモのうちこの語が出たものの数、[others]はほかのプロジェクトのメモでの数。
class KeywordHint {
  const KeywordHint({
    required this.term,
    required this.memos,
    required this.others,
    required this.inputIds,
  });
  final String term;
  final int memos, others;

  /// 根拠のメモの入力ID（新しい順、10件まで）。
  final List<String> inputIds;
  String get key => keywordTermKey(term);
}

/// プロジェクトごとの候補。[hintless]は期間内の手がかりのないメモの数。
class ProjectKeywordHints {
  const ProjectKeywordHints({
    required this.projectId,
    required this.title,
    required this.hintless,
    required this.hints,
  });
  final String projectId, title;
  final int hintless;
  final List<KeywordHint> hints;
}

/// 本体が書く候補の一覧。候補のないプロジェクトは載らない。
class KeywordHints {
  const KeywordHints({
    required this.generatedAt,
    required this.windowDays,
    required this.minMemos,
    required this.projects,
  });
  final DateTime generatedAt;
  final int windowDays, minMemos;
  final Map<String, ProjectKeywordHints> projects;
}
