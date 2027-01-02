import 'dart:convert';

import 'intake_features.dart';
import 'models.dart';

typedef _Json = Map<String, dynamic>;

const _root = '90_system/work';
const _current = '$_root/current.json';

/// 一式の検査を終えた本人用の画面。CLI・MCPやAI相談には渡さない。
/// [screen] がない間は未生成か同期待ち。件数が0件と確定したわけではない。
class WorkView {
  const WorkView._(this.screen, this.updating, this.actions, this._sequence);

  final Map<String, dynamic>? screen;
  final bool updating;
  final Set<String> actions;
  final int? _sequence;

  WorkView readOnly() => WorkView._(screen, true, actions, _sequence);

  bool get supported => actions.isNotEmpty;
  String? get generation => screen?['generation'];
  bool can(String action) => !updating && actions.contains(action);
}

void _check(bool condition) {
  if (!condition) throw const FormatException('比較用の一覧が揃っていません');
}

// 読み込み途中・未知の型・欠けた参照のどれでも一式を使わない。正しい行だけを拾うと件数が減ってしまう。
T? _read<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

/// 端末に保持した検査済み画面を、同じVaultの前回分としてだけ復帰する。送信の可否は引き継がない。
WorkView? restoreWorkView(Map<String, dynamic> screen) => _read(() {
  _validate(screen);
  return WorkView._(screen, true, const {}, null);
});

/// 本体が明示的に戻した表示だけを開く。正本の末尾は新しいままなので、通常の操作には決して使わない。
WorkView? pausedWorkView(Map<String, String> files, String? generation) {
  final screen = _load(files, _current);
  if (screen == null || screen['generation'] != generation) return null;
  return WorkView._(screen, true, const {}, null);
}

/// 同期順が逆でも、別の世代の画面・文書を継ぎ足さず、一度読んだ操作より前へ戻らない。
WorkView readWorkView(
  Map<String, String> files, {
  WorkView? previous,
  DateTime? now,
}) {
  final features = _read(() {
    final f = jsonDecode(files[intakeFeaturesPath]!) as _Json;
    final work = f['work'] as _Json;
    _check(
      f['schema_version'] == 1 &&
          (f['operations'] as List).contains('work-change') &&
          work['version'] == 1 &&
          work['comparison'] == true &&
          work['current'] == _current,
    );
    final actions = Set<String>.unmodifiable(
      (work['actions'] as List).cast<String>(),
    );
    _check(actions.isNotEmpty && actions.every((name) => name.isNotEmpty));
    final hour = f['day_start'] == null
        ? hubDayStart
        : (f['day_start'] as _Json)['hour'] as int;
    _check(hour >= 0 && hour <= dayStartMax);
    return (actions: actions, day: dayOf(now ?? hubNow(), hour));
  });
  final last = previous?.screen;
  if (features == null) {
    return WorkView._(last, true, const {}, previous?._sequence);
  }

  final current = _load(files, _current);
  final fallback = last ?? _load(files, '$_root/previous.json');
  final actions = features.actions;
  if (current == null || (fallback != null && !_continues(current, fallback))) {
    return WorkView._(fallback, true, actions, previous?._sequence);
  }
  final view = current['view'] as _Json;
  // 重複した依頼も末尾と連番を進めるが、履歴には出ない。
  final sequence = _read(() {
    final raw = files['$_root/head.json'];
    if (raw == null && view['head'] == null) return 0;
    final head = jsonDecode(raw!) as _Json, n = head['sequence'] as int;
    final history = view['history'] as List;
    _check(
      head['head'] == view['head'] &&
          history.isNotEmpty &&
          n >= (history.first['sequence'] as int),
    );
    final prior = previous?._sequence;
    if (prior != null) {
      _check(
        n > prior || (n == prior && head['head'] == last!['view']['head']),
      );
    }
    return n;
  });
  if (sequence == null) {
    return WorkView._(fallback ?? current, true, actions, previous?._sequence);
  }
  return WorkView._(current, current['day'] != features.day, actions, sequence);
}

// 正本の履歴は新しい順。既存の受付の差し替えや、それより短い履歴は受け付けない。
// 同じ履歴で候補や旧項目だけが変わる場合も、世代のハッシュ値の大小では比較しない。
bool _continues(_Json next, _Json last) {
  final recent = next['view']['history'] as List,
      old = last['view']['history'] as List;
  if (recent.length < old.length) return false;
  if (recent.length == old.length) {
    if (DateTime.parse(next['generated_at'])
        .isBefore(DateTime.parse(last['generated_at']))) {
      return false;
    }
  } else if (next['view']['head'] == last['view']['head']) {
    return false;
  }
  return jsonEncode(recent.skip(recent.length - old.length).toList()) ==
      jsonEncode(old);
}

