part of '../models.dart';

/// 「最近のメモ」の1行。[root]は元のメモ（並べる位置・日時・かごに使う）、[shown]は見せる文
/// （編集していれば最新の訂正、反映待ちの編集があればその文）。
class RecentMemo {
  const RecentMemo(this.root, this.shown);
  final HubRecord root, shown;

  /// 編集したメモか（反映待ちの編集を含む）。
  bool get edited => shown.id != root.id;
}

/// AIが作った記録（アイデア・知識）に、いつも付く注意。
const aiRecordWarning = 'AI生成の記録です。出典と未検証の内容を確認してください。';

// 記録を引く・束ねる（記録に聞く・検索の絞り込み・似ているアイデア・資料棚）。

/// 「記録に聞く」の答えの状態（本体のaskStatuses）。
const askStatusLabels = {
  'pending': '答え待ち',
  'answered': '答えあり',
  'not-found': '記録に見当たりませんでした',
  'unsupported': '根拠を確かめられる答えがありませんでした',
  'no-sources': '問いに近い記録がありませんでした',
  'failed': '答えを作れませんでした',
};

/// 答えを作れなかった（failed）理由のうち、本人が対処できるもの（本体のASK_ERROR_KINDS）。
const askFailureLabels = {
  'project-missing': '選んだプロジェクトが見つからなくなりました。選び直して聞き直してください',
};

/// 答えの状態の表示。答えを作れなかったときは、本人が対処できる理由を添える。
/// [askOff]は本体の設定で「記録に聞く」が無効か。無効の間、答え待ちの問いは本体が有効に戻すまで答えない。
String askAnswerStatus(AskAnswer answer, {bool askOff = false}) {
  if (answer.status == 'pending' && askOff) return askDisabledWaiting;
  final label = askStatusLabels[answer.status] ?? answer.status,
      reason = answer.status == 'failed'
          ? askFailureLabels[answer.error]
          : null;
  return reason == null ? label : '$label（$reason）';
}

/// 本体の設定で「記録に聞く」が無効の間、受け付け済みの問いに示す状態。本体は有効に戻すと答える。
const askDisabledWaiting = '答え待ち（本体で「AIに聞く」が無効になっています。有効に戻すと答えます）';

/// 答えの文と、その根拠（記録のIDと、記録からそのまま写した引用）。
class AskSentence {
  const AskSentence(this.text, this.evidence);
  final String text;
  final List<({String inputId, String quote})> evidence;
}

/// 本体が`90_system/answers/ASK-*.json`に書く、問いと答え。答えはAI生成・未検証。
class AskAnswer {
  const AskAnswer({
    required this.id,
    required this.status,
    required this.question,
    required this.askedAt,
    this.project,
    this.requestId,
    this.answeredAt,
    this.sentences = const [],
    this.candidates = const [],
    this.dropped = 0,
    this.error,
  });
  final String id, status, question;
  final String? project, requestId, error;
  final DateTime askedAt;
  final DateTime? answeredAt;
  final List<AskSentence> sentences;

  /// 根拠の候補としてモデルへ渡した記録のID（問いに近い順）。
  final List<String> candidates;
  final int dropped;
  bool get pending => status == 'pending';
}

/// 「記録に聞く」の問いの上限（本体のASK_QUESTION_CHARSと同じ）。
const askQuestionChars = 500;

/// 本体が答えた記録を残す日数（本体のASK_RETENTION_DAYSと同じ）。
const askRetentionDays = 30;

/// 「記録に聞く」の1件。この端末から送った問いは受付の状況（[request]）を持ち、答えが届けば[answer]を持つ。
class AskThread {
  const AskThread({
    required this.question,
    required this.at,
    this.project,
    this.request,
    this.answer,
  });
  final String question;
  final String? project;
  final DateTime at;
  final IntakeStatus? request;
  final AskAnswer? answer;
}

/// 検索の種類。本体の `ctx find --kind` と同じ名前。
/// referenceは記録の種類ではなく、整理でAIが参考資料に分類したメモ・作業要約（訂正を含む）に当たる。
/// doneは記録ではなく、完了・解決にした項目（[HubRepository.searchDone]で探す）。
const searchKinds = [
  'memo',
  'work-summary',
  'action',
  'correction',
  'idea',
  'knowledge',
  'now',
  'reference',
  'done',
];
const searchKindLabels = {
  'memo': 'メモ',
  'work-summary': 'AIの作業',
  'action': '足したやること',
  'correction': '訂正',
  'idea': 'アイデア',
  'knowledge': '知識',
  'now': '現状',
  'reference': '資料',
  'done': '片付けたこと',
};

/// 検索の絞り込み条件。本体の `ctx find` の --project・--kind・--tag・--since・--until・--sort に対応する。
class SearchFilter {
  const SearchFilter({
    this.project,
    this.kinds = const {},
    this.since,
    this.until,
    this.sort = 'relevance',
    this.tag,
  });
  final String? project;
  final Set<String> kinds;

  /// 本文にこの #タグ（比べる形。tags.dartの`tagKey`）を含むメモ・作業要約・訂正だけにする。#仕事 は #仕事/会議 も含む（本体の --tag と同じ）。
  final String? tag;
  final DateTime? since, until;

