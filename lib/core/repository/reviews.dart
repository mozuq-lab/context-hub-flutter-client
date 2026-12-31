part of '../repository.dart';

/// 週次レビュー・いつかやるの一覧と見直し・今週の気づきと反応・まとめ（digest）・バックアップの確認の読み取り。
///
/// 記録の形は共通の読み手（`JsonRecord`）で確かめる。形の違う記録は、読み手が投げた欄を添えて`_problem`に渡す。
extension HubRepositoryReviews on HubRepository {
  /// 反映を待っている「見直した」の依頼（この端末や別の端末から送り、本体の一覧にまだ反映されていないもの）。
  String? get weeklyReviewRequestId => _outstandingWeeklyReview;

  /// 項目キー（本文のhash）の形。
  static final _itemKeyPattern = RegExp(r'^[a-f0-9]{64}$');

  /// 週次レビューの「見直した」記録のIDの形。
  static final _weeklyReviewIdPattern = RegExp(r'^WRV-[0-9A-HJKMNP-TV-Z]{26}$');

  /// 行の置き場の欄（プロジェクト未定か、プロジェクトID）。
  static String _scopeOf(JsonRecord row) {
    final scope = row.str('scope');
    row.check(
      'scope',
      scope == unassignedScope || projectIdPattern.hasMatch(scope),
      '置き場ではありません',
    );
    return scope;
  }