_Json? _load(Map<String, String> files, String path) => _read(() {
  final index = jsonDecode(files[path]!) as _Json;
  final slot = index['slot'];
  _check(
    index['schema_version'] == 1 &&
        (slot == 'a' || slot == 'b') &&
        index.containsKey('head'),
  );
  String checked(_Json ref, String name) {
    final expected = '$_root/views/$slot/$name';
    _check(ref['path'] == expected);
    final text = files[expected]!;
    _check(digest(text) == ref['sha256']);
    return text;
  }

  final screen = jsonDecode(checked(index['screen'], 'screen.json')) as _Json;
  final view = screen['view'] as _Json;
  _check(
    screen['generation'] == index['generation'] &&
        view['head'] == index['head'],
  );
  _validate(screen);
  void document(_Json ref, String name, String title) {
    final text = checked(ref, name);
    _check(
      text.startsWith(
        '# $title（${view.containsKey('past_candidate_ids') ? '' : '比較用・'}本人向け）\n\n業務日 ${screen['day']} / 生成日時 ${screen['generated_at']}\n\n世代 ${screen['generation']}\n',
      ),
    );
  }

  document(index['home'], 'HOME.md', 'HOME');
  final projects = <String>{
    ...List<String>.from(view['project_ids']),
    for (final key in ['items', 'decisions', 'judgments', 'candidates'])
      for (final row in _rows(view, key)) row['project_id'] ?? unassignedScope,
    unassignedScope,
  };
  final now = index['now'] as _Json;
  _check(projects.length == now.length);
  for (final id in projects) {
    _check(id == unassignedScope || _project.hasMatch(id));
    document(
      now[id],
      'NOW/$id.md',
      'NOW ${id == unassignedScope ? '所属未定' : id}',
    );
  }
  return screen;
});

final _project = RegExp(r'^[a-z0-9][a-z0-9-]{1,40}$');
final _hash = RegExp(r'^[a-f0-9]{64}$');
final _id = RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$');
final _request = RegExp(r'^REQ-[a-zA-Z0-9]{32}$');

bool _validId(String id, String prefix) =>
    id.startsWith('$prefix-') &&
    (prefix == 'CA' ? _hash : _id).hasMatch(id.substring(prefix.length + 1));
bool _revision(Object? n) => n is int && n > 0;
bool _text(Object? s) => s is String && s.trim().isNotEmpty;
bool _remaining(_Json item) =>
    item['state'] == 'open' || item['state'] == 'held';
List<_Json> _rows(_Json row, String key) => (row[key] as List).cast<_Json>();

Map<String, _Json> _index(List<_Json> rows, String key, String prefix) {
  final result = <String, _Json>{};
  for (final row in rows) {
    final id = row[key] as String;
    _check(_validId(id, prefix) && !result.containsKey(id));
    result[id] = row;
  }
  return result;
}

void _source(_Json source) {
  _check(
    _validId(source['input_id'], 'IN') &&
        _validId(source['revision'], 'IN') &&
        (source['start'] as int) >= 0 &&
        (source['end'] as int) > source['start'],
  );
}

// 引き継いだ履歴から別の判断を開いたり、作業に結論を追記したりしない。
void _legacyMarks(_Json row) {
  if (!row.containsKey('legacy_marks')) return;
  final marks = row['legacy_marks'] as _Json;
  for (final key in ['resolutions', 'occurrences']) {
    if (!marks.containsKey(key)) continue;
    final resolutions = key == 'resolutions';
    final rows = _index(_rows(marks, key), 'id', resolutions ? 'RES' : 'OCC');
    for (final r in rows.values) {
      _check(DateTime.tryParse(r['created_at']) != null);
      if (resolutions) {
        _check(
          const {'resolve', 'exclude', 'reopen'}.contains(r['action']) &&
              const {'open', 'next'}.contains(r['section']) &&
              _text(r['text']),
        );
      } else {
        _check(
          const {'done', 'skip'}.contains(r['action']) &&
              validScheduleDate(r['due']) &&
              validScheduleDate(r['next_due']),
        );
      }
    }
  }
}

