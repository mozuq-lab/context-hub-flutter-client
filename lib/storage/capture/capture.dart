part of '../capture_service.dart';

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
    this.aboutItem,
    this.research,
    this.reference = false,
    this.referenceTitle,
    this.referenceTitleMax = referenceTitleChars,
    this.attachment,
    this.attachmentMaxBytes = 0,
    this.fileNameMaxBytes = attachments.fileNameMaxBytes,
    this.replaces,
    this.leavesReplaced = false,
  });
  final String operationId;

  /// 受け付けられなかった依頼を書き直したものなら、その受付ID。保存を確かめた後に、前の依頼を片付ける
  /// （[CaptureServiceCapture.retireOriginal]）。[leavesReplaced]なら、書き直したことだけを残し、片付けない。
  final String? replaces;
  final bool leavesReplaced;

  /// メモに添えるファイル（名前は本体の規則で整えたもの）。資料として保存するメモにだけ付け、対応した本体にだけ送る。
  /// 保存のときに`Input/files/<受付ID>`へ写してから依頼を書く。
  final PickedAttachment? attachment;

  /// 添えられるファイルの大きさとファイル名の上限。本体が`intake-features.json`で示す値を渡す。
  final int attachmentMaxBytes, fileNameMaxBytes;

  /// 資料として保存する（AIの分類に関係なく、資料に並べる）。対応した本体にだけ送る。
  final bool reference;

  /// 資料として保存するときに本人が付けた資料の名前。空ならAIの要約を資料の名前にする。
  final String? referenceTitle;

  /// 資料の名前の上限。本体が`intake-features.json`で示す値を渡す。
  final int referenceTitleMax;

  /// 続きとして書いたときの前のメモの入力ID（訂正を除いた元の入力）。対応した本体にだけ送る。
  final String? continues;

  /// 項目についてのメモで選んだ項目のキー（置き場は[project]。省くとプロジェクト未定）。メモにだけ付け、対応した本体にだけ送る。
  final String? aboutItem;

  /// 本人がメモごとに選んだ「調べてまとめる」への依頼（captureの`research`）。今は、最初に印を付けたメモを「調べない」とするときの
  /// falseだけを送る（省くと、本体が印で見分ける）。メモにだけ付け、対応した本体にだけ送る。
  final bool? research;

  /// 出来事の日付をさかのぼれる日数。本体が`intake-features.json`で示す値（画面で選べる範囲と同じ）を渡す。
  final int maxBackdateDays;

  /// 本人が選んだ出来事の日付（YYYY-MM-DD）。今日のことならnull。対応した本体にだけ送る。
  final String? happenedOn;
  final String text;
  final String kind;
  final String? project;

  /// 入力に付ける補足（「AIと考える」の目的・問数など）。作業記録の下書きの入力とは同時に使わない。
  final Map<String, String>? meta;

  /// 作業記録の下書きから作った入力なら、その下書きID。本体は使用済みとして扱う。
  final String? gitDraftId;

  /// 本人が確認した下書きのhash。本体は一致するときだけ下書きを使用済みにする。
  final String? gitDraftHash;
}

