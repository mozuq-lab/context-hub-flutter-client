part of '../repository.dart';

/// 画面に出す抜き書き1件（本体のExcerptEntryと同じ）。[record]は元の記録、[latest]は最新の訂正（なければ元の記録）。
typedef ExcerptView = ({
  RecordExcerpt excerpt,
  HubRecord record,
  HubRecord latest,

  /// 載せるプロジェクト（本人が選んだもの、なければ元の記録で本人が指定したプロジェクト。統合済みなら統合先）。どれもなければnull。
  String? projectId,

  /// 元の記録が後から訂正され、最新の本文に抜き書きの文が見つからない。
  bool changed,
});

/// 記録の抜き書き（本体のrecord-excerpts）と、プロジェクトの数字（project-metrics・metric-values）の読み取り。
extension HubRepositoryExcerptsMetrics on HubRepository {
  static final _excerptPath = RegExp(
    r'^90_system/record-excerpts/(EXC-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _excerptKeys = {
    'schema_version',
    'id',
    'input_id',
    'source',
    'source_event_id',
    'created_at',
    'action',
    'quote',
    'note',
    'project',
    'removes',
  };
  static final _metricsPath = RegExp(
    r'^90_system/project-metrics/(PMT-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _metricsKeys = {
    'schema_version',
    'id',
    'project_id',
    'metrics',
    'base',
    'source',
    'source_event_id',
    'changed_at',
  };
  static final _valuePath = RegExp(
    r'^90_system/metric-values/(MVAL-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _valueKeys = {
    'schema_version',
    'id',
    'project_id',
    'metric',
    'on',
    'value',
    'note',
    'source',
    'source_event_id',
    'created_at',
  };

  /// 記録の出どころ（`source`・`source_event_id`）が本体の形に合うか。
  static bool _sourceOk(Map<String, dynamic> j, int eventMax) {
    final source = j['source'], event = j['source_event_id'];
    return source is String &&
        source.isNotEmpty &&
        source.length <= 200 &&
        (!j.containsKey('source_event_id') ||
            event is String && event.isNotEmpty && event.length <= eventMax);
  }

