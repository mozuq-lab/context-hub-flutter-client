import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart'
    show intakeFeaturesPath, unassignedScope;
import 'package:context_hub_client/core/models.dart';

import 'fixtures.dart';

/// 「次の一手」のテストで使う行の種類。
enum SeedKind {
  /// 本人が足した行動・問い。
  own,
  question,

  /// 作業要約の次の一手・「提案」・「未確認」（次の一手から）・未解決（どれもAIの読み取り）。
  summary,
  proposal,
  unverified,
  open,

  /// 決めることの欄に載る、確かめていない現在地（「未確認」）。
  reading,
}

/// 見本の行1つ。[marks]は項目一覧にそのまま足す印（`schedule`・`progress`など）。
class Seed {
  const Seed(
    this.text, {
    this.project = 'context-hub',
    this.kind = SeedKind.own,
    this.marks = const {},
    this.day = 1,
    this.label,
  });
  final String text;

  /// 本体が行の頭に付ける区分の語（「提案・判断待ち: 」など）。渡さなければ、[kind]に合う語。
  final String? label;

  /// プロジェクトID。プロジェクト未定なら[unassignedScope]。
  final String project;
  final SeedKind kind;
  final Map<String, Object?> marks;

  /// もとのメモの日（2026年11月の何日か）。
  final int day;
}

/// 本体が書く形の期日の印。
Map<String, Object?> dueMark(
  String? due, {
  String? review,
  String? firmness,
  Map<String, Object?>? repeat,
}) => {
  'schedule': {
    'id': 'SCH-${'1' * 26}',
    'due': due,
    'review_after': review,
    'firmness': ?firmness,
    'repeat': ?repeat,
  },
};

const _prefix = 'IN-01KB000000000000000000';

/// [index]番目の見本の行の、もとの入力ID。
String seedInput(int index) => '$_prefix${index.toString().padLeft(4, '0')}';

/// 行が載る欄。プロジェクト未定の行は、本体がどれも次の一手として項目一覧に載せる。
String seedSection(Seed seed) => switch (seed.kind) {
  _ when seed.project == unassignedScope => 'next',
  SeedKind.own || SeedKind.summary => 'next',
  SeedKind.proposal => 'proposals',
  _ => 'open',
};

/// [index]番目の見本の行の項目キー（本体のitemKeyと同じ作り方。「提案」の行は、欄の名前が単数になる）。
String seedKey(List<Seed> seeds, int index) {
  final s = seeds[index], section = seedSection(s);
  return digest(
    '${s.project}\n${section == 'proposals' ? 'proposal' : section}\n'
    '${seedInput(index)}\n${s.text}',
  );
}

/// 候補を「やらない」と断る依頼に対応する前の本体が書いたVaultにする。
Map<String, String> withoutDeclines(Map<String, String> files) => {
  for (final MapEntry(key: path, value: body) in files.entries)
    path: path == intakeFeaturesPath
        ? jsonEncode(
            jsonDecode(body) as Map<String, dynamic>
              ..remove('candidate_declines')
              ..update(
                'operations',
                (all) => [
                  for (final name in all as List)
                    if (name != 'candidate-decline') name,
                ],
              ),
          )
        : path.startsWith('90_system/now-items/')
        ? jsonEncode(
            jsonDecode(body) as Map<String, dynamic>
              ..remove('proposals')
              ..remove('declined'),
          )
        : body,
};

