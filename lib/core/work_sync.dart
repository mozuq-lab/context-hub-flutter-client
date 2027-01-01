import 'dart:convert';

import 'models.dart';
import 'work_screen.dart';

typedef WorkRow = Map<String, dynamic>;

enum WorkStatus { uncertain, saved, accepted, refused, reflected }

class WorkRequest {
  const WorkRequest(
    this.id,
    this.command,
    this.status, {
    this.problem,
    this.result,
    this.localDay,
  });
  final String id;
  final WorkRow command;
  final WorkStatus status;
  final String? problem, localDay;
  final WorkRow? result;
}

class WorkState {
  WorkState(this.view, this.pending, this.local);
  final WorkView view;
  final List<WorkRequest> pending;
  final List<String> local;
  bool blocked(WorkRow cmd) => pending.any((r) {
    if (r.status == WorkStatus.refused) return false;
    for (final key in [
      'item_id',
      'candidate_id',
      'decision_id',
      'legacy_resolution_id',
    ]) {
      if (cmd[key] != null && cmd[key] == r.command[key]) return true;
    }
    return jsonEncode(cmd) == jsonEncode(r.command);
  });
}

/// 受付に書かれた対象・版と、同じ一式に含まれる履歴を突き合わせる。
/// 同じ答えを別の端末が先に送った場合には二件目の履歴がない。
bool workReflected(String id, WorkRow command, WorkRow result, WorkRow view) {
  if (result['deduped'] is! bool) return false;
  if (result['deduped'] == false &&
      !(view['history'] as List).whereType<WorkRow>().any(
        (row) =>
            row['request_id'] == id &&
            row['action'] == command['action'] &&
            result.entries.every(
              (e) => e.key == 'deduped' || row[e.key] == e.value,
            ),
      )) {
    return false;
  }
  var matched = false;
  for (final (rows, key, version) in [
    ('items', 'item_id', 'revision'),
    ('series', 'series_id', 'series_revision'),
    ('replies', 'candidate_id', 'reply_revision'),
    ('decisions', 'decision_id', ''),
  ]) {
    final target = result[key], revision = result[version];
    if (target == null && revision == null) continue;
    if (target is! String ||
        version.isNotEmpty && (revision is! int || revision < 1)) {
      return false;
    }
    if (command[key] != null && command[key] != target) return false;
    if (!((view[rows] as List?) ?? []).whereType<WorkRow>().any((r) {
      final actual = rows == 'replies' ? (r['candidate']?[key]) : r[key];
      return actual == target &&
          (version.isEmpty ||
              r['revision'] is int && r['revision'] >= revision);
    })) {
      return false;
    }
    matched = true;
  }
  return matched;
}

WorkRow? _object(String? value) {
  try {
    return value == null ? null : jsonDecode(value) as WorkRow;
  } catch (_) {
    return null;
  }
}

const _causes = {
  'missing': '対象が見つかりません。',
  'conflict': 'ほかの端末で版が変わりました。',
  'source': '出典が変わりました。',
  'state': '対象の状態が変わりました。',
  'changed': '採用後に項目が変更されました。',
  'capacity': '共有できる容量を超えました。',
  'invalid': '入力の形式を確認してください。',
};

/// 署名の代わりに使わない。受付IDが同じ別の内容へ返った結果を除外するための照合。
WorkRequest readWorkRequest(
  WorkRow journal,
  Map<String, String> files,
  WorkRow? view,
) {
  final id = journal['requestId'] as String,
      hash = journal['rawHash'],
      cmd = journal['work'] as WorkRow;
  final path = 'Input/$id.md';
  bool matches(WorkRow? r) =>
      r != null &&
      r['schema_version'] == 1 &&
      r['path'] == path &&
      r['request_id'] == id &&
      r['request_hash'] == hash;
  final receipt = _object(files['90_system/intake/$id.json']),
      refusal = _object(files['90_system/work/refusals/$id.json']),
      error = _object(files['90_system/intake-errors/${digest(path)}.json']);
  WorkRow? result = journal['workResult'];
  String? problem = journal['workProblem'];
  if (matches(receipt) &&
      receipt!['status'] == 'accepted' &&
      receipt['operation'] == 'work-change' &&
      receipt['result'] is WorkRow &&
      receipt['result']['work'] is WorkRow) {
    final r = receipt['result']['work'] as WorkRow;
    if (_validResult(cmd, r) &&
        DateTime.tryParse(receipt['received_at'].toString()) != null) {
      result ??= r;
    }
  }
  if (matches(refusal) &&
      refusal!['reason'] is WorkRow &&
      refusal['reason']['code'] == 'work-change') {
    problem = _causes[refusal['reason']['cause']];
  }
  if (error != null && error['path'] == path && error['file_hash'] == hash) {
    problem = '受付ファイルを確認できません。';
  }
  final status = result != null
      ? (view != null && workReflected(id, cmd, result, view)
            ? WorkStatus.reflected
            : WorkStatus.accepted)
      : problem != null
      ? WorkStatus.refused
      : journal['state'] == 'saved'
      ? WorkStatus.saved
      : WorkStatus.uncertain;
  return WorkRequest(
    id,
    cmd,
    status,
    problem: problem,
    result: result,
    localDay: journal['localDay'],
  );
}

bool _validResult(WorkRow cmd, WorkRow result) {
  const keys = {
    'item_id',
    'decision_id',
    'series_id',
    'candidate_id',
    'revision',
    'series_revision',
    'reply_revision',
    'deduped',
  };
  if (result['deduped'] is! bool || !keys.containsAll(result.keys)) {
    return false;
  }
  for (final (key, prefix, version) in [
    ('item_id', 'WI', 'revision'),
    ('series_id', 'WS', 'series_revision'),
    ('candidate_id', 'CA', 'reply_revision'),
    ('decision_id', 'WD', ''),
  ]) {
    final id = result[key], n = result[version];
    if (cmd[key] != null && cmd[key] != id) return false;
    if (!result.containsKey(key) && !result.containsKey(version)) continue;
    if (id is! String ||
        !id.startsWith('$prefix-') ||
        !(prefix == 'CA'
                ? RegExp(r'^CA-[a-f0-9]{64}$')
                : RegExp(r'^W[ISD]-[0-9A-HJKMNP-TV-Z]{26}$'))
            .hasMatch(id)) {
      return false;
    }
    if (version.isNotEmpty && (n is! int || n < 1)) return false;
  }
  final decision = result['decision_id'] != null && result['series_id'] != null;
  final candidate = result['candidate_id'] != null;
  final item = result['item_id'] != null;
  return switch (cmd['action']) {
    'withdraw' || 'record_decision' => decision,
    'decide' || 'reconsider' => decision && item,
    'accept' || 'link' || 'undo_accept' => candidate && item,
    'dismiss' || 'restore' => candidate,
    _ => item,
  };
}
