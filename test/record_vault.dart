import 'dart:convert';

import 'package:context_hub_client/core/models.dart' show digest;
import 'package:context_hub_client/core/parser.dart' show encodePacket;

import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'research_test.dart' show researchRecord;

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

/// 本体が書いたときのままの生成物（整合性の印つき）。
String _generated(Map<String, Object?> meta, String body) {
  final lines = [
        for (final MapEntry(:key, :value) in meta.entries)
          '$key: ${jsonEncode(value)}\n',
      ].join(),
      hash = digest('---\n$lines---\n$body');
  return '---\n${lines}generated_hash: sha256:$hash\n---\n$body';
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
      out['20_ideas/${ulidId('IDEA', m.n)}.md'] = _generated({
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

/// [files]に、メモ[root]を編集した後の文[edit]を、AIが読み終えた記録を足す（[at]は読み終えた日時）。拾ったものはない。
/// [idea]があれば、編集した後の文からも、アイデアを作り直す。
Map<String, String> withReadEdit(
  Map<String, String> files,
  Memo root,
  Memo edit, {
  required String at,
  String? idea,
}) {
  final evidence = [root, edit];
  return {
    ...files,
    '90_system/receipts/${edit.id}.json': jsonEncode({
      'schema_version': 1,
      'input_id': edit.id,
      'input_hash': digest(files[edit.path]!),
      'status': 'organized',
      'attempts': 1,
      'organized_at': at,
      'root_input_id': root.id,
      'evidence_ids': [for (final m in evidence) m.id],
      'evidence_hash': digest(
        evidence.map((m) => '${m.id}:${digest(files[m.path]!)}').join('\n'),
      ),
      'llm': {'provider': 'mock', 'model': 'mock', 'prompt_version': 1},
      'result': {
        'category': idea == null ? 'unclassified' : 'idea',
        'summary': idea ?? edit.text,
        'project_candidates': <Object?>[],
        'next_action_suggestions': <Object?>[],
        'extracted': {
          for (final s in ['current', 'next', 'open']) s: <Object?>[],
        },
        'knowledge_candidate': null,
        'new_project_hint': null,
      },
      'writes': <Object?>[],
      'error': null,
    }),
    if (idea != null)
      '20_ideas/${ulidId('IDEA', root.n)}.md': _generated({
        'schema_version': 1,
        'generated_by': {'model': 'mock', 'prompt_version': 1},
        'generated_at': at,
        'input_ids': [for (final m in evidence) m.id],
        'source': 'flutter',
        'occurred_at': root.at,
        'origin': 'user-note',
        'verified': false,
        'id': ulidId('IDEA', root.n),
        'category': 'idea',
        'project_candidates': <Object?>[],
      }, '# アイデア（AI生成・未検証）\n\n$idea\n'),
  };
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

/// 長い文。折り返しと、切れ目のない長い語（URL）を確かめる。
String longWords(String text) =>
    '$text。${'行が何度も折り返す長さの文です。' * 6}https://example.com/${'abcdefghij' * 9}';

/// [files]に、記録の種類と状態をひととおり1件ずつ足す。どれも長い文にして、[project]に付ける。片付けたこと・決めたこと、繰り返しの回、
/// AIの答えと調べた結果（届いたもの・見つからなかったもの・作れなかったもの）も足す。
Map<String, String> withEveryRecord(
  Map<String, String> files, {
  required String project,
}) {
  const day = '2026-12-18';
  String at(int hour) => '${day}T${'$hour'.padLeft(2, '0')}:00:00Z';
  MapEntry<String, String> json(String path, Map<String, Object?> value) =>
      MapEntry('90_system/$path.json', jsonEncode(value));
  MapEntry<String, String> mark(
    String dir,
    String id,
    String key,
    String at,
    Map<String, Object?> fields, {
    String section = 'next',
  }) => itemRecord(dir, id, key, at, {
    'project_id': project,
    'text': longWords('片付けたことの文'),
    ...fields,
  }, section: section);
  final found = ulidId('IN', 901), file = '05_files/2026-12/${'a' * 24}';
  MapEntry<String, String> ask(int n, Map<String, Object?> fields) =>
      json('answers/${ulidId('ASK', n)}', {
        'schema_version': 1,
        'id': ulidId('ASK', n),
        'status': 'answered',
        'question': longWords('問い$n'),
        'project': project,
        'source': 'cli',
        'asked_at': at(n),
        'attempts': 1,
        'last_attempt_at': at(n),
        'answered_at': at(n),
        'sentences': <Object?>[],
        'candidates': [
          {
            'input_id': found,
            'root_id': found,
            'occurred_at': at(1),
            'kind': 'memo',
          },
        ],
        'dropped': 0,
        'model': 'mock',
        'error': null,
        ...fields,
      });
  Map<String, Object?> research(int n, Map<String, Object?> fields) =>
      researchRecord({
        'id': ulidId('RSR', n),
        'question': longWords('調べたいこと$n'),
        'project': project,
        'asked_at': at(n),
        'last_attempt_at': at(n),
        'finished_at': at(n),
        ...fields,
      });
  return {
    ...withMemoList(files, [
      Memo(901, longWords('ふつうのメモ'), at: at(1), project: project),
      Memo(
        902,
        '## 現在地\n- [確認済み] ${longWords('ここまで動いた')}',
        at: at(2),
        work: true,
        project: project,
        meta: const {'tool': 'claude-code'},
      ),
      Memo(903, longWords('足したやること'), at: at(3), action: true),
      Memo(904, longWords('足した問い'), at: at(3), question: true),
      Memo(905, longWords('アイデアのあるメモ'), at: at(4), idea: longWords('アイデアの要約')),
      Memo(906, longWords('資料にしたメモ'), at: at(5), reference: true),
      Memo(907, longWords('直す前のメモ'), at: at(6), project: project),
      Memo(908, longWords('直した後のメモ'), at: at(7), edits: 907),
      Memo(909, longWords('AIが読めなかったメモ'), at: at(8), failed: true),
      Memo(
        910,
        longWords('画像を添えたメモ'),
        at: at(9),
        meta: {
          'attachment': {
            'path': '$file/写真.png',
            'name': '写真.png',
            'bytes': 1024,
          },
        },
      ),
      Memo(
        911,
        longWords('書類を添えたメモ'),
        at: at(10),
        happened: '2026-12-17',
        meta: {
          'attachment': {
            'path': '$file/${'長い名前の見積書' * 4}.pdf',
            'name': '${'長い名前の見積書' * 4}.pdf',
            'bytes': 2048,
          },
        },
      ),
    ]),
    ...Map.fromEntries([
      mark('item-resolutions', ulidId('RES', 901), 'c' * 64, at(11), {
        'action': 'resolve',
      }),
      mark('item-resolutions', ulidId('RES', 902), 'd' * 64, at(12), {
        'action': 'resolve',
        'text': longWords('決めたことの問い'),
        'decided': {'text': '長い結論を書いたとき' * 5, 'reason': longWords('理由')},
      }, section: 'open'),
      // 繰り返しの回は、次の期日の記録が続けて届いたことから分かる。
      for (final (i, due) in ['2026-12-18', '2026-12-25'].indexed)
        mark('item-schedules', ulidId('SCH', 901 + i), 'e' * 64, at(1 + i), {
          'due': due,
          'review_after': null,
          'repeat': {'unit': 'week', 'every': 1},
        }),
      ask(1, {
        'sentences': [
          {
            'text': longWords('答えの文'),
            'evidence': [
              {'input_id': found, 'quote': longWords('引用')},
              {'input_id': ulidId('IN', 999), 'quote': '届いていないメモ'},
            ],
          },
        ],
        'dropped': 1,
      }),
      ask(2, {'status': 'not-found'}),
      ask(3, {'status': 'failed', 'error': 'project-missing'}),
      json(
        'research/${ulidId('RSR', 4)}',
        research(4, {
          'title': '調べた結果の長い題' * 6,
          'report': '## 要点\n- ${longWords('下書きの文')} [W1]\n\n- 記録から [S1]',
          'web_sources': [
            {
              'ref': 'W1',
              'url': 'https://example.com/${'page/' * 20}',
              'title': 'ページの長い題' * 12,
            },
          ],
          'record_sources': [
            {
              'ref': 'S1',
              'input_id': found,
              'root_id': found,
              'occurred_at': at(1),
              'kind': 'memo',
              'cited': true,
            },
          ],
          'records_error': 'timeout',
          'tool_calls': 0,
        }),
      ),
    ]),
  };
}
