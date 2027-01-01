part of '../models.dart';

// 調べてまとめる（本体がOpenClawのエージェントにWebを調べさせ、資料の下書きを書かせる）。

/// 「調べてまとめる」の依頼の上限（本体のRESEARCH_QUESTION_CHARSと同じ）。
const researchQuestionChars = 500;

/// 本体が調べた結果を残す日数（本体のRESEARCH_RETENTION_DAYSと同じ）。
const researchRetentionDays = 30;

/// 本体の記録の上限（本体のresearchRecordSchemaと同じ）。題・本文・出典の題・URL・出典の数・記録の数。
const researchTitleChars = 60,
    researchReportChars = 16000,
    researchSourceTitleChars = 200,
    researchUrlChars = 2000,
    researchMaxWebSources = 20,
    researchMaxRecords = 20;

/// 資料として保存するメモの本文の上限（UTF-16の単位。メモの入力の上限と同じ）。
const researchMemoMaxChars = 8000;

/// 本体が、メモから頼んだ依頼の記録（`source`）に付ける出典（本体の`MEMO_RESEARCH_SOURCE`）。
const memoResearchSource = 'memo';

/// 調べてまとめるの状態（本体のresearchStatuses）。
const researchStatusLabels = {
  'pending': '調べ待ち',
  'done': '下書きあり',
  'failed': '調べられませんでした',
};

/// 調べられなかった（failed）理由（本体のRESEARCH_ERROR_KINDS）。
const researchFailureLabels = {
  'invalid-output': 'AIの応答の形が合いませんでした',
  'timeout': '時間内に終わりませんでした',
  'agent-error': 'AIの呼び出しに失敗しました',
  'tool-policy': '許していない道具が使われたため、結果を使いませんでした',
  'interrupted': '途中で止まりました',
  'project-missing': '選んだプロジェクトが見つからなくなりました。選び直して頼み直してください',
  'cancelled': '調べる前に取り消しました',
};

/// 記録との突き合わせができなかった理由（本体のRESEARCH_RECORDS_ERROR_KINDS）。下書きはWebの結果だけで届く。
const researchRecordsErrorKinds = {
  'invalid-output',
  'timeout',
  'prompt-too-large',
  'llm-error',
};

/// 本体の設定で「調べてまとめる」が無効の間、受け付け済みの依頼に示す状態。本体は有効に戻すと調べる。
const researchDisabledWaiting =
    '調べ待ち（本体で「調べてまとめる」が無効になっています。有効に戻すと調べます）';

/// 状態の表示。調べられなかったときは理由を添える。
String researchStatus(ResearchResult result, {bool researchOff = false}) {
  if (result.status == 'pending' && researchOff) return researchDisabledWaiting;
  // 本人が取り消したものは、失敗とは言わない。
  if (result.error == 'cancelled') return researchFailureLabels['cancelled']!;
  final label = researchStatusLabels[result.status] ?? result.status,
      reason = result.status == 'failed'
          ? researchFailureLabels[result.error]
          : null;
  return reason == null ? label : '$label（$reason）';
}

/// Webの出典（本体が確かめたのはURLの形だけ。開いて確かめる）。
typedef ResearchWebSource = ({String ref, String url, String title});

/// 記録との突き合わせに渡した本人の記録。[cited]は下書きの本文で参照されたもの。
typedef ResearchRecordSource = ({String ref, String inputId, bool cited});

/// 本体が`90_system/research/RSR-*.json`に書く、依頼と下書き。下書きはAI生成・未検証。
class ResearchResult {
  const ResearchResult({
    required this.id,
    required this.status,
    required this.question,
    required this.askedAt,
    this.project,
    this.useRecords = true,
    this.requestId,
    this.finishedAt,
    this.title = '',
    this.report = '',
    this.webSources = const [],
    this.recordSources = const [],
    this.recordsError,
    this.tools,
    this.model,
    this.error,
    this.source = '',
    this.attempts,
  });

  /// 調べ始めた回数（本体の記録の`attempts`）。調べている間と、途中で止まった後も`pending`のまま数が増える。
  /// 本体は、1回でも調べ始めた依頼の取り消しを断る。回数が分からないときはnullのままにする。
  final int? attempts;

