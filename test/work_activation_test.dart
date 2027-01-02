import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'next_vault.dart';
import 'work_fixture.dart';

const _path = '90_system/work/activation.json';
const _vault = VaultLocation('trial', '展示会の見本');
const _create = {
  'action': 'create',
  'kind': 'question',
  'text': 'どこにする？',
  'project_id': null,
};

String generation(SeedAccess a) =>
    jsonDecode(a.files['90_system/work/current.json']!)['generation'];

void declare(SeedAccess a, [String mode = 'active', int epoch = 2]) {
  a.files[_path] = jsonEncode({
    'schema_version': 1,
    'protocol': 1,
    'mode': mode,
    'epoch': epoch,
    'plan': digest('展示会'),
    'generation': mode == 'legacy' ? null : generation(a),
  });
}

Future<HubController> open(SeedAccess a) async {
  final c = HubController(a, sampleLoader: () async => {});
  addTearDown(c.dispose);
  await c.activate(_vault);
  return c;
}

void main() {
  test('本体の切り替え後も、端末・Vaultごとに本人の確認が要る。未反映の入力は再起動後も保持', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    final gen = generation(a);
    expect(c.workSwitching, isTrue);
    expect(c.workActive, isFalse);
    expect(c.canEnableWork, isTrue);
    expect(c.work.view.can('create'), isFalse);
    await expectLater(c.sendWork(_create, gen), throwsStateError);
    await c.enableWork();
    expect(c.workActive, isTrue);
    expect(c.work.view.can('create'), isTrue);
    await c.sendWork(_create, gen);
    expect(jsonDecode(a.sent.single.body), {..._create, 'activation_epoch': 2});
    final again = await open(a);
    expect(again.workActive, isTrue);
    expect(again.work.pending.single.command['text'], _create['text']);
    await expectLater(again.sendWork(_create, gen), throwsStateError);
    expect(a.sent, hasLength(1));
    await again.activate(const VaultLocation('other', '別の見本'));
    expect(again.canEnableWork, isTrue);
    expect(again.work.pending, isEmpty);
    final other = await open(SeedAccess(a.files));
    expect(other.canEnableWork, isTrue);
  });

  test('宣言の遅延・欠落・破損や一式不一致では両方の操作を止め、通常メモは残せる', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    final gen = generation(a);
    await c.enableWork();
    final original = a.files[_path]!;
    for (final raw in [
      null,
      '{}',
      original.replaceFirst('"protocol":1', '"protocol":2'),
      original.replaceFirst('"epoch":2', '"epoch":1'),
      original.replaceFirst(gen, digest('別の世代')),
      original.replaceFirst(digest('展示会'), digest('異なる計画')),
    ]) {
      if (raw == null) {
        a.files.remove(_path);
      } else {
        a.files[_path] = raw;
      }
      await c.reload();
      expect(c.workSwitching, isTrue);
      expect(c.workActive || c.canEnableWork, isFalse);
      expect(c.work.view.can('create'), isFalse);
      await expectLater(c.sendWork(_create, gen), throwsStateError);
      await expectLater(c.addToday('id', '旧形式の項目'), throwsStateError);
    }
    a.files[_path] = original;
    a.files.remove(intakeFeaturesPath);
    await c.reload();
    expect(c.workActive || c.canEnableWork, isFalse);
    expect(a.requests, isEmpty);
    await c.save(
      const CaptureDraft(
        operationId: '00000000-0000-0000-0000-000000000099',
        text: '場所を下見した。',
      ),
    );
    expect(a.sent.single.body.trim(), '場所を下見した。');
  });

  test('比較画面を開いた後の切り替え・通常利用後の停止を保存直前に検出。逆転と再開は再確認', () async {
    final a = SeedAccess(workFixture());
    final c = await open(a);
    await c.refreshWork();
    final gen = generation(a);
    declare(a, 'staging', 1);
    await expectLater(c.sendWork(_create, gen), throwsStateError);
    expect(c.workSwitching, isTrue);
    await expectLater(c.enableWork(), throwsStateError);
    declare(a);
    await c.reload();
    await c.enableWork();
    declare(a, 'paused', 3);
    await expectLater(c.sendWork(_create, gen), throwsStateError);
    expect(c.workActive || c.canEnableWork, isFalse);
    declare(a);
    final again = await open(a);
    expect(again.workActive || again.canEnableWork, isFalse);
    declare(a, 'active', 4);
    await again.refreshQuietly();
    expect(again.canEnableWork, isTrue);
    declare(a, 'active', 5);
    await expectLater(again.enableWork(), throwsStateError);
    expect(a.requests, isEmpty);
  });

  test('表示だけ切り戻した世代を一式確認して開き、受付は片付けず、同期不良時も書き込まない', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await c.sendWork(_create, generation(a));
    final gen = generation(a);
    a.files = workFixture(
      edit: (screen) {
        screen['view']['items'][0]['text'] = '切り戻した行動';
      },
    );
    declare(a, 'paused', 3);
    a.files['90_system/work/head.json'] = jsonEncode({
      'sequence': 99,
      'head': digest('新しい末尾'),
    });
    await c.refreshQuietly();
    expect(c.work.view.generation, isNot(gen));
    expect(c.work.view.generation, generation(a));
    expect(c.work.view.can('create'), isFalse);
    expect(c.work.pending.single.command['text'], _create['text']);
    a.files.remove('90_system/work/views/a/HOME.md');
    final other = await open(SeedAccess(a.files));
    expect(other.work.view.screen, isNull);
    a.broken = true;
    await c.reload();
    expect(c.workSwitching, isTrue);
    expect(c.work.pending.single.command['text'], _create['text']);
    expect(a.sent, hasLength(1));
  });

  test('旧画面への復帰は新しい明示宣言だけ。遅れて届いたactiveには戻さない', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    declare(a, 'legacy', 3);
    await c.reload();
    expect(c.workSwitching, isFalse);
    expect(c.workActive, isFalse);
    declare(a);
    await c.reload();
    expect(c.workSwitching, isTrue);
    expect(c.workActive || c.canEnableWork, isFalse);
    await expectLater(c.sendWork(_create, generation(a)), throwsStateError);
  });

  test('旧画面から送信する直前に切り替わっても、完了・行動追加・今日の選択を二重に保存しない', () async {
    const seeds = [Seed('展示台を組み立てる')];
    final a = SeedAccess({...workFixture(), ...nextVault(seeds)});
    final c = await open(a);
    const project = 'context-hub';
    expect(c.workSwitching, isFalse);
    final key = seedKey(seeds, 0);
    declare(a);
    final paused = throwsA(
      isA<StateError>().having((e) => e.message, '案内', contains('従来')),
    );
    await expectLater(c.requestItemResolution(project, key, 'resolve'), paused);
    await c.enableWork();
    await expectLater(c.requestAction(project, '案内を送る'), paused);
    await expectLater(c.setToday(project, key, true), paused);
    expect(a.sent, isEmpty);
    declare(a, 'legacy', 3);
    await c.reload();
    await c.requestAction(project, '案内を送る');
    expect(a.sent.single.meta['kind'], 'action');
  });

  test('宣言が欠落したまま再起動しても未反映の入力を確認できる', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await c.sendWork(_create, generation(a));
    a.files.remove(_path);
    final again = await open(a);
    expect(again.workSwitching, isTrue);
    expect(again.workActive, isFalse);
    expect(again.work.pending.single.command, _create);
    expect(a.sent, hasLength(1));
  });

  test('業務日の境界は手元で更新を止め、同じ切り替えの新しい一式で再開。前の一式に逆行しない', () async {
    final real = hubNow;
    addTearDown(() => hubNow = real);
    var clock = DateTime.parse('2026-12-09T03:59:59+09:00');
    hubNow = () => clock;
    final a = SeedAccess(workFixture());
    declare(a);
    final prior = a.files;
    final c = await open(a);
    await c.enableWork();
    clock = clock.add(const Duration(seconds: 1));
    await c.refreshQuietly();
    expect(c.workActive, isFalse);
    expect(c.work.view.can('create'), isFalse);
    a.files = workFixture();
    declare(a);
    await c.refreshQuietly();
    expect(c.workActive, isTrue);
    expect(c.work.view.screen!['day'], '2026-12-09');
    a.files = prior;
    await c.reload();
    expect(c.workActive, isFalse);
    expect(c.work.view.screen!['day'], '2026-12-09');
  });

  test('端末の確認を保存できない間は、切り替えも受け付けも保留する', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    a.noWrite.add('work-switch.json');
    await expectLater(c.enableWork(), throwsStateError);
    expect(c.workActive, isFalse);
    await expectLater(c.sendWork(_create, generation(a)), throwsStateError);
    expect(a.sent, isEmpty);
    a.noWrite.clear();
    final again = await open(a);
    expect(again.canEnableWork, isTrue);
  });

  test('切り替え履歴が先着したら旧宣言へ戻さず、新しい宣言との一致を待つ', () async {
    const event = '90_system/work/transitions/000000000003.json';
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    final previous = a.files[_path]!;
    declare(a, 'paused', 3);
    a.files[event] = a.files[_path]!;
    a.files[_path] = previous;
    await expectLater(c.sendWork(_create, generation(a)), throwsStateError);
    expect(c.workActive || c.canEnableWork, isFalse);
    a.files.remove(event);
    final other = await open(a);
    expect(other.workActive || other.canEnableWork, isFalse);
    declare(a, 'active', 3);
    await c.reload();
    expect(c.canEnableWork, isFalse);
    expect(a.sent, isEmpty);
  });

  test('確認後の同じ切り替えで一覧だけが逆転したら再起動後でも停止する', () async {
    final real = hubNow;
    addTearDown(() => hubNow = real);
    var clock = DateTime.parse('2026-12-10T11:00:00+09:00');
    hubNow = () => clock;
    final a = SeedAccess(workFixture());
    declare(a);
    final previous = a.files;
    final c = await open(a);
    await c.enableWork();
    clock = clock.add(const Duration(seconds: 1));
    a.files = workFixture(
      edit: (screen) {
        screen['view']['items'][0]['text'] = '展示名を変える';
      },
    );
    declare(a);
    await c.reload();
    expect(c.workActive, isTrue);
    a.files = previous;
    final again = await open(a);
    expect(again.workActive || again.canEnableWork, isFalse);
    expect(again.workSwitching, isTrue);
    expect(a.sent, isEmpty);
  });

  test('共有を使わない端末は、同じ回の一意な旧キーだけを順番通り手元に引き継ぐ', () async {
    final day = hubToday();
    final seeds = [
      Seed('会場を確認する', marks: dueMark(day)),
      const Seed('展示の場所を決める'),
      const Seed('同じ文章'),
      const Seed('同じ文章'),
      const Seed('確認していないもの'),
    ];
    final a = SeedAccess(nextVault(seeds));
    final c = await open(a);
    for (final index in [1, 2, 0, 3, 4]) {
      await c.setToday('context-hub', seedKey(seeds, index), true);
    }
    expect(c.today.picks, hasLength(5));
    final local = jsonDecode((await a.readState('settings.json'))!)['today'];
    final first = 'WI-${'0' * 25}1', second = 'WI-${'0' * 25}2';
    void next(int days) {
      a.files.addAll(
        workFixture(
          edit: (s) {
            final v = s['view'], task = v['items'][0];
            task['repeat'] = {'unit': 'week', 'every': 1};
            task['due'] = addScheduleDays(day, days);
            v['picks'][0]['due'] = task['due'];
            task['legacy_keys'] = [seedKey(seeds, 0), seedKey(seeds, 2)];
            v['items'][1]['legacy_keys'] = [
              seedKey(seeds, 1),
              seedKey(seeds, 2),
            ];
            v['items'][2]['legacy_keys'] = [seedKey(seeds, 3)];
          },
        ),
      );
      declare(a);
    }

    next(0);
    await c.reload();
    expect(c.work.local, isEmpty);
    await c.enableWork();
    expect(c.work.local, [second, first]);
    expect(c.workTodayMessage, contains('3件'));
    expect(jsonDecode((await a.readState('settings.json'))!)['today'], local);
    await c.setLocalWorkToday(second, false);
    final again = await open(a);
    expect(again.work.local, [first]);
    next(7);
    await again.reload();
    expect(again.work.local, isEmpty);
    expect(a.sent, isEmpty);
  });

  test('準備中の一式は同じ世代だけを閲覧できる', () async {
    final a = SeedAccess(workFixture());
    declare(a, 'staging', 1);
    final c = await open(a);
    expect(c.work.view.generation, generation(a));
    expect(c.work.view.can('create'), isFalse);
    expect(c.canEnableWork, isFalse);
    a.files[_path] = a.files[_path]!.replaceFirst(
      generation(a),
      digest('別の世代'),
    );
    final other = await open(SeedAccess(a.files));
    expect(other.work.view.screen, isNull);
  });

  test('旧画面へ戻す宣言だけが届いても未反映の入力を隠さない', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await c.sendWork(_create, generation(a));
    declare(a, 'legacy', 3);
    await c.reload();
    expect(c.workSwitching, isTrue);
    expect(c.workActive, isFalse);
    expect(c.work.pending.single.command, _create);
    await expectLater(c.addToday('id', '重ねて登録'), throwsStateError);
    expect(a.sent, hasLength(1));
  });

  test('受領確認後に端末の選択だけ保存できなくても、再起動で選択を復旧してから解除できる', () async {
    final a = SeedAccess(workFixture());
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await c.sendWork(
      {..._create, 'kind': 'task'},
      generation(a),
      localToday: true,
    );
    final id = a.requests.keys.single, item = 'WI-${'0' * 25}1';
    final result = {'item_id': item, 'revision': 2};
    a.files = workFixture(
      edit: (s) {
        final v = s['view'];
        v['head'] = digest(id);
        v['history'].insert(0, {
          'request_id': id,
          'sequence': 7,
          'action': 'create',
          'recorded_at': v['generated_at'],
          ...result,
        });
      },
    );
    declare(a);
    a.files['90_system/intake/$id.json'] = jsonEncode({
      'schema_version': 1,
      'path': 'Input/$id.md',
      'request_id': id,
      'request_hash': digest(a.requests[id]!),
      'operation': 'work-change',
      'status': 'accepted',
      'received_at': '2026-10-05T00:00:00Z',
      'result': {
        'work': {...result, 'deduped': false},
      },
    });
    a.noWrite.add('work-picks.json');
    await c.reload();
    expect(c.workActive, isFalse);
    a.noWrite.clear();
    a.files.remove('90_system/intake/$id.json');
    final again = await open(a);
    expect(again.workActive, isTrue);
    expect(again.work.local, [item]);
    expect(again.work.pending, isEmpty);
    await again.setLocalWorkToday(item, false);
    await again.reload();
    expect(again.work.local, isEmpty);
    declare(a, 'paused', 3);
    await again.reload();
    expect(again.work.pending, isEmpty);
    expect(a.sent, hasLength(1));
  });

  test('旧画面の最初の一手を入力中に切り替われば、プロジェクト作成前に止める', () async {
    final a = SeedAccess({...workFixture(), ...nextVault([])});
    final c = await open(a);
    final project = newProjectId();
    NewProjectRequest create(String action) => NewProjectRequest(
      operationId: '00000000-0000-0000-0000-000000000020',
      projectId: project,
      title: '庭の計画',
      firstAction: action,
    );
    declare(a);
    await expectLater(
      c.requestProjectCreate(create('道具を調べる')),
      throwsA(
        isA<StateError>().having((e) => e.message, '案内', contains('新しい一覧')),
      ),
    );
    expect(a.sent, isEmpty);
    await c.requestProjectCreate(create(''));
    expect(a.sent.single.meta, isNot(contains('action_text')));
  });

  test('方針・プロジェクト案の却下を戻す操作と、アイデアの見直しは本人項目の移行中も可能', () async {
    final a = SeedAccess(workFixture());
    final service = CaptureService(a, _vault, protectItems: true);
    var n = 0;
    String op() =>
        '00000000-0000-0000-0000-${(++n).toString().padLeft(12, '0')}';
    for (final kind in AnswerKind.values) {
      final req = service.saveAnswerUndo(op(), '${kind.prefix}-${'0' * 26}');
      if (kind.dropped) {
        expect((await req).saved, isTrue);
      } else {
        await expectLater(req, throwsStateError);
      }
    }
    await service.saveSomedayReview(
      op(),
      'idea',
      'IDEA-${'0' * 26}',
      'keep',
      hubToday(),
    );
    expect(a.sent, hasLength(3));
  });

  test('一時停止と再開では旧選択へ戻さず、同日中の別の移行では新旧両方の端末の選択を残す', () async {
    const seeds = [Seed('会場を調べる'), Seed('交通手段を決める')];
    final a = SeedAccess(nextVault(seeds));
    final c = await open(a);
    final first = 'WI-${'0' * 25}1', second = 'WI-${'0' * 25}2';
    await c.setToday('context-hub', seedKey(seeds, 0), true);
    a.files.addAll(
      workFixture(
        edit: (s) {
          for (final i in [0, 1]) {
            s['view']['items'][i]['legacy_keys'] = [seedKey(seeds, i)];
          }
        },
      ),
    );
    declare(a);
    await c.reload();
    await c.enableWork();
    expect(c.work.local, [first]);
    await c.setLocalWorkToday(first, false);
    declare(a, 'paused', 3);
    await c.reload();
    declare(a, 'active', 4);
    await c.reload();
    await c.enableWork();
    expect(c.work.local, isEmpty);
    await c.setLocalWorkToday(first, true);
    declare(a, 'legacy', 5);
    await c.reload();
    await c.setToday('context-hub', seedKey(seeds, 0), false);
    await c.setToday('context-hub', seedKey(seeds, 1), true);
    declare(a, 'active', 6);
    a.files[_path] = a.files[_path]!.replaceFirst(
      digest('展示会'),
      digest('別の移行'),
    );
    await c.reload();
    await c.enableWork();
    expect(c.work.local, [second, first]);
    expect(a.sent, isEmpty);
  });

  for (final width in [320.0, 1200.0]) {
    testWidgets('通常画面への導線と読み上げ、更新失敗時の閲覧 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 830);
      addTearDown(t.view.reset);
      final a = SeedAccess(workFixture());
      declare(a);
      final c = await open(a);
      await t.pumpWidget(ContextHubApp(controller: c));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('メモを書く'), findsWidgets);
      await t.tap(find.byTooltip('設定'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('work-settings')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('work-enable')));
      await t.pumpAndSettle();
      expect(c.workActive, isFalse);
      await t.tap(find.text('この端末で使う'));
      await t.pumpAndSettle();
      expect(c.workActive, isTrue);
      expect(find.text('案内図を印刷する'), findsOneWidget);
      expect(find.byKey(const Key('work-enable')), findsNothing);
      c.openPage('projects');
      await t.pumpAndSettle();
      expect(find.text('本人の一覧'), findsNothing);
      c.openPage('home');
      await t.pumpAndSettle();
      expect(find.text('本人の一覧'), findsNothing);
      expect(find.byKey(const Key('work-choose-today')), findsOneWidget);
      a.broken = true;
      await c.refreshQuietly();
      await t.pumpAndSettle();
      expect(c.work.view.can('create'), isFalse);
      expect(find.textContaining('やること 1'), findsWidgets);
      expect(a.requests, isEmpty);
      expect(t.takeException(), isNull);
    });
  }
}
