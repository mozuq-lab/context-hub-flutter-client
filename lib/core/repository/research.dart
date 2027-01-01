part of '../repository.dart';

/// 「調べてまとめる」の結果の読み取りと、依頼の受付との結び付け。
extension HubRepositoryResearch on HubRepository {
  /// この調べた結果から資料として保存したメモ（Vaultに届いたもの）の入力ID。まだなければnull。
  String? researchSavedAs(String researchId) => _inputs.entries
      .where(
        (e) =>
            e.value.metadata['meta'] is Map &&
            (e.value.metadata['meta'] as Map)['research_id'] == researchId,
      )
      .map((e) => e.key)
      .firstOrNull;

  /// この調べた結果から資料として保存し、まだVaultに届いていないメモの依頼があるか。
  bool researchSavePending(String researchId) =>
      _pendingResearchSaves.containsKey(researchId);

  /// 依頼の受付と結果を結び付ける。結果は受付のresearchIdか、結果の記録の受付ID（source_event_id）で探す。
  void _researchRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String body,
    String? researchId,
    DateTime? receivedAt,
  ) {
    final result =
        _researchResults[researchId] ??
        _researchResults.values
            .where((r) => r.requestId == item.id)
            .firstOrNull;
    if (item.state == 'accepted') {
      // 本体は結果を保存期間の後に片付ける（依頼の受付ファイルと受領記録は残る）。
      final expired =
          receivedAt != null &&
          snapshot.loadedAt.difference(receivedAt) >
              const Duration(days: researchRetentionDays);
      final off = intakeFeatures.researchOff;
      item.detail = result != null
          ? researchStatus(result, researchOff: off)
          : expired
          ? '結果は保存期間（$researchRetentionDays日）を過ぎたため、本体が片付けました。'
          : off
          ? researchDisabledWaiting
          : 'Mac miniが受け取り済み。次のAI読み取りのときに調べます。';
    }
    researches.add(
      ResearchThread(
        question: body.trim(),
        project: m['project'] as String?,
        useRecords: m['records'] != false,
        at: item.at ?? result?.askedAt ?? DateTime(0),
        request: item,
        result: result,
      ),
    );
  }

  /// CLIなど、この端末の受付ファイルからではない依頼の結果も並べ、新しい順にする。
  void _researchFromElsewhere() {
    final shown = researches.map((r) => r.result?.id).whereType<String>().toSet();
    for (final result in _researchResults.values) {
      if (shown.contains(result.id)) continue;
      researches.add(
        ResearchThread(
          question: result.question,
          project: result.project,
          useRecords: result.useRecords,
          at: result.askedAt,
          result: result,
        ),
      );
    }
    researches.sort((a, b) => b.at.compareTo(a.at));
  }

  /// 調べてまとめるの結果（`90_system/research/RSR-*.json`）。形式の合わない記録は問題として示し、使わない。
  void _readResearch() {
    final name = RegExp(
      r'^90_system/research/(RSR-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final webRef = RegExp(r'^W[0-9]{1,2}$'), recordRef = RegExp(r'^S[0-9]{1,2}$');
    final kinds = {'memo', 'work-summary'};
    bool within(dynamic v, int max) => v is String && v.length <= max;
    for (final e in _files.entries) {
      final id = name.firstMatch(e.key)?.group(1);
      if (id == null) continue;
      try {
        final j = jsonDecode(e.value);
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final asked = j is Map ? timestamp(j['asked_at']) : null;
        if (j is! Map ||
            j['schema_version'] != 1 ||
            j['id'] != id ||
            !researchStatusLabels.containsKey(j['status']) ||
            j['question'] is! String ||
            (j['question'] as String).trim().isEmpty ||
            (j['question'] as String).length > researchQuestionChars ||
            (j['project'] != null &&
                (j['project'] is! String ||
                    !projectIdPattern.hasMatch(j['project']))) ||
            j['use_records'] is! bool ||
            asked == null ||
            !within(j['title'], researchTitleChars) ||
            !within(j['report'], researchReportChars) ||
            j['web_sources'] is! List ||
            (j['web_sources'] as List).length > researchMaxWebSources ||
            j['record_sources'] is! List ||
            (j['record_sources'] as List).length > researchMaxRecords ||
            (j['records_error'] != null &&
                !researchRecordsErrorKinds.contains(j['records_error'])) ||
            (j['error'] != null &&
                !researchFailureLabels.containsKey(j['error'])) ||
            (j['tools'] != null && j['tools'] is! List)) {
          throw const FormatException();
        }
        final web = <ResearchWebSource>[];
        for (final s in j['web_sources'] as List) {
          final url = s is Map ? s['url'] : null;
          if (s is! Map ||
              s['ref'] is! String ||
              !webRef.hasMatch(s['ref']) ||
              url is! String ||
              !isWebUrl(url) ||
              !within(s['title'], researchSourceTitleChars)) {
            throw const FormatException();
          }
          web.add((
            ref: s['ref'] as String,
            url: url,
            title: s['title'] as String,
          ));
        }
        final records = <ResearchRecordSource>[];
        for (final s in j['record_sources'] as List) {
          if (s is! Map ||
              s['ref'] is! String ||
              !recordRef.hasMatch(s['ref']) ||
              s['input_id'] is! String ||
              !inputIdPattern.hasMatch(s['input_id']) ||
              s['root_id'] is! String ||
              !inputIdPattern.hasMatch(s['root_id']) ||
              s['occurred_at'] is! String ||
              !kinds.contains(s['kind']) ||
              s['cited'] is! bool) {
            throw const FormatException();
          }
          records.add((
            ref: s['ref'] as String,
            inputId: s['input_id'] as String,
            cited: s['cited'] as bool,
          ));
        }
        final tools = j['tools'] is List
            ? (j['tools'] as List).whereType<String>().toList()
            : null;
        _researchResults[id] = ResearchResult(
          id: id,
          status: j['status'] as String,
          question: j['question'] as String,
          project: j['project'] as String?,
          useRecords: j['use_records'] as bool,
          requestId: j['source_event_id'] is String
              ? j['source_event_id'] as String
              : null,
          askedAt: asked,
          finishedAt: timestamp(j['finished_at']),
          title: j['title'] as String,
          report: j['report'] as String,
          webSources: web,
          recordSources: records,
          recordsError: j['records_error'] as String?,
          tools: tools,
          model: j['model'] is String ? j['model'] as String : null,
          error: j['error'] is String ? j['error'] as String : null,
          source: j['source'] is String ? j['source'] as String : '',
          attempts: switch (j['attempts']) {
            final int count when count >= 0 => count,
            _ => null,
          },
        );
      } catch (_) {
        _problem(e.key);
      }
    }
  }
}
