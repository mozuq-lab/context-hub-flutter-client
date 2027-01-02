import 'models.dart';
import 'repository.dart';
import 'work_sync.dart';

String oldReportLabel(WorkRow report) => switch (report['action']) {
  'exclude' => '旧版で外した',
  'reopen' => '旧版で再開を報告',
  _ => report['section'] == 'open' ? '旧版で解決を報告' : '旧版で完了を報告',
};

enum HistoryKind {
  all('すべて'),
  complete('作業の完了'),
  close('検討の終了'),
  decision('決定・変更'),
  record('記録');

  const HistoryKind(this.label);
  final String label;
}

/// 本体の一つの受付を一行のまま絞り込む。結論を確定した行は「検討の終了」からも読める。
class WorkEvent {
  const WorkEvent(
    this.id,
    this.action,
    this.label,
    this.text,
    this.date, {
    this.at,
    this.item,
    this.decision,
    this.record,
    this.appended = false,
  });
  final String id, action, label, text, date;
  final WorkRow? item, decision;

  /// 時刻が分かる操作だけ。旧判断は日付しかない。
  final DateTime? at;
  final HubRecord? record;
  final bool appended;

  bool matches(HistoryKind kind) => switch (kind) {
    HistoryKind.all => true,
    HistoryKind.complete => action == 'complete',
    HistoryKind.close => action == 'close' || (action == 'decide' && !appended),
    HistoryKind.decision => const {
      'record_decision',
      'decide',
      'withdraw',
      'reconsider',
      'judgment',
    }.contains(action),
    HistoryKind.record => record != null,
  };
}

/// 一覧・詳細・履歴では同じ世代のIDを参照する。旧判断には本人が結論を残さなかったものもある。
class WorkHistoryIndex {
  WorkHistoryIndex(this.screen);
  final WorkRow screen;
  String get generation => screen['generation'];
  List<WorkRow> _rows(String key) =>
      (screen['view'][key] as List).cast<WorkRow>();
  late final items = {
    for (final i in _rows('items')) i['item_id'] as String: i,
  };
  late final series = {
    for (final s in _rows('series')) s['series_id'] as String: s,
  };
  late final decisions = {
    for (final d in [..._rows('decisions'), ..._rows('judgments')])
      if (d['decision_id'] case final String id) id: d,
  };
  late final legacyReports = {
    for (final j in _rows('judgments'))
      if (j['report'] is WorkRow) j['resolution_id'] as String: j,
  };
  late final _questions = {
    for (final i in items.values)
      if (i['series_id'] != null &&
          (i['state'] == 'open' || i['state'] == 'held'))
        i['series_id'] as String: i,
  };
  WorkRow? reviewing(WorkRow row) => _questions[row['series_id']];
  WorkRow? current(WorkRow row) =>
      decisions[series[row['series_id']]?['head_id']];
  late final _made = {
    for (final h in _rows('history'))
      if (h['action'] == 'decide' || h['action'] == 'record_decision')
        h['decision_id'] as String: h['recorded_at'] as String,
  };
  String decidedAt(WorkRow d) {
    final at = _made[d['decision_id']];
    if (at != null) return displayTime(DateTime.parse(at));
    if (d['legacy_judgment'] case {'decided_on': final String day}) return day;
    return d['decided_on'] ?? '';
  }

  // プロジェクト一覧でも詳細でも同じ行を数える。一式をプロジェクトごとに読み直さず、
  // 進行中の項目は表示順、決定は本体が示した有効なIDの順を保つ。
  late final open = [
    for (final item in items.values)
      if (item['state'] == 'open') item,
  ];
  late final held = [for (final id in screen['summary']['held']) items[id]!];
  late final _open = () {
    final groups = <(String?, String), List<WorkRow>>{};
    for (final item in open) {
      final key = (item['project_id'] as String?, item['kind'] as String);
      (groups[key] ??= []).add(item);
    }
    return groups;
  }();
  List<WorkRow> openItems(String? projectId, String kind) =>
      _open[(projectId, kind)] ?? const [];

