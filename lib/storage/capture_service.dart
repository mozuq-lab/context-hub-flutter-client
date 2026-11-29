import 'dart:async';
import 'dart:convert';
import '../core/happened.dart';
import '../core/people.dart';
import '../core/models.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/review_candidates.dart';
import '../core/parser.dart';
import '../core/preferences.dart';
import '../core/attachments.dart' as attachments;
import 'vault_access.dart';

class CaptureDraft {
  const CaptureDraft({
    required this.operationId,
    required this.text,
    this.kind = 'memo',
    this.project,
    this.gitDraftId,
    this.gitDraftHash,
    this.meta,
    this.happenedOn,
    this.maxBackdateDays = defaultMaxBackdateDays,
    this.continues,
    this.reference = false,
    this.referenceTitle,
    this.referenceTitleMax = referenceTitleChars,
    this.attachment,
    this.attachmentMaxBytes = 0,
    this.fileNameMaxBytes = attachments.fileNameMaxBytes,
  });
  final String operationId;

  /// メモに添えるファイル（名前は本体の規則で整えたもの）。資料として保存するメモにだけ付け、対応した本体にだけ送る。
  /// 保存のときに`Input/files/<受付ID>`へ写してから依頼を書く。
  final PickedAttachment? attachment;

  /// 添えられるファイルの大きさとファイル名の上限。本体が`intake-features.json`で示す値を渡す。
  final int attachmentMaxBytes, fileNameMaxBytes;

  /// 資料として保存する（AIの分類に関係なく資料棚に載せる）。対応した本体にだけ送る。
  final bool reference;

  /// 資料として保存するときに本人が付けた資料の名前。空ならAIの要約を資料の名前にする。
  final String? referenceTitle;

  /// 資料の名前の上限。本体が`intake-features.json`で示す値を渡す。
  final int referenceTitleMax;

  /// 続きとして書いたときの前のメモの入力ID（訂正を除いた元の入力）。対応した本体にだけ送る。
  final String? continues;

  /// 出来事の日付をさかのぼれる日数。本体が`intake-features.json`で示す値（画面で選べる範囲と同じ）を渡す。
  final int maxBackdateDays;

  /// 本人が選んだ出来事の日付（YYYY-MM-DD）。今日のことならnull。対応した本体にだけ送る。
  final String? happenedOn;
  final String text;
  final String kind;
  final String? project;

  /// 入力に付ける補足（選んで深掘りの目的・問数など）。作業記録の下書きの入力とは同時に使わない。
  final Map<String, String>? meta;

  /// 作業記録の下書きから作った入力なら、その下書きID。本体は使用済みとして扱う。
  final String? gitDraftId;

  /// 本人が確認した下書きのhash。本体は一致するときだけ下書きを使用済みにする。
  final String? gitDraftHash;
}

/// アプリで編集した名前・別名・キーワード（と望む結果）。整えた値を持ち、上限は本体と同じにする。
class ProjectDefinitionDraft {
  ProjectDefinitionDraft({
    required String title,
    required List<String> aliases,
    required List<String> keywords,
    String? outcome,
    this.outcomeLimits,
  }) : title = _clean(title),
       aliases = normalizeTerms(aliases),
       keywords = normalizeTerms(keywords),
       rawOutcome = outcome,
       outcome = outcome == null ? null : normalizeProjectOutcome(outcome);
  final String title;
  final List<String> aliases, keywords;

  /// 変更後の望む結果（正規化した文。空文字は外す）。nullなら送らず、本体は今の望む結果を保つ。
  final String? outcome;

  /// 入力のままの望む結果（使えない文字の確認に使う）。
  final String? rawOutcome;

  /// 本体が示した望む結果の上限（`intake-features.json`の`project_outcome`）。
  final ({int maxChars, int maxLines})? outcomeLimits;
  static const maxTerms = 50, maxTermChars = 100, maxTitleChars = 200;

  static String _clean(String value) =>
      value.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();

  /// 前後の空白を除き、空の語と大文字小文字だけが違う重複を除く（全角・半角の違いは本体がまとめる）。
  static List<String> normalizeTerms(List<String> values) {
    final seen = <String>{}, result = <String>[];
    for (final value in values) {
      final term = _clean(value);
      if (term.isEmpty || !seen.add(term.toLowerCase())) continue;
      result.add(term);
    }
    return result;
  }

