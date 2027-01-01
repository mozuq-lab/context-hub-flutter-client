import 'dart:convert';

import 'due_load.dart' show nextOccurrenceDue;
import 'json_record.dart';
import 'models.dart' show RepeatRule, validScheduleDate;
import 'parser.dart' show inputIdPattern, projectIdPattern;
import 'preferences.dart' show preferencesMaxBytes;

/// 本人が開いた画面に対して送れる操作かを調べる。送れるときは null。
/// 画面の世代と同期待ちは送信側で、原文の範囲・統合後の所属先は本体で再確認する。
String? workChangeError(
  Map<String, dynamic> command,
  Map<String, dynamic> screen,
  Set<String> actions,
) {
  final action = command['action'];
  final fields = _fields[action];
  if (action is! String || fields == null || !actions.contains(action)) {
    return 'この操作には対応していません。';
  }
  if (!fields.$1.every(command.containsKey) ||
      command.keys.any(
        (key) =>
            key != 'action' &&
            !fields.$1.contains(key) &&
            !fields.$2.contains(key),
      )) {
    return _invalid;
  }
  try {
    final page = JsonRecord(screen)..requireVersion(1);
    final view = page.record('view')..requireVersion(1);
    if (page.date('day') != view.date('day')) return _changed;
    final change = _Change(JsonRecord(command), view);
    for (final key in command.keys) {
      if (!change.validField(key)) return _invalid;
    }
    return change.check(action);
  } on FormatException {
    return _invalid;
  } on TypeError {
    return _invalid;
  }
}

const _invalid = '入力した内容を確認してください。';
const _changed = '対象が変わりました。一覧を更新して、もう一度確認してください。';
const _unavailable = '今の状態では、この操作はできません。';

// 本体の itemCommand と lifecycleCommand の必須欄・任意欄。省略と明示的な解除（null）を区別する。
const _item = {'item_id', 'expected_revision'};
const _answer = {'candidate_id', 'revision_id', 'expected_revision'};
const _series = {'expected_series_revision'};
const _decision = {'decision_id', ..._series};
const _details = {'reason', 'alternatives', 'review_on'};
const _notes = {'note', 'delegated_to', 'waiting_for', 'milestone'};
const _fields = <String, (Set<String>, Set<String>)>{
  'create': ({'kind', 'text', 'project_id'}, {'source_ref', 'today'}),
  'edit': (
    _item,
    {
      'text',
      'project_id',
      'marks',
      'options',
      ..._notes,
      'prerequisites',
      'due',
      'repeat',
    },
  ),
  'select': ({..._item, 'day'}, {'keep', 'after'}),
  'unselect': ({..._item, 'day'}, {}),
  'accept': ({..._answer, 'project_id'}, {'kind', 'text', 'today'}),
  'link': ({..._answer, 'item_id', 'expected_item_revision'}, {}),
  'dismiss': (_answer, {}),
  'restore': (_answer, {}),
  'undo_accept': ({..._answer, 'expected_item_revision'}, {}),
  'complete': (_item, {'due'}),
  'hold': (_item, {..._series, 'review_on'}),
  'resume': (_item, _series),
  'close': (_item, _series),
  'reopen': (_item, _series),
  'decide': ({..._item, 'conclusion'}, {..._series, ..._details}),
  'record_decision': (
    {'project_id', 'conclusion'},
    {'source_ref', 'legacy_resolution_id', ..._details},
  ),
  'reconsider': (_decision, {'text'}),
  'withdraw': (_decision, {'expected_item_revision'}),
};

final _itemId = RegExp(r'^WI-[0-9A-HJKMNP-TV-Z]{26}$');
final _decisionId = RegExp(r'^WD-[0-9A-HJKMNP-TV-Z]{26}$');
final _candidateId = RegExp(r'^CA-[a-f0-9]{64}$');
final _control = RegExp(r'[\p{Cc}\p{Cf}\u2028\u2029]', unicode: true);
bool _line(Object? value) {
  // Dart は本体の JavaScript と違って、両端の改行制御文字 U+0085 も空白として除いてしまう。
  if (value is! String || value.contains('\u0085')) return false;
  final text = value.trim();
  return text.isNotEmpty && text.length <= 2000 && !_control.hasMatch(text);
}

