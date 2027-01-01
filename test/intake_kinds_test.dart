import 'dart:convert';

import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId;

const _project = 'context-hub';
final _item = {'project_id': _project, 'item_key': 'a' * 64};

/// 本人の文が入る依頼の例。依頼の項目・本文と、その中の本人の文（並べた順）。
final _written =
    <String, (Map<String, Object?> meta, String body, List<String> words)>{
      'capture': (
        {'project': null, 'kind': 'memo', 'tool': null, 'ref': null},
        '一行目\n二行目',
        ['一行目\n二行目'],
      ),
      'correct': ({'target_id': inputId}, '直した文', ['直した文']),
      'reference-mark': (
        {'input_id': inputId, 'action': 'add', 'title': '資料の名前'},
        '',
        ['資料の名前'],
      ),
      'record-revisit': (
        {'input_id': inputId, 'on': '2027-01-10', 'note': '読み返す理由'},
        '',
        ['読み返す理由'],
      ),
      // 抜き書きの文は、もとの記録に残っている。
      'record-excerpt': (
        {'action': 'add', 'input_id': inputId, 'note': '選んだ理由'},
        'もとの記録にある文',
        ['選んだ理由'],
      ),
      'ask': ({}, '聞きたいこと', ['聞きたいこと']),
      'research': ({}, '調べたいこと', ['調べたいこと']),
      'person-definition': (
        {
          'person_id': 'sato',
          'action': 'add',
          'name': '佐藤さん',
          'aliases': ['サトウ', '佐藤くん'],
        },
        '',
        ['佐藤さん', 'サトウ', '佐藤くん'],
      ),
      'project-status': (
        {
          'project_id': _project,
          'project_hash': 'a' * 64,
          'status': 'paused',
        },
        '休む理由\n次にやること',
        ['休む理由\n次にやること'],
      ),
      'project-definition': (
        {
          'project_id': _project,
          'project_hash': 'a' * 64,
          'title': '名前',
          'aliases': ['呼び名'],
          'keywords': ['語'],
          'outcome': 'こうなったら終わり',
          'not_doing': ['やらないこと'],
        },
        '',
        ['名前', '呼び名', '語', 'こうなったら終わり', 'やらないこと'],
      ),
      'project-create': (
        {
          'project_id': 'project-${'0' * 26}',
          'title': '新しい名前',
          'aliases': <String>[],
          'keywords': ['新しい語'],
          'action_text': '最初の一手',
        },
        '',
        ['新しい名前', '新しい語', '最初の一手'],
      ),
      'project-current': (
        {'project_id': _project, 'base': null},
        '現在地の一行目\n現在地の二行目',
        ['現在地の一行目\n現在地の二行目'],
      ),
      'project-milestones': (
        {
          'project_id': _project,
          'base': null,
          'milestones': [
            {'title': '試し刷り', 'target': '2027-01-10'},
            {'title': '配る', 'passed_on': '2026-12-01', 'note': '50部配った'},
          ],
        },
        '',
        ['試し刷り', '配る', '50部配った'],
      ),
      'project-metrics': (
        {
          'project_id': _project,
          'base': null,
          'metrics': [
            {'name': '部数', 'unit': '部', 'direction': 'up'},
          ],
        },
        '',
        ['部数', '部'],
      ),
      'metric-value': (
        {
          'project_id': _project,
          'metric': ulidId('MT', 1),
          'on': '2026-12-01',
          'value': 50,
          'note': '増えたわけ',
        },
        '',
        ['増えたわけ'],
      ),
      'project-concerns': (
        {
          'project_id': _project,
          'base': null,
          'concerns': [
            {
              'text': '雨が降る',
              'sign': '前の日の予報',
              'prep': '屋根を借りる',
              'weight': 'high',
              'review_on': null,
            },
          ],
        },
        '',
        ['雨が降る', '前の日の予報', '屋根を借りる'],
      ),
      'goals': (
        {
          'base': null,
          'goals': [
            {
              'title': '春までの目標',
              'done_when': '配り終えたら',
              'start': '2026-12-01',
              'end': '2027-03-31',
              'project_ids': <String>[],
            },
          ],
          'closed': [
            {'id': ulidId('GL', 1), 'outcome': 'achieved', 'note': '閉じるひとこと'},
          ],
        },
        '',
        ['春までの目標', '配り終えたら', '閉じるひとこと'],
      ),
      'item-resolution': (
        {..._item, 'action': 'exclude', 'reason': 'outdated', 'note': '外した理由'},
        '',
        ['外した理由'],
      ),
      'item-references': (
        {
          ..._item,
          'references': [
            {
              'kind': 'url',
              'title': '見積もりの紙',
              'url': 'https://example.com/a',
            },
          ],
        },
        '',
        ['見積もりの紙', 'https://example.com/a'],
      ),
      'item-wait': (
        {
          ..._item,
          'waiting': {'who': '印刷所', 'since': '2026-12-01'},
        },
        '',
        ['印刷所'],
      ),
      // 前からあった手順は、前の記録に残っている。
      'item-steps': (
        {
          ..._item,
          'steps': {
            'items': ['紙を選ぶ', '刷る'],
            'done': 0,
          },
          'expected': {
            'items': ['紙を選ぶ', '印刷所を探す'],
            'done': 0,
          },
        },
        '',
        ['刷る'],
      ),
      'item-progress': (
        {
          ..._item,
          'progress': {'since': '2026-12-01', 'note': '半分まで書いた'},
          'expected': {'since': '2026-12-01', 'note': '始めた'},
        },
        '',
        ['半分まで書いた'],
      ),
      'item-promise': (
        {
          ..._item,
          'promise': {'since': '2026-12-01', 'who': '高橋さん'},
        },
        '',
        ['高橋さん'],
      ),
      'item-delegation': (
        {
          ..._item,
          'delegation': {'since': '2026-12-01', 'to': 'Codex', 'note': '題も考えて'},
        },
        '',
        ['Codex', '題も考えて'],
      ),
      'item-answer': (
        {..._item, 'question_id': ulidId('QST', 1), 'action': 'answer'},
        '藍色で',
        ['藍色で'],
      ),
      'item-options': (
        {
          ..._item,
          'options': [
            {'label': '100部', 'pros': '安い'},
            {'label': '200部', 'cons': '余る'},
          ],
        },
        '',
        ['100部', '安い', '200部', '余る'],
      ),
      'item-decision-check': (
        {
          ..._item,
          'resolution_id': ulidId('RES', 1),
          'outcome': 'good',
          'note': 'よかったところ',
        },
        '',
        ['よかったところ'],
      ),
      'day-close': (
        {'action': 'close', 'on': '2026-12-01'},
        '明日はここから\nもう一行',
        ['明日はここから\nもう一行'],
      ),
      'period-note': ({'period': '2026-11'}, '十一月のひとこと', ['十一月のひとこと']),
    };

