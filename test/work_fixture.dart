import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';

/// 本体の契約テストで使う架空の展示会。CLI・MCPの見本は照合用だけに読む。
Map<String, dynamic> workExample(String name) => jsonDecode(
  File('vendor/context-hub/packages/core/test/fixtures/work-$name.json')
      .readAsStringSync(),
);

/// 日付は既定で実行日の業務日に合わせる。固定の見本と比較するときは [original] を指定する。
Map<String, String> workFixture({
  void Function(Map<String, dynamic> screen)? edit,
  String slot = 'a',
  bool original = false,
}) {
  const base = '90_system/work';
  final screen = workExample('screen');
  final view = screen['view'] as Map<String, dynamic>;
  final summary = screen['summary'] as Map;
  if (!original) {
    final now = hubNow();
    final day = dayOf(now, dayStartDefault);
    screen['day'] = view['day'] = summary['day'] = day;
    screen['generated_at'] = view['generated_at'] = now
        .toUtc()
        .toIso8601String();
    view['items'][0]['due'] = view['picks'][0]['day'] = day;
  }
  edit?.call(screen);
  final content = Map.of(view)
    ..remove('generation')
    ..remove('generated_at');
  final generation = original && edit == null
      ? view['generation']
      : digest(jsonEncode(content));
  screen['generation'] = view['generation'] = summary['generation'] =
      generation;
  final files = <String, String>{};
  Map<String, String> save(String name, String body) {
    final path = '$base/views/$slot/$name';
    files[path] = body;
    return {'path': path, 'sha256': digest(body)};
  }

  String markdown(String title) =>
      '# $title（${view.containsKey('past_candidate_ids') ? '' : '比較用・'}本人向け）\n\n業務日 ${view['day']} / 生成日時 ${view['generated_at']}\n\n世代 $generation\n';
  final projects = <String>{
    ...List<String>.from(view['project_ids']),
    for (final group in ['items', 'judgments', 'decisions', 'candidates'])
      for (final row in view[group]) row['project_id'] ?? unassignedScope,
    unassignedScope,
  };
  files['$base/current.json'] = jsonEncode({
    'schema_version': 1,
    'slot': slot,
    'generation': generation,
    'head': view['head'],
    'screen': save('screen.json', jsonEncode(screen)),
    'home': save('HOME.md', markdown('HOME')),
    'now': {
      for (final id in projects)
        id: save(
          'NOW/$id.md',
          markdown('NOW ${id == unassignedScope ? '所属未定' : id}'),
        ),
    },
  });
  if (view['head'] != null) {
    files['$base/head.json'] = jsonEncode({
      'sequence': view['history'][0]['sequence'],
      'head': view['head'],
    });
  }
  files[intakeFeaturesPath] = jsonEncode({
    'schema_version': 1,
    'operations': ['capture', 'work-change'],
    'capture_fields': ['reference', 'reference_title', 'reference_only'],
    'day_start': {'hour': dayStartDefault, 'max_hour': dayStartMax},
    'work': {
      'version': 1,
      'comparison': true,
      'current': '$base/current.json',
      'actions': [
        'create',
        'accept',
        'link',
        'dismiss',
        'restore',
        'edit',
        'select',
        'unselect',
        'complete',
        'reopen',
        'hold',
        'resume',
        'close',
        'decide',
        'record_decision',
        'reconsider',
        'withdraw',
        'undo_accept',
      ],
    },
  });
  files['90_system/privacy/patterns.json'] = jsonEncode({
    'schema_version': 1,
    'redact_secrets': true,
    'patterns': [],
  });
  return files;
}