  // 一式の検査で、結論を持つ有効な決定のIDと並びが一致することを確認済み。
  late final activeIds = (screen['summary']['decision_ids'] as List)
      .cast<String>()
      .toSet();
  late final _active = () {
    final groups = <String?, List<WorkRow>>{};
    for (final id in activeIds) {
      final decision = decisions[id]!;
      (groups[decision['project_id']] ??= []).add(decision);
    }
    return groups;
  }();
  List<WorkRow> active(String? projectId) => _active[projectId] ?? const [];

  bool reviewDue(WorkRow d) =>
      (screen['summary']['review']['decisions'] as List).contains(
        d['decision_id'],
      );

  /// 同じ系列でも、閉じた問いの基準が古ければ追記や再開をしない。
  bool stale(WorkRow item) {
    if (item['series_id'] == null) return false;
    final other = reviewing(item);
    return current(item)?['decision_id'] != item['base_decision_id'] ||
        (other != null && other['item_id'] != item['item_id']);
  }

  // 旧版の解決と結論は同じ受付の記録。解決IDを照合し、決定・終了それぞれの欄から1行をたどる。
  Iterable<WorkEvent> _legacy(
    bool Function(WorkRow) includes,
    Set<String> closed,
  ) sync* {
    final concluded = <String>{};
    for (final d in _rows('decisions')) {
      if (d['legacy_judgment'] case {'resolution_id': final String id}) {
        concluded.add(id);
        if (!includes(d)) continue;
        final item = items[d['item_id']];
        yield WorkEvent(
          id,
          item == null ? 'judgment' : 'decide',
          '旧版の決定',
          d['conclusion'],
          decidedAt(d),
          decision: d,
          item: item,
        );
      }
    }
    final represented = <String>{};
    for (final item in items.values) {
      final marks = item['legacy_marks'];
      if (marks is! WorkRow) continue;
      final question = item['kind'] == 'question';
      final itemId = item['item_id'] as String;
      for (final field in ['resolutions', 'occurrences']) {
        final records = marks[field];
        if (records is! List) continue;
        for (final event in records.whereType<WorkRow>()) {
          final id = event['id'], at = event['created_at'];
          if (id is! String || at is! String || concluded.contains(id)) {
            continue;
          }
          final action = switch (event['action']) {
            'resolve' => event['section'] == 'open' ? 'close' : 'complete',
            'reopen' => 'reopen',
            'exclude' => 'exclude',
            'done' => 'complete',
            'skip' => 'skip',
            _ => null,
          };
          if (action == null) continue;
          if (action == 'close') closed.add(itemId);
          if (action == 'reopen') closed.remove(itemId);
          if (!includes(item)) continue;
          represented.add(id);
          final label = switch (action) {
            'close' => '結論なしで終了',
            'reopen' => question ? '検討を再開' : 'やることに戻した',
            'exclude' => '外した',
            'skip' => '繰り返しの今回分を見送り',
            _ => field == 'occurrences' ? '繰り返しの今回分を完了' : '作業を完了',
          };
          final time = DateTime.tryParse(at), date = displayTime(time);
          final due = event['due'];
          yield WorkEvent(
            id,
            action,
            '旧版で$label',
            event['text'] ?? item['text'],
            due == null ? date : '$date ・ $dueの回',
            item: item,
            at: time,
          );
        }
      }
    }
    for (final j in _rows('judgments')) {
      if (!includes(j) ||
          represented.contains(j['resolution_id']) ||
          concluded.contains(j['resolution_id'])) {
        continue;
      }
      if (j['report'] case final WorkRow report) {
        final at = DateTime.tryParse(report['created_at']);
        yield WorkEvent(
          j['resolution_id'],
          'report',
          oldReportLabel(report),
          j['question'],
          displayTime(at),
          at: at,
          decision: j,
        );
        continue;
      }
      yield WorkEvent(
        j['resolution_id'],
        j['conclusion'] == null ? 'legacy' : 'judgment',
        j['conclusion'] == null ? '旧版の判断（結論なし）' : '旧版の決定',
        j['conclusion'] ?? j['question'],
        j['decided_on'],
        decision: j,
      );
    }
  }