  /// バックアップの確認結果を読む。最後の確認と、確かめた復元点（復元できたいちばん新しいバックアップ）だけを使う。
  void _readBackupChecks() {
    final pattern = RegExp(
      r'^90_system/backup-checks/(BKC-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final checks = <BackupCheck>[];
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = JsonRecord.versioned(e.value);
        final id = j.str('id');
        j.check('id', id == match.group(1), 'ファイル名と違います');
        final archive = j.str('archive', nonEmpty: true);
        j.check(
          'archive',
          !RegExp(r'[/\\\p{Cc}]', unicode: true).hasMatch(archive),
          'ファイル名ではありません',
        );
        final created = j.time('archive_created_at'),
            checked = j.time('checked_at'),
            ok = j.oneOf('status', const ['ok', 'failed']) == 'ok',
            issues = j.list('issues'),
            days = j.integer('verify_max_age_days', min: 1);
        j.check('issues', ok == issues.isEmpty, '確認の結果と合いません');
        checks.add(
          BackupCheck(
            id: id,
            archive: archive,
            archiveCreatedAt: created,
            checkedAt: checked,
            ok: ok,
            issueCount: issues.length,
            maxAgeDays: days,
            encrypted: j['encrypted'] == true,
          ),
        );
      } catch (error) {
        _problem(e.key, error);
      }
    }
    if (checks.isEmpty) return;
    checks.sort((a, b) => a.id.compareTo(b.id));
    backup = BackupStatus.of(checks);
  }

  /// 本体が書く「今週の気づき」の一覧を読む。根拠のメモがすべて届いている項目だけを使う。
  /// このアプリの知らない項目や欄（本体が後から足したもの）は無視する。
  void _readInsights() {
    const path = HubRepository.insightsPath;
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = JsonRecord.versioned(raw);
      final generatedAt = j.time('generated_at'),
          enabled = j.boolean('enabled'),
          interval = j.integer('interval_days', min: 1),
          problems = j.integer('record_problems', min: 0),
          latest = j.optRecord('latest'),
          attempt = j.optRecord('last_attempt');
      j.optTime('next_due_at');
      // 本体で無効にしたときは、何も出さない。
      if (!enabled) return;
      DateTime? createdAt;
      String? mode, runId;
      var feedback = false;
      final items = <InsightItem>[];
      var waiting = 0;
      if (latest != null) {
        runId = latest.str('id', pattern: HubRepository._insightRunId);
        createdAt = latest.time('created_at');
        mode = latest.str('mode');
        final list = latest.list('items', max: 100);
        // 反応と答えの欄（値がnullでもよい）をどの項目も持つときだけ、反応を付けられる本体の一覧とみなす。
        feedback = list.every(
          (i) =>
              i is Map && i.containsKey('reaction') && i.containsKey('answers'),
        );
        final seen = <String>{};
        for (final item in latest.records('items', max: 100)) {
          final key = item.str('key', pattern: HubRepository._insightKey);
          item.check('key', seen.add(key), '同じ項目が重なっています');
          final section = item.str('section'),
              text = item.str('text', nonBlank: true),
              step = item.optStr('first_step', nonBlank: true),
              sources = item.records('sources', nonEmpty: true, max: 20),
              reaction = item.optStr('reaction'),
              answers = item.has('answers')
                  ? item.records('answers', max: 20)
                  : const <JsonRecord>[];
          // 答えのメモ。この端末に届いていない答えは、届いてから示す（項目は載せる）。
          final answered = <InsightAnswer>[];
          for (final answer in answers) {
            final inputId = answer.str('input_id', pattern: inputIdPattern),
                at = answer.time('occurred_at');
            if (_inputs[inputId] != null) {
              answered.add(InsightAnswer(inputId: inputId, at: at));
            }
          }
          final parsed = <InsightSource>[], seenSources = <String>{};
          var missing = false;
          for (final source in sources) {
            final inputId = source.str('input_id', pattern: inputIdPattern);
            // 本体は同じメモを1つの項目の根拠に重ねて挙げない。
            source.check('input_id', seenSources.add(inputId), '同じメモが重なっています');
            final at = source.time('occurred_at'),
                corrected = source.boolean('corrected');
            final input = _inputs[inputId];
            if (input == null || input.kind == 'correction') missing = true;
            parsed.add(
              InsightSource(inputId: inputId, at: at, corrected: corrected),
            );
          }
          // このアプリの知らない欄は載せない。
          if (!insightSectionLabels.containsKey(section)) continue;
          // 根拠のメモが届いていない項目は開いて確かめられないので、届いてから載せる。
          if (missing) {
            waiting++;
            continue;
          }
          items.add(
            InsightItem(
              key: key,
              section: section,
              text: text.trim(),
              firstStep: step?.trim(),
              sources: parsed,
              // このアプリの知らない反応は、反応なしとして扱う。
              reaction: insightReactionLabels.containsKey(reaction)
                  ? reaction
                  : null,
              answers: answered,
            ),
          );
        }
      }
      String? failure;
      if (attempt != null) {
        final status = attempt.str('status'), error = attempt.optStr('error');
        if (status == 'failed') {
          failure = insightFailureLabels[error] ?? 'くわしい理由は「HOME.md」に';
        }
      }
      insights = Insights(
        runId: runId,
        generatedAt: generatedAt,
        feedback: feedback,
        intervalDays: interval,
        createdAt: createdAt,
        mode: mode,
        items: items,
        waiting: waiting,
        failure: failure,
        recordProblems: problems,
      );
    } catch (error) {
      insights = null;
      _problem(path, error);
    }
  }

  /// 「いつかやる」の見直しの記録（アイデア・休止中のプロジェクト。反映を確かめる時刻）と、本体が書く一覧を読む。
  /// 項目を移した記録は、ほかの印と同じく`_readItemMarkRecords`で読む。
  /// 有効な状態は、項目は項目一覧のsomeday、アイデア・プロジェクトは一覧（90_system/someday.json）を使う。
  void _readSomeday() {
    final reviewRecord = RegExp(
      r'^90_system/someday-reviews/(SDR-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final review = reviewRecord.firstMatch(e.key);
      if (review == null) continue;
      try {
        final j = JsonRecord.versioned(e.value);
        final id = j.str('id');
        j.check('id', id == review.group(1), 'ファイル名と違います');
        final at = j.time('created_at');
        j.oneOf('target', const ['idea', 'project']);
        j.str('target_id');
        j.oneOf('action', somedayReviewActions);
        // 次に再開を考える日（任意。nullは外した）。
        j.optDate('resume_on');
        _somedayReviewTimes[id] = at;
      } catch (error) {
        _problem(e.key, error);
      }
    }
    const path = '90_system/someday.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = JsonRecord.decode(raw);
      if (newerSchema(j.raw)) {
        _noteNewer(path);
        return;
      }
      j.requireVersion(1);
      final generated = j.time('generated_at');
      final entries = <SomedayEntry>[];
      for (final e in j.records('entries')) {
        switch (e['kind']) {
          case 'item':
            final scope = e.str('scope'),
                key = e.str('item_key', pattern: _itemKeyPattern),
                section = e.oneOf('section', const ['next', 'open']),
                label = e.str('label'),
                text = e.str('text'),
                title = e.str('title');
            entries.add(
              SomedayEntry(
                kind: 'item',
                id: key,
                title: text,
                label: label,
                scope: scope,
                section: section,
                since: e.date('since'),
                reviewed: e.date('reviewed'),
                place: title,
              ),
            );
          case 'project':
            final id = e.str('project_id', pattern: projectIdPattern),
                title = e.str('title');
            entries.add(
              SomedayEntry(
                kind: 'project',
                id: id,
                title: title,
                since: e.optDate('since'),
                reviewed: e.optDate('reviewed'),
                resumeOn: e.optDate('resume_on'),
              ),
            );
          case 'idea':
            final id = e.str('idea_id', pattern: ideaIdPattern),
                summary = e.str('summary'),
                ideaPath = e.str('path');
            entries.add(
              SomedayEntry(
                kind: 'idea',
                id: id,
                title: summary,
                since: e.date('since'),
                reviewed: e.date('reviewed'),
                path: ideaPath,
              ),
            );
          default:
            // 新しい本体が足した種類は読み飛ばす（一覧全体は捨てない）。
            continue;
        }
      }
      // しまったアイデア。この欄を書かない本体では空。形の合わない行は読み飛ばす（一覧全体は捨てない）。
      final closed = <String, ClosedIdea>{};
      if (j['closed_ideas'] case final List rows) {
        for (final row in rows) {
          if (row is! Map) continue;
          try {
            final e = JsonRecord(row);
            final id = e.str('idea_id', pattern: ideaIdPattern);
            closed[id] = ClosedIdea(
              id: id,
              action: e.oneOf('action', const ['start', 'drop']),
              on: e.date('on'),
            );
          } on RecordFormatException {
            continue;
          }
        }
      }
      somedayEntries.addAll(entries);
      closedIdeas.addAll(closed);
      somedayGeneratedAt = generated;
    } catch (error) {
      _problem(path, error);
    }
  }

  /// 反映を待っている、アイデア・休止中のプロジェクトの見直しの依頼（[target]はideaかproject）。
  String? somedayReviewRequestIdFor(String target, String id) =>
      _outstandingSomedayReviews['$target:$id'];

  /// 「いつかやる」の一覧の[e]について、見直す依頼か、片付ける・休む・始める依頼を送って、反映を待っているか。
  bool somedayAsked(SomedayEntry e) => switch (e.kind) {
    'item' =>
      somedayRequestIdFor(e.id) != null ||
          itemRequestIdFor(e.id) != null ||
          waitRequestIdFor(e.id) != null,
    'project' =>
      somedayReviewRequestIdFor('project', e.id) != null ||
          projectStatusRequestIdFor(e.id) != null,
    _ => somedayReviewRequestIdFor('idea', e.id) != null,
  };

  /// 「いつかやる」に置いているアイデアか（本体の一覧に載っている）。
  bool somedayIdea(String ideaId) =>
      somedayEntries.any((e) => e.kind == 'idea' && e.id == ideaId);

  /// 本人がしまったアイデアか（本体の一覧の`closed_ideas`に載っている）。
  bool closedIdea(String ideaId) => closedIdeas.containsKey(ideaId);

  /// 「いつかやる」の一覧のうち、見直していないとみなす行（最後に見直してから既定の日数以上）。
  List<SomedayEntry> staleSomedayEntries(String today) => [
    for (final e in somedayEntries)
      if (e.stale(today, intakeFeatures.somedayReviewDays)) e,
  ];

  /// 再開を考える日が来た休止中のプロジェクト（日の古い順。本体の`dueResumes`と同じ）。
  /// 一覧ができた後に再開・完了にしたもの、統合したものは出さない。
  List<SomedayEntry> dueResumes(String today) =>
      [
        for (final e in somedayEntries)
          if (e.kind == 'project' &&
              e.resumeDue(today) &&
              projects[e.id]?.lifecycle == 'paused' &&
              projects[e.id]?.merged == false)
            e,
      ]..sort((a, b) {
        final order = a.resumeOn!.compareTo(b.resumeOn!);
        return order != 0 ? order : a.id.compareTo(b.id);
      });

  /// 休止中のプロジェクトの、「いつかやる」の一覧の行。なければnull。
  SomedayEntry? pausedEntryOf(String projectId) =>
      projects[projectId]?.lifecycle != 'paused'
      ? null
      : somedayEntries
            .where((e) => e.kind == 'project' && e.id == projectId)
            .firstOrNull;

  /// 週次レビューの「見直した」記録（反映を確かめる時刻）と、本体が書く点検の一覧を読む。
  void _readWeeklyReview() {
    final record = RegExp(
      r'^90_system/weekly-reviews/(WRV-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = record.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = JsonRecord.versioned(e.value);
        final id = j.str('id');
        j.check('id', id == match.group(1), 'ファイル名と違います');
        final on = j.date('on'), at = j.time('created_at');
        _weeklyReviewTimes[id] = at;
        _weeklyReviewDays.add(on);
      } catch (error) {
        _problem(e.key, error);
      }
    }
    const path = '90_system/weekly-review.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = JsonRecord.decode(raw);
      if (newerSchema(j.raw)) {
        _noteNewer(path);
        return;
      }
      j.requireVersion(1);
      final generated = j.time('generated_at');
      int count(JsonRecord r, String key) => r.integer(key, min: 0);
      int days(String key) => j.integer(key, min: 1, max: 3650);

      List<WeeklyItem> items(String key, String kind) {
        // 期日の段と目安を過ぎた段は期日、ほかは根拠の日付（since）を持つ。
        final dateKey = kind == 'dated' || kind == 'soft' ? 'due' : 'since';
        return [
          for (final e in j.records(key))
            WeeklyItem(
              scope: _scopeOf(e),
              key: e.str('item_key', pattern: _itemKeyPattern),
              section: e.oneOf('section', const ['next', 'open']),
              label: e.str('label'),
              text: e.str('text'),
              date: e.date(dateKey),
              bucket: kind == 'dated'
                  ? e.oneOf('bucket', const ['overdue', 'today', 'week'])
                  : null,
              check: kind == 'waiting' && e.boolean('check'),
            ),
        ];
      }

      // 1件でもあるときだけ書かれる段（対応前の本体にはない）。ないときは空の一覧と0件。
      List<WeeklyItem> optionalItems(String key, String kind) =>
          j.has(key) ? items(key, kind) : const [];
      int optionalCount(String key) => j.has(key) ? count(j, key) : 0;

      List<WeeklyConcern> concernRows(String key) => [
        for (final e in j.records(key))
          WeeklyConcern(
            projectId: e.str('project_id', pattern: projectIdPattern),
            title: e.str('title'),
            concernId: e.str('concern_id', pattern: concernIdPattern),
            text: e.str('text'),
            weight: e.oneOf('weight', concernWeights),
            reviewOn: e.optDate('review_on'),
            lastLooked: e.date('last_looked'),
            due: e.boolean('due'),
            quiet: e.boolean('quiet'),
          ),
      ];

      final last = j.optRecord('last_review');
      final lastId = last?.str('id', pattern: _weeklyReviewIdPattern),
          lastOn = last?.date('on');
      final projectRows = j.records('projects');
      final inbox = j.record('inbox'),
          unassigned = j.record('unassigned'),
          someday = j.record('someday');
      final projects = <WeeklyProject>[
        for (final p in projectRows)
          WeeklyProject(
            id: p.str('project_id', pattern: projectIdPattern),
            title: p.str('title'),
            next: p.optInt('next', min: 0),
            open: p.optInt('open', min: 0),
            waiting: count(p, 'waiting'),
            hints: count(p, 'hints'),
            stale: p.boolean('stale'),
          ),
      ];
      weeklyReview = WeeklyReview(
        generatedAt: generated,
        intervalDays: days('interval_days'),
        nextStaleDays: days('next_stale_days'),
        openStaleDays: days('open_stale_days'),
        projectStaleDays: days('project_stale_days'),
        lastReviewId: lastId,
        lastReviewOn: lastOn,
        candidates: count(inbox, 'candidates'),
        drafts: count(inbox, 'drafts'),
        unassignedActions: count(unassigned, 'actions'),
        unassignedSuggestions: count(unassigned, 'suggestions'),
        projects: projects,
        lingering: items('lingering', 'lingering'),
        lingeringTotal: count(j, 'lingering_total'),
        waiting: items('waiting', 'waiting'),
        // 止まった取りかかり中。
        progressStale: optionalItems('progress_stale', 'progress'),
        progressStaleTotal: optionalCount('progress_stale_total'),
        // 動きのないAIに任せた項目と、期日のない頼まれたこと。
        delegatedStale: optionalItems('delegated_stale', 'delegated'),
        delegatedStaleTotal: optionalCount('delegated_stale_total'),
        promiseUndated: optionalItems('promise_undated', 'promise'),
        promiseUndatedTotal: optionalCount('promise_undated_total'),
        // 決めかねている問い。
        undecided: optionalItems('undecided', 'undecided'),
        undecidedTotal: optionalCount('undecided_total'),
        undecidedDays: j.has('undecided_days')
            ? days('undecided_days')
            : optionsUndecidedDaysDefault,
        // 見直す懸念。
        concerns: j.has('concerns') ? concernRows('concerns') : const [],
        concernsTotal: optionalCount('concerns_total'),
        concernQuietDays: j.has('concern_quiet_days')
            ? days('concern_quiet_days')
            : concernQuietDays,
        // 目安を過ぎたままの項目。
        softLate: optionalItems('soft_late', 'soft'),
        softLateTotal: optionalCount('soft_late_total'),
        softLateDays: j.has('soft_late_days')
            ? days('soft_late_days')
            : softLateReviewDays,
        dated: items('dated', 'dated'),
        datedTotal: count(j, 'dated_total'),
        somedayTotal: count(someday, 'total'),
        somedayStale: count(someday, 'stale'),
      );
    } catch (error) {
      _problem(path, error);
    }
  }

  /// 増えた・片付けたの週ごとの推移（本体のitem-flow.json）。読めなければ問題として示し、図を出さない。
  void _readItemFlow() {
    const path = '90_system/item-flow.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = JsonRecord.decode(raw);
      if (newerSchema(j.raw)) {
        _noteNewer(path);
        return;
      }
      j.requireVersion(1);
      final generated = j.time('generated_at');
      final scopeRows = j.records('scopes');
      List<FlowWeek> weeks(JsonRecord r) => [
        for (final w in r.records('weeks'))
          FlowWeek(
            week: w.date('week'),
            open: w.optInt('open', min: 0),
            added: w.optInt('added', min: 0),
            resolved: w.record('closed').integer('resolved', min: 0),
            excluded: w.record('closed').integer('excluded', min: 0),
            rounds: w.record('closed').integer('rounds', min: 0),
            someday: w.record('closed').integer('someday', min: 0),
          ),
      ];

      itemFlow = ItemFlow(
        generatedAt: generated,
        growingWeeks: j.integer('growing_weeks', min: 0),
        weeks: weeks(j),
        scopes: [
          for (final s in scopeRows)
            FlowScope(
              scope: _scopeOf(s),
              title: s.str('title'),
              growing: s.boolean('growing'),
              weeks: weeks(s),
            ),
        ],
      );
    } catch (error) {
      _problem(path, error);
    }
  }

  /// ふりかえり（REVIEW.md）を読む。作った日時と期間は、読めなければ示さない（本文は示す）。
  void _readDigest() {
    final raw = snapshot.files['REVIEW.md'];
    if (raw == null) return;
    try {
      final doc = parseMarkdown(raw), m = doc.meta;
      JsonRecord(m).requireVersion(1);
      final result = HubDigest(
        body: doc.body,
        generatedAt: timestamp(m['generated_at']),
        periodDays: m['period_days'] is int ? m['period_days'] : null,
      );
      if (!generatedIntact(raw, m)) {
        result.warnings.add('ふりかえりの整合性を確認できません。手動変更や同期の途中の可能性があります。');
      }
      digestDocument = result;
    } catch (error) {
      _problem('REVIEW.md', error);
    }
  }

  String _insightTitle(Object? runId, Object? key) {
    if (insights?.runId != runId) return '前の週の気づき';
    final item = insights!.items.where((i) => i.key == key).firstOrNull;
    return item == null ? '今週の気づき（この端末に出ていない項目）' : clip(item.text, 30);
  }

  /// 今週の気づきへの反応の記録（90_system/insight-reactions）。読めない記録は飛ばす（本体のdoctorが示す）。
  Map<String, ({String ref, DateTime decidedAt, DateTime createdAt})>
  _insightReactionRecords() {
    final records =
        <String, ({String ref, DateTime decidedAt, DateTime createdAt})>{};
    final name = RegExp(
      r'^90_system/insight-reactions/(IRX-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in snapshot.files.entries) {
      final id = name.firstMatch(e.key)?.group(1);
      if (id == null) continue;
      try {
        final j = JsonRecord.decode(e.value);
        j.check('id', j['id'] == id, 'ファイル名と違います');
        final runId = j.str('run_id'),
            itemKey = j.str('item_key'),
            decided = j.time('decided_at'),
            created = j.time('created_at');
        records[id] = (
          ref: '$runId|$itemKey',
          decidedAt: decided,
          createdAt: created,
        );
      } catch (_) {
        continue;
      }
    }
    return records;
  }

  /// 項目ごとの、反映を待っている反応（noneは反応を外す依頼）。
  ///
  /// 同じ項目への反応は、本人が押した日時が最後の依頼だけを見る（本体も同じ順で有効な反応を決める）。
  /// 受付前の依頼と、受け付けた記録より後の一覧がまだ届いていない依頼を、反映待ちとして示す。
  /// 一覧が既に同じ反応を示していれば、反映待ちにしない（内容が同じとき、本体は一覧を書き直さない）。
  void _insightReactionRequests(List<(IntakeStatus, Map, String?)> items) {
    final current = insights;
    if (current == null || current.runId == null) return;
    final records = _insightReactionRecords();
    final latest = <String, (IntakeStatus, Map, String?)>{};
    for (final entry in items) {
      final (item, m, _) = entry;
      if (m['run_id'] != current.runId ||
          !['waiting', 'accepted'].contains(item.state)) {
        continue;
      }
      final key = m['item_key'] as String, before = latest[key]?.$1;
      if (before == null ||
          (item.at ?? DateTime(0)).compareTo(before.at ?? DateTime(0)) > 0 ||
          (item.at == before.at && item.id.compareTo(before.id) > 0)) {
        latest[key] = entry;
      }
    }
    for (final MapEntry(:key, value: (item, m, reactionId)) in latest.entries) {
      final wanted = m['reaction'] == 'none' ? null : m['reaction'] as String;
      final shown = current.items.where((i) => i.key == key).firstOrNull;
      if (shown == null || shown.reaction == wanted) continue;
      if (item.state == 'accepted') {
        final record = reactionId == null ? null : records[reactionId];
        if (record != null) {
          // 本体と同じ順（押した日時、記録した日時、ID）で、この項目の最後の記録を求める。
          // この依頼の記録が最後でなければ、後の判断（別の端末やCLI）が有効なので一覧に従う。
          final newest = records.entries
              .where((r) => r.value.ref == record.ref)
              .reduce((a, b) {
                final c = a.value.decidedAt.compareTo(b.value.decidedAt) != 0
                    ? a.value.decidedAt.compareTo(b.value.decidedAt)
                    : a.value.createdAt.compareTo(b.value.createdAt) != 0
                    ? a.value.createdAt.compareTo(b.value.createdAt)
                    : a.key.compareTo(b.key);
                return c > 0 ? a : b;
              });
          if (newest.key != reactionId) continue;
          // 記録より後に作られた一覧が届いていれば、一覧に従う。
          if (!current.generatedAt.isBefore(record.createdAt)) continue;
        }
        item.detail = 'Mac miniが受け取り済み。今週の気づきの一覧の同期を待っています。';
      }
      _pendingInsightReactions[key] = (requestId: item.id, reaction: wanted);
    }
  }

  /// 今週の気づきの項目に示す反応。反映を待っている依頼があればその反応（pendingがtrue）、なければ本体の記録。
  ({String? reaction, bool pending}) insightReactionOf(InsightItem item) {
    final waiting = _pendingInsightReactions[item.key];
    return waiting == null
        ? (reaction: item.reaction, pending: false)
        : (reaction: waiting.reaction, pending: true);
  }

  /// 「見直した」の反映状況。記録の作成後に本体が点検の一覧を書き、同期されていれば反映済みとする。
  void _weeklyReviewRequest(IntakeStatus item, String? recordId) {
    var waiting = false;
    if (item.state == 'accepted') {
      final at = _weeklyReviewTimes[recordId],
          generated = weeklyReview?.generatedAt;
      if (at == null || generated == null || generated.isBefore(at)) {
        waiting = true;
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      } else {
        item.detail = '週次レビューの見直しをMac miniが記録しました。';
      }
    } else if (item.state == 'waiting') {
      waiting = true;
    }
    if (waiting) _outstandingWeeklyReview = item.id;
  }

  /// 見直しの依頼の対象の表示名（アイデアの題か、プロジェクトの名前）。
  String _somedayTargetTitle(String target, String id) => target == 'project'
      ? projects[id]?.title ?? id
      : clip(ideaRecord(id)?.title ?? id, 80);

  /// アイデア・休止中のプロジェクトの見直しの反映状況。記録の作成後に本体が「いつかやる」の一覧を書き、同期されていれば反映済みとする。
  void _somedayReviewRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    var waiting = false;
    if (item.state == 'accepted') {
      final at = _somedayReviewTimes[recordId], generated = somedayGeneratedAt;
      if (at == null || generated == null || generated.isBefore(at)) {
        waiting = true;
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      } else {
        item.detail = '「いつかやる」の見直しをMac miniが反映しました。';
      }
    } else if (item.state == 'waiting') {
      waiting = true;
    }
    if (waiting) {
      _outstandingSomedayReviews['${m['target']}:${m['target_id']}'] = item.id;
    }
  }
}