void _validate(_Json screen) {
  final view = screen['view'] as _Json, summary = screen['summary'] as _Json;
  final generation = view['generation'], timestamp = view['generated_at'];
  _check(
    screen['schema_version'] == 1 &&
        view['schema_version'] == 1 &&
        screen['generation'] == generation &&
        summary['generation'] == generation &&
        validScheduleDate(view['day']) &&
        view['day'] == screen['day'] &&
        summary['day'] == view['day'] &&
        timestamp == screen['generated_at'] &&
        DateTime.tryParse(timestamp)?.isUtc == true &&
        view.containsKey('head') &&
        (view['head'] == null || _hash.hasMatch(view['head'])) &&
        (view['problems'] as List).isEmpty,
  );
  // 本体がJSON.stringifyで世代を作った順を保つ。生成日時は内容に含めない。
  final content = Map.of(view)
    ..remove('generation')
    ..remove('generated_at');
  _check(digest(jsonEncode(content)) == generation);
  _check((view['project_ids'] as List).cast<String>().every(_project.hasMatch));
  for (final field in [
    'unread',
    'conflicts',
    'questions',
    'replies',
    'policies',
    'proposals',
  ]) {
    final group = (view['confirm'] as _Json)[field] as _Json;
    _check((group['total'] as int) >= _rows(group, 'rows').length);
  }
  for (final row in _rows(view, 'corrections')) {
    _check(
      _validId(row['input_id'], 'IN') &&
          _validId(row['revision'], 'IN') &&
          (row['latest_id'] == null || _validId(row['latest_id'], 'IN')),
    );
  }
  for (final row in _rows(view, 'tracked')) {
    _check(
      _hash.hasMatch(row['item_key']) &&
          _validId(row['input_id'], 'IN') &&
          (row['project_id'] == null || _project.hasMatch(row['project_id'])) &&
          (row['marks'] as List).every(_text),
    );
    for (final key in ['due', 'review_on']) {
      if (row.containsKey(key)) _check(validScheduleDate(row[key]));
    }
    _legacyMarks(row);
  }
  final items = _index(_rows(view, 'items'), 'item_id', 'WI');
  final decisions = _index(_rows(view, 'decisions'), 'decision_id', 'WD');
  final series = _index(_rows(view, 'series'), 'series_id', 'WS');
  final candidates = _index(_rows(view, 'candidates'), 'candidate_id', 'CA');
  if (view.containsKey('past_candidate_ids')) {
    final past = view['past_candidate_ids'] as List;
    _check(
      past.length == past.toSet().length && past.every(candidates.containsKey),
    );
  }
  final replies = <String, _Json>{};
  for (final r in _rows(view, 'replies')) {
    final id = (r['candidate'] as _Json)['candidate_id'] as String;
    _check(
      !replies.containsKey(id) &&
          _revision(r['revision']) &&
          const {
            'accepted',
            'linked',
            'dismissed',
            'restored',
            'undone',
          }.contains(r['state']) &&
          (r['item_id'] == null || items.containsKey(r['item_id'])),
    );
    replies[id] = r;
  }
  final judgments = _rows(view, 'judgments');
  final changes = _rows(view, 'changes');
  final proposals = [
    ...candidates.values,
    ...changes,
    for (final reply in replies.values) reply['candidate'] as _Json,
  ];
  for (final row in [
    ...items.values,
    ...decisions.values,
    ...judgments,
    ...proposals,
  ]) {
    _check(
      row.containsKey('project_id') &&
          (row['project_id'] == null || _project.hasMatch(row['project_id'])),
    );
    for (final field in [
      'note',
      'reason',
      'title',
      'waiting_for',
      'delegated_to',
      'milestone',
    ]) {
      if (row.containsKey(field)) _check(row[field] is String);
    }
    for (final field in ['options', 'alternatives']) {
      if (row.containsKey(field)) _check((row[field] as List).every(_text));
    }
    for (final field in ['due', 'review_on']) {
      if (row.containsKey(field)) _check(validScheduleDate(row[field]));
    }
  }
  for (final c in proposals) {
    _check(
      _validId(c['candidate_id'], 'CA') &&
          _text(c['quote']) &&
          (c['kind'] == 'task' || c['kind'] == 'question'),
    );
    _source(c['source_ref']);
  }
  for (final item in items.values) {
    _legacyMarks(item);
    _check(
      _revision(item['revision']) &&
          _text(item['text']) &&
          (item['kind'] == 'task' || item['kind'] == 'question') &&
          const {
            'open',
            'held',
            'completed',
            'closed',
            'decided',
            'cancelled',
          }.contains(item['state']) &&
          (item['marks'] as List).every((m) => m is String) &&
          (item['legacy_keys'] as List).every(
            (key) => key is String && _hash.hasMatch(key),
          ) &&
          (!item.containsKey('legacy') || item['legacy'] == true) &&
          (item['candidate_id'] == null ||
              replies.containsKey(item['candidate_id'])) &&
          (item['prerequisites'] == null ||
              (item['prerequisites'] as List).every(items.containsKey)),
    );
    if (item['repeat'] != null) RepeatRule.parse(item['repeat']);
    if (item['base_decision_id'] != null || item['series_id'] != null) {
      final base = decisions[item['base_decision_id']];
      _check(base != null && base['series_id'] == item['series_id']);
    }
  }
  for (final row in [...items.values, ...decisions.values]) {
    _rows(row, 'sources').forEach(_source);
  }
  for (final s in series.values) {
    _check(_revision(s['revision']) && s.containsKey('head_id'));
    if (s['head_id'] != null) {
      final d = decisions[s['head_id']];
      _check(
        d != null && d['series_id'] == s['series_id'] && d['state'] == 'active',
      );
    }
  }
  final byResolution = _index(judgments, 'resolution_id', 'RES');
  final recorded = <String>{};
  for (final d in decisions.values) {
    if (d.containsKey('legacy_resolution_id')) {
      final id = d['legacy_resolution_id'] as String;
      final j = byResolution[id];
      final ref = j?['report']?['source_ref'];
      final source = _rows(d, 'sources').singleOrNull;
      _check(
        j != null &&
            j['project_id'] == d['project_id'] &&
            !d.containsKey('legacy_judgment') &&
            recorded.add(id) &&
            ref is _Json &&
            source != null &&
            source.length == 4 &&
            ref.entries.every((e) => source[e.key] == e.value),
      );
    }
    if (d.containsKey('legacy_judgment')) {
      final j = d['legacy_judgment'] as _Json;
      _check(
        _validId(j['resolution_id'], 'RES') &&
            d['decision_id'] ==
                'WD-${(j['resolution_id'] as String).substring(4)}' &&
            validScheduleDate(j['decided_on']) &&
            _text(j['question']) &&
            !byResolution.containsKey(j['resolution_id']),
      );
    }
    final s = series[d['series_id']];
    _check(
      s != null &&
          const {'active', 'withdrawn', 'superseded'}.contains(d['state']) &&
          (d['state'] == 'active') == (s['head_id'] == d['decision_id']) &&
          _text(d['conclusion']) &&
          (d['previous_id'] == null ||
              decisions[d['previous_id']]?['series_id'] == d['series_id']),
    );
  }
  // 旧判断には結論を記入しなかったものもある。有効な結論だけを新形式と合わせて照合する。
  for (final j in judgments) {
    _check(
      _text(j['question']) &&
          (j['conclusion'] == null) == (j['decision_id'] == null) &&
          _validId(j['input_id'], 'IN') &&
          validScheduleDate(j['decided_on']) &&
          (j['state'] != 'active' || j['decision_id'] != null),
    );
    if (j.containsKey('report')) {
      final report = j['report'] as _Json;
      _check(
        j['state'] == 'legacy' &&
            j['decision_id'] == null &&
            j['item_id'] == null &&
            const {'resolve', 'exclude', 'reopen'}.contains(report['action']) &&
            const {'next', 'open'}.contains(report['section']) &&
            DateTime.tryParse(report['created_at']) != null,
      );
      if (report.containsKey('source_ref')) {
        final ref = report['source_ref'] as _Json;
        _source(ref);
        _check(
          report['action'] == 'resolve' &&
              report['section'] == 'open' &&
              ref['input_id'] == j['input_id'] &&
              ref.length == 4,
        );
      }
    }
    if (j['decision_id'] != null) {
      _check(
        _validId(j['decision_id'], 'WD') &&
            _validId(j['series_id'], 'WS') &&
            _text(j['conclusion']) &&
            !decisions.containsKey(j['decision_id']),
      );
      decisions[j['decision_id']] = j;
    }
  }
  _check(
    decisions.values.every(
      (d) => d['item_id'] == null || items.containsKey(d['item_id']),
    ),
  );
  _validateHistory(view, items, decisions, series, replies);
  _validateSummary(view, summary, items, decisions, candidates);
}