  /// relevance（一致数の多い順）またはnewest（新しい順）。検索語がなければ新しい順。
  final String sort;
  bool get active =>
      project != null ||
      kinds.isNotEmpty ||
      since != null ||
      until != null ||
      tag != null;
}

/// 本体が書く、似ているアイデアの未確認の組（90_system/idea-index.json）。
class IdeaCandidate {
  const IdeaCandidate(this.a, this.b, this.score, this.hashA, this.hashB);

  /// アイデアID（IDEA-…）。昇順。
  final String a, b;
  final double score;

  /// 本体が索引を作ったときのIDEAファイルのhash。束ねる依頼はこれに結び付ける。
  final String hashA, hashB;
  String other(String id) => id == a ? b : a;
  bool has(String id) => id == a || id == b;
}

/// 本人が束ねたアイデア。[ideas]の先頭が代表（元のメモが最も新しいもの）。
class IdeaGroup {
  const IdeaGroup(this.representative, this.ideas, this.links);
  final String representative;
  final List<String> ideas;

  /// 束をつないでいる、本人が束ねた組（ideaPairKey）。束から外すにはこの組を別の話にする。
  final Set<String> links;
  bool linksDirectly(String a, String b) => links.contains(ideaPairKey(a, b));
}

/// 似ているアイデアの判断（束ねる・別の話）の依頼の対象。
String ideaPairKey(String a, String b) =>
    a.compareTo(b) < 0 ? '$a/$b' : '$b/$a';
const ideaLinkActions = ['link', 'separate'];
final ideaIdPattern = RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$');

/// 資料の名前の文字数の上限（本体の`REFERENCE_TITLE_CHARS`）。本体が`intake-features.json`で示す値を優先する。
const referenceTitleChars = 100;

/// 資料の名前に秘密情報らしい文字列があるときの案内。
const referenceTitleSecretMessage =
    '資料の名前に秘密情報らしい文字列があります。名前はほかの端末やバックアップにも入るので、別の名前にしてください。';

/// 資料の名前として送れるか（1行・前後に空白なし・上限以内）。本体の検証と同じ規則。
bool validReferenceTitle(Object? value, {int max = referenceTitleChars}) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= max &&
    value.trim() == value &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value);

/// 本体が書く資料の一覧（90_system/references.json）の、資料棚に載る1件。新しい順に並ぶ。
/// [label]は資料棚に示す文（本人が付けた名前、なければAIの要約、AIが読み取る前は本文の1行目）。
class ReferenceEntry {
  const ReferenceEntry({
    required this.inputId,
    required this.label,
    required this.title,
    required this.aiSummary,
    required this.addedByPerson,
    this.markId,
    required this.unorganized,
    this.failed = false,
    required this.urls,
    required this.skippedUrls,
    this.file,
    required this.projects,
    required this.project,
    required this.corrected,
    required this.pendingCorrection,
    required this.occurredAt,
  });

  /// メモに添えたファイル（PDF・画像など）。なければnull。
  final HubFile? file;

  /// 元のメモ（訂正を除いた最初の入力）のID。
  final String inputId;
  final String label;

  /// 本人が付けた資料の名前。付けていなければnull。
  final String? title;

  /// AIの一行要約（未検証）。AIがまだ読み取っていなければnull。
  final String? aiSummary;

  /// 本人が資料にした（true）か、AIが参考資料に分類した（false）か。
  final bool addedByPerson;

  /// いま効いている本人の記録のID。AIの分類だけで載った資料ではnull。
  final String? markId;

  /// AIがまだ読み取っていない・読み取りに失敗した（本人が資料にしたメモだけがこの状態で載る）。
  final bool unorganized, failed;

  /// 本文から取り出したURL（http・httpsだけ。取得・確認はしていない）と、載せなかったURLの数。
  final List<String> urls;
  final int skippedUrls;

  /// 資料が載るプロジェクト（AIの関連候補を含む）と、本人が指定したプロジェクト。
  final List<String> projects;
  final String? project;
  final bool corrected, pendingCorrection;
  final DateTime? occurredAt;
}

/// 本人が資料棚から外した資料（外した日時の新しい順）。[title]は外す前に付けていた名前で、戻すときに使う。
class RemovedReference {
  const RemovedReference({
    required this.inputId,
    required this.label,
    required this.title,
    this.markId,
    this.file,
    required this.projects,
    required this.project,
    required this.removedAt,
    required this.occurredAt,
  });
  final String inputId, label;

  /// メモに添えたファイル。資料棚から外してもファイルとメモは残る。
  final HubFile? file;
  final String? title, project;

  /// 外した記録のID。
  final String? markId;
  final List<String> projects;
  final DateTime? removedAt, occurredAt;
}

/// 資料の一覧。[generatedAt]は本体が一覧を作った時刻、[marksThrough]は一覧に反映した記録の最新の作成時刻
/// （依頼が一覧に反映されたかの判断に使う。古い本体ではnullで、[generatedAt]で判断する）。
class ReferenceIndex {
  const ReferenceIndex({
    required this.generatedAt,
    this.marksThrough,
    required this.entries,
    required this.removed,
  });
  final DateTime generatedAt;
  final DateTime? marksThrough;
  final List<ReferenceEntry> entries;
  final List<RemovedReference> removed;
}
