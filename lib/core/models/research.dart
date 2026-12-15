part of '../models.dart';

// 調べてまとめる（本体がOpenClawのエージェントにWebを調べさせ、資料の下書きを書かせる）。

/// 「調べてまとめる」の依頼の上限（本体のRESEARCH_QUESTION_CHARSと同じ）。
const researchQuestionChars = 500;

/// 本体が調べた結果を残す日数（本体のRESEARCH_RETENTION_DAYSと同じ）。
const researchRetentionDays = 30;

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
};

/// 本体の設定で「調べてまとめる」が無効の間、受け付け済みの依頼に示す状態。本体は有効に戻すと調べる。
const researchDisabledWaiting =
    '調べ待ち（本体で「調べてまとめる」が無効になっています。有効に戻すと調べます）';

/// 状態の表示。調べられなかったときは理由を添える。
String researchStatus(ResearchResult result, {bool researchOff = false}) {
  if (result.status == 'pending' && researchOff) return researchDisabledWaiting;
  final label = researchStatusLabels[result.status] ?? result.status,
      reason = result.status == 'failed'
          ? researchFailureLabels[result.error]
          : null;
  return reason == null ? label : '$label（$reason）';
}

/// Webの出典（本体が確かめたのはURLの形だけ。開いて確かめる）。
typedef ResearchWebSource = ({String ref, String url, String title});

/// エージェントへ渡した本人の記録。[cited]は下書きの本文で参照されたもの。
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
    this.tools,
    this.model,
    this.error,
  });
  final String id, status, question, title, report;
  final String? project, requestId, model, error;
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

/// 下書きを資料として保存するときのメモの本文。下書きの後に出典と渡した記録の一覧を付ける（本人が直してから保存する）。
String researchMemoText(ResearchResult r) {
  final b = StringBuffer(r.report.trim());
  if (r.webSources.isNotEmpty) {
    b.write('\n\n## 出典\n');
    for (final s in r.webSources) {
      final title = s.title.trim().isEmpty ? s.url : s.title.trim();
      b.write('- [${s.ref}] $title <${s.url}>\n');
    }
  }
  final cited = r.recordSources.where((s) => s.cited).toList();
  if (cited.isNotEmpty) {
    b.write(r.webSources.isEmpty ? '\n\n' : '\n');
    b.write('## 使った記録\n');
    for (final s in cited) {
      b.write('- [${s.ref}] ${s.inputId}\n');
    }
  }
  b.write(
    '\n（「調べてまとめる」でAIが書いた下書きを、本人が確かめて保存。依頼: ${r.question.replaceAll(RegExp(r'\s+'), ' ').trim()}）',
  );
  return b.toString().trim();
}

/// 資料として保存するメモに添える補足（どの調べた結果から作ったか）。
Map<String, String> researchMemoMeta(ResearchResult r) => {
  'capture_mode': 'research',
  'research_id': r.id,
};

/// 開けるWebのURL（http/httpsで、ホストがあるもの）。
bool isWebUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      ['http', 'https'].contains(uri.scheme) &&
      uri.host.isNotEmpty;
}