/// 日付・印・選ぶだけで、本人の文が入らない依頼。
const _chosen = {
  'project-approve',
  'project-reject',
  'knowledge-approve',
  'knowledge-reject',
  'knowledge-retire',
  'policy-keep',
  'item-hint-dismiss',
  'item-wait-reply',
  'item-occurrence',
  'item-schedule',
  'item-effort',
  'item-contexts',
  'item-someday',
  'item-blocks',
  'item-agenda',
  'item-question',
  'item-round-keep',
  'item-milestone',
  'item-unfold',
  'item-decision-mark',
  'candidate-decline',
  'answer-undo',
  'memo-split',
  'organize-retry',
  'organize-skip',
  'research-cancel',
  'git-draft-dismiss',
  'conflict-resolve',
  'client-preferences',
  'project-merge',
  'project-unmerge',
  'project-area',
  'keyword-hint-dismiss',
  'someday-review',
  'weekly-review',
  'idea-link',
  'insight-reaction',
};

void main() {
  // 受付の読み取りは、依頼の種類ごとの定義の登録表で操作名を振り分ける。本体が受け付ける依頼
  // （固定参照の本体が書いた対応表の`operations`）を、同じ並びですべて読めることを確かめる。
  test('受付の登録表は、本体の対応表の操作名を同じ並びですべて持つ', () {
    final features =
        jsonDecode(fixtureFiles()['90_system/intake-features.json']!) as Map;
    expect(intakeOperationNames, features['operations']);
    expect(intakeOperationNames.toSet(), hasLength(intakeOperationNames.length));
  });

  test('本人の文が入る依頼は、断られても全部を読め、取り消す前に確かめる', () {
    // 比較画面の本人の文は専用の受付で照合する（work_sync_test.dart）。
    expect({
      ..._written.keys,
      ..._chosen,
      'work-change',
    }, intakeOperationNames.toSet());
    expect(_chosen, isNot(contains('work-change')));
    expect(_chosen.intersection(_written.keys.toSet()), isEmpty);
    // 依頼の種類 → 本人の文が違っていたもの。
    final wrong = <String, Object?>{};
    for (final MapEntry(key: name, value: (meta, body, words))
        in _written.entries) {
      final id = 'REQ-${'1' * 32}',
          repo = HubRepository(
            fixture({
              ...fixtureFiles(),
              'Input/$id.md': encodePacket({
                'schema_version': 1,
                'request_id': id,
                'source': 'context-hub-client/x',
                'occurred_at': '2026-12-01T00:00:00Z',
                'operation': name,
                'confirmed': true,
                ...meta,
              }, body),
            }),
          ),
          status = repo.intake.where((s) => s.id == id).firstOrNull;
      if (status == null) {
        wrong[name] = repo.warnings;
      } else if (repo.sentWords(status) != words.join('\n') ||
          !status.written) {
        wrong[name] = (repo.sentWords(status), status.written);
      }
    }
    expect(wrong, isEmpty);
  });

  // ほかの端末やコマンドから届いた依頼も「反映待ち」で読める。
  test('読まなくてよい印と、調べものの取り消しの依頼を、題と受け取りまで読む', () {
    const accepted = 'REQ-11111111111111111111111111111111',
        cancelled = 'REQ-22222222222222222222222222222222';
    String raw(String id, Map<String, Object?> meta) => encodePacket({
      'schema_version': 1,
      'request_id': id,
      'source': 'cli',
      'occurred_at': '2026-12-01T00:00:00Z',
      'confirmed': true,
      ...meta,
    }, '');
    final repo = HubRepository(
      fixture({
        ...fixtureFiles(),
        for (final (id, meta, result) in [
          (
            accepted,
            {
              'operation': 'organize-skip',
              'action': 'skip',
              'input_id': inputId,
            },
            {
              'action': 'skip',
              'inputId': inputId,
              'skipId': ulidId('OSK', 1),
              'deduped': false,
            },
          ),
          (
            cancelled,
            {'operation': 'research-cancel', 'research_id': ulidId('RSR', 1)},
            {
              'researchId': ulidId('RSR', 1),
              'cancelled': true,
              'deduped': false,
            },
          ),
        ]) ...{
          'Input/$id.md': raw(id, meta),
          '90_system/intake/$id.json': jsonEncode({
            'schema_version': 1,
            'request_id': id,
            'path': 'Input/$id.md',
            'operation': meta['operation'],
            'request_hash': digest(raw(id, meta)),
            'status': 'accepted',
            'received_at': '2026-12-01T00:01:00Z',
            'result': result,
          }),
        },
      }),
    );
    final read = {for (final s in repo.intake) s.id: (s.state, s.title)};
    expect(repo.warnings, isEmpty);
    expect(read[accepted]!.$1, 'accepted');
    expect(read[accepted]!.$2, startsWith('自動読み取りから外す: '));
    expect(read[cancelled], ('accepted', '「調べてまとめる」の取り消し'));
  });
}
