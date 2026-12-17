part of '../repository.dart';

/// 週次レビュー・いつかやるの一覧と見直し・今週の気づきと反応・まとめ（digest）・バックアップの確認の読み取り。
extension HubRepositoryReviews on HubRepository {
  /// 反映を待っている「見直した」の依頼（この端末や別の端末から送り、本体の一覧にまだ反映されていないもの）。
  String? get weeklyReviewRequestId => _outstandingWeeklyReview;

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
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final created = timestamp(j['archive_created_at']),
            checked = timestamp(j['checked_at']),
            issues = j['issues'],
            days = j['verify_max_age_days'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['archive'] is! String ||
            (j['archive'] as String).isEmpty ||
            RegExp(r'[/\\\p{Cc}]', unicode: true).hasMatch(j['archive']) ||
            created == null ||
            checked == null ||
            !['ok', 'failed'].contains(j['status']) ||
            issues is! List ||
            (j['status'] == 'ok') != issues.isEmpty ||
            days is! int ||
            days < 1) {
          throw const FormatException();
        }
        checks.add(
          BackupCheck(
            id: j['id'] as String,
            archive: j['archive'] as String,
            archiveCreatedAt: created,
            checkedAt: checked,
            ok: j['status'] == 'ok',
            issueCount: issues.length,
            maxAgeDays: days,
            encrypted: j['encrypted'] == true,
          ),
        );
      } catch (_) {
        _problem(e.key);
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
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final latest = j['latest'],
          attempt = j['last_attempt'],
          interval = j['interval_days'],
          problems = j['record_problems'];
      if (j['schema_version'] != 1 ||
          timestamp(j['generated_at']) == null ||
          j['enabled'] is! bool ||
          interval is! int ||
          interval < 1 ||
          problems is! int ||
          problems < 0 ||
          (latest != null && latest is! Map) ||
          (attempt != null && attempt is! Map) ||
          (j['next_due_at'] != null && timestamp(j['next_due_at']) == null)) {
        throw const FormatException();
      }
      // 本体で無効にしたときは、何も出さない。
      if (j['enabled'] == false) return;
      DateTime? createdAt;
      String? mode, runId;
      var feedback = false;
      final items = <InsightItem>[];
      var waiting = 0;
      if (latest is Map) {
        final id = latest['id'], list = latest['items'], kind = latest['mode'];
        createdAt = timestamp(latest['created_at']);
        if (id is! String ||
            !HubRepository._insightRunId.hasMatch(id) ||
            createdAt == null ||
            kind is! String ||
            list is! List ||
            list.length > 100) {
          throw const FormatException();
        }
        mode = kind;
        runId = id;
        feedback = list.every(
          (i) =>
              i is Map && i.containsKey('reaction') && i.containsKey('answers'),
        );
        final seen = <String>{};
        for (final item in list) {
          if (item is! Map) throw const FormatException();
          final key = item['key'],
              section = item['section'],
              text = item['text'],
              step = item['first_step'],
              sources = item['sources'],
              reaction = item['reaction'],
              answers = item['answers'] ?? const [];
          if (key is! String ||
              !HubRepository._insightKey.hasMatch(key) ||
              !seen.add(key) ||
              section is! String ||
              text is! String ||
              text.trim().isEmpty ||
              (step != null && (step is! String || step.trim().isEmpty)) ||
              sources is! List ||
              sources.isEmpty ||
              sources.length > 20 ||
              (reaction != null && reaction is! String) ||
              answers is! List ||
              answers.length > 20) {
            throw const FormatException();
          }
          // 答えのメモ。この端末に届いていない答えは、届いてから示す（項目は載せる）。
          final answered = <InsightAnswer>[];
          for (final answer in answers) {
            final inputId = answer is Map ? answer['input_id'] : null,
                at = answer is Map ? timestamp(answer['occurred_at']) : null;
            if (inputId is! String ||
                !inputIdPattern.hasMatch(inputId) ||
                at == null) {
              throw const FormatException();
            }
            if (_inputs[inputId] != null) {
              answered.add(InsightAnswer(inputId: inputId, at: at));
            }
          }
          final parsed = <InsightSource>[], seenSources = <String>{};
          var missing = false;
          for (final source in sources) {
            if (source is! Map) throw const FormatException();
            final inputId = source['input_id'],
                at = timestamp(source['occurred_at']),
                corrected = source['corrected'];
            // 本体は同じメモを1つの項目の根拠に重ねて挙げない。
            if (inputId is! String ||
                !inputIdPattern.hasMatch(inputId) ||
                !seenSources.add(inputId) ||
                at == null ||
                corrected is! bool) {
              throw const FormatException();
            }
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
              firstStep: (step as String?)?.trim(),
              sources: parsed,
              // このアプリの知らない反応は、反応なしとして扱う。
              reaction: insightReactionLabels.containsKey(reaction)
                  ? reaction as String
                  : null,
              answers: answered,
            ),
          );
        }
      }
      String? failure;
      if (attempt is Map) {
        final status = attempt['status'], error = attempt['error'];
        if (status is! String || (error != null && error is! String)) {
          throw const FormatException();
        }
        if (status == 'failed') {
          failure = insightFailureLabels[error] ?? '理由は本体のHOMEで確認';
        }
      }
      insights = Insights(
        runId: runId,
        generatedAt: timestamp(j['generated_at'])!,
        feedback: feedback,
        intervalDays: interval,
        createdAt: createdAt,
        mode: mode,
        items: items,
        waiting: waiting,
        failure: failure,
        recordProblems: problems,
      );
    } catch (_) {
      insights = null;
      _problem(path);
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
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != review.group(1) ||
            at == null ||
            !const ['idea', 'project'].contains(j['target']) ||
            j['target_id'] is! String ||
            !somedayReviewActions.contains(j['action'])) {
          throw const FormatException();
        }
        _somedayReviewTimes[j['id'] as String] = at;
      } catch (_) {
        _problem(e.key);
      }
    }
    const path = '90_system/someday.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      final generated = timestamp(j['generated_at']);
      if (j['schema_version'] != 1 ||
          j['entries'] is! List ||
          generated == null) {
        throw const FormatException();
      }
      final entries = <SomedayEntry>[];
      String? date(Object? v, {bool nullable = false}) {
        if (v == null && nullable) return null;
        if (!validScheduleDate(v)) throw const FormatException();
        return v as String;
      }

      for (final e in j['entries'] as List) {
        if (e is! Map) throw const FormatException();
        switch (e['kind']) {
          case 'item':
            if (e['scope'] is! String ||
                e['item_key'] is! String ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(e['item_key']) ||
                !const ['next', 'open'].contains(e['section']) ||
                e['label'] is! String ||
                e['text'] is! String ||
                e['title'] is! String) {
              throw const FormatException();
            }
            entries.add(
              SomedayEntry(
                kind: 'item',
                id: e['item_key'] as String,
                title: e['text'] as String,
                label: e['label'] as String,
                scope: e['scope'] as String,
                section: e['section'] as String,
                since: date(e['since']),
                reviewed: date(e['reviewed']),
                place: e['title'] as String,
              ),
            );
          case 'project':
            if (e['project_id'] is! String ||
                !projectIdPattern.hasMatch(e['project_id']) ||
                e['title'] is! String) {
              throw const FormatException();
            }
            entries.add(
              SomedayEntry(
                kind: 'project',
                id: e['project_id'] as String,
                title: e['title'] as String,
                since: date(e['since'], nullable: true),
                reviewed: date(e['reviewed'], nullable: true),
              ),
            );
          case 'idea':
            if (e['idea_id'] is! String ||
                !RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$')
                    .hasMatch(e['idea_id']) ||
                e['summary'] is! String ||
                e['path'] is! String) {
              throw const FormatException();
            }
            entries.add(
              SomedayEntry(
                kind: 'idea',
                id: e['idea_id'] as String,
                title: e['summary'] as String,
                since: date(e['since']),
                reviewed: date(e['reviewed']),
                path: e['path'] as String,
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
        for (final e in rows) {
          if (e is Map &&
              e['idea_id'] is String &&
              ideaIdPattern.hasMatch(e['idea_id']) &&
              const ['start', 'drop'].contains(e['action']) &&
              validScheduleDate(e['on'])) {
            closed[e['idea_id'] as String] = ClosedIdea(
              id: e['idea_id'] as String,
              action: e['action'] as String,
              on: e['on'] as String,
            );
          }
        }
      }
      somedayEntries.addAll(entries);
      closedIdeas.addAll(closed);
      somedayGeneratedAt = generated;
    } catch (_) {
      _problem(path);
    }
  }

  /// 反映を待っている、アイデア・休止中のプロジェクトの見直しの依頼（[target]はideaかproject）。
  String? somedayReviewRequestIdFor(String target, String id) =>
      _outstandingSomedayReviews['$target:$id'];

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

  /// 週次レビューの「見直した」記録（反映を確かめる時刻）と、本体が書く点検の一覧を読む。
  void _readWeeklyReview() {
    final record = RegExp(
      r'^90_system/weekly-reviews/(WRV-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = record.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            !validScheduleDate(j['on']) ||
            at == null) {
          throw const FormatException();
        }
        _weeklyReviewTimes[j['id'] as String] = at;
        _weeklyReviewDays.add(j['on'] as String);
      } catch (_) {
        _problem(e.key);
      }
    }
    const path = '90_system/weekly-review.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      final generated = timestamp(j['generated_at']);
      int count(Object? v) {
        if (v is! int || v < 0) throw const FormatException();
        return v;
      }

      int days(Object? v) {
        if (v is! int || v < 1 || v > 3650) throw const FormatException();
        return v;
      }

      Map<String, dynamic> map(Object? v) {
        if (v is! Map<String, dynamic>) throw const FormatException();
        return v;
      }

      List<WeeklyItem> items(Object? v, String kind) {
        if (v is! List) throw const FormatException();
        return [
          for (final e in v)
            if (e is! Map ||
                e['scope'] is! String ||
                (e['scope'] != unassignedScope &&
                    !projectIdPattern.hasMatch(e['scope'])) ||
                e['item_key'] is! String ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(e['item_key']) ||
                !const ['next', 'open'].contains(e['section']) ||
                e['label'] is! String ||
                e['text'] is! String ||
                !validScheduleDate(
                  e[kind == 'dated' || kind == 'soft' ? 'due' : 'since'],
                ) ||
                (kind == 'dated' &&
                    !const [
                      'overdue',
                      'today',
                      'week',
                    ].contains(e['bucket'])) ||
                (kind == 'waiting' && e['check'] is! bool))
              throw const FormatException()
            else
              WeeklyItem(
                scope: e['scope'] as String,
                key: e['item_key'] as String,
                section: e['section'] as String,
                label: e['label'] as String,
                text: e['text'] as String,
                date:
                    e[kind == 'dated' || kind == 'soft' ? 'due' : 'since']
                        as String,
                bucket: kind == 'dated' ? e['bucket'] as String : null,
                check: kind == 'waiting' && e['check'] == true,
              ),
        ];
      }

      List<WeeklyConcern> concernRows(Object? v) {
        if (v is! List) throw const FormatException();
        return [
          for (final e in v)
            if (e is! Map ||
                e['project_id'] is! String ||
                !projectIdPattern.hasMatch(e['project_id']) ||
                e['title'] is! String ||
                e['concern_id'] is! String ||
                !concernIdPattern.hasMatch(e['concern_id']) ||
                e['text'] is! String ||
                !concernWeights.contains(e['weight']) ||
                (e['review_on'] != null &&
                    !validScheduleDate(e['review_on'])) ||
                !validScheduleDate(e['last_looked']) ||
                e['due'] is! bool ||
                e['quiet'] is! bool)
              throw const FormatException()
            else
              WeeklyConcern(
                projectId: e['project_id'] as String,
                title: e['title'] as String,
                concernId: e['concern_id'] as String,
                text: e['text'] as String,
                weight: e['weight'] as String,
                reviewOn: e['review_on'] as String?,
                lastLooked: e['last_looked'] as String,
                due: e['due'] as bool,
                quiet: e['quiet'] as bool,
              ),
        ];
      }

      final last = j['last_review'];
      if (j['schema_version'] != 1 ||
          generated == null ||
          (last != null &&
              (last is! Map ||
                  last['id'] is! String ||
                  !RegExp(r'^WRV-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(last['id']) ||
                  !validScheduleDate(last['on']))) ||
          j['projects'] is! List) {
        throw const FormatException();
      }
      final inbox = map(j['inbox']),
          unassigned = map(j['unassigned']),
          someday = map(j['someday']);
      final projects = <WeeklyProject>[
        for (final p in j['projects'] as List)
          if (p is! Map ||
              p['project_id'] is! String ||
              !projectIdPattern.hasMatch(p['project_id']) ||
              p['title'] is! String ||
              (p['next'] != null && (p['next'] is! int || p['next'] < 0)) ||
              (p['open'] != null && (p['open'] is! int || p['open'] < 0)) ||
              p['stale'] is! bool)
            throw const FormatException()
          else
            WeeklyProject(
              id: p['project_id'] as String,
              title: p['title'] as String,
              next: p['next'] as int?,
              open: p['open'] as int?,
              waiting: count(p['waiting']),
              hints: count(p['hints']),
              stale: p['stale'] as bool,
            ),
      ];
      weeklyReview = WeeklyReview(
        generatedAt: generated,
        intervalDays: days(j['interval_days']),
        nextStaleDays: days(j['next_stale_days']),
        openStaleDays: days(j['open_stale_days']),
        projectStaleDays: days(j['project_stale_days']),
        lastReviewId: last is Map ? last['id'] as String : null,
        lastReviewOn: last is Map ? last['on'] as String : null,
        candidates: count(inbox['candidates']),
        drafts: count(inbox['drafts']),
        unassignedActions: count(unassigned['actions']),
        unassignedSuggestions: count(unassigned['suggestions']),
        projects: projects,
        lingering: items(j['lingering'], 'lingering'),
        lingeringTotal: count(j['lingering_total']),
        waiting: items(j['waiting'], 'waiting'),
        // 止まった取りかかり中は、1件でもあるときだけ書かれる（対応前の本体にはない）。
        progressStale: j['progress_stale'] == null
            ? const []
            : items(j['progress_stale'], 'progress'),
        progressStaleTotal: j['progress_stale_total'] == null
            ? 0
            : count(j['progress_stale_total']),
        // 動きのないAIに任せた項目と、期日のない頼まれたこと。1件でもあるときだけ書かれる（対応前の本体にはない）。
        delegatedStale: j['delegated_stale'] == null
            ? const []
            : items(j['delegated_stale'], 'delegated'),
        delegatedStaleTotal: j['delegated_stale_total'] == null
            ? 0
            : count(j['delegated_stale_total']),
        promiseUndated: j['promise_undated'] == null
            ? const []
            : items(j['promise_undated'], 'promise'),
        promiseUndatedTotal: j['promise_undated_total'] == null
            ? 0
            : count(j['promise_undated_total']),
        // 決めかねている問い。1件でもあるときだけ書かれる（対応前の本体にはない）。
        undecided: j['undecided'] == null
            ? const []
            : items(j['undecided'], 'undecided'),
        undecidedTotal: j['undecided_total'] == null
            ? 0
            : count(j['undecided_total']),
        undecidedDays: j['undecided_days'] == null
            ? optionsUndecidedDaysDefault
            : days(j['undecided_days']),
        // 見直す懸念。1件でもあるときだけ書かれる（対応前の本体にはない）。
        concerns: j['concerns'] == null ? const [] : concernRows(j['concerns']),
        concernsTotal: j['concerns_total'] == null
            ? 0
            : count(j['concerns_total']),
        concernQuietDays: j['concern_quiet_days'] == null
            ? concernQuietDays
            : days(j['concern_quiet_days']),
        // 目安を過ぎたままの項目。1件でもあるときだけ書かれる（対応前の本体にはない）。
        softLate: j['soft_late'] == null
            ? const []
            : items(j['soft_late'], 'soft'),
        softLateTotal: j['soft_late_total'] == null
            ? 0
            : count(j['soft_late_total']),
        softLateDays: j['soft_late_days'] == null
            ? softLateReviewDays
            : days(j['soft_late_days']),
        dated: items(j['dated'], 'dated'),
        datedTotal: count(j['dated_total']),
        somedayTotal: count(someday['total']),
        somedayStale: count(someday['stale']),
      );
    } catch (_) {
      _problem(path);
    }
  }

  /// 増えた・片付けたの週ごとの推移（本体のitem-flow.json）。読めなければ問題として示し、図を出さない。
  void _readItemFlow() {
    const path = '90_system/item-flow.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      int count(Object? v) {
        if (v is! int || v < 0) throw const FormatException();
        return v;
      }

      int? maybe(Object? v) => v == null ? null : count(v);
      List<FlowWeek> weeks(Object? v) {
        if (v is! List) throw const FormatException();
        return [
          for (final w in v)
            if (w is! Map ||
                !validScheduleDate(w['week']) ||
                w['closed'] is! Map)
              throw const FormatException()
            else
              FlowWeek(
                week: w['week'] as String,
                open: maybe(w['open']),
                added: maybe(w['added']),
                resolved: count((w['closed'] as Map)['resolved']),
                excluded: count((w['closed'] as Map)['excluded']),
                rounds: count((w['closed'] as Map)['rounds']),
                someday: count((w['closed'] as Map)['someday']),
              ),
        ];
      }

      final generated = timestamp(j['generated_at']);
      if (j['schema_version'] != 1 ||
          generated == null ||
          j['scopes'] is! List) {
        throw const FormatException();
      }
      itemFlow = ItemFlow(
        generatedAt: generated,
        growingWeeks: count(j['growing_weeks']),
        weeks: weeks(j['weeks']),
        scopes: [
          for (final s in j['scopes'] as List)
            if (s is! Map ||
                s['scope'] is! String ||
                (s['scope'] != unassignedScope &&
                    !projectIdPattern.hasMatch(s['scope'])) ||
                s['title'] is! String ||
                s['growing'] is! bool)
              throw const FormatException()
            else
              FlowScope(
                scope: s['scope'] as String,
                title: s['title'] as String,
                growing: s['growing'] as bool,
                weeks: weeks(s['weeks']),
              ),
        ],
      );
    } catch (_) {
      _problem(path);
    }
  }

  void _readDigest() {
    final raw = snapshot.files['REVIEW.md'];
    if (raw == null) return;
    try {
      final doc = parseMarkdown(raw), m = doc.meta;
      if (m['schema_version'] != 1) throw const FormatException();
      final result = HubDigest(
        body: doc.body,
        generatedAt: timestamp(m['generated_at']),
        periodDays: m['period_days'] is int ? m['period_days'] : null,
      );
      if (!generatedIntact(raw, m)) {
        result.warnings.add('ふりかえりの整合性を確認できません。手動変更や同期の途中の可能性があります。');
      }
      digestDocument = result;
    } catch (_) {
      _problem('REVIEW.md');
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
        final j = jsonDecode(e.value);
        final decided = j is Map ? timestamp(j['decided_at']) : null,
            created = j is Map ? timestamp(j['created_at']) : null;
        if (j is! Map ||
            j['id'] != id ||
            j['run_id'] is! String ||
            j['item_key'] is! String ||
            decided == null ||
            created == null) {
          continue;
        }
        records[id] = (
          ref: '${j['run_id']}|${j['item_key']}',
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