  /// まだ調べ始めていない調べ待ちか（取り消せる）。
  bool get cancellable => pending && attempts == 0;
  final String id, status, question, title, report;

  /// 依頼の出典（本体の記録の`source`）。メモの最初の印から頼んだものは[memoResearchSource]。
  final String source;

  /// メモの最初の印から頼んだ依頼か。
  bool get fromMemo => source == memoResearchSource;
  final String? project, requestId, model, error;

  /// 記録との突き合わせができなかった理由。できた・しなかったときはnull。
  final String? recordsError;
  final bool useRecords;
  final DateTime askedAt;
  final DateTime? finishedAt;
  final List<ResearchWebSource> webSources;
  final List<ResearchRecordSource> recordSources;

  /// 使った道具。本体（OpenClaw）が報告しなかったときはnull。
  final List<String>? tools;
  bool get pending => status == 'pending';
  bool get done => status == 'done';

  /// Webの道具を使った記録があるか（報告がなければnull）。
  bool? get webUsed => tools?.any(
    (t) => t == 'web_search' || t == 'web_fetch' || t == 'browser',
  );
}

/// 「調べてまとめる」の1件。この端末から送った依頼は受付の状況（[request]）を持ち、結果が届けば[result]を持つ。
class ResearchThread {
  const ResearchThread({
    required this.question,
    required this.at,
    this.project,
    this.useRecords = true,
    this.request,
    this.result,
  });
  final String question;
  final String? project;
  final bool useRecords;
  final DateTime at;
  final IntakeStatus? request;
  final ResearchResult? result;
}

/// 下書きを資料として保存するときのメモの本文。下書きの後に出典と使った記録の一覧と依頼を付ける（本人が直してから保存する）。
/// 上限（UTF-16で[limit]単位）を超えるときは、出典などの一覧を残して下書きの後ろを切り、[clipped]をtrueにする。
({String text, bool clipped}) researchMemo(
  ResearchResult r, {
  int limit = researchMemoMaxChars,
}) {
  final tail = StringBuffer();
  if (r.webSources.isNotEmpty) {
    tail.write('\n\n## 出典\n');
    for (final s in r.webSources) {
      final title = s.title.trim().isEmpty ? s.url : s.title.trim();
      tail.write('- [${s.ref}] $title <${s.url}>\n');
    }
  }
  final cited = r.recordSources.where((s) => s.cited).toList();
  if (cited.isNotEmpty) {
    tail.write(r.webSources.isEmpty ? '\n\n' : '\n');
    tail.write('## 使った記録\n');
    for (final s in cited) {
      tail.write('- [${s.ref}] ${s.inputId}\n');
    }
  }
  tail.write(
    '\n（「調べてまとめる」でAIが書いた下書きを、本人が確かめて保存。依頼: ${r.question.replaceAll(RegExp(r'\s+'), ' ').trim()}）',
  );
  final report = r.report.trim(), end = tail.toString().trimRight();
  final whole = '$report$end'.trim();
  if (whole.length <= limit) return (text: whole, clipped: false);
  const cut = '\n\n（長いため、ここから後ろを切りました）';
  final room = limit - end.length - cut.length;
  // 一覧だけで上限に近いときは、全体を上限で切る。
  if (room < 200) return (text: clipUnits(whole, limit), clipped: true);
  return (text: '${clipUnits(report, room).trimRight()}$cut$end'.trim(), clipped: true);
}

/// [researchMemo]の本文。
String researchMemoText(ResearchResult r) => researchMemo(r).text;

/// 資料として保存するメモに添える補足（どの調べた結果から作ったか）。
Map<String, String> researchMemoMeta(ResearchResult r) => {
  'capture_mode': 'research',
  'research_id': r.id,
};

/// 開けるWebのURL（http/httpsで、ホストがあり、ユーザー名などと空白を含まないもの）。
bool isWebUrl(String url) {
  if (url.isEmpty || url.length > researchUrlChars || RegExp(r'\s').hasMatch(url)) {
    return false;
  }
  final uri = Uri.tryParse(url);
  return uri != null &&
      ['http', 'https'].contains(uri.scheme) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}
