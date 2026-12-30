import 'dart:convert';

import 'package:context_hub_client/core/parser.dart' show encodePacket;

import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId;

/// 「記録」のテストで使う、メモ1件。
class Memo {
  const Memo(
    this.n,
    this.text, {
    required this.at,
    this.work = false,
    this.action = false,
    this.question = false,
    this.project,
    this.idea,
    this.edits,
    this.happened,
    this.failed = false,
    this.reference = false,
    this.meta = const {},
  });

  /// 入力IDの番号（[id]）。
  final int n;
  final String text;

  /// 書いた日時（UTC）。
  final String at;
  final bool work, action, question, failed, reference;
  final String? project;

  /// AIが、このメモからアイデアを作ったときの要約。
  final String? idea;

  /// 編集の記録なら、直した相手の番号。
  final int? edits;

  /// 出来事の日付。
  final String? happened;
  final Map<String, Object?> meta;

  String get id => ulidId('IN', n);
  String get path => '00_inbox/${(happened ?? at).substring(0, 10)}_$id.md';
}

/// [files]に、メモ[list]を足す。
Map<String, String> withMemoList(Map<String, String> files, List<Memo> list) {
  final out = {...files};
  for (final m in list) {
    out[m.path] = encodePacket({
      'schema_version': 1,
      'id': m.id,
      'kind': m.edits != null
          ? 'correction'
          : m.action || m.question
          ? 'action'
          : m.work
          ? 'work-summary'
          : 'memo',
      'source': 'flutter',
      'source_event_id': 'REQ-${'${m.n}'.padLeft(32, '0')}',
      'occurred_at': m.happened == null
          ? m.at
          // 本体は、出来事の日付のあるメモを、その日の正午（日本時間）に置く。
          : '${m.happened}T03:00:00.000Z',
      'received_at': m.at,
      if (m.happened != null) ...{
        'happened_on': m.happened,
        'recorded_at': m.at,
      },
      if (m.edits != null) 'corrects_input_id': ulidId('IN', m.edits!),
      'project': ?m.project,
      'origin': m.work ? 'ai-self-report' : 'user-note',
      if (m.question) 'meta': {'action_section': 'open'},
      ...m.meta,
    }, m.text);
    if (m.failed || m.reference || m.idea != null) {
      out['90_system/receipts/${m.id}.json'] = jsonEncode({
        'schema_version': 1,
        'input_id': m.id,
        'status': m.failed ? 'failed' : 'organized',
        'attempts': 1,
        'organized_at': m.at,
        'llm': {'provider': 'mock', 'model': 'mock', 'prompt_version': 1},
        'result': m.failed
            ? null
            : {
                'category': m.idea != null ? 'idea' : 'reference',
                'summary': m.idea ?? m.text,
                'project_candidates': <Object?>[],
                'next_action_suggestions': <Object?>[],
                'extracted': {
                  for (final s in ['current', 'next', 'open']) s: <Object?>[],
                },
                'knowledge_candidate': null,
                'new_project_hint': null,
              },
        'writes': [if (m.idea != null) '20_ideas/${ulidId('IDEA', m.n)}.md'],
        'error': m.failed ? 'mock' : null,
      });
    }
    if (m.idea case final idea?) {
      out['20_ideas/${ulidId('IDEA', m.n)}.md'] = encodePacket({
        'schema_version': 1,
        'generated_by': {'model': 'mock', 'prompt_version': 1},
        'generated_at': m.at,
        'input_ids': [m.id],
        'source': 'flutter',
        'occurred_at': m.at,
        'origin': 'user-note',
        'verified': false,
        'id': ulidId('IDEA', m.n),
        'category': 'idea',
        'project_candidates': <Object?>[],
      }, '# アイデア（AI生成・未検証）\n\n$idea\n\n入力: [${m.id}](../${m.path})\n');
    }
  }
  return out;
}

/// サンプルから、メモとアイデアを除いたVault。
Map<String, String> withoutMemos([Map<String, String>? files]) => {
  for (final MapEntry(:key, :value) in (files ?? fixtureFiles()).entries)
    if (!key.startsWith('00_inbox/') &&
        !key.startsWith('20_ideas/') &&
        !key.startsWith('90_system/receipts/') &&
        !key.startsWith('10_projects/context-hub/NOW') &&
        !key.startsWith('90_system/now-'))
      key: value,
};
