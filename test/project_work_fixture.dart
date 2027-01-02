import 'dart:convert';

import 'package:context_hub_client/core/decisions.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/parser.dart';

import 'next_vault.dart';
import 'work_fixture.dart';

const oldQuestion = 'どの展示室を使う？';
const oldResolution = 'RES-01KB0000000000000000000001';

/// 同じ解決報告が旧版の「片付けたこと」と「決まった問い」に残る。
/// [completed] なら有効な決定を残し、やることを完了させる。
Map<String, String> projectWorkFixture({
  bool completed = false,
  String question = oldQuestion,
  SeedKind kind = SeedKind.open,
  void Function(Map<String, dynamic>)? edit,
}) {
  const at = '2026-11-02T09:00:00+09:00';
  final seeds = [
    Seed(
      question,
      project: 'gallery',
      kind: kind,
      marks: {
        'resolution': {'id': oldResolution, 'at': at},
      },
    ),
    Seed(
      '案内板を設置する',
      project: 'gallery',
      marks: {
        'notes': {
          'count': 1,
          'on': '2026-11-01',
          'input_ids': [seedInput(0)],
        },
      },
    ),
    Seed('展示時間を延ばす？', project: 'gallery', kind: SeedKind.question),
  ];
  final files = nextVault(
    seeds,
    projects: const {'gallery': (title: '展示会', moved: at)},
  );
  final input = seedInput(0), key = seedKey(seeds, 0);
  // 既存の作業に添えたメモから、さらに問いを一つ拾った。
  final path = '00_inbox/2026-11-01_$input.md';
  final memo = parseMarkdown(files[path]!);
  files[path] = encodePacket({
    ...memo.meta,
    'about_item': {
      'project_id': 'gallery',
      'item_key': seedKey(seeds, 1),
      'input_id': seedInput(1),
      'section': 'next',
      'text': '入口に看板を置く',
    },
  }, memo.body);
  final plain = {
    'resolution_id': oldResolution,
    'item_key': key,
    'question': question,
    'decided_on': '2026-11-02',
  };
  files[decisionsPath] = jsonEncode({
    'schema_version': 1,
    'generated_at': at,
    'projects': [
      {
        'project_id': 'gallery',
        'total': 0,
        'redecided_total': 0,
        'decisions': [],
        'plain_total': 1,
        'plain': [plain],
      },
    ],
    'repeats': [],
  });
  final work = workFixture(
    edit: (screen) {
      final view = screen['view'], summary = screen['summary'];
      final start = 'もとのメモ0。'.runes.length;
      view['past_candidate_ids'] = [];
      view['judgments'].add({
        ...plain,
        'project_id': 'gallery',
        'input_id': input,
        'state': 'legacy',
        'report': {
          'action': 'resolve',
          'section': 'open',
          'created_at': at,
          'source_ref': {
            'input_id': input,
            'revision': input,
            'start': start,
            'end': start + question.runes.length,
          },
        },
      });
      if (!completed) {
        view['items'].removeAt(2);
        view['history'].removeRange(0, 2);
        view['series'] = [];
        view['decisions'] = [];
        view['active_decision_ids'] = [];
        summary['counts']['decisions'] = 0;
        summary['decision_ids'] = [];
      } else {
        final item = view['items'][0];
        item['revision'] = 3;
        item['state'] = 'completed';
        view['history'].insert(0, {
          'sequence': 7,
          'request_id': 'REQ-${'7' * 32}',
          'action': 'complete',
          'recorded_at': screen['generated_at'],
          'item_id': item['item_id'],
          'revision': 3,
        });
        view['picks'] = [];
        summary['counts']['tasks'] = 0;
        summary['today'] = [];
        summary['due'] = [];
        summary['item_ids'].removeAt(0);
      }
      edit?.call(screen);
    },
  );
  final old = jsonDecode(files[intakeFeaturesPath]!);
  final current = jsonDecode(work[intakeFeaturesPath]!);
  work[intakeFeaturesPath] = jsonEncode({
    ...old as Map,
    'operations': {
      ...old['operations'] as List,
      ...current['operations'] as List,
    }.toList(),
    'work': current['work'],
  });
  return {...files, ...work};
}