  /// 抜き書きの記録を読む（本体のrecordExcerptSchemaと同じ形だけを使う）。
  void _readExcerpts() {
    for (final e in _files.entries) {
      final match = _excerptPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final created = timestamp(j['created_at']), action = j['action'];
        final note = j['note'], project = j['project'], removes = j['removes'];
        final allowed = action == 'add'
            ? const {'quote', 'note', 'project'}
            : const {'removes'};
        if (j['schema_version'] != 1 ||
            j.keys.any(
              (k) =>
                  !_excerptKeys.contains(k) ||
                  (const {'quote', 'note', 'project', 'removes'}.contains(k) &&
                      !allowed.contains(k)),
            ) ||
            j['id'] != match.group(1) ||
            j['input_id'] is! String ||
            !inputIdPattern.hasMatch(j['input_id']) ||
            !_sourceOk(j, 1000) ||
            created == null ||
            (action == 'add'
                ? !validExcerptQuote(j['quote']) ||
                      (j.containsKey('note') && !validExcerptNote(note)) ||
                      (j.containsKey('project') &&
                          (project is! String ||
                              !projectIdPattern.hasMatch(project)))
                : action != 'remove' ||
                      removes is! String ||
                      !excerptIdPattern.hasMatch(removes))) {
          throw const FormatException();
        }
        _excerpts.add(
          RecordExcerpt(
            id: j['id'] as String,
            action: action as String,
            inputId: j['input_id'] as String,
            createdAt: created,
            quote: j['quote'] as String?,
            note: note as String?,
            project: project as String?,
            removes: removes as String?,
          ),
        );
      } catch (_) {
        _problem(e.key);
      }
    }
    _excerpts.sort((a, b) => a.id.compareTo(b.id));
  }

  /// 数字の定義と値の記録を読む。定義はプロジェクトごとに最後の記録（IDの新しいもの）を残す。
  void _readMetrics() {
    for (final e in _files.entries) {
      final match = _metricsPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final at = timestamp(j['changed_at']), list = j['metrics'];
        if (j['schema_version'] != 1 ||
            j.keys.any((k) => !_metricsKeys.contains(k)) ||
            !j.containsKey('base') ||
            !_sourceOk(j, 200) ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            !projectIdPattern.hasMatch(j['project_id']) ||
            (j['base'] != null &&
                (j['base'] is! String ||
                    !metricsRecordIdPattern.hasMatch(j['base']))) ||
            list is! List ||
            list.length > metricsMax ||
            at == null) {
          throw const FormatException();
        }
        final metrics = list.map(Metric.tryParse).toList();
        if (metrics.contains(null) ||
            metrics.map((m) => m!.id).toSet().length != metrics.length) {
          throw const FormatException();
        }
        final id = j['id'] as String, projectId = j['project_id'] as String;
        _metricRecordIds.add(id);
        for (final m in metrics) {
          final first = _metricFirstRecord[m!.id!];
          if (first == null || id.compareTo(first) < 0) {
            _metricFirstRecord[m.id!] = id;
            _metricDefinedAt[m.id!] = at;
          }
        }
        final last = _metrics[projectId];
        if (last == null || id.compareTo(last.recordId) > 0) {
          _metrics[projectId] = ProjectMetrics(
            recordId: id,
            projectId: projectId,
            metrics: metrics.cast<Metric>(),
            changedAt: at,
          );
        }
      } catch (_) {
        _problem(e.key);
      }
    }
    for (final e in _files.entries) {
      final match = _valuePath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final value = j['value'], note = j['note'];
        if (j['schema_version'] != 1 ||
            j.keys.any((k) => !_valueKeys.contains(k)) ||
            !j.containsKey('value') ||
            !_sourceOk(j, 200) ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            !projectIdPattern.hasMatch(j['project_id']) ||
            j['metric'] is! String ||
            !metricIdPattern.hasMatch(j['metric']) ||
            !validScheduleDate(j['on']) ||
            (value != null && !validMetricNumber(value)) ||
            (j.containsKey('note') &&
                (value == null || !validMetricNote(note))) ||
            timestamp(j['created_at']) == null) {
          throw const FormatException();
        }
        _metricValues.add(
          MetricValue(
            id: j['id'] as String,
            projectId: j['project_id'] as String,
            metric: j['metric'] as String,
            on: j['on'] as String,
            value: value as num?,
            note: note as String?,
          ),
        );
      } catch (_) {
        _problem(e.key);
      }
    }
    _metricValues.sort((a, b) => a.id.compareTo(b.id));
  }

  // ---- 抜き書き ----

  /// 抜き書きを画面の形にする。元の記録が届いていなければnull。
  ExcerptView? _excerptView(RecordExcerpt e) {
    final record = _inputs[e.inputId];
    if (record == null) return null;
    // 載せ先: 本人が選んだプロジェクト → 元の記録で本人が指定したプロジェクト → AIが結び付けたプロジェクト（本体の資料の一覧と同じ、関連先の先頭）。
    final owner =
        e.project ??
        record.metadata['project'] ??
        _unitBySource[record.sourceId]?.related.firstOrNull;
    final latest = _latestOfRoot(record);
    return (
      excerpt: e,
      record: record,
      latest: latest,
      projectId: owner is String && projects.containsKey(owner)
          ? resolveProject(owner)
          : null,
      changed: !quoteIn(latest.body, e.quote!),
    );
  }

  /// この記録（訂正のIDでもよい）の今の抜き書き（新しい順）。
  List<ExcerptView> excerptsOf(String inputId) {
    final root = revisitRootOf(inputId);
    return [
      for (final e in _activeExcerpts.values.toList().reversed)
        if (e.inputId == root) ?_excerptView(e),
    ];
  }

  /// 今の抜き書き（新しい順）。[projectId]を渡すと、そのプロジェクトに載るものだけ。元の記録が届いていない抜き書きは[missing]に数える。
  ({List<ExcerptView> entries, int missing}) excerptEntries({
    String? projectId,
  }) {
    final entries = <ExcerptView>[];
    var missing = 0;
    for (final e in _activeExcerpts.values.toList().reversed) {
      final view = _excerptView(e);
      if (view == null) {
        missing++;
        continue;
      }
      if (projectId == null || view.projectId == projectId) entries.add(view);
    }
    return (entries: entries, missing: missing);
  }

  /// 反映を待っている、この記録への抜き書きを足す依頼の数。
  int excerptAddRequestsFor(String inputId) =>
      _outstandingExcerptAdds[revisitRootOf(inputId)]?.length ?? 0;

  /// 反映を待っている、この記録への抜き書きの文（空白をつめた形）。同じ文を重ねて依頼しないために使う。
  Set<String> pendingExcerptQuotesFor(String inputId) =>
      _pendingExcerptQuotes[revisitRootOf(inputId)] ?? const {};

  /// 反映を待っている、この抜き書きを外す依頼。
  String? excerptRemovalRequestIdFor(String excerptId) =>
      _outstandingExcerptRemovals[excerptId];

  /// 抜き書きの依頼の反映状況。足す依頼は受け付けた抜き書きが同期されたら、外す依頼は抜き書きが外れたら反映済みとする。
  void _excerptRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? excerptId,
    String? quote,
  ) {
    final add = m['action'] == 'add';
    void waiting() {
      if (add) {
        final root = revisitRootOf(m['input_id'] as String);
        _outstandingExcerptAdds.putIfAbsent(root, () => []).add(item.id);
        _pendingExcerptQuotes
            .putIfAbsent(root, () => {})
            .add(collapseSpaces(unicode.nfc(quote ?? '')));
      } else {
        _outstandingExcerptRemovals[m['excerpt_id'] as String] = item.id;
      }
    }

    if (item.state == 'waiting') {
      waiting();
      return;
    }
    if (item.state != 'accepted') return;
    final synced = add
        ? _excerpts.any((e) => e.id == excerptId)
        : !_activeExcerpts.containsKey(excerptId);
    if (!synced) {
      waiting();
      item.detail = 'Mac miniが受け取り済み。抜き書きの記録の同期を待っています。';
      return;
    }
    item.detail = add
        ? _activeExcerpts.containsKey(excerptId)
              ? '抜き書きをMac miniが反映しました。'
              : '抜き書きをMac miniが反映しました（その後に外されています）。'
        : '抜き書きを外したことをMac miniが反映しました。';
  }

  // ---- 数字 ----

  /// プロジェクトに今効いている数字の並び。数字を置いていない・対応前の本体ではnull。
  ProjectMetrics? metricsOf(String projectId) => _metrics[projectId];

  /// プロジェクトの数字のまとめ（今の並びの順。本体のprojectMetricSummariesと同じ）。[today]はYYYY-MM-DD。
  List<MetricSummary> metricSummariesOf(String projectId, String today) {
    final list = _metrics[projectId];
    if (list == null) return const [];
    final limits = intakeFeatures.metricLimits;
    return [
      for (final m in list.metrics)
        metricSummary(
          m,
          metricSeries(_metricValues, m.id!),
          today,
          definedOn: switch (_metricDefinedAt[m.id]) {
            final at? => hubToday(at),
            null => null,
          },
          changeDays: limits?.changeDays ?? metricChangeDays,
          trendDays: limits?.trendDays ?? metricTrendDays,
          staleDays: limits?.staleDays ?? metricStaleDays,
        ),
    ];
  }

  /// 数字のこの日の値（取り消した日・記録のない日はnull）。
  MetricPoint? metricValueOn(String metricId, String on) => metricSeries(
    _metricValues,
    metricId,
  ).where((p) => p.on == on).firstOrNull;

  /// 反映を待っている、このプロジェクトの数字の並びの依頼。
  String? metricsRequestIdFor(String projectId) =>
      _outstandingMetrics[projectId];

  /// 反映を待っている、この数字の値の依頼。
  String? metricValueRequestIdFor(String metricId) =>
      _outstandingMetricValues[metricId];

  /// 数字の並びの依頼の反映状況。受け付けた記録が同期されたら反映済みとする。
  void _metricsRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final projectId = m['project_id'] as String;
    if (item.state == 'waiting') {
      _outstandingMetrics[projectId] = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_metricRecordIds.contains(recordId)) {
      _outstandingMetrics[projectId] = item.id;
      item.detail = 'Mac miniが受け取り済み。数字の記録の同期を待っています。';
      return;
    }
    item.detail = _metrics[projectId]?.recordId == recordId
        ? '数字をMac miniが反映しました。'
        : '数字をMac miniが反映しました（その後に別の変更があります）。';
  }

  /// 値の依頼の反映状況。受け付けた値の記録が同期されたら反映済みとする。
  void _metricValueRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final metric = m['metric'] as String;
    if (item.state == 'waiting') {
      _outstandingMetricValues[metric] = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_metricValues.any((v) => v.id == recordId)) {
      _outstandingMetricValues[metric] = item.id;
      item.detail = 'Mac miniが受け取り済み。値の記録の同期を待っています。';
      return;
    }
    item.detail = '数字の値をMac miniが反映しました。';
  }
}

/// 依頼の操作キーに含める、最新の記録のID（同じ内容を外した後・書き直した後に、もう一度送れるようにする）。
extension HubRepositoryExcerptsMetricsKeys on HubRepository {
  /// この記録（元の入力ID）の抜き書きの最新の記録ID（外した記録を含む）。
  String? latestExcerptIdFor(String inputId) {
    final root = revisitRootOf(inputId);
    return _excerpts.where((e) => e.inputId == root).lastOrNull?.id;
  }

  /// この数字の最新の値の記録ID（取り消した記録を含む）。
  String? latestMetricValueIdFor(String metricId) =>
      _metricValues.where((v) => v.metric == metricId).lastOrNull?.id;
}