/// 見本のVaultの行を[seeds]だけにする。[projects]はプロジェクトIDと名前・最後に動いた日。
Map<String, String> nextVault(
  List<Seed> seeds, {
  Map<String, ({String title, String moved})> projects = const {},
}) {
  final files = fixtureFiles(),
      ids = {
        'context-hub': (
          title: 'AI Context Hub',
          moved: '2026-11-28T09:00:00+09:00',
        ),
        ...projects,
      };
  // 項目の流れ（本体が書く集計）は、入れ替えた行と合わないので外す。
  files.remove('90_system/item-flow.json');
  final definition = files['10_projects/context-hub/project.md']!;
  final rows = <String, Map<String, List<String>>>{},
      items = <String, List<Map<String, Object?>>>{},
      proposals = <String, List<Map<String, Object?>>>{};
  for (final (index, s) in seeds.indexed) {
    final id = seedInput(index),
        day = s.day.toString().padLeft(2, '0'),
        at = '2026-11-${day}T09:00:00+09:00',
        path = '00_inbox/2026-11-${day}_$id.md',
        action = s.kind == SeedKind.own || s.kind == SeedKind.question,
        ai = s.kind == SeedKind.summary;
    files[path] =
        '''
---
schema_version: 1
id: $id
kind: ${action
            ? 'action'
            : ai
            ? 'work-summary'
            : 'memo'}
source: cli
source_event_id: seed-$index
occurred_at: $at
received_at: $at
${s.project == unassignedScope ? '' : 'project: ${s.project}\n'}origin: ${ai ? 'ai-self-report' : 'user-note'}
---
${action ? s.text : 'もとのメモ$index。${s.text}'}
''';
    final label =
        s.label ??
        switch (s.kind) {
          SeedKind.own => actionLabel,
          SeedKind.question => questionLabel,
          SeedKind.proposal => 'AI提案: ',
          SeedKind.unverified || SeedKind.reading => '未確認: ',
          SeedKind.open => '未解決: ',
          SeedKind.summary => '',
        };
    final section = seedSection(s);
    if (!action) {
      files['90_system/receipts/$id.json'] = jsonEncode({
        'schema_version': 1,
        'input_id': id,
        'status': 'organized',
        'attempts': 1,
        'organized_at': at,
        'llm': {'provider': 'mock', 'model': 'mock', 'prompt_version': 1},
        'result': {
          'category': 'project-update',
          'summary': 'もとのメモ$index',
          'project_candidates': [],
          'next_action_suggestions': [if (s.kind == SeedKind.proposal) s.text],
          'extracted': {
            'current': [
              if (s.kind == SeedKind.reading)
                {'text': s.text, 'status': 'unverified'},
            ],
            'next': [
              if (s.kind == SeedKind.summary || s.kind == SeedKind.unverified)
                {
                  'text': s.text,
                  'status': s.kind == SeedKind.summary
                      ? 'confirmed'
                      : 'unverified',
                },
            ],
            'open': [
              if (s.kind == SeedKind.open)
                {'text': s.text, 'status': 'unverified'},
            ],
          },
          'knowledge_candidate': null,
          'new_project_hint': null,
        },
        'writes': [],
        'error': null,
      });
    }
    final closed = s.marks['resolution'] != null;
    if (s.project != unassignedScope && !closed) {
      ((rows[s.project] ??= {})[section] ??= []).add(
        '- $label${s.text} [$id](../../$path) [2026-11-$day 09:00 Asia/Tokyo 出典:cli]',
      );
    }
    if (section == 'proposals') {
      (proposals[s.project] ??= []).add({
        'key': seedKey(seeds, index),
        'text': s.text,
        'input_id': id,
      });
      continue;
    }
    (items[s.project] ??= []).add({
      'key': seedKey(seeds, index),
      'section': section,
      'label': s.project == unassignedScope && s.kind != SeedKind.proposal
          ? ''
          : label,
      'text': s.text,
      'input_id': id,
      'resolution': null,
      'schedule': null,
      if (action) 'action': <String, Object?>{},
      ...s.marks,
    });
  }
  for (final MapEntry(key: id, value: info) in ids.entries) {
    files['10_projects/$id/project.md'] = definition
        .replaceFirst('id: context-hub', 'id: $id')
        .replaceFirst('title: AI Context Hub', 'title: ${info.title}');
    String part(String section) => (rows[id]?[section] ?? const []).join('\n');
    final body =
        '''
（手動領域: この領域は再生成しても保持されます）

<!-- ctx:auto:start -->
# 現在地
- 不明（根拠となる作業要約がありません）

# 次の一手
${part('next')}

## 提案
${part('proposals')}

# 未解決
${part('open')}
<!-- ctx:auto:end -->
''';
    String now(String hash) =>
        '''
---
schema_version: 1
project: $id
generated_by:
  model: deterministic-writer
  prompt_version: 1
generated_at: 2026-11-30T00:00:00.000Z
last_evidence_at: ${info.moved}
input_ids:
${[for (final (i, s) in seeds.indexed)
          if (s.project == id) '  - ${seedInput(i)}'].join('\n')}
verified: false
$hash---
$body''';
    files['10_projects/$id/NOW.md'] = now(
      'generated_hash: sha256:${digest(now(''))}\n',
    );
    files['90_system/now-items/$id.json'] = jsonEncode({
      'schema_version': 1,
      'project': id,
      'generated_at': '2026-11-30T00:00:00.000Z',
      'items': items[id] ?? const [],
      'proposals': ?proposals[id],
    });
  }
  files['90_system/now-items/$unassignedScope.json'] = jsonEncode({
    'schema_version': 1,
    'project': unassignedScope,
    'generated_at': '2026-11-30T00:00:00.000Z',
    'items': items[unassignedScope] ?? const [],
  });
  // プロジェクト未定のAIの行（メモの本文か提案）。
  final memos = [
    for (final (i, s) in seeds.indexed)
      if (s.project == unassignedScope &&
          s.kind != SeedKind.own &&
          s.kind != SeedKind.question)
        {
          'input_id': seedInput(i),
          'occurred_at':
              '2026-11-${s.day.toString().padLeft(2, '0')}T09:00:00+09:00',
          'text': s.kind == SeedKind.summary ? s.text : 'もとのメモ$i',
          'own_words': s.kind == SeedKind.summary,
          'task': s.kind == SeedKind.summary,
          'suggestions': [if (s.kind == SeedKind.proposal) s.text],
        },
  ];
  files['90_system/unassigned-actions.json'] = jsonEncode({
    'schema_version': 1,
    'generated_at': '2026-11-30T00:00:00.000Z',
    'total_memos': memos.length,
    'memos': memos,
  });
  return files;
}

/// 見本のVaultを読んだ時刻（2026-12-01 09:00 日本時間）。
final nextNow = DateTime.utc(2026, 12, 1);

/// 項目一覧のすべての項目に、本人の印（手間の目安）を付ける。AIが拾っただけの行を、本人のやることとして並べるため。
Map<String, String> ownRows(Map<String, String> files) => {
  for (final MapEntry(key: path, value: body) in files.entries)
    path: !path.startsWith('90_system/now-items/')
        ? body
        : jsonEncode(switch (jsonDecode(body)) {
            {'items': final List<dynamic> items} &&
                final Map<String, dynamic> list =>
              {
                ...list,
                'items': [
                  for (final item in items)
                    {...item as Map<String, dynamic>, 'effort': 'quick'},
                ],
              },
            final other => other,
          }),
};

VaultSnapshot nextSnapshot(Map<String, String> files) =>
    VaultSnapshot(files, loadedAt: nextNow);