bool _integer(Object? n, {int min = 1}) =>
    n is int && n >= min && n <= 9007199254740991;

bool _sameSource(JsonRecord a, JsonRecord b) => const [
  'input_id',
  'revision',
  'start',
  'end',
].every((key) => a[key] == b[key]);

bool _ongoing(JsonRecord item) =>
    item['state'] == 'open' || item['state'] == 'held';
bool _taken(JsonRecord reply) =>
    reply['state'] == 'accepted' || reply['state'] == 'linked';

class _Change {
  _Change(this.c, this.view);
  final JsonRecord c, view;
  late final day = view.date('day');
  late final items = {
    for (final item in view.records('items'))
      if (item['legacy'] != true) item.str('item_id'): item,
  };
  late final picks = view
      .records('picks')
      .where((p) => items.containsKey(p['item_id']));
  late final replies = view.records('replies');

  bool validField(String key) {
    final value = c[key];
    return switch (key) {
      'action' => true,
      'item_id' => value is String && _itemId.hasMatch(value),
      'after' => value == null || (value is String && _itemId.hasMatch(value)),
      'decision_id' => value is String && _decisionId.hasMatch(value),
      'candidate_id' => value is String && _candidateId.hasMatch(value),
      'revision_id' => value is String && inputIdPattern.hasMatch(value),
      'expected_revision' => _integer(
        value,
        min: c.has('candidate_id') && c['action'] != 'undo_accept' ? 0 : 1,
      ),
      'expected_series_revision' || 'expected_item_revision' => _integer(value),
      'kind' => value == 'task' || value == 'question',
      'keep' => value is bool,
      'project_id' =>
        value == null ||
            (value is String &&
                projectIdPattern.hasMatch(value) &&
                view.list('project_ids').contains(value)),
      'legacy_resolution_id' =>
        value is String &&
            RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(value),
      'source_ref' => currentSource(c.record(key)),
      'text' || 'reason' || 'conclusion' => _line(value),
      'options' ||
      'marks' ||
      'alternatives' => value is List && value.every(_line),
      'prerequisites' =>
        value is List &&
            value.every((id) => id is String && _itemId.hasMatch(id)),
      'day' || 'today' => value == day,
      'due' =>
        (c['action'] == 'edit' && value == null) || validScheduleDate(value),
      'review_on' => validScheduleDate(value),
      'repeat' =>
        value == null ||
            (value is Map &&
                !value.containsKey('day') &&
                (!value.containsKey('weekdays') || value['weekdays'] != null) &&
                RepeatRule.parse(value).wellFormed),
      _ => _notes.contains(key) && (value == null || _line(value)),
    };
  }

  bool currentSource(JsonRecord ref) {
    if (ref.raw.length != 4 ||
        !_integer(ref['start'], min: 0) ||
        !_integer(ref['end']) ||
        ref.integer('start') >= ref.integer('end')) {
      return false;
    }
    final id = ref.str('input_id', pattern: inputIdPattern);
    final revision = ref.str('revision', pattern: inputIdPattern);
    return !view
        .records('corrections')
        .any((row) => row['input_id'] == id && row['latest_id'] != revision);
  }

