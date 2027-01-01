import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/work_history.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';

void main() {
  test('T13・14・17 本体の引き継ぎを確認してから端末で完了し、受領と復旧を実際の一式で照合', () async {
    final process = await Process.start('node', ['scripts/check_cutover.mjs']);
    final errors = process.stderr.transform(utf8.decoder).join();
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    addTearDown(() async {
      await process.stdin.close();
      await lines.cancel();
      await process.exitCode;
    });
    Future<Map<String, String>> read() async {
      if (!await lines.moveNext()) fail(await errors);
      return Map<String, String>.from(jsonDecode(lines.current));
    }

    final a = SeedAccess(await read());
    final c = HubController(a, sampleLoader: () async => {});
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('trial', '展示会'));
    expect(c.canEnableWork, isTrue);
    expect(c.workActive, isFalse);
    await c.enableWork();
    final before = c.work.view.screen!;
    expect(before['summary']['counts'], {
      'tasks': 1,
      'questions': 1,
      'decisions': 1,
    });
    final index = WorkHistoryIndex(before);
    expect(index.active('gallery').single['conclusion'], '白い台紙');
    expect(
      index.events('gallery', null).where((e) => e.decision != null),
      hasLength(1),
    );
    final task = index.items.values.singleWhere((r) => r['kind'] == 'task');
    final proposal = before['view']['candidates'].single;
    expect(proposal['kind'], 'question');
    expect(before['view']['past_candidate_ids'], [proposal['candidate_id']]);
    expect(before['summary']['today'], [
      {
        'item_id': task['item_id'],
        'reasons': ['selected', 'due'],
      },
    ]);
    final cmd = {
      'action': 'complete',
      'item_id': task['item_id'],
      'expected_revision': task['revision'],
    };
    await c.sendWork(cmd, index.generation);
    await expectLater(c.sendWork(cmd, index.generation), throwsStateError);
    expect(a.requests, hasLength(1));
    process.stdin.writeln(jsonEncode(a.requests));
    await process.stdin.close();
    final fresh = await read();
    // 受領だけが先に着く。表示が揃っていない間も同じ受付を残す。
    final path = '90_system/intake/${a.requests.keys.single}.json';
    a.files[path] = fresh[path]!;
    await c.refreshWork();
    expect(c.work.pending, hasLength(1));
    a.files = fresh;
    await c.refreshWork();
    expect(c.work.pending, isEmpty);
    expect(c.work.view.screen!['summary']['counts'], {
      'tasks': 0,
      'questions': 1,
      'decisions': 1,
    });
    expect(c.work.view.screen!['view']['history'], hasLength(1));
    expect(c.work.view.screen!['summary']['today'], isEmpty);
    expect(c.work.view.screen!['view']['past_candidate_ids'], [
      proposal['candidate_id'],
    ]);
    a.files = await read();
    await c.refreshWork();
    expect(c.workActive, isFalse);
    await expectLater(c.sendWork(cmd, index.generation), throwsStateError);
    a.files = await read();
    await c.refreshWork();
    expect(c.canEnableWork, isTrue);
    await c.enableWork();
    expect(c.work.view.screen!['view']['history'], hasLength(1));
    expect(c.work.view.screen!['summary']['counts']['tasks'], 0);
    expect(await process.exitCode, 0, reason: await errors);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
