import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'work_fixture.dart';

void main() {
  test('T12 5件の共有選択。先に届いた画面だけでは並びを変更せず、同じ一式で2台がそろう', () async {
    final features =
        jsonDecode(
              File('assets/sample.json').readAsStringSync(),
            )[intakeFeaturesPath]
            as String;
    final order = [
      for (final n in [6, 5, 8, 4, 7]) 'WI-${n.toString().padLeft(26, '0')}',
    ];
    Map<String, String> files({String? req}) {
      final ids = req == null ? order : [order.last, ...order.take(4)];
      return workFixture(
        edit: (s) {
          final v = s['view'], summary = s['summary'];
          for (final id in order) {
            v['items'].add(
              {
                ...v['items'][0],
                'item_id': id,
                'revision': id == order.last && req != null ? 2 : 1,
              }..remove('due'),
            );
            summary['item_ids'].add(id);
          }
          summary['counts']['tasks'] = 6;
          v['picks'] = [
            for (final id in ids)
              {'item_id': id, 'day': s['day'], 'keep': false},
          ];
          summary['today'] = [
            for (final id in ids)
              {
                'item_id': id,
                'reasons': ['selected'],
              },
            {
              'item_id': v['items'][0]['item_id'],
              'reasons': ['due'],
            },
          ];
          if (req != null) {
            v['head'] = digest(req);
            v['history'].insert(0, {
              'request_id': req,
              'sequence': 7,
              'action': 'select',
              'recorded_at': s['generated_at'],
              'item_id': order.last,
              'revision': 2,
            });
          }
        },
      )..[intakeFeaturesPath] = features;
    }

    Future<HubController> open(SeedAccess access) async {
      const location = VaultLocation('trial', '見本');
      access.states['settings.json'] = jsonEncode({
        ...location.toJson(),
        'preferenceSync': {
          'vaults': {
            'trial': {'times': {}, 'dirty': []},
          },
        },
      });
      final hub = HubController(access, sampleLoader: () async => {});
      addTearDown(hub.dispose);
      await hub.restore();
      await hub.refreshWork();
      expect(hub.shareWorkToday, isTrue);
      return hub;
    }

    List<String> picks(HubController c) => [
      for (final p in c.work.view.screen!['view']['picks']) p['item_id'],
    ];
    final old = files(),
        a = SeedAccess({...old}),
        b = SeedAccess({...old}),
        phone = await open(a),
        mac = await open(b);
    expect(picks(phone), order);
    await phone.moveWorkToday(order.last, null);
    final sent = a.requests.entries
        .where((r) => parseMarkdown(r.value).meta['operation'] == 'work-change')
        .single;
    final cmd = jsonDecode(parseMarkdown(sent.value).body);
    expect(cmd, containsPair('after', null));
    expect(cmd, containsPair('expected_revision', 1));
    final next = files(req: sent.key);
    b.files['90_system/work/current.json'] =
        next['90_system/work/current.json']!;
    await mac.refreshWork();
    expect(mac.work.view.updating, isTrue);
    expect(picks(mac), order);
    a.files = {...next};
    b.files = {...next};
    await mac.refreshWork();
    await phone.refreshWork();
    expect(picks(mac), [order.last, ...order.take(4)]);
    expect(picks(phone), picks(mac));
    a.files = old;
    await phone.refreshWork();
    expect(phone.work.view.updating, isTrue);
    expect(picks(phone), picks(mac));
  });
}