  String? check(String action) {
    if (c.has('candidate_id')) return answer(action);
    if (c.has('decision_id')) return changeDecision(action);
    if (c.has('legacy_resolution_id')) {
      final id = c['legacy_resolution_id'];
      final related = view
          .records('judgments')
          .where((j) => j['resolution_id'] == id)
          .singleOrNull;
      if (related == null ||
          related['project_id'] != c['project_id'] ||
          !c.has('source_ref') ||
          !_sameSource(
            related.record('report').record('source_ref'),
            c.record('source_ref'),
          ) ||
          view
              .records('decisions')
              .any((d) => d['legacy_resolution_id'] == id)) {
        return _changed;
      }
    }
    if (action == 'create' || action == 'record_decision') {
      return c.has('today') ? select() : null;
    }

    final item = items[c['item_id']];
    if (item == null || item['revision'] != c['expected_revision']) {
      return _changed;
    }
    final open = item['state'] == 'open';
    final task = item['kind'] == 'task';
    switch (action) {
      case 'edit':
        return _ongoing(item) ? edit(item) : _unavailable;
      case 'select':
        return open ? select(item) : _unavailable;
      case 'unselect':
        return _ongoing(item) && picks.any((p) => p['item_id'] == c['item_id'])
            ? null
            : _unavailable;
      case 'complete':
        if (!open || !task) return _unavailable;
        if ((c.has('due') || item.has('repeat')) && c['due'] != item['due']) {
          return _changed;
        }
        if (item.has('repeat') &&
            !validScheduleDate(
              nextOccurrenceDue(
                c.date('due'),
                RepeatRule.parse(item['repeat']),
                day,
              ),
            )) {
          return '次の期日が設定できる範囲を超えています。';
        }
        return null;
    }

    if (!sameSeries(item)) return _changed;
    if (action == 'reopen') {
      return item['state'] == (task ? 'completed' : 'closed')
          ? null
          : _unavailable;
    }
    if (task) return _unavailable;
    final allowed = switch (action) {
      'hold' => open,
      'resume' => item['state'] == 'held',
      'close' => _ongoing(item),
      'decide' => _ongoing(item) || item['state'] == 'closed',
      _ => false,
    };
    return allowed ? null : _unavailable;
  }

  // 新規作成・採用時のIDはまだない。本体が割り当てるIDと同じバイト数で計算する。
  String? select([JsonRecord? item]) {
    final rows = [
      for (final p in picks)
        if (p['item_id'] != item?['item_id']) p.raw,
    ];
    if (c.has('after') && !rows.any((p) => p['item_id'] == c['after'])) {
      return _changed;
    }
    rows.add({
      'item_id': item?['item_id'] ?? 'WI-00000000000000000000000000',
      'day': day,
      'keep': c['keep'] ?? false,
      if (item?.has('repeat') == true) 'due': item?['due'],
    });
    final json = jsonEncode({'date': day, 'picks': rows});
    return utf8.encode(json).length > preferencesMaxBytes
        ? '今日の選択が保存できる大きさを超えています。'
        : null;
  }

  String? edit(JsonRecord item) {
    if (c.has('repeat') &&
        (item['kind'] != 'task' ||
            !(c.raw.containsKey('due') ? c.has('due') : item.has('due')))) {
      return '繰り返しには行動と期日が必要です。';
    }
    if (c.has('prerequisites')) {
      final pending = [...c.list('prerequisites')];
      final seen = <Object?>{};
      while (pending.isNotEmpty) {
        final id = pending.removeLast();
        if (id == item['item_id']) return '前提条件が循環しています。';
        if (!seen.add(id)) continue;
        final other = items[id];
        if (other == null || other['state'] == 'cancelled') return _changed;
        if (other.has('prerequisites')) {
          pending.addAll(other.list('prerequisites'));
        }
      }
    }
    return c.raw.keys.cast<String>().any((key) => differs(item, key))
        ? null
        : '変更する内容がありません。';
  }

  // 本体が空白や重複を取り除く欄は、保存される値で比べる。
  bool differs(JsonRecord item, String key) {
    if (key == 'action' || _item.contains(key)) return false;
    final value = c[key], old = item[key];
    if (value is List) {
      final lines = value.cast<String>().map((v) => v.trim());
      final values = key == 'options' ? lines.toList() : lines.toSet().toList();
      return old is! List ||
          old.length != values.length ||
          values.indexed.any((pair) => old[pair.$1] != pair.$2);
    }
    if (key == 'repeat' && old != null && value != null) {
      return RepeatRule.parse(old) != RepeatRule.parse(value);
    }
    return old != (value is String ? value.trim() : value);
  }

