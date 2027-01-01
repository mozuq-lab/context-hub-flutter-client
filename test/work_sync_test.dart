import 'dart:io';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/work_sync.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'work_fixture.dart';

void main() {
  const create = {
    'action': 'create',
    'kind': 'question',
    'text': 'どこにする？',
    'project_id': null,
  };
  final id = 'REQ-${'0' * 32}', item = 'WI-${'0' * 25}1';
  final result = {'item_id': item, 'revision': 2, 'deduped': false};
  final row = {
    'request_id': id,
    'action': 'create',
    'item_id': item,
    'revision': 2,
  };
  Map<String, dynamic> view(int revision, {bool history = true}) => {
    'items': [
      {'item_id': item, 'revision': revision},
    ],
    'history': [if (history) row],
  };
  test('履歴が先着しても受領と版が揃うまで反映とせず、重複受領は履歴を要求しない', () {
    expect(workReflected(id, create, result, view(1)), isFalse);
    expect(workReflected(id, create, result, view(2, history: false)), isFalse);
    expect(workReflected(id, create, result, view(3)), isTrue);
    expect(
      workReflected(id, create, {
        ...result,
        'deduped': true,
      }, view(2, history: false)),
      isTrue,
    );
    expect(workReflected(id, create, {'deduped': true}, view(2)), isFalse);
  });
  Future<HubController> open(SeedAccess access) async {
    final c = HubController(access, sampleLoader: () async => {});
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('trial', '見本'));
    await c.refreshWork();
    return c;
  }

  test('端末保存→Mini受領→表示。再起動、逆順、再送、未対応時にも通常メモを書かない', () async {
    final a = SeedAccess(workFixture()), c = await open(a);
    final gen = c.work.view.generation!;
    await c.sendWork(create, gen);
    final raw = a.requests.values.single,
        packet = parseMarkdown(raw),
        req = a.requests.keys.single;
    expect(packet.meta, containsPair('operation', 'work-change'));
    expect(packet.meta, containsPair('version', 1));
    expect(packet.meta, containsPair('confirmed', true));
    expect(jsonDecode(packet.body), create);
    expect(c.work.pending.single.status, WorkStatus.saved);
    await expectLater(c.sendWork(create, gen), throwsStateError);
    final receipt = {
      'schema_version': 1,
      'path': 'Input/$req.md',
      'request_id': req,
      'operation': 'work-change',
      'status': 'accepted',
      'received_at': '2026-10-05T00:00:00Z',
      'request_hash': digest(raw),
      'result': {'work': result},
    };
    a.files['90_system/intake/$req.json'] = jsonEncode({
      ...receipt,
      'result': {
        'work': {'item_id': item, 'deduped': false},
      },
    });
    await c.refreshWork();
    expect(c.work.pending.single.status, WorkStatus.saved);
    a.files['90_system/intake/$req.json'] = jsonEncode(receipt);
    await c.refreshWork();
    expect(c.work.pending.single.status, WorkStatus.accepted);
    a.files.remove('90_system/intake/$req.json');
    a.files.remove('90_system/work/current.json');
    final again = await open(a);
    expect(again.work.view.generation, gen);
    expect(again.work.view.updating, isTrue);
    expect(again.work.pending.single.status, WorkStatus.accepted);
    a.files = workFixture(
      edit: (s) {
        final v = s['view'];
        v['head'] = digest(req);
        v['history'].insert(0, {
          ...row,
          'sequence': 7,
          'recorded_at': v['generated_at'],
          'request_id': req,
        });
      },
    );
    await again.refreshWork();
    expect(again.work.pending, isEmpty);
    a.files.remove('90_system/intake-features.json');
    await expectLater(
      again.sendWork(create, again.work.view.generation!),
      throwsStateError,
    );
    expect(a.requests, hasLength(1));
  });
  test('依頼ハッシュが違う拒否は使わず、競合では本人の入力を残す', () async {
    final a = SeedAccess(workFixture()), c = await open(a);
    await c.sendWork(create, c.work.view.generation!);
    final req = a.requests.keys.single;
    void refuse(String hash) =>
        a.files['90_system/work/refusals/$req.json'] = jsonEncode({
          'schema_version': 1,
          'request_id': req,
          'path': 'Input/$req.md',
          'request_hash': hash,
          'reason': {'code': 'work-change', 'cause': 'conflict'},
          'code': '版が違います',
          'updated_at': '2026-10-05T00:00:00Z',
        });
    refuse(digest('別の依頼'));
    await c.refreshWork();
    expect(c.work.pending.single.status, WorkStatus.saved);
    refuse(digest(a.requests.values.single));
    await c.refreshWork();
    expect(c.work.pending.single.status, WorkStatus.refused);
    expect(c.work.pending.single.command, create);
    // 本人の文は比較画面だけに残す。従来の反映待ち・取り消しの対象にはしない。
    expect(c.repository!.intake.where((s) => s.id == req), isEmpty);
    expect(c.repository!.problemPaths, isNot(contains('Input/$req.md')));
    await c.clearRefusedWork(req);
    expect(c.work.pending, isEmpty);
    expect(a.requests, hasLength(1));
    a.broken = true;
    await expectLater(
      c.sendWork(create, c.work.view.generation!),
      throwsStateError,
    );
    expect(a.requests, hasLength(1));
  });

  test('定例の次の回に今日の選択を引き継がない', () async {
    Map<String, String> occurrence(int offset) => workFixture(
      edit: (s) {
        final v = s['view'], task = v['items'][0];
        task['repeat'] = {'unit': 'week', 'every': 1};
        task['due'] = addScheduleDays(v['day'], offset);
        v['picks'][0]['due'] = task['due'];
      },
    );
    final a = SeedAccess(occurrence(0)), c = await open(a);
    await c.setLocalWorkToday(item, true);
    expect(c.work.local, [item]);
    a.files = occurrence(7);
    await c.refreshWork();
    expect(c.work.local, isEmpty);
    expect(a.requests, isEmpty);
  });

  test('本体で同じ受付を2回処理し、端末だけの今日の選択を一度だけ反映する', () async {
    final dir = await Directory.systemTemp.createTemp('work-client-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/requests.json');
    Future<Map<String, String>> ingest(Map<String, String> requests) async {
      await file.writeAsString(jsonEncode(requests));
      final r = await Process.run('node', [
        'scripts/check_work.mjs',
        file.path,
      ]);
      expect(r.exitCode, 0, reason: r.stderr as String);
      return Map<String, String>.from(jsonDecode(r.stdout as String));
    }

    final a = SeedAccess(await ingest({})), c = await open(a);
    expect(c.work.view.updating, isFalse);
    await c.sendWork(create, c.work.view.generation!, localToday: true);
    expect(c.work.local, isEmpty);
    expect(jsonDecode(parseMarkdown(a.requests.values.single).body), create);
    final received = await ingest(a.requests);
    final path = '90_system/intake/${a.requests.keys.single}.json';
    a.files[path] = received[path]!;
    await c.refreshWork();
    await c.refreshWork();
    expect(c.work.local, isEmpty);
    a.files = received;
    await c.refreshWork();
    expect(c.work.view.updating, isFalse);
    expect(c.work.pending, isEmpty);
    final v = c.work.view.screen!['view'];
    expect(v['history'], hasLength(1));
    expect(v['picks'], isEmpty);
    expect(c.work.local.single, v['items'].single['item_id']);
    await c.setLocalWorkToday(c.work.local.single, false);
    await c.refreshWork();
    expect(c.work.local, isEmpty);
    expect(a.requests, hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