void _validateHistory(
  _Json view,
  Map<String, _Json> items,
  Map<String, _Json> decisions,
  Map<String, _Json> series,
  Map<String, _Json> replies,
) {
  final history = _rows(view, 'history');
  _check(history.isEmpty == (view['head'] == null));
  final seen = <String>{};
  int? last;
  for (final row in history) {
    final n = row['sequence'] as int, request = row['request_id'] as String;
    _check(
      n > 0 &&
          (last == null || n < last) &&
          _request.hasMatch(request) &&
          seen.add(request) &&
          _text(row['action']) &&
          DateTime.tryParse(row['recorded_at']) != null &&
          (row['decision_id'] == null ||
              decisions.containsKey(row['decision_id'])),
    );
    if (const {
      'decide',
      'record_decision',
      'reconsider',
      'withdraw',
    }.contains(row['action'])) {
      final decision = decisions[row['decision_id']];
      _check(
        decision != null &&
            !decision.containsKey('resolution_id') &&
            row['series_id'] == decision['series_id'] &&
            (row['action'] != 'decide' ||
                (row['item_id'] != null &&
                    row['item_id'] == decision['item_id'])),
      );
    }
    _check(
      row['item_id'] != null ||
          row['decision_id'] != null ||
          row['candidate_id'] != null,
    );
    last = n;
    void target(String id, String revision, Map<String, _Json> index) {
      if (row[id] == null && row[revision] == null) return;
      final entry = index[row[id]];
      _check(
        entry != null &&
            _revision(row[revision]) &&
            row[revision] <= entry['revision'],
      );
    }

    target('item_id', 'revision', items);
    target('series_id', 'series_revision', series);
    target('candidate_id', 'reply_revision', replies);
  }
}