  /// 上限を超えていれば利用者向けの説明。問題がなければnull。
  String? get problem {
    if (title.isEmpty || title.length > maxTitleChars) {
      return '名前は1〜$maxTitleChars文字で入力してください。';
    }
    for (final (label, list) in [('別名', aliases), ('キーワード', keywords)]) {
      if (list.length > maxTerms) return '$labelは$maxTerms件までにしてください。';
      if (list.any((t) => t.length > maxTermChars)) {
        return '$labelは1件$maxTermChars文字までにしてください。';
      }
    }
    if (outcome case final text?) {
      final limits =
          outcomeLimits ??
          (maxChars: projectOutcomeChars, maxLines: projectOutcomeMaxLines);
      if (RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]')
          .hasMatch(rawOutcome ?? '')) {
        return '望む結果に使えない文字が含まれています。';
      }
      if (text.length > limits.maxChars ||
          (text.isEmpty ? 0 : text.split('\n').length) > limits.maxLines) {
        return '望む結果は${limits.maxChars}文字・${limits.maxLines}行までにしてください。';
      }
    }
    return null;
  }

  /// 本体が「変更がない」とする内容か。望む結果は、送るときだけ今の文を整えたものと比べる（本体と同じ）。
  bool sameAs(HubProject project) =>
      title == project.title &&
      listEquals(aliases, project.aliases) &&
      listEquals(keywords, project.keywords) &&
      (outcome == null ||
          outcome == normalizeProjectOutcome(project.outcome ?? ''));

  static bool listEquals(List<String> a, List<String> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

class CaptureResult {
  const CaptureResult(this.operationId, this.requestId, this.state);
  final String operationId;
  final String requestId;
  final String state;
  bool get saved => state == 'saved';
}

/// この端末が取り下げた（Inputから消した）依頼。受付の記録が後から同期されてきたら「間に合わなかった」と示すために、
/// しばらく端末のアプリ専用領域（`withdrawn.json`）に残す。Vaultには書かない。
class WithdrawnRequest {
  const WithdrawnRequest({
    required this.requestId,
    required this.operationId,
    required this.rootHash,
    required this.title,
    required this.at,
  });
  final String requestId, operationId, rootHash, title;

  /// 取り下げた日時。
  final DateTime at;

  /// 残す題名は200字まで（サロゲートペアを分けない）。
  static String clip(String title) => title.runes.length > 200
      ? String.fromCharCodes(title.runes.take(200))
      : title;

  Map<String, Object> toJson() => {
    'requestId': requestId,
    'operationId': operationId,
    'rootHash': rootHash,
    'title': title,
    'at': at.toUtc().toIso8601String(),
  };

  static WithdrawnRequest? fromJson(Object? value) {
    if (value
        case {
          'requestId': final String requestId,
          'operationId': final String operationId,
          'rootHash': final String rootHash,
          'title': final String title,
          'at': final String at,
        }
        when RegExp(r'^REQ-[a-f0-9]{32}$').hasMatch(requestId) &&
            requestId == 'REQ-${operationId.replaceAll('-', '')}' &&
            RegExp(r'^[a-f0-9]{64}$').hasMatch(rootHash) &&
            DateTime.tryParse(at) != null) {
      return WithdrawnRequest(
        requestId: requestId,
        operationId: operationId,
        rootHash: rootHash,
        title: clip(title),
        at: DateTime.parse(at),
      );
    }
    return null;
  }
}

/// 取り下げた依頼を残す件数と日数。受付の記録が同期されてくるまでの間だけ使う。
const withdrawnKeep = 50, withdrawnKeepDays = 30;

class _CaptureQueue {
  Future<void> tail = Future.value();
}

class CaptureService {
  CaptureService(this.access, this.location);
  final VaultAccess access;
  final VaultLocation location;
  static final _queues = Expando<_CaptureQueue>();

  /// 保存を確かめた（saved）journalの名前。journalはこのアプリだけが書き、書くときはここから
  /// 外すので、一度検証したものは再読込のたびに読み直さない（journalは消さずに残るため、
  /// 読み直すと保存の数だけネイティブ呼び出しが増える）。アプリを起動し直すと1回ずつ検証する。
  static final _savedJournals = Expando<Set<String>>();
  Set<String> get _saved => _savedJournals[access] ??= <String>{};
  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  );
  Future<T> _serial<T>(Future<T> Function() action) {
    final queue = _queues[access] ??= _CaptureQueue();
    final next = queue.tail.then((_) => action());
    queue.tail = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return next;
  }

  /// 書き終える前に止まったjournal（空・NULと空白だけ）。以前のAndroidは最終名へ直接書いており、
  /// 作成とfsyncの間で止まるとこの形で残った。Inputへの書込はjournalのfsyncが終わってから行うため、
  /// この操作は何も送っていない。新規保存を止めず、同じ操作IDで書き直せる。
  static bool _incomplete(String raw) =>
      raw.replaceAll(RegExp(r'[\s\u0000]'), '').isEmpty;

  Future<Map<String, dynamic>> _journal(String name) async =>
      await _readJournal(name) ??
      (throw StateError(
        '保存確認情報（${_requestOf(name)}）が書き終わっていません。この操作は保存されていません。',
      ));

  static String _requestOf(String name) =>
      'REQ-${name.replaceFirst(RegExp(r'\.json$'), '').replaceAll('-', '')}';

  /// journalを読む。書き終える前に止まったもの（[_incomplete]）はnull。壊れていればStateError。
  Future<Map<String, dynamic>?> _readJournal(String name) async {
    final valid =
        _uuid.hasMatch(name.replaceFirst(RegExp(r'\.json$'), '')) &&
        name.endsWith('.json');
    try {
      if (!valid) throw const FormatException();
      final raw = await access.readState(name);
      if (raw == null || raw.length > 8192) {
        throw const FormatException();
      }
      if (_incomplete(raw)) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['version'] != 1 ||
          '${j['operationId']}.json' != name ||
          !_uuid.hasMatch(j['operationId'] as String) ||
          j['requestId'] !=
              'REQ-${(j['operationId'] as String).replaceAll('-', '')}' ||
          !['saved', 'uncertain', 'prepared'].contains(j['state']) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['rootHash'] as String) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['fingerprint'] as String) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['rawHash'] as String) ||
          DateTime.tryParse(j['occurredAt'] as String) == null) {
        throw const FormatException();
      }
      if (j['state'] == 'saved') _saved.add(name);
      return j;
    } catch (_) {
      // どの操作の記録かを示し、Vaultの受付状況で同じREQ IDを確かめられるようにする。
      throw StateError(
        '保存確認情報${valid ? '（${_requestOf(name)}）' : ''}が壊れています。新規保存を停止しました。アプリ専用領域のバックアップを保持して復旧してください。',
      );
    }
  }

  /// 操作journalとして扱わない状態ファイル。
  static const nonJournalStates = {
    'settings.json',
    'drafts.json',
    'guided.json',
    'basket.json',
    'templates.json',
    'withdrawn.json',
  };
  Future<List<String>> _journalNames() async => [
    for (final name in await access.listJournals())
      if (!nonJournalStates.contains(name)) name,
  ];

  Future<void> _checkJournals() async {
    for (final name in await _journalNames()) {
      if (_saved.contains(name)) continue;
      await _readJournal(name);
    }
  }

  Future<CaptureResult> _confirm(Map<String, dynamic> j) async {
    if (j['rootHash'] != digest(location.identity)) {
      throw StateError('この操作は別のVaultに属しています。元のVaultを選択してください。');
    }
    var state = 'uncertain';
    try {
      final raw = await access.readRequest(location, j['requestId'] as String);
      if (raw != null && digest(raw) == j['rawHash']) {
        state = 'saved';
      }
    } catch (_) {
      /* 不明な結果は再送しない。 */
    }
    j['state'] = state;
    _saved.remove('${j['operationId']}.json');
    try {
      await access.writeState('${j['operationId']}.json', jsonEncode(j));
    } catch (_) {
      state = 'uncertain';
    }
    return CaptureResult(j['operationId'], j['requestId'], state);
  }

  Future<CaptureResult> save(CaptureDraft draft) => _serial(() async {
    if (!_uuid.hasMatch(draft.operationId) ||
        draft.text.trim().isEmpty ||
        draft.text.length > 8000 ||
        utf8.encode(draft.text).length > 32000 ||
        !['memo', 'work-summary'].contains(draft.kind) ||
        (draft.project != null && !projectIdPattern.hasMatch(draft.project!)) ||
        (draft.gitDraftId != null &&
            !RegExp(
              r'^GDR-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(draft.gitDraftId!)) ||
        (draft.gitDraftId != null) != (draft.gitDraftHash != null) ||
        (draft.gitDraftHash != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(draft.gitDraftHash!)) ||
        (draft.meta != null && !_validMeta(draft.meta!, draft.gitDraftId)) ||
        (draft.continues != null &&
            (!inputIdPattern.hasMatch(draft.continues!) ||
                draft.gitDraftId != null ||
                draft.kind == 'action'))) {
      throw const FormatException('本文は1〜8000文字、種別とprojectは有効な値を指定してください。');
    }
    if (draft.referenceTitle != null &&
        (!draft.reference ||
            !validReferenceTitle(
              draft.referenceTitle,
              max: draft.referenceTitleMax,
            ))) {
      throw FormatException(
        '資料の名前は1行・${draft.referenceTitleMax}文字以内で、前後に空白を付けずに書いてください。',
      );
    }
    final file = draft.attachment;
    if (file != null &&
        (draft.kind != 'memo' ||
            !draft.reference ||
            draft.gitDraftId != null ||
            !attachments.validFileName(
              file.name,
              maxBytes: draft.fileNameMaxBytes,
            ))) {
      throw const FormatException('ファイルは、資料として保存するメモにだけ添えられます。');
    }
    if (file != null &&
        (file.bytes < 1 || file.bytes > draft.attachmentMaxBytes)) {
      throw FormatException(
        file.bytes < 1
            ? '空のファイルは添えられません。'
            : 'ファイルが大きすぎます（上限${attachments.fileLimitLabel(draft.attachmentMaxBytes)}）。',
      );
    }
    // 本体の対応表と同じ範囲（1〜3650日）に収める。
    final maxDays = draft.maxBackdateDays.clamp(1, 3650);
    if (draft.happenedOn != null &&
        !validHappenedOn(draft.happenedOn, maxDays: maxDays)) {
      throw FormatException('出来事の日付は、昨日から$maxDays日前までの日を選んでください。');
    }
    // 本体の入力形式と同じく、キーの順を固定して記録とfingerprintを決める。
    final meta = draft.meta == null
        ? null
        : {
            for (final k in draft.meta!.keys.toList()..sort())
              k: draft.meta![k]!,
          };
    return _saveRequest(
      draft.operationId,
      digest(
        jsonEncode([
          draft.text,
          draft.kind,
          draft.project,
          if (draft.gitDraftId != null) draft.gitDraftId,
          if (draft.gitDraftHash != null) draft.gitDraftHash,
          if (meta != null)
            [
              for (final e in meta.entries) [e.key, e.value],
            ],
          if (draft.happenedOn != null) ['happened_on', draft.happenedOn],
          if (draft.continues != null) ['continues', draft.continues],
          if (draft.reference) ['reference', draft.referenceTitle],
          if (file != null) ['attachment', file.name, file.bytes],
        ]),
      ),
      {
        'operation': 'capture',
        'kind': draft.kind,
        if (draft.project != null) 'project': draft.project,
        'tool': 'context-hub-client',
        if (draft.gitDraftId != null)
          'meta': {
            'git_draft': draft.gitDraftId,
            'git_draft_hash': draft.gitDraftHash,
          }
        else
          'meta': ?meta,
        'happened_on': ?draft.happenedOn,
        'continues': ?draft.continues,
        if (draft.reference) 'reference': true,
        'reference_title': ?draft.referenceTitle,
      },
      draft.text,
      // ファイルは依頼より先にInput/filesへ写す（本体はファイルが届くまで依頼を保留する）。
      // 写した後・確認情報を書く前に止まると、依頼のないファイルが残る（本体は依頼のないファイルを使わない）。
      stage: file == null
          ? null
          : (requestId) async {
              final staged = await access.stageAttachment(
                location,
                requestId,
                file,
                maxBytes: draft.attachmentMaxBytes,
              );
              if (staged.bytes < 1 || staged.bytes > draft.attachmentMaxBytes) {
                throw StateError('ファイルの大きさが変わりました。選び直してください。');
              }
              return {
                'attachment': {
                  'name': file.name,
                  'bytes': staged.bytes,
                  'sha256': staged.sha256,
                },
              };
            },
    );
  });

  /// metaは本体の入力形式（キー100字・値2000字の文字列）に収め、本体が意味を持つ下書きのキーは使わない。
  static bool _validMeta(Map<String, String> meta, String? gitDraftId) =>
      gitDraftId == null &&
      meta.isNotEmpty &&
      meta.length <= 20 &&
      meta.entries.every(
        (e) =>
            RegExp(r'^[a-z][a-z0-9_]{0,99}$').hasMatch(e.key) &&
            !e.key.startsWith('git_draft') &&
            e.value.isNotEmpty &&
            e.value.length <= 2000,
      );

  /// 本人が決めた行動を、モデルを通さずにプロジェクトの「次の一手」へ載せる依頼（capture・kind: action）。
  /// [projectId]が[unassignedScope]ならプロジェクトを付けず、プロジェクト未定の次の一手に載せる。
  /// [from]はAIが読み取った行を行動にしたときの元の行。本文は本人が確かめた1行の文面。作業ツールは付けない。
  /// [effort]と[contexts]は、追加と一緒に付ける手間の目安と場所・道具の札（対応した本体だけに送る）。
  Future<CaptureResult> saveAction(
    String operationId,
    String projectId,
    String text, {
    ActionSource? from,
    String? effort,
    List<String>? contexts,
    String? due,
    RepeatRule? repeat,
  }) => _serial(() async {
    final unassigned = projectId == unassignedScope;
    if (!_uuid.hasMatch(operationId) ||
        (!unassigned && !projectIdPattern.hasMatch(projectId)) ||
        !validActionText(text) ||
        (effort != null && !itemEfforts.contains(effort)) ||
        (contexts != null && !validContextTags(contexts)) ||
        (due != null && !validScheduleDate(due)) ||
        // 繰り返しは期日があるときだけ付けられる。
        (repeat != null && (due == null || !repeat.wellFormed)) ||
        (from != null &&
            (!inputIdPattern.hasMatch(from.inputId) ||
                from.text.isEmpty ||
                from.text.length > 2000 ||
                (from.key != null &&
                    !RegExp(r'^[a-f0-9]{64}$').hasMatch(from.key!))))) {
      throw const FormatException(
        '行動は1行・$actionTextChars文字以内で入力し、プロジェクトを選んでください。',
      );
    }
    return _saveRequest(
      operationId,
      digest(
        jsonEncode([
          'action',
          projectId,
          text,
          if (from != null) [from.inputId, from.text, from.key],
          if (effort != null || contexts != null) [effort, contexts],
          if (due != null) [due, repeat?.toJson()],
        ]),
      ),
      {
        'operation': 'capture',
        'kind': 'action',
        if (!unassigned) 'project': projectId,
        'effort': ?effort,
        'contexts': ?contexts,
        'due': ?due,
        'repeat': ?repeat?.toJson(),
        if (from != null)
          'meta': {
            'action_from_input': from.inputId,
            'action_from_text': from.text,
            'action_from_key': ?from.key,
          },
      },
      text,
    );
  });

  /// 原文を残したまま、訂正チェーンの最新の入力（targetId）を訂正する依頼。本文は訂正後の全文。
  Future<CaptureResult> saveCorrection(
    String operationId,
    String targetId,
    String text,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(targetId) ||
        text.trim().isEmpty ||
        text.length > 8000 ||
        utf8.encode(text).length > 32000) {
      throw const FormatException('訂正文は1〜8000文字で入力してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'correct',
      'target_id': targetId,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['correct', targetId, text])),
      fields,
      text,
    );
  });

  /// 候補の採用・却下を依頼する。[covers]は、同じ対象を指す案として同じ判断にまとめるプロジェクト案
  /// （本人が確認の画面で内容を見たもの）。本体が同じ組の確認待ちの案かを検証する。
  Future<CaptureResult> saveReview(
    String operationId,
    ReviewCandidate candidate,
    String action, {
    AdoptionTarget? target,
    List<ReviewCandidate> covers = const [],
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // 古くなった候補は却下だけ。まとめた判断にはできない（本体と同じ）。
        !(action == 'reject' && covers.isEmpty
            ? candidate.rejectable
            : candidate.actionable) ||
        !['approve', 'reject'].contains(action) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(candidate.candidateHash)) {
      throw const FormatException('候補と操作内容を確認してください。');
    }
    final project = candidate.kind == 'project';
    if (covers.isNotEmpty &&
        (!project ||
            covers.length > maxProposalCovers ||
            {candidate.id, for (final c in covers) c.id}.length !=
                covers.length + 1 ||
            covers.any(
              (c) =>
                  !c.actionable ||
                  c.kind != 'project' ||
                  !RegExp(r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(c.id) ||
                  !RegExp(r'^[a-f0-9]{64}$').hasMatch(c.candidateHash),
            ))) {
      throw const FormatException('まとめて判断する案を確認してください。');
    }
    if (!project && action == 'approve' && target == null) {
      throw const FormatException('採用先を選択してください。');
    }
    if (!RegExp(
          project
              ? r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$'
              : r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$',
        ).hasMatch(candidate.id) ||
        (!project &&
            ![
              'knowledge',
              'decision',
              'preference',
            ].contains(candidate.kind)) ||
        (project &&
            (candidate.confirmationToken == null ||
                !RegExp(
                  r'^[a-f0-9]{64}$',
                ).hasMatch(candidate.confirmationToken!)))) {
      throw const FormatException('候補のID・種別・確認情報が不正です。');
    }
    final fields = <String, dynamic>{
      'operation': '${project ? 'project' : 'knowledge'}-$action',
      'candidate_id': candidate.id,
      'candidate_hash': candidate.candidateHash,
      'confirmed': true,
      if (project) 'confirmation_token': candidate.confirmationToken,
      if (covers.isNotEmpty) 'cover_ids': [for (final c in covers) c.id],
      if (covers.isNotEmpty)
        'cover_hashes': [for (final c in covers) c.candidateHash],
      if (!project && action == 'approve') ...target!.fields,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
  Future<CaptureResult> saveRetirement(
    String operationId,
    ReviewCandidate candidate,
  ) => _serial(() async {
    final targetHash = candidate.dependencies[candidate.targetPath];
    if (!_uuid.hasMatch(operationId) ||
        !candidate.retirable ||
        !RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(candidate.id) ||
        targetHash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(targetHash)) {
      throw const FormatException('適用停止の対象を再確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'knowledge-retire',
      'target_id': 'KNW-${candidate.id.substring(4)}',
      'target_hash': targetHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 採用した方針を「まだ有効」と確かめた依頼。確かめた内容のhashに結び付け、内容が変わっていれば本体が断る。
  Future<CaptureResult> savePolicyKeep(
    String operationId,
    ReviewCandidate candidate,
  ) => _serial(() async {
    final targetHash = candidate.dependencies[candidate.targetPath];
    if (!_uuid.hasMatch(operationId) ||
        !candidate.keepable ||
        !RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(candidate.id) ||
        targetHash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(targetHash)) {
      throw const FormatException('確かめる方針を再確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'policy-keep',
      'knowledge_id': 'KNW-${candidate.id.substring(4)}',
      'knowledge_hash': targetHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
  Future<CaptureResult> saveProjectStatus(
    String operationId,
    HubProject project,
    String status,
  ) => _serial(() async {
    final hash = project.definitionHash;
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(project.id) ||
        hash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        !projectLifecycles.contains(status) ||
        status == project.lifecycle) {
      throw const FormatException('プロジェクトと新しい状態を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-status',
      'project_id': project.id,
      'project_hash': hash,
      'status': status,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// プロジェクトの統合（[unmerge]なら取り消し）の依頼。確認した統合元と統合先の定義hashに結び付ける。
  Future<CaptureResult> saveProjectMerge(
    String operationId,
    HubProject from,
    HubProject into, {
    bool unmerge = false,
  }) => _serial(() async {
    final fromHash = from.definitionHash, intoHash = into.definitionHash;
    final sha = RegExp(r'^[a-f0-9]{64}$');
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(from.id) ||
        !projectIdPattern.hasMatch(into.id) ||
        from.id == into.id ||
        fromHash == null ||
        intoHash == null ||
        !sha.hasMatch(fromHash) ||
        !sha.hasMatch(intoHash) ||
        (unmerge
            ? from.mergedInto != into.id
            : from.mergedInto != null || into.mergedInto != null)) {
      throw const FormatException('統合元と統合先のプロジェクトを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': unmerge ? 'project-unmerge' : 'project-merge',
      'project_id': from.id,
      'project_hash': fromHash,
      'into_id': into.id,
      'into_hash': intoHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 新しいプロジェクトの作成依頼。本文は任意の最初のメモで、作ったプロジェクトの入力になる。
  Future<CaptureResult> saveProjectCreate(NewProjectRequest request) =>
      _serial(() async {
        final problem = request.formatError;
        if (!_uuid.hasMatch(request.operationId) || problem != null) {
          throw FormatException(problem ?? '操作IDが不正です。');
        }
        final fields = request.fields;
        return _saveRequest(
          request.operationId,
          digest(jsonEncode([fields, request.firstMemo])),
          fields,
          request.firstMemo,
        );
      });

  /// 手で書き換えて止まったNOWを、確認したNOW.mdのhashに結び付けて生成版へ戻す依頼。
  Future<CaptureResult> saveConflictResolve(
    String operationId,
    HubProject project,
  ) => _serial(() async {
    final conflict = project.nowConflict;
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(project.id) ||
        conflict == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(conflict.nowHash)) {
      throw const FormatException('戻す対象の現状を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'conflict-resolve',
      'target': nowTargetPath(project.id),
      'target_hash': conflict.nowHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// プロジェクトの領域を付ける・変える（[area]）・外す（null）依頼。表示中の定義hashに結び付けて送る。
  Future<CaptureResult> saveProjectArea(
    String operationId,
    HubProject project,
    String? area,
  ) => _serial(() async {
    final hash = project.definitionHash;
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(project.id) ||
        hash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        (area != null && !validArea(area)) ||
        area == project.area) {
      throw const FormatException('プロジェクトと領域を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-area',
      'project_id': project.id,
      'project_hash': hash,
      'area': area,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 整理（AIの読み取り）に失敗したメモ1件のやり直しの依頼。[attempts]は本人が確かめた時点の試行回数。
  Future<CaptureResult> saveOrganizeRetry(
    String operationId,
    String inputId,
    int attempts,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        attempts < 1) {
      throw const FormatException('やり直すメモを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'organize-retry',
      'input_id': inputId,
      'attempts': attempts,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 保存済みのメモを資料棚に載せる（[action]が`add`）か、資料棚から外す（`remove`）依頼。
  /// 名前を変えるのも外した資料を戻すのも`add`で、変更後の名前（[title]、nullならAIの要約のまま）を送る。
  Future<CaptureResult> saveReferenceMark(
    String operationId,
    String inputId,
    String action, {
    String? title,
    int titleMax = referenceTitleChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        !const ['add', 'remove'].contains(action) ||
        (title != null &&
            (action != 'add' || !validReferenceTitle(title, max: titleMax)))) {
      throw FormatException(
        '資料の名前は1行・$titleMax文字以内で、前後に空白を付けずに書いてください。',
      );
    }
    final fields = <String, dynamic>{
      'operation': 'reference-mark',
      'input_id': inputId,
      'action': action,
      'title': ?title,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 名前・別名・キーワード（と望む結果）の変更依頼。変更後の全体を、表示中の定義hashに結び付けて送る。
  Future<CaptureResult> saveProjectDefinition(
    String operationId,
    HubProject project,
    ProjectDefinitionDraft next,
  ) => _serial(() async {
    final hash = project.definitionHash;
    final problem = next.problem;
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(project.id) ||
        hash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        problem != null ||
        next.sameAs(project)) {
      throw FormatException(problem ?? '名前・別名・キーワード・望む結果の変更を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-definition',
      'project_id': project.id,
      'project_hash': hash,
      'title': next.title,
      'aliases': next.aliases,
      'keywords': next.keywords,
      // 望む結果は変えるときだけ送る（送らなければ本体は今の望む結果を保つ）。
      'outcome': ?next.outcome,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 人の登録（add）・名前と呼び名の変更（edit）・外す（remove）の依頼。
  /// 変更と外すは、表示中のperson.mdのhashに結び付けて送る。
  Future<CaptureResult> savePersonDefinition(
    String operationId, {
    required String personId,
    required String action,
    String? expectedHash,
    PersonDraft? draft,
  }) => _serial(() async {
    final problem = draft?.problem;
    if (!_uuid.hasMatch(operationId) ||
        !personIdPattern.hasMatch(personId) ||
        !const ['add', 'edit', 'remove'].contains(action) ||
        (action == 'add') != (expectedHash == null) ||
        (expectedHash != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedHash)) ||
        (action == 'remove') != (draft == null) ||
        problem != null) {
      throw FormatException(problem ?? '人の登録・変更の内容を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'person-definition',
      'person_id': personId,
      'action': action,
      'person_hash': ?expectedHash,
      if (draft != null) 'name': draft.name,
      if (draft != null) 'aliases': draft.aliases,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目を完了・解決（resolve）、誤りとして外す（exclude）、または未解決へ戻す（reopen）報告。
  /// 誤りとして外すときは理由（[exclusionReasons]）が要り、一言は任意。
  Future<CaptureResult> saveItemResolution(
    String operationId,
    String projectId,
    NowItemRef item,
    String action, {
    String? reason,
    String? note,
  }) => _serial(() async {
    final exclude = action == 'exclude';
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        // プロジェクト未定の行は、「もう古い」としてだけ外せる（本体と同じ）。
        (projectId == unassignedScope && exclude && reason != 'outdated') ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !['resolve', 'reopen', 'exclude'].contains(action) ||
        (action != 'reopen') == item.resolved ||
        (exclude
            ? !exclusionReasons.contains(reason) ||
                  (note != null && !validExclusionNote(note))
            : reason != null || note != null)) {
      throw const FormatException('項目と操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-resolution',
      'project_id': projectId,
      'item_key': item.key,
      'action': action,
      'reason': ?reason,
      'note': ?note,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 今週の気づきの項目への反応（役に立った・的外れ。noneは反応を外す）の依頼。
  /// 本体は実行の記録にその項目があるときだけ記録し、本人が押した日時（occurred_at）が最後の反応を有効にする。
  Future<CaptureResult> saveInsightReaction(
    String operationId,
    String runId,
    String itemKey,
    String reaction,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !RegExp(r'^SYN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(runId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(itemKey) ||
        !insightReactions.contains(reaction)) {
      throw const FormatException('気づきと反応を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'insight-reaction',
      'run_id': runId,
      'item_key': itemKey,
      'reaction': reaction,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 似ているアイデアの組を束ねる（link）か、別の話とする（separate）依頼。
  /// 本体が索引を作ったときのIDEAファイルのhashに結び付け、束ねるときは本体が一致を確かめる。
  Future<CaptureResult> saveIdeaLink(
    String operationId,
    String ideaA,
    String hashA,
    String ideaB,
    String hashB,
    String action,
  ) => _serial(() async {
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (!_uuid.hasMatch(operationId) ||
        !ideaIdPattern.hasMatch(ideaA) ||
        !ideaIdPattern.hasMatch(ideaB) ||
        ideaA == ideaB ||
        !hash.hasMatch(hashA) ||
        !hash.hasMatch(hashB) ||
        !ideaLinkActions.contains(action)) {
      throw const FormatException('アイデアと操作を確認してください。');
    }
    final first = ideaA.compareTo(ideaB) < 0;
    final fields = <String, dynamic>{
      'operation': 'idea-link',
      'idea_ids': first ? [ideaA, ideaB] : [ideaB, ideaA],
      'idea_hashes': first ? [hashA, hashB] : [hashB, hashA],
      'action': action,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目に期日・次に見直す日を付ける依頼。変更後の全体を送り、両方nullで外す。
  Future<CaptureResult> saveItemSchedule(
    String operationId,
    String projectId,
    NowItemRef item,
    String? due,
    String? reviewAfter, {
    bool withRepeat = false,
    RepeatRule? repeat,
  }) => _serial(() async {
    // 繰り返しを送らない依頼では、本体は今の繰り返しを保つ（期日を外したときは繰り返しも外れる）。
    final nextRepeat = withRepeat ? repeat : (due == null ? null : item.repeat);
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (due != null && !validScheduleDate(due)) ||
        (reviewAfter != null && !validScheduleDate(reviewAfter)) ||
        (repeat != null &&
            (!withRepeat || due == null || !repeat.wellFormed)) ||
        (due == item.due &&
            reviewAfter == item.reviewAfter &&
            nextRepeat == item.repeat)) {
      throw const FormatException('項目と日付を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-schedule',
      'project_id': projectId,
      'item_key': item.key,
      'due': due,
      'review_after': reviewAfter,
      if (withRepeat)
        'repeat': repeat == null
            ? null
            : {
                ...repeat.toJson(),
                // 曜日のない毎週を送ると、本体は今の曜日を保つ（曜日を知らない古いアプリが毎週のまま送り返しても
                // 曜日が消えないように）。曜日を付けた項目から曜日を外すときだけ、nullで外すことを明示する。
                // 曜日の付いた項目は曜日に対応した本体だけが書くので、この欄を知らない本体には送らない。
                if (repeat.weekdays == null && item.repeat?.weekdays != null)
                  'weekdays': null,
              },
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目に手間の目安を付ける依頼。[effort]は変更後の目安で、nullで外す。
  Future<CaptureResult> saveItemEffort(
    String operationId,
    String projectId,
    NowItemRef item,
    String? effort,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (effort != null && !itemEfforts.contains(effort)) ||
        effort == item.effort) {
      throw const FormatException('項目と手間の目安を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-effort',
      'project_id': projectId,
      'item_key': item.key,
      'effort': effort,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手の手順を、[steps]の全体（手順と終えた数）に置き換える依頼。nullで外す。
  /// 進める・戻すも全体を送るので、同じ依頼が重なっても本体の結果は同じになる。
  Future<CaptureResult> saveItemSteps(
    String operationId,
    String projectId,
    NowItemRef item,
    ItemSteps? steps,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        item.section != 'next' ||
        (steps != null && ItemSteps.tryParse(steps.toJson()) == null) ||
        (steps == null && item.steps == null) ||
        steps == item.steps) {
      throw const FormatException('項目と手順を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-steps',
      'project_id': projectId,
      'item_key': item.key,
      'steps': steps?.toJson(),
      // 本人が見ていた手順。別の端末で先に進めていれば本体が断り、古い表示から進み具合を巻き戻さない。
      'expected': item.steps?.toJson(),
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目の場所・道具の札を、[contexts]の全体に置き換える依頼。nullで外す。
  Future<CaptureResult> saveItemContexts(
    String operationId,
    String projectId,
    NowItemRef item,
    List<String>? contexts,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (contexts != null && !validContextTags(contexts)) ||
        (contexts == null && item.contexts.isEmpty) ||
        (contexts != null &&
            contexts.length == item.contexts.length &&
            contexts.indexed.every((e) => item.contexts[e.$1] == e.$2))) {
      throw const FormatException('項目と場所・道具の札を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-contexts',
      'project_id': projectId,
      'item_key': item.key,
      'contexts': contexts,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// NOWの項目を「いつかやる」へ移す・見直した（そのまま）・戻す依頼。[someday]は変更後の全体
  /// （移した日と、最後に見直した日。見直していなければ移した日と同じ）で、nullで元の欄へ戻す。
  Future<CaptureResult> saveItemSomeday(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String reviewed})? someday,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (someday == null && !item.someday) ||
        (someday != null &&
            (!validScheduleDate(someday.since) ||
                !validScheduleDate(someday.reviewed) ||
                someday.reviewed.compareTo(someday.since) < 0 ||
                // 連絡待ちの項目は移さない（本体も断る）。
                (!item.someday && item.waiting) ||
                (item.someday &&
                    (item.somedaySince != someday.since ||
                        item.somedayReviewed == someday.reviewed))))) {
      throw const FormatException('項目と「いつかやる」の日付を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-someday',
      'project_id': projectId,
      'item_key': item.key,
      'someday': someday == null
          ? null
          : {
              'since': someday.since,
              if (someday.reviewed != someday.since)
                'reviewed': someday.reviewed,
            },
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// アイデアを「いつかやる」に置く（add）・見直した（keep）・始めた（start）・やめた（drop）、
  /// 休止中のプロジェクトを見直した（keep）ことを記録する依頼。[on]は判断した日（YYYY-MM-DD）。
  Future<CaptureResult> saveSomedayReview(
    String operationId,
    String target,
    String targetId,
    String action,
    String on,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !const ['idea', 'project'].contains(target) ||
        !(target == 'idea'
                ? RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$')
                : projectIdPattern)
            .hasMatch(targetId) ||
        !somedayReviewActions.contains(action) ||
        (target == 'project' && action != 'keep') ||
        !validScheduleDate(on)) {
      throw const FormatException('「いつかやる」の見直しを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'someday-review',
      'target': target,
      'target_id': targetId,
      'action': action,
      'on': on,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 週次レビューを終えた（見直した）と報告する依頼。[on]は見直した日（YYYY-MM-DD）。本人の操作だけで送る。
  Future<CaptureResult> saveWeeklyReview(String operationId, String on) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) || !validScheduleDate(on)) {
          throw const FormatException('見直した日を確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'weekly-review',
          'on': on,
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(fields)),
          fields,
          '',
        );
      });

  /// NOWの項目に連絡待ちの印を付ける依頼。[waiting]は変更後の全体（相手は任意）で、nullで外す。
  Future<CaptureResult> saveItemWait(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String? who, String since})? waiting,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (waiting == null && !item.waiting) ||
        (waiting != null &&
            (!validScheduleDate(waiting.since) ||
                (waiting.who != null && !validWaitWho(waiting.who)) ||
                (item.waiting &&
                    item.waitingSince == waiting.since &&
                    item.waitingWho == waiting.who)))) {
      throw const FormatException('項目と連絡待ちを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-wait',
      'project_id': projectId,
      'item_key': item.key,
      'waiting': waiting == null
          ? null
          : {if (waiting.who != null) 'who': waiting.who, 'since': waiting.since},
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手に「取りかかり中」の印を付ける依頼。[progress]は変更後の全体（始めた日と任意のひとこと）で、nullで外す。
  /// [expected]は本人が見た今の印（なければnull）。本体は今の印と違えば断る（別の端末で書き直したひとことを上書きしない）。
  Future<CaptureResult> saveItemProgress(
    String operationId,
    String projectId,
    NowItemRef item,
    ({String since, String? note})? progress, {
    required ({String since, String? note})? expected,
    int noteMaxChars = progressNoteChars,
  }) => _serial(() async {
    bool valid(({String since, String? note})? v) =>
        v == null ||
        (validScheduleDate(v.since) &&
            (v.note == null || validProgressNote(v.note, noteMaxChars)));
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        item.section != 'next' ||
        !valid(progress) ||
        !valid(expected) ||
        progress == expected) {
      throw const FormatException('項目と取りかかり中の印を確認してください。');
    }
    Map<String, String>? shape(({String since, String? note})? v) => v == null
        ? null
        : {'since': v.since, if (v.note != null) 'note': v.note!};
    final fields = <String, dynamic>{
      'operation': 'item-progress',
      'project_id': projectId,
      'item_key': item.key,
      'progress': shape(progress),
      'expected': shape(expected),
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 定例の今の回（[due]）を完了する（done）・見送る（skip）依頼。本体が次の回の期日を付ける。
  Future<CaptureResult> saveItemOccurrence(
    String operationId,
    String projectId,
    NowItemRef item,
    String action,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // プロジェクト未定の本人が追加した行動は、置き場_unassignedで依頼する。
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !item.repeating ||
        !occurrenceActions.contains(action)) {
      throw const FormatException('項目と操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-occurrence',
      'project_id': projectId,
      'item_key': item.key,
      'action': action,
      'due': item.due,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 「記録に聞く」の問い。本文が問いで、[project]は任意（そのプロジェクトの記録だけから答える）。
  Future<CaptureResult> saveAsk(
    String operationId,
    String question,
    String? project,
  ) => _serial(() async {
    final text = question.trim();
    if (!_uuid.hasMatch(operationId) ||
        text.isEmpty ||
        text.length > askQuestionChars ||
        (project != null && !projectIdPattern.hasMatch(project))) {
      throw const FormatException('問いは1〜$askQuestionChars文字で入力してください。');
    }
    final fields = <String, dynamic>{'operation': 'ask', 'project': ?project};
    return _saveRequest(
      operationId,
      digest(jsonEncode(['ask', text, project])),
      fields,
      text,
    );
  });

  /// 端末間でそろえる好み。本文は[encodePreferencesPayload]で作ったJSON。
  Future<CaptureResult> savePreferences(String operationId, String payload) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) ||
            preferenceGroupsOf(payload) == null) {
          throw const FormatException('そろえる好みを確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'client-preferences',
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(['client-preferences', payload])),
          fields,
          payload,
        );
      });

  /// 「片付いたかも」が違うとき、そのメモからの候補を見送る依頼。項目は未解決のまま。
  Future<CaptureResult> saveHintDismiss(
    String operationId,
    String projectId,
    NowItemRef item,
    String inputId,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !inputIdPattern.hasMatch(inputId) ||
        item.resolved ||
        !item.hints.any((h) => h.inputId == inputId)) {
      throw const FormatException('項目と候補を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-hint-dismiss',
      'project_id': projectId,
      'item_key': item.key,
      'input_id': inputId,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 作業記録の下書きを見送る依頼。
  Future<CaptureResult> saveGitDraftDismiss(
    String operationId,
    GitDraft draft,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !RegExp(r'^GDR-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(draft.id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(draft.hash)) {
      throw const FormatException('下書きを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'git-draft-dismiss',
      'draft_id': draft.id,
      'draft_hash': draft.hash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 次の一手・未解決の「先に済ませること」を、[after]の全体（先の項目。先に済ませる順）に置き換える依頼。nullで外す。
  /// 付けられるのはプロジェクトの項目だけ。先の項目は本体が置き場とキーで探し、見当たらなければ断る。
  Future<CaptureResult> saveItemBlocks(
    String operationId,
    String projectId,
    NowItemRef item,
    List<ItemAfterRef>? after,
  ) => _serial(() async {
    final keys = [for (final a in after ?? const <ItemAfterRef>[]) a.itemKey];
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        item.resolved ||
        (after != null &&
            (after.isEmpty ||
                after.length > itemBlocksMax ||
                keys.toSet().length != keys.length ||
                keys.contains(item.key) ||
                !after.every(
                  (a) =>
                      (a.projectId == unassignedScope ||
                          projectIdPattern.hasMatch(a.projectId)) &&
                      RegExp(r'^[a-f0-9]{64}$').hasMatch(a.itemKey),
                ))) ||
        (after == null && item.after == null)) {
      throw const FormatException('項目と先に済ませることを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-blocks',
      'project_id': projectId,
      'item_key': item.key,
      'after': after == null ? null : [for (final a in after) a.toRequest()],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// [on]の日を締める依頼。[note]は明日へのひとこと（なければnull）で、依頼の本文にする。
  Future<CaptureResult> saveDayClose(
    String operationId,
    String on,
    String? note,
  ) => _serial(() async {
    final text = note == null ? null : normalizeDayNote(note);
    if (!_uuid.hasMatch(operationId) ||
        !validScheduleDate(on) ||
        (text != null && !validDayNote(text))) {
      throw const FormatException(
        '明日へのひとことは$dayNoteLines行・$dayNoteChars文字以内で入力してください。',
      );
    }
    final fields = <String, dynamic>{
      'operation': 'day-close',
      'action': 'close',
      'on': on,
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['day-close', on, text])),
      fields,
      text ?? '',
    );
  });

  /// 表示中の明日へのひとこと（[closeId]の締め）を消す依頼。締めの記録は残る。
  Future<CaptureResult> saveDayDismiss(String operationId, String closeId) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) ||
            !RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(closeId)) {
          throw const FormatException('消すひとことを確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'day-close',
          'action': 'dismiss',
          'close_id': closeId,
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(fields)),
          fields,
          '',
        );
      });

  /// この端末のjournalがある依頼（受付IDから操作IDへ）。名前だけから作り、journalの中身は読まない
  /// （別のVaultの依頼が混ざることがある。取り下げるときにjournalで確かめる）。
  /// 取り下げられる依頼（このVaultへ保存を確かめた依頼）の受付ID→操作ID。
  Future<Map<String, String>> journalRequests() => _serial(() async {
    final out = <String, String>{}, root = digest(location.identity);
    for (final name in await _journalNames()) {
      final id = name.replaceFirst(RegExp(r'\.json$'), '');
      if (!name.endsWith('.json') || !_uuid.hasMatch(id)) continue;
      final j = await _readJournal(name);
      if (j != null && j['state'] == 'saved' && j['rootHash'] == root) {
        out[_requestOf(name)] = id;
      }
    }
    return out;
  });

  Future<List<WithdrawnRequest>> _readWithdrawn() async {
    final raw = await access.readState('withdrawn.json');
    if (raw == null) return [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['version'] != 1 || j['items'] is! List) return [];
      return [
        for (final v in j['items'] as List) ?WithdrawnRequest.fromJson(v),
      ];
    } catch (_) {
      // 読めなければ空として扱う（取り下げた依頼の「間に合わなかった」の判定ができないだけ）。
      return [];
    }
  }

  Future<void> _writeWithdrawn(List<WithdrawnRequest> items) async {
    final since = DateTime.now().subtract(
      const Duration(days: withdrawnKeepDays),
    );
    final kept = items.where((i) => i.at.isAfter(since)).toList();
    final tail = kept.length > withdrawnKeep
        ? kept.sublist(kept.length - withdrawnKeep)
        : kept;
    await access.writeState(
      'withdrawn.json',
      jsonEncode({
        'version': 1,
        'items': [for (final i in tail) i.toJson()],
      }),
    );
  }

  /// このVaultでこの端末が取り下げた依頼（古い順）。
  Future<List<WithdrawnRequest>> withdrawn() => _serial(() async {
    final root = digest(location.identity),
        since = DateTime.now().subtract(
          const Duration(days: withdrawnKeepDays),
        );
    return [
      for (final i in await _readWithdrawn())
        if (i.rootHash == root && i.at.isAfter(since)) i,
    ];
  });

  /// この端末が保存した、まだ受け付けられていない依頼を取り下げる（Inputの依頼と、添えたファイルを消す）。
  /// 保存を確かめた依頼（journalがsaved）で、ファイルが保存したときのままのときだけ消す。
  /// 受け付けの記録がないことは呼び出し側が読み直して確かめる。同期の行き違いでMac miniが先に受け付けることはあり得る。
  /// 戻り値は`withdrawn`（消した）か`missing`（既にファイルがなかった）。
  Future<String> withdraw(String operationId, String title) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId)) {
          throw const FormatException('操作IDが不正です。');
        }
        final j = await _journal('$operationId.json');
        if (j['rootHash'] != digest(location.identity)) {
          throw StateError('この依頼は別のVaultに属しています。');
        }
        if (j['state'] != 'saved') {
          throw StateError('保存を確かめていない依頼は取り下げられません。先に保存と反映で確かめてください。');
        }
        final requestId = j['requestId'] as String;
        final items = await _readWithdrawn();
        // 取り下げを残した後に止まった（ファイルが残った）ときは、残した記録のまま消し直す。
        final again = items.any((i) => i.requestId == requestId);
        if (!again) {
          // 先に取り下げたことを残す（消した後に止まっても、同じ操作IDで保存し直さないように）。
          await _writeWithdrawn([
            ...items,
            WithdrawnRequest(
              requestId: requestId,
              operationId: operationId,
              rootHash: j['rootHash'] as String,
              title: WithdrawnRequest.clip(title),
              at: DateTime.now().toUtc(),
            ),
          ]);
        }
        Future<void> forget() async {
          if (again) return;
          try {
            await _writeWithdrawn(items);
          } catch (_) {
            /* 残っても、同じ依頼を保存し直さないだけ。 */
          }
        }

        final String result;
        try {
          result = await access.withdrawRequest(
            location,
            requestId,
            j['rawHash'] as String,
          );
        } catch (error, stack) {
          // 消せたかどうか分からない（消した後に失敗した・結果が届かなかった）。ファイルが保存したときのまま残っていれば
          // 取り下げの記録を外し、消えていれば取り下げたものとして扱う。確かめられなければ記録を残す（「取り下げ中」から取り下げ直せる）。
          String? raw;
          var known = false;
          try {
            raw = await access.readRequest(location, requestId);
            known = true;
          } catch (_) {
            /* 確かめられないので記録を残す。 */
          }
          if (known && raw == null) return 'withdrawn';
          if (known && digest(raw!) == j['rawHash']) await forget();
          Error.throwWithStackTrace(error, stack);
        }
        if (result == 'changed') {
          await forget();
          throw StateError('依頼のファイルが保存したときと変わっているため、取り下げませんでした。');
        }
        if (result == 'started') {
          await forget();
          throw StateError('Mac miniが既にこの依頼の受付を始めているため、取り下げませんでした。受付の記録が届いたら、逆の操作（訂正・未解決に戻すなど）をしてください。');
        }
        return result;
      });

  Future<CaptureResult> _saveRequest(
    String operationId,
    String fingerprint,
    Map<String, dynamic> fields,
    String text, {
    Future<Map<String, dynamic>> Function(String requestId)? stage,
  }) async {
    await _checkJournals();
    // 取り下げた依頼の操作IDで保存し直さない（消したファイルを書き直すと、取り下げが取り消される）。
    final requestOf = 'REQ-${operationId.replaceAll('-', '')}';
    if ((await _readWithdrawn()).any((i) => i.requestId == requestOf)) {
      throw StateError('この操作は取り下げ済みです。もう一度操作してください。');
    }
    final name = '$operationId.json';
    // 書き終える前に止まったjournalは、同じ操作IDで書き直す（何も送っていないため）。
    var incomplete = false;
    if (await access.readState(name) != null) {
      final old = await _readJournal(name);
      if (old != null) {
        if (old['fingerprint'] != fingerprint) {
          throw StateError('この操作IDの内容は変更できません。まず保存状況を確認してください。');
        }
        return _confirm(old);
      }
      incomplete = true;
    }
    final requestId = 'REQ-${operationId.replaceAll('-', '')}';
    final staged = stage == null ? const {} : await stage(requestId);
    final occurredAt = DateTime.now().toUtc().toIso8601String();
    final raw = encodePacket({
      'schema_version': 1,
      'request_id': requestId,
      'source': 'context-hub-client/$operationId',
      'occurred_at': occurredAt,
      ...fields,
      ...staged,
    }, text);
    final j = <String, dynamic>{
      'version': 1,
      'operationId': operationId,
      'requestId': requestId,
      'rootHash': digest(location.identity),
      'fingerprint': fingerprint,
      'rawHash': digest(raw),
      'occurredAt': occurredAt,
      'state': 'prepared',
    };
    // 排他journal公開に失敗した場合、Inputへの書込へ進まない。
    _saved.remove(name);
    await access.writeState(name, jsonEncode(j), exclusive: !incomplete);
    try {
      await access.writeRequest(location, requestId, raw);
    } catch (_) {
      /* readbackでのみ確定する。 */
    }
    return _confirm(j);
  }

  Future<CaptureResult> confirm(String operationId) => _serial(() async {
    if (!_uuid.hasMatch(operationId)) {
      throw const FormatException('操作IDが不正です。');
    }
    final requestId = 'REQ-${operationId.replaceAll('-', '')}';
    if ((await _readWithdrawn()).any((i) => i.requestId == requestId)) {
      throw StateError('この依頼は取り下げ済みです。');
    }
    return _confirm(await _journal('$operationId.json'));
  });

  /// 操作journalの状態（saved・uncertain・prepared）。journalがなければnull。別のVaultの操作は対象外。
  Future<String?> journalState(String operationId) => _serial(() async {
    if (!_uuid.hasMatch(operationId)) return null;
    if (await access.readState('$operationId.json') == null) return null;
    final j = await _readJournal('$operationId.json');
    if (j == null || j['rootHash'] != digest(location.identity)) return null;
    return j['state'] as String;
  });
  Future<List<CaptureResult>> pending() => _serial(() async {
    final results = <CaptureResult>[];
    for (final name in await _journalNames()) {
      if (_saved.contains(name)) continue;
      final j = await _readJournal(name);
      if (j == null) continue;
      if (j['rootHash'] == digest(location.identity) && j['state'] != 'saved') {
        results.add(
          CaptureResult(j['operationId'], j['requestId'], 'uncertain'),
        );
      }
    }
    return results;
  });
}