  /// 記録検索では全プロジェクトと未所属をまとめて一度だけたどる。原文は記録側で集める。
  List<WorkEvent> allEvents() => _events((_) => true);

  List<WorkEvent> events(String? projectId, HubRepository? repo) => _events(
    (r) => r['project_id'] == projectId,
    projectId: projectId,
    repo: repo,
  );

  List<WorkEvent> _events(
    bool Function(WorkRow) includes, {
    String? projectId,
    HubRepository? repo,
  }) {
    final entries = <WorkEvent>[];
    final replied = {
      for (final r in _rows('replies'))
        r['candidate']['candidate_id']: r['candidate'] as WorkRow,
    };
    // 履歴は新しい順。結論なしで閉じてからの追記は、もう一度閉じた件数に含めない。
    final closed = <String>{}, additions = <int>{};
    entries.addAll(_legacy(includes, closed));
    for (final row in _rows('history').reversed) {
      final id = row['item_id'];
      if (id is! String) continue;
      if (row['action'] == 'close') closed.add(id);
      if (row['action'] == 'reopen') closed.remove(id);
      if (row['action'] == 'decide' && closed.remove(id)) {
        additions.add(row['sequence']);
      }
    }
    for (final row in _rows('history')) {
      final appended = additions.contains(row['sequence']);
      final a = row['action'] as String;
      final item = items[row['item_id']],
          decision = decisions[row['decision_id']];
      final source = decision ?? item ?? replied[row['candidate_id']];
      if (source == null || !includes(source)) continue;
      final label = switch (a) {
        'create' => item?['kind'] == 'question' ? '問いを追加' : 'やることを追加',
        'accept' => '提案を採用',
        'link' => '提案を関連付け',
        'dismiss' => '提案を見送り',
        'restore' => '提案を復帰',
        'undo_accept' => '提案への返答を取り消し',
        'edit' => '項目を編集',
        'select' => '今日に追加',
        'unselect' => '今日から外した',
        'complete' => '作業を完了',
        'hold' => '検討を保留',
        'resume' => '保留を解除',
        'reopen' => item?['kind'] == 'question' ? '検討を再開' : 'やることに戻した',
        'close' => '結論なしで終了',
        'record_decision' => '決定を直接記録',
        'decide' when appended => '結論を追記',
        'decide' => decision?['previous_id'] != null ? '決め直した' : '結論を記録',
        'reconsider' => '再検討を開始',
        'withdraw' => '決定を撤回',
        _ => '本人の操作',
      };
      final at = DateTime.parse(row['recorded_at']);
      entries.add(
        WorkEvent(
          '${row['sequence']}',
          a,
          label,
          source['conclusion'] ?? source['text'] ?? source['quote'],
          displayTime(at),
          at: at,
          appended: appended,
          item: item,
          decision: decision,
        ),
      );
    }
    if (repo != null) {
      for (final r in repo.relatedCandidates) {
        if (r.owner != projectId &&
            !(projectId != null && r.related.contains(projectId))) {
          continue;
        }
        final record = r.latest;
        entries.add(
          WorkEvent(
            record.sourceId,
            'record',
            r.root.kind == 'work-summary' ? '作業の記録' : 'メモ',
            record.title,
            displayTime(record.at),
            record: record,
          ),
        );
      }
    }
    // 同じ分の操作は新しい受付を先に保つ。
    final ordered = entries.indexed.toList()
      ..sort((a, b) {
        final date = b.$2.date.compareTo(a.$2.date);
        return date == 0 ? a.$1.compareTo(b.$1) : date;
      });
    return ordered.map((e) => e.$2).toList();
  }
}