// 集計は本体のものを使う。別時点の件数・表示順・参照先が混じったときは更新を待つ。
void _validateSummary(
  _Json view,
  _Json summary,
  Map<String, _Json> items,
  Map<String, _Json> decisions,
  Map<String, _Json> candidates,
) {
  final visible = items.values.where(_remaining);
  final open = visible.where((i) => i['state'] == 'open');
  final active = decisions.values
      .where((d) => d['state'] == 'active')
      .map((d) => d['decision_id']);
  final counts = summary['counts'] as _Json;
  _check(
    summary['selection_scope'] == 'shared' &&
        counts['tasks'] == open.where((i) => i['kind'] == 'task').length &&
        counts['questions'] ==
            open.where((i) => i['kind'] == 'question').length &&
        counts['decisions'] == active.length,
  );
  void ordered(Object? actual, Iterable expected) {
    final ids = expected.toList();
    _check(actual is List && actual.length == ids.length);
    for (var n = 0; n < ids.length; n++) {
      _check((actual as List)[n] == ids[n]);
    }
  }

  ordered(summary['item_ids'], visible.map((i) => i['item_id']));
  ordered(
    summary['held'],
    visible.where((i) => i['state'] == 'held').map((i) => i['item_id']),
  );
  ordered(summary['candidate_ids'], candidates.keys);
  ordered(summary['decision_ids'], active);
  ordered(view['active_decision_ids'], active);
  void refs(List ids, Set targets) {
    _check(ids.toSet().length == ids.length && ids.every(targets.contains));
  }

  final shown = visible.map((i) => i['item_id']).toSet();
  for (final key in [
    'due',
    'carry',
    'waiting',
    'delegated',
    'blocked',
    'someday',
  ]) {
    refs(summary[key], shown);
  }
  final review = summary['review'] as _Json;
  refs(review['items'], shown);
  refs(review['decisions'], active.toSet());
  refs(summary['reconsidering'], active.toSet());

  final selected = <String>{}, carry = <String>{};
  for (final pick in _rows(view, 'picks')) {
    final id = pick['item_id'] as String;
    final item = items[id];
    _check(
      item != null &&
          item['state'] == 'open' &&
          validScheduleDate(pick['day']) &&
          (item['repeat'] == null || item['due'] == pick['due']),
    );
    if ((item!['marks'] as List).contains('someday')) continue;
    if (pick['carry'] == true) {
      if (!selected.contains(id)) carry.add(id);
    } else {
      _check(
        pick['day'] == view['day'] ||
            (pick['keep'] == true &&
                pick['day'] == addScheduleDays(view['day'], -1)),
      );
      selected.add(id);
    }
  }
  ordered(summary['carry'], carry);
  final today = _rows(summary, 'today');
  final seen = <String>{};
  for (final row in today) {
    final reasons = row['reasons'] as List;
    final id = row['item_id'] as String;
    _check(
      items[id]?['state'] == 'open' &&
          seen.add(id) &&
          reasons.isNotEmpty &&
          reasons.contains('selected') == selected.contains(id),
    );
    refs(reasons, const {'selected', 'due', 'overdue', 'progress'});
  }
  ordered(
    today.take(selected.length).map((i) => i['item_id']).toList(),
    selected,
  );
}