  String? answer(String action) {
    final id = c['candidate_id'];
    final reply = replies
        .where((r) => r.record('candidate')['candidate_id'] == id)
        .firstOrNull;
    if ((reply?['revision'] ?? 0) != c['expected_revision']) return _changed;
    final restore = action == 'restore', undo = action == 'undo_accept';
    JsonRecord? candidate;
    if (!undo) {
      candidate = view
          .records(restore ? 'changes' : 'candidates')
          .where((row) => row['candidate_id'] == id)
          .firstOrNull;
    }
    if (restore || undo) candidate ??= reply?.record('candidate');
    if (candidate == null) return _changed;
    final ref = candidate.record('source_ref');
    if (ref['revision'] != c['revision_id'] || !currentSource(ref)) {
      return _changed;
    }
    if (restore || undo) {
      if (replies.any(
        (r) =>
            r != reply &&
            _taken(r) &&
            _sameSource(r.record('candidate').record('source_ref'), ref),
      )) {
        return _changed;
      }
      if (undo) {
        return reply != null && _taken(reply)
            ? undoAccept(reply, ref)
            : _unavailable;
      }
      return reply == null || reply['state'] == 'dismissed'
          ? null
          : _unavailable;
    }
    if (reply != null &&
        !const ['restored', 'undone'].contains(reply['state'])) {
      return _changed;
    }
    if (action == 'link') {
      final item = items[c['item_id']];
      if (item == null || item['revision'] != c['expected_item_revision']) {
        return _changed;
      }
      if (!_ongoing(item) || item['kind'] != candidate['kind']) {
        return _unavailable;
      }
    }
    if (action == 'accept' && !_line(c['text'] ?? candidate['quote'])) {
      return '採用する文を1行で入力してください。';
    }
    return c.has('today') ? select() : null;
  }

  // 既存の項目なら関連付けだけを外す。採用で新しく作った項目は、後から編集・参照されていない場合に限る。
  String? undoAccept(JsonRecord reply, JsonRecord ref) {
    final id = reply['item_id'];
    final item = items[id];
    if (item == null || item['revision'] != c['expected_item_revision']) {
      return _changed;
    }
    if (reply['state'] == 'linked') return null;
    if (item['revision'] != 1 ||
        item['state'] != 'open' ||
        item['candidate_id'] != c['candidate_id'] ||
        const {..._notes, 'due', 'review_on', 'repeat'}.any(item.has) ||
        const [
          'marks',
          'completed_dates',
          'options',
          'prerequisites',
        ].any((k) => item.has(k) && item.list(k).isNotEmpty) ||
        item.list('sources').length != 1 ||
        !_sameSource(item.records('sources').single, ref) ||
        items.values.any(
          (other) =>
              other.has('prerequisites') &&
              other.list('prerequisites').contains(id),
        ) ||
        replies.any((r) => r != reply && r['item_id'] == id && _taken(r)) ||
        view.records('decisions').any((d) => d['item_id'] == id) ||
        picks.any(
          (p) =>
              p['item_id'] == id &&
              (p['day'] != reply['initial_today'] ||
                  p['carry'] == true ||
                  p['keep'] == true ||
                  p.has('due')),
        )) {
      return '採用後に変更や関連付けがあるため、取り消せません。';
    }
    return null;
  }

  // 終了した再検討の問いを再開するときも、別の問いや結論で系列が進んでいれば止める。
  bool activeHead(Object? seriesId, Object? decisionId) =>
      view
          .records('series')
          .any(
            (s) =>
                s['series_id'] == seriesId &&
                s['head_id'] == decisionId &&
                s['revision'] == c['expected_series_revision'],
          ) &&
      view
          .records('decisions')
          .any(
            (d) =>
                d['decision_id'] == decisionId &&
                d['series_id'] == seriesId &&
                d['state'] == 'active',
          );

  bool sameSeries(JsonRecord item) {
    final id = item['series_id'];
    if (id == null) {
      return !item.has('base_decision_id') &&
          !c.has('expected_series_revision');
    }
    return activeHead(id, item['base_decision_id']) &&
        !items.values.any(
          (i) => i != item && i['series_id'] == id && _ongoing(i),
        );
  }

  String? changeDecision(String action) {
    final id = c['decision_id'];
    final decision = view
        .records('decisions')
        .where((d) => d['decision_id'] == id)
        .firstOrNull;
    if (decision == null || !activeHead(decision['series_id'], id)) {
      return _changed;
    }
    final current = items.values
        .where((i) => i['series_id'] == decision['series_id'] && _ongoing(i))
        .firstOrNull;
    if (action == 'withdraw') {
      return current?['revision'] == c['expected_item_revision']
          ? null
          : _changed;
    }
    if (current != null &&
        (current['base_decision_id'] != id ||
            (c.has('text') && c.str('text').trim() != current['text']))) {
      return _changed;
    }
    return null;
  }
}