/// メモ・AI作業要約の保存、本人が足す行動、訂正。
extension CaptureServiceCapture on CaptureService {
  /// 資料専用の新規メモ。添付・続き・補足を持つ既存の依頼とは混ぜない。
  Future<CaptureResult> saveReferenceOnly(
    String operationId,
    String text, {
    String? title,
    String? project,
    required int titleMax,
    required int textMax,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        text.trim().isEmpty ||
        text.length > textMax ||
        (project != null && !projectIdPattern.hasMatch(project)) ||
        (title != null && !validReferenceTitle(title, max: titleMax))) {
      throw FormatException('資料の名前は1行$titleMax文字以内、本文は1〜$textMax文字で入力してください。');
    }
    final fields = {
      'operation': 'capture',
      'kind': 'memo',
      'tool': 'context-hub-client',
      'project': ?project,
      'reference': true,
      'reference_only': true,
      'reference_title': ?title,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode([fields, text])),
      fields,
      text,
    );
  });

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
                draft.kind == 'action')) ||
        (draft.aboutItem != null &&
            (!RegExp(r'^[a-f0-9]{64}$').hasMatch(draft.aboutItem!) ||
                draft.kind != 'memo' ||
                draft.continues != null ||
                draft.gitDraftId != null)) ||
        (draft.research != null &&
            (draft.kind != 'memo' ||
                draft.gitDraftId != null ||
                (draft.research! && draft.reference))) ||
        (draft.replaces != null &&
            !requestIdPattern.hasMatch(draft.replaces!))) {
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
          if (draft.aboutItem != null) ['about_item', draft.aboutItem],
          if (draft.research != null) ['research', draft.research],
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
        'about_item': ?draft.aboutItem,
        'research': ?draft.research,
        if (draft.reference) 'reference': true,
        'reference_title': ?draft.referenceTitle,
      },
      draft.text,
      replaces: draft.replaces,
      leave: draft.leavesReplaced,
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
  /// [question]なら、次の一手でなく未解決（決めたい問い）として載せる（プロジェクトの中だけ。対応した本体だけに送る）。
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
    String? firmness,
    bool question = false,
    bool done = false,
  }) => _serial(() async {
    final unassigned = projectId == unassignedScope;
    if (!_uuid.hasMatch(operationId) ||
        (!unassigned && !projectIdPattern.hasMatch(projectId)) ||
        !validActionText(text) ||
        (question && unassigned) ||
        // もう済んでいるものとして引き取れるのは、キーのない「提案」の行だけ。目安・札・期日は付けない（本体も断る）。
        (done &&
            (from == null ||
                from.key != null ||
                question ||
                effort != null ||
                contexts != null ||
                due != null)) ||
        (effort != null && !itemEfforts.contains(effort)) ||
        (contexts != null && !validContextTags(contexts)) ||
        (due != null && !validScheduleDate(due)) ||
        // 繰り返しは期日があるときだけ付けられる。
        (repeat != null && (due == null || !repeat.wellFormed)) ||
        (firmness != null &&
            (due == null || !dueFirmnesses.contains(firmness))) ||
        (from != null &&
            (!inputIdPattern.hasMatch(from.inputId) ||
                from.text.isEmpty ||
                from.text.length > 2000 ||
                (from.key != null &&
                    !RegExp(r'^[a-f0-9]{64}$').hasMatch(from.key!))))) {
      throw const FormatException(
        'やることは1行・$actionTextChars文字以内で入力し、プロジェクトを選んでください。',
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
          if (due != null) [due, repeat?.toJson(), ?firmness],
          if (question) 'open',
          if (done) 'done',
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
        'firmness': ?firmness,
        if (done) 'done': true,
        if (from != null || question)
          'meta': {
            'action_from_input': ?from?.inputId,
            'action_from_text': ?from?.text,
            'action_from_key': ?from?.key,
            if (question) 'action_section': 'open',
          },
      },
      text,
    );
  });

  /// メモ（[inputId]は元のメモ）を話ごとに分ける依頼。[textInputId]は分ける最新の本文の入力、[text]はその本文。
  Future<CaptureResult> saveMemoSplit(
    String operationId,
    String inputId,
    String textInputId,
    String text,
    List<MemoSplitPart> parts,
  ) => _memoSplit(operationId, 'split', inputId, {
    'text_input_id': textInputId,
    'text_hash': digest(text),
    'parts': [
      for (final p in parts)
        {'start': p.start, 'end': p.end, 'project': ?p.project},
    ],
  });

  /// 今の分け方（[splitId]）をやめる依頼。
  Future<CaptureResult> saveMemoSplitUndo(
    String operationId,
    String inputId,
    String splitId,
  ) => _memoSplit(operationId, 'undo', inputId, {'split_id': splitId});

  /// 「混ざっているかも」に「このままでいい」と答える依頼。
  Future<CaptureResult> saveMemoKeep(String operationId, String inputId) =>
      _memoSplit(operationId, 'keep', inputId, const {});

  Future<CaptureResult> _memoSplit(
    String operationId,
    String action,
    String inputId,
    Map<String, dynamic> extra,
  ) => _serial(() async {
    final text = extra['text_input_id'], split = extra['split_id'];
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        (text is String && !inputIdPattern.hasMatch(text)) ||
        (split is String && !memoSplitIdPattern.hasMatch(split))) {
      throw const FormatException('分けるメモと分け方を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'memo-split',
      'action': action,
      'input_id': inputId,
      ...extra,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// まだ受け取られていない依頼（[requestId]）の本文を書き直した、新しい依頼を保存する。前の依頼は、保存を確かめた後に
  /// [retireOriginal]で取り下げる（先に消すと、書き込みに失敗したときに文が失われる）。
  /// 本文と、[changeProject]のときのプロジェクトのほかは、書いた日時を含めて前の依頼の欄をそのまま引き継ぐ。
  Future<CaptureResult> saveRewrite(
    String operationId,
    String requestId,
    String text, {
    bool changeProject = false,
    String? project,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !requestIdPattern.hasMatch(requestId) ||
        text.trim().isEmpty ||
        text.length > 8000 ||
        utf8.encode(text).length > 32000 ||
        (project != null && !projectIdPattern.hasMatch(project))) {
      throw const FormatException('本文は1〜8000文字で入力してください。');
    }
    final raw = await access.readRequest(location, requestId);
    if (raw == null) {
      throw StateError('編集する前のメモが見当たりません。読み直して確かめてください。');
    }
    final old = parseMarkdown(raw).meta;
    if (old['request_id'] != requestId ||
        !const ['capture', 'correct'].contains(old['operation']) ||
        old.containsKey('attachment')) {
      throw StateError('この依頼は編集できません。');
    }
    if (old['kind'] == 'action' && !validActionText(text)) {
      throw const FormatException(
        '次の一手の文面は1行・$actionTextChars文字以内で、前後に空白を付けずに入力してください。',
      );
    }
    final fields = <String, dynamic>{
      for (final e in old.entries)
        if (!const [
              'schema_version',
              'request_id',
              'source',
            ].contains(e.key) &&
            !(changeProject && e.key == 'project'))
          e.key: e.value,
      if (changeProject) 'project': ?project,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['rewrite', requestId, fields, text])),
      fields,
      text,
      replaces: requestId,
    );
  });

  /// 受付ID（REQ-…）から操作IDを作る。
  static String operationOf(String requestId) =>
      requestId.substring(4).replaceFirstMapped(
        RegExp(r'^(.{8})(.{4})(.{4})(.{4})(.{12})$'),
        (m) => '${m[1]}-${m[2]}-${m[3]}-${m[4]}-${m[5]}',
      );

  /// 操作IDから受付IDを作る。
  static String requestOf(String operationId) =>
      'REQ-${operationId.replaceAll('-', '')}';

  /// 書き直した依頼（[operationId]）を保存した後に、前の依頼（[requestId]）を取り下げる。[title]は、取り下げた依頼の一覧に出す名前。
  /// 前の依頼が残っていると確かめられた失敗だけを投げる。確かめられなければjournalの印を残し、次の読み込みで続ける
  /// （消えたかもしれないので、書き直した依頼の方は消さない）。
  Future<void> retireOriginal(
    String operationId,
    String requestId, {
    String title = '編集する前のメモ',
  }) async {
    try {
      // 秘密情報を消すための編集もあるので、題名に前の本文を残さない。
      await withdraw(operationOf(requestId), title);
    } catch (_) {
      final String? raw;
      try {
        raw = await access.readRequest(location, requestId);
      } catch (_) {
        return;
      }
      if (raw != null) rethrow;
    }
    try {
      await finishRewrite(operationId, requestId);
    } catch (_) {
      // 前の依頼は消えている。印が残っても、次の読み込みで外す。
    }
  }

  /// 前の依頼[requestId]の後始末を終えた。journalの印を外す。省くと、後始末をやめて、残らず外す。
  Future<void> finishRewrite(String operationId, [String? requestId]) =>
      _serial(() async {
        final name = '$operationId.json', j = await _readJournal(name);
        if (j == null) return;
        final left = [
          for (final id in CaptureService._marked(j, 'replaces'))
            if (requestId != null && id != requestId) id,
        ];
        if (j.remove('replaces') == null) return;
        await access.writeState(
          name,
          jsonEncode({...j, if (left.isNotEmpty) 'replaces': left}),
        );
      });

  /// 印のない書き直しの依頼に、前の依頼[requestId]の印を付ける（v0.10.0は、印を残さなかった）。[leave]は[CaptureDraft.leavesReplaced]。
  Future<void> markRewrite(
    String operationId,
    String requestId, {
    required bool leave,
  }) => _serial(() async {
    final name = '$operationId.json',
        mark = leave ? 'leaves' : 'replaces',
        j = await _readJournal(name);
    if (j == null) return;
    await access.writeState(
      name,
      jsonEncode({
        ...j,
        mark: [...CaptureService._marked(j, mark), requestId],
      }),
    );
  });

  /// 取り消した書き直しの依頼が、もうないと分かった。journalの印を、残らず外す。
  Future<void> forgetRewrite(String operationId) => _serial(() async {
    final name = '$operationId.json', j = await _readJournal(name);
    if (j == null) return;
    final marked = {
      for (final mark in CaptureService._rewriteMarks) ?j.remove(mark),
    };
    if (marked.isNotEmpty) await access.writeState(name, jsonEncode(j));
  });

  /// 使わないことにした書き直しの依頼を消す。保存していなければ何もしない。消せなければ、両方が残ったことを投げる。
  /// 消せたかを確かめられなければ[WithdrawUnsureError]を投げ、印と取り消した記録を残す（消えたと分かるまで、前の依頼を片付けず、同じ
  /// メモの書き直しを重ねさせない）。
  Future<void> dropRewrite(String operationId) async {
    final state = await journalState(operationId);
    if (state == null) return;
    const both =
        '編集する前の文が残り、編集した文も別のメモとして残っています。「反映待ち」で、要らない方を取り消してください。';
    try {
      if (state != 'saved') {
        final result = await confirm(operationId);
        if (result.missing) {
          await discard(operationId);
          return;
        }
        if (!result.saved) throw StateError(both);
      }
      await withdraw(operationId, '使わなかった編集');
    } on WithdrawUnsureError {
      rethrow;
    } catch (_) {
      // 両方が残っても、後から前の依頼だけを消さない（どちらを残すかは本人が選ぶ）。
      await finishRewrite(operationId).catchError((Object _) {});
      throw StateError(both);
    }
  }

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
}
