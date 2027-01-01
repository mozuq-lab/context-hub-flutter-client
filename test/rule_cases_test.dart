import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/concerns.dart';
import 'package:context_hub_client/core/decision_checks.dart';
import 'package:context_hub_client/core/record_links.dart';
import 'package:context_hub_client/core/due_load.dart';
import 'package:context_hub_client/core/goals.dart';
import 'package:context_hub_client/core/memo_research.dart';
import 'package:context_hub_client/core/memo_splits.dart';
import 'package:context_hub_client/core/models.dart';

/// 本体とアプリで二重に持つ規則を、本体が書き出した同じ例（`packages/core/test/fixtures/rule-cases.json`。
/// 本体の`scripts/export-rule-cases.mjs`で作る）で突き合わせる。規則の名前ごとにDartの関数を対応させ、
/// 本体の答え（expected）とDartの答えを比べる。対応のない規則は失敗にせず、名前を一覧で示す（本体を先に進めたとき）。
const _path = 'vendor/context-hub/packages/core/test/fixtures/rule-cases.json';

RepeatRule? _repeat(Object? raw) => raw == null ? null : RepeatRule.parse(raw);

NowItemRef _item(
  String key, {
  String? due,
  RepeatRule? repeat,
  String? effort,
  String? firmness,
}) => NowItemRef(
  key: key,
  section: 'next',
  label: '次の一手',
  text: key,
  inputId: 'IN-$key',
  due: due,
  repeat: repeat,
  effort: effort,
  firmness: firmness,
);

ScheduleBucket _bucket(String name) =>
    ScheduleBucket.values.firstWhere((b) => b.name == name);

const _placementNames = {
  DuePlacement.firm: 'firm',
  DuePlacement.overdue: 'overdue',
  DuePlacement.today: 'today',
  DuePlacement.week: 'week',
  DuePlacement.softLate: 'soft-late',
};

/// 規則の名前 → 例の入力からDartの答え（JSONにした形）を返す関数。
final Map<String, Object? Function(Map<String, dynamic>)> ruleFunctions = {
  'project-current-lines': (i) {
    final lines = splitProjectCurrent(i['text']);
    return validProjectCurrentLines(lines) ? lines : null;
  },
  'project-current-stale': (i) =>
      projectCurrentStale(i['written_on'], i['today'], i['records_since']),
  'memo-blocks': (i) => [
    for (final b in memoBlocks(i['text']))
      {'start': b.start, 'end': b.end, 'joined': b.joined},
  ],
  'advance-due': (i) => advanceDue(i['due'], _repeat(i['repeat'])!),
  'next-occurrence-due': (i) =>
      nextOccurrenceDue(i['due'], _repeat(i['repeat'])!, i['today']),
  'due-rounds': (i) => [
    for (final r in dueRounds(
      i['due'],
      _repeat(i['repeat']),
      i['today'],
      i['end'],
    ))
      {'date': r.date, 'round': r.round},
  ],
  'every-day-repeat': (i) => everyDayRepeat(_repeat(i['repeat'])),
  'short-repeat': (i) => _repeat(i['repeat'])!.shortInterval,
  'repeat-label': (i) => _repeat(i['repeat'])!.label,
  'schedule-bucket': (i) {
    final b = scheduleBucket(i['due'], i['review_after'], i['today']);
    return {'bucket': b.bucket.name, 'hidden': b.hidden};
  },
  'awaiting-round': (i) => awaitingRound(
    _item('x', due: i['due'], repeat: _repeat(i['repeat'])),
    i['today'],
  ),
  'due-placement': (i) =>
      _placementNames[duePlacement(_bucket(i['bucket']), i['firmness'])],
  'hours-label': (i) => hoursLabel((i['hours'] as num).toDouble()),
  'day-load-label': (i) => dayLoadLabel(
    i['count'],
    (i['hours'] as num).toDouble(),
    i['unestimated'],
    i['firm'],
  ),
  'project-resume-date': (i) =>
      projectResumeDateAllowed(i['date'], i['decided_on']),
  'someday-stale': (i) => SomedayEntry(
    kind: 'project',
    id: 'p',
    title: 'p',
    since: null,
    reviewed: i['reviewed'],
    resumeOn: i['resume_on'],
  ).stale(i['today'], somedayReviewDaysDefault),
  'progress-stale': (i) => progressStale(
    NowItemRef(
      key: 'x',
      section: 'next',
      label: '',
      text: 'x',
      inputId: 'IN-x',
      progressSince: i['updated'],
      progressUpdated: i['updated'],
      worked: i['worked'] == null
          ? null
          : ItemWorked(on: i['worked'], state: 'progressed', inputId: 'IN-x'),
      notes: i['note'] == null
          ? null
          : ItemNotes(count: 1, on: i['note'], inputIds: const ['IN-x']),
    ),
    i['today'],
    progressStaleDaysDefault,
  ),
  'due-load': (i) {
    final settings = DueLoadSettings.tryParse(i['settings'])!;
    final load = dueLoad(
      [
        for (final e in i['entries'] as List)
          (
            scope: e['scope'] as String,
            item: _item(
              e['key'],
              due: e['due'],
              repeat: _repeat(e['repeat']),
              effort: e['effort'],
              firmness: e['firm'] == true ? 'firm' : null,
            ),
          ),
      ],
      i['today'],
      settings,
    );
    return {
      'days': [
        for (final d in load.days)
          if (d.count > 0)
            {
              'date': d.date,
              'count': d.count,
              'hours': d.hours,
              'unestimated': d.unestimated,
              'firm': d.firm,
              'crowded': d.crowded,
              'items': [
                for (final x in d.items)
                  '${x.scope}/${x.item.key}${x.round ? '+' : ''}',
              ],
            },
      ],
      'every_day': load.everyDay.length,
    };
  },
  'concern-text': (i) => validConcernText(i['text'], concernTextChars),
  'goal-title': (i) => validGoalText(i['text'], goalTitleChars),
  'goal-phase': (i) => {
    'phase': goalPhase(i['start'], i['end'], i['today']).name,
    'days_left': goalDaysLeft(i['end'], i['today']),
  },
  'today-in': (i) => dayOf(DateTime.parse(i['now']), 0),
  'day-of': (i) => dayOf(DateTime.parse(i['at']), i['day_start']),
  'not-doing-lines': (i) => projectNotDoingLines(i['value']),
  'not-doing-normalize': (i) =>
      normalizeNotDoing(List<String>.from(i['value'] as List)),
  'not-doing-line': (i) => validNotDoingLine(i['text']),
  'add-months-clamped': (i) => addMonthsClamped(i['date'], i['months']),
  'elapsed-label': (i) => elapsedLabel(i['from'], i['to']),
  'delegation-stale': (i) {
    final q = i['question'] as Map?;
    const id = 'QST-01KB0000000000000000000001';
    final item = NowItemRef(
      key: 'x',
      section: 'next',
      label: '',
      text: 'x',
      inputId: 'IN-x',
      delegationSince: i['since'],
      worked: i['worked'] == null
          ? null
          : ItemWorked(on: i['worked'], state: 'progressed', inputId: 'IN-x'),
      question: q == null
          ? null
          : ItemQuestion(
              id: id,
              askId: id,
              state: q['state'],
              text: 'x',
              askedOn: q['asked_on'],
              answeredOn: q['answered_on'],
            ),
    );
    return {
      'moved': delegationMoved(item),
      'stale': delegationStale(item, i['today'], 14),
    };
  },
  'question-answer': (i) => parseQuestionAnswer(i['text']),
  'decided-text': (i) => validDecidedText(i['text']),
  'decided-label': (i) {
    final d = i['decided'] as Map<String, dynamic>;
    return decisionLabel(d['text'], d['reason'], [
      for (final label in d['passed'] as List? ?? const []) label as String,
    ]);
  },
  'decision-check-date': (i) =>
      decisionCheckDateAllowed(i['date'], i['today'], 731),
  'record-link-parse': (i) => [
    for (final l in parseLinks(i['text']))
      {
        'target': l.target,
        if (l.heading != null) 'heading': l.heading,
        if (l.alias != null) 'alias': l.alias,
      },
  ],
  'record-link-key': (i) => linkKey(i['text']),
  'record-link-id': (i) => switch (linkIdOf(i['text'])) {
    final id? => {'kind': id.kind, 'id': id.id},
    null => null,
  },
  'memo-research-marker': (i) => memoResearchMarker(i['text']),
  'memo-research-subject': (i) => memoResearchHasSubject(i['text']),
  'memo-research-question': (i) => memoResearchQuestion(i['text']),
};

