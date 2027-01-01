part of '../capture_service.dart';

/// アプリで編集した名前・別名・キーワード（と望む結果・やらないこと）。整えた値を持ち、上限は本体と同じにする。
class ProjectDefinitionDraft {
  ProjectDefinitionDraft({
    required String title,
    required List<String> aliases,
    required List<String> keywords,
    String? outcome,
    this.outcomeLimits,
    List<String>? notDoing,
    this.notDoingLimits,
  }) : title = _clean(title),
       aliases = normalizeTerms(aliases),
       keywords = normalizeTerms(keywords),
       rawOutcome = outcome,
       outcome = outcome == null ? null : normalizeProjectOutcome(outcome),
       notDoing = notDoing == null ? null : projectNotDoingLines(notDoing);
  final String title;
  final List<String> aliases, keywords;

  /// 変更後の望む結果（正規化した文。空文字は外す）。nullなら送らず、本体は今の望む結果を保つ。
  final String? outcome;

  /// 入力のままの望む結果（使えない文字の確認に使う）。
  final String? rawOutcome;

  /// 本体が示した望む結果の上限（`intake-features.json`の`project_outcome`）。
  final ({int maxChars, int maxLines})? outcomeLimits;

  /// 変更後のやらないこと（整えた行。空の一覧は外す）。nullなら送らず、本体は今の行を保つ。
  final List<String>? notDoing;

  /// 本体が示したやらないことの上限（`intake-features.json`の`project_not_doing`）。
  final ({int maxItems, int maxChars, String exclusionReason})? notDoingLimits;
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
    for (final (label, list) in [('呼び名', aliases), ('キーワード', keywords)]) {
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
        return '「どうなったら終わりか」に使えない文字が含まれています。';
      }
      if (text.length > limits.maxChars ||
          (text.isEmpty ? 0 : text.split('\n').length) > limits.maxLines) {
        return '「どうなったら終わりか」は${limits.maxChars}文字・${limits.maxLines}行までにしてください。';
      }
    }
    if (notDoing case final lines?) {
      final max = notDoingLimits?.maxItems ?? projectNotDoingMax,
          chars = notDoingLimits?.maxChars ?? projectNotDoingChars;
      if (normalizeNotDoing(lines, max: max, maxChars: chars) == null) {
        return 'やらないことは$max件まで・1件$chars文字までにしてください。';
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
          outcome == normalizeProjectOutcome(project.outcome ?? '')) &&
      (notDoing == null || listEquals(notDoing!, project.notDoing));

  static bool listEquals(List<String> a, List<String> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

/// プロジェクトの状態・統合・作成・NOWを生成版に戻す・領域・名前と別名とキーワード。
extension CaptureServiceProjects on CaptureService {
  /// プロジェクトの状態の変更の依頼。[note]は休止・完了に添える締めのひとこと（任意。本文として送る）。
  /// [resumeOn]は休止にするときに添える再開を考える日（任意）。
  /// ひとことと日付は対応する本体にだけ送る（呼び出し側が`project_status_note`・`project_resume`を確かめる）。
  Future<CaptureResult> saveProjectStatus(
    String operationId,
    HubProject project,
    String status, {
    String? note,
    String? resumeOn,
  }) => _serial(() async {
    final hash = project.definitionHash;
    final text = note == null ? null : normalizeDayNote(note);
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(project.id) ||
        hash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        !projectLifecycles.contains(status) ||
        status == project.lifecycle) {
      throw const FormatException('プロジェクトと新しい状態を確認してください。');
    }
    if (text != null && (status == 'active' || !validStatusNote(text))) {
      throw const FormatException(
        '締めのひとことは、休み・完了にするときに$statusNoteLines行・$statusNoteChars文字以内で入力してください。',
      );
    }
    if (resumeOn != null &&
        (status != 'paused' || !validScheduleDate(resumeOn))) {
      throw const FormatException('また始めるかを考える日は、休みにするときだけ指定できます。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-status',
      'project_id': project.id,
      'project_hash': hash,
      'status': status,
      'resume_on': ?resumeOn,
      'confirmed': true,
    };
    // ひとことのない依頼は、対応前と同じ確認情報にする（保存結果が不明な操作の確認を変えない）。
    return _saveRequest(
      operationId,
      digest(jsonEncode(text == null ? fields : [fields, text])),
      fields,
      text ?? '',
    );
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

  /// 名前・別名・キーワード（と望む結果・やらないこと）の変更依頼。変更後の全体を、表示中の定義hashに結び付けて送る。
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
      throw FormatException(
        problem ?? '名前・呼び名・キーワード・「どうなったら終わりか」・「やらないこと」の変更を確認してください。',
      );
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
      // やらないことも変えるときだけ送る（空の一覧は外す）。
      'not_doing': ?next.notDoing,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 本人の言葉で現在地を書く・書き直す・下げる依頼。[lines]は分けた行（空なら下げる）。
  /// [base]は本人が確かめた、今載っている記録のID（書いていなければnull）。本体は今の記録と違えば断る。
  Future<CaptureResult> saveProjectCurrent(
    String operationId,
    String projectId,
    String? base,
    List<String> lines, {
    int maxLines = projectCurrentMaxLines,
    int maxChars = projectCurrentLineChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        (base != null && !projectCurrentIdPattern.hasMatch(base)) ||
        !validProjectCurrentLines(
          lines,
          maxLines: maxLines,
          maxChars: maxChars,
        )) {
      throw const FormatException('現在地を確認してください。');
    }
    return _saveRequest(
      operationId,
      digest(jsonEncode(['project-current', projectId, base, lines])),
      {
        'operation': 'project-current',
        'project_id': projectId,
        'base': base,
        'confirmed': true,
      },
      lines.join('\n'),
    );
  });

  /// プロジェクトの節目の並びを変える依頼。[milestones]は変更後の並び全体（新しく足す節目はIDなし）。
  /// [base]は本人が確かめた今の並びの記録ID（節目がまだなければnull）。本体は今の並びと違えば断る。
  Future<CaptureResult> saveProjectMilestones(
    String operationId,
    String projectId,
    String? base,
    List<Milestone> milestones, {
    int max = milestonesMax,
    int titleMaxChars = milestoneTitleChars,
    int noteMaxChars = milestoneNoteChars,
  }) => _serial(() async {
    final ids = [
      for (final m in milestones)
        if (m.id != null) m.id!,
    ];
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        (base != null && !milestonesRecordIdPattern.hasMatch(base)) ||
        milestones.length > max ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !milestoneIdPattern.hasMatch(id)) ||
        milestones.map((m) => milestoneTitleKey(m.title)).toSet().length !=
            milestones.length ||
        milestones.any(
          (m) =>
              !validMilestoneTitle(m.title, titleMaxChars) ||
              (m.target != null && !validScheduleDate(m.target)) ||
              (m.passedOn != null && !validScheduleDate(m.passedOn)) ||
              (m.note != null &&
                  (m.passedOn == null ||
                      !validMilestoneNote(m.note, noteMaxChars))),
        )) {
      throw const FormatException('節目の名前・目標日・ひとことを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-milestones',
      'project_id': projectId,
      'base': base,
      'milestones': [for (final m in milestones) m.toRequest()],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// キーワードの候補の語を「候補にしない」依頼。[term]は表示した候補の語（書き方のまま送る）。
  Future<CaptureResult> saveKeywordHintDismiss(
    String operationId,
    String projectId,
    String term,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !validKeywordHintTerm(term)) {
      throw const FormatException('キーワードの候補を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'keyword-hint-dismiss',
      'project_id': projectId,
      'term': term,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