/// 数はJSONでは整数と小数を区別しないので、比べる前にそろえる。
Object? _normalize(Object? v) => switch (v) {
  final num n when n == n.roundToDouble() => n.toInt(),
  final num n => n.toDouble(),
  final Map m => {for (final e in m.entries) e.key: _normalize(e.value)},
  final List l => [for (final x in l) _normalize(x)],
  _ => v,
};

void main() {
  final file = File(_path);
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final cases = (data['cases'] as List).cast<Map<String, dynamic>>();
  final rules = {for (final c in cases) c['rule'] as String};

  test('本体の規則の例がそろっている', () {
    expect(data['schema_version'], 1);
    expect(cases, isNotEmpty);
    final unknown = rules.where((r) => !ruleFunctions.containsKey(r)).toList()
      ..sort();
    if (unknown.isNotEmpty) {
      // 本体が先に規則を足したとき。失敗にはせず、Dartに対応を足す規則を示す。
      // ignore: avoid_print
      print('アプリに対応のない本体の規則（${unknown.length}件）: ${unknown.join(', ')}');
    }
    final missing = ruleFunctions.keys.where((r) => !rules.contains(r));
    expect(missing, isEmpty, reason: '本体の例にない規則をDartで対応させています');
  });

  for (final rule in rules.where(ruleFunctions.containsKey)) {
    test('規則 $rule が本体と同じ答えになる', () {
      final failures = <String>[];
      for (final c in cases.where((c) => c['rule'] == rule)) {
        final input = c['input'] as Map<String, dynamic>;
        Object? actual;
        try {
          actual = _normalize(ruleFunctions[rule]!(input));
        } catch (e) {
          actual = 'エラー: $e';
        }
        final expected = _normalize(c['expected']);
        if (jsonEncode(actual) != jsonEncode(expected)) {
          failures.add(
            '${c['name']}: 入力 ${jsonEncode(input)} → 本体 ${jsonEncode(expected)} / アプリ ${jsonEncode(actual)}',
          );
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }
}
