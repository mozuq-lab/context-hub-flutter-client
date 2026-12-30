import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/home_widget.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/state_read_failures.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart';
import 'continuation_effort_test.dart' show withEffort;
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'next_actions_test.dart' show multiProjectFiles, withProject;
import 'next_vault.dart' show ownRows;
import 'fixtures.dart';

/// 設定を書けない端末。
class FailingStateAccess extends MemoryUIAccess {
  bool fail = false;
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (fail) throw StateError('書けません');
    await super.writeState(name, raw, exclusive: exclusive);
  }
}

/// 端末の設定ファイルの読み出しに失敗する端末。
class UnreadableSettingsAccess extends MemoryUIAccess {
  bool broken = false, failRequests = false;
  @override
  Future<String?> readState(String name) async {
    if (broken && name == 'settings.json') throw StateError('読取不可');
    return super.readState(name);
  }

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (failRequests) throw StateError('書けません');
    await super.writeRequest(l, id, raw);
  }
}

/// Vaultの読取を1回だけ失敗させる端末。
class FlakySnapshotAccess extends MemoryUIAccess {
  bool failSnapshot = false;
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) {
    if (failSnapshot) {
      failSnapshot = false;
      throw StateError('一時的に読めません');
    }
    return super.readSnapshot(location);
  }
}

void main() {
  test('Vaultを開けなかった後の再読込でも、端末に残したピン留め・ウィジェット・既読の設定を消さない', () async {
    final access = FlakySnapshotAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final first = HubController(access, sampleLoader: () async => files);
    await first.useSample();
    await first.setPinned('old-plan', true);
    await first.setHomeWidget(const HomeWidgetSettings(showText: true));
    final target = first.location!;
    final before = jsonDecode(access.states['settings.json']!) as Map;
    expect(before['seen'], isNotEmpty);
    first.dispose();

    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    access.failSnapshot = true;
    await c.activate(target);
    expect(c.error, isNotNull);
    await c.reload();
    expect(c.error, isNull);
    expect(c.pinnedProjectIds, ['old-plan']);
    expect(c.homeWidget, const HomeWidgetSettings(showText: true));
    await c.setPinned('context-hub', true);
    expect(c.pinnedProjectIds, ['old-plan', 'context-hub']);
    final after = jsonDecode(access.states['settings.json']!) as Map;
    expect(after['pins'], {
      'sample': ['old-plan', 'context-hub'],
    });
    expect(after['homeWidget'], before['homeWidget']);
    expect(after['seen'], before['seen']);
  });

  test('端末の設定を読めない間は設定を書かず、読めた後は残したピン留め・ウィジェット・既読を使う', () async {
    final access = UnreadableSettingsAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final first = HubController(access, sampleLoader: () async => files);
    await first.useSample();
    await first.setPinned('old-plan', true);
    await first.setHomeWidget(const HomeWidgetSettings(showText: true));
    final target = first.location!;
    final saved = access.states['settings.json']!;
    // 保存を確かめられない操作も残しておく。
    access.failRequests = true;
    await first.requestActions('context-hub', ['牛乳を買う']);
    expect(first.pending, hasLength(1));
    access.failRequests = false;
    first.dispose();

    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    access.broken = true;
    await c.activate(target);
    // 設定を読めなくても、保存を確かめられない操作の確認は飛ばさない。
    expect(c.pending, hasLength(1));
    // 読めなかったことを知らせ、残した設定を空の設定で上書きしない。Vaultは読める。
    expect(c.error, contains('端末に残した設定を読めなかった'));
    expect(c.repository, isNotNull);
    expect(access.states['settings.json'], saved);
    // 読めない間の変更は、保存できたように見せない。
    await expectLater(c.setPinned('context-hub', true), throwsStateError);
    expect(c.pinnedProjectIds, isEmpty);
    expect(access.states['settings.json'], saved);

    access.broken = false;
    await c.reload();
    expect(c.error, isNull);
    expect(c.pinnedProjectIds, ['old-plan']);
    expect(c.homeWidget, const HomeWidgetSettings(showText: true));
    await c.setPinned('context-hub', true);
    final after = jsonDecode(access.states['settings.json']!) as Map;
    expect(after['pins'], {
      'sample': ['old-plan', 'context-hub'],
    });
    expect(after['homeWidget'], (jsonDecode(saved) as Map)['homeWidget']);
    expect(after['seen'], (jsonDecode(saved) as Map)['seen']);
  });

  test('端末の設定を続けて読めないときは、受け付けない中身とみなして空から書き直す', () async {
    final window = StateReadFailures.window;
    StateReadFailures.window = Duration.zero;
    addTearDown(() => StateReadFailures.window = window);
    final access = UnreadableSettingsAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    access.broken = true;
    await c.useSample();
    expect(c.error, contains('端末に残した設定を読めなかった'));
    // 何度か読み直しても読めなければ、設定を空から書き直して使えるようにする。
    await c.setPinned('context-hub', true);
    expect(c.pinnedProjectIds, ['context-hub']);
    expect(
      (jsonDecode(access.states['settings.json']!) as Map)['pins'],
      {
        'sample': ['context-hub'],
      },
    );
  });

  test('ピン留めしたプロジェクトを本人が決めた順で先頭に、残りは今までの順に並べる', () {
    final repo = HubRepository(fixture(ownRows(multiProjectFiles())));
    // ピン留めがなければ、進行中→休止・完了の順のまま。
    expect(repo.orderedProjects.map((p) => p.id), [
      'context-hub',
      'side-app',
      'old-plan',
    ]);
    // 休止中のプロジェクトも先頭に置けるが、「次の一手」には出さない。VaultにないID・重複は並びに使わない。
    repo.pinned = ['old-plan', 'context-hub', 'gone', 'old-plan'];
    expect(repo.pinnedProjects.map((p) => p.id), ['old-plan', 'context-hub']);
    expect(repo.orderedProjects.map((p) => p.id), [
      'old-plan',
      'context-hub',
      'side-app',
    ]);
    expect(repo.actionableProjects.map((p) => p.id), [
      'context-hub',
      'side-app',
    ]);
    expect(repo.isPinned('old-plan'), isTrue);
    expect(repo.isPinned('side-app'), isFalse);
    expect(repo.isPinned('gone'), isFalse);
    // ホーム画面ウィジェットも、ピン留めしたプロジェクトの次の一手を先に出す。
    expect(
      homeWidgetContent(
        repo, confirm: 0,
        settings: const HomeWidgetSettings(showText: true),
      )['lines'],
      ['サンプルの検索を確認する。（AI Context Hub）', '設定画面を作る。（別のアプリ）'],
    );
  });

  test('ピン留めは端末の設定にVaultごとに保存し、Vaultには何も書かない', () async {
    final access = MemoryUIAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    await c.useSample();
    expect(c.pinnedProjectIds, isEmpty);
    expect(access.states['settings.json'], isNot(contains('pins')));
    await c.setPinned('context-hub', true);
    await c.setPinned('old-plan', true);
    // 同じプロジェクトを二重に持たない。
    await c.setPinned('context-hub', true);
    expect(c.pinnedProjectIds, ['old-plan', 'context-hub']);
    await c.movePin('context-hub', -1);
    expect(c.pinnedProjectIds, ['context-hub', 'old-plan']);
    // 端の先へは動かさない。
    await c.movePin('context-hub', -1);
    await c.movePin('old-plan', 1);
    await c.movePin('side-app', 1);
    expect(c.pinnedProjectIds, ['context-hub', 'old-plan']);
    expect(jsonDecode(access.states['settings.json']!)['pins'], {
      'sample': ['context-hub', 'old-plan'],
    });
    expect(access.requests, isEmpty);
    expect(access.writes, 0);
    // 読み直しても並びを保つ。
    await c.reload();
    expect(c.repository!.actionableProjects.map((p) => p.id), [
      'context-hub',
      'side-app',
    ]);
    // このVaultにないプロジェクトはピン留めできない。
    await expectLater(c.setPinned('gone', true), throwsStateError);
    // 別のVaultへは持ち込まない。戻ると元の並びになる。
    await c.activate(const VaultLocation('other', '別のVault'));
    expect(c.pinnedProjectIds, isEmpty);
    await c.setPinned('side-app', true);
    await c.useSample();
    expect(c.pinnedProjectIds, ['context-hub', 'old-plan']);
    c.dispose();
    // 次の起動でも保つ。
    final next = MemoryUIAccess()..states.addAll(access.states);
    next.current = fixture(files);
    final restored = HubController(next, sampleLoader: () async => files);
    await restored.restore();
    expect(restored.pinnedProjectIds, ['context-hub', 'old-plan']);
    // 外すと設定からも消える。
    await restored.setPinned('context-hub', false);
    await restored.setPinned('old-plan', false);
    expect(jsonDecode(next.states['settings.json']!)['pins'], {
      'other': ['side-app'],
    });
    restored.dispose();
  });

  test('Vaultからなくなったプロジェクトのピン留めは並びに使わず、次の変更で手放す', () async {
    final access = MemoryUIAccess();
    final files = multiProjectFiles();
    access.current = fixture(files);
    access.states['settings.json'] = jsonEncode({
      'handle': 'sample',
      'name': '架空サンプル',
      'identity': 'sample',
      'pins': {
        'sample': ['gone', 'side-app', 7, 'side-app'],
        'broken': 'x',
      },
    });
    final c = HubController(access, sampleLoader: () async => files);
    await c.restore();
    expect(c.error, isNull);
    expect(c.pinnedProjectIds, ['side-app']);
    await c.setPinned('context-hub', true);
    expect(jsonDecode(access.states['settings.json']!)['pins']['sample'], [
      'side-app',
      'context-hub',
    ]);
    c.dispose();
  });

  test('ピン留めは上限までで、保存できなかった並びを保存できたように見せない', () async {
    final access = FailingStateAccess();
    var files = fixtureFiles();
    for (var i = 0; i < HubController.maxPins; i++) {
      files = withProject(files, 'p$i', '計画$i');
    }
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    await c.useSample();
    for (var i = 0; i < HubController.maxPins; i++) {
      await c.setPinned('p$i', true);
    }
    await expectLater(c.setPinned('context-hub', true), throwsStateError);
    expect(c.pinnedProjectIds, hasLength(HubController.maxPins));
    await c.setPinned('p0', false);
    access.fail = true;
    await expectLater(c.setPinned('context-hub', true), throwsStateError);
    expect(c.pinnedProjectIds, isNot(contains('context-hub')));
    await expectLater(c.movePin('p2', -1), throwsStateError);
    expect(c.pinnedProjectIds.take(2), ['p1', 'p2']);
    access.fail = false;
    await c.movePin('p2', -1);
    expect(c.pinnedProjectIds.take(2), ['p2', 'p1']);
    c.dispose();
  });

  testWidgets('一覧でピン留めすると、プロジェクトの一覧と「次の一手」の先頭に並び、並びを変えられる', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withEffort(
      withEffort(multiProjectFiles(), 0, 'hour'),
      0,
      'hour',
      project: 'side-app',
    );
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await openPage(tester, 'projects');
    double top(String key) => tester.getTopLeft(find.byKey(Key(key)).last).dy;

    expect(find.byKey(const Key('all-projects-pinned')), findsNothing);
    expect(
      top('all-project-context-hub'),
      lessThan(top('all-project-old-plan')),
    );
    // 休んでいるプロジェクトをピン留めすると、進行中より前に出る。
    await tapShown(tester, find.byKey(const Key('reorder-pins')));
    await tapShown(tester, find.byKey(const Key('pin-add-old-plan')));
    expect(find.byKey(const Key('pin-rest-old-plan')), findsNothing);
    await tapShown(tester, find.byKey(const Key('pin-order-close')));
    expect(find.byKey(const Key('all-projects-pinned')), findsOneWidget);
    expect(
      top('all-project-old-plan'),
      lessThan(top('all-project-context-hub')),
    );
    await tapShown(tester, find.byKey(const Key('reorder-pins')));
    await tapShown(tester, find.byKey(const Key('pin-add-context-hub')));
    expect(c.pinnedProjectIds, ['old-plan', 'context-hub']);
    // 同じ画面で前へ動かす。休んでいることも示す。
    expect(find.textContaining('（「次の一手」には出ません）'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('pin-up-old-plan')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('pin-up-context-hub')));
    await tester.pumpAndSettle();
    expect(c.pinnedProjectIds, ['context-hub', 'old-plan']);
    await tester.tap(find.byKey(const Key('pin-remove-old-plan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pin-row-old-plan')), findsNothing);
    await tester.tap(find.byKey(const Key('pin-order-close')));
    await tester.pumpAndSettle();
    expect(c.pinnedProjectIds, ['context-hub']);
    expect(
      top('all-project-context-hub'),
      lessThan(top('all-project-side-app')),
    );
    // 「次の一手」でも先に出す。しばらく動きがなくても、ピン留めしたものは「止まっているプロジェクト」に畳まない。
    await openPage(tester, 'next');
    expect(
      top('next-project-context-hub'),
      lessThan(top('next-stale-side-app')),
    );
    expect(find.byKey(const Key('next-stale-context-hub')), findsNothing);
    expect(access.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('幅の狭い端末でも、並び替えの画面で題名を読めて操作できる', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await c.useSample();
    await c.setPinned('old-plan', true);
    await c.setPinned('context-hub', true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PinOrderDialog(controller: c)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 題名は画面の幅をほぼ使える（ボタンの列に押し出されない）。
    for (final id in ['old-plan', 'context-hub']) {
      final title = tester.getSize(find.byKey(Key('pin-title-$id')));
      expect(title.width, greaterThan(180));
      expect(title.width, tester.getSize(find.byKey(Key('pin-row-$id'))).width);
    }
    await tester.tap(find.byKey(const Key('pin-up-context-hub')));
    await tester.pumpAndSettle();
    expect(c.pinnedProjectIds, ['context-hub', 'old-plan']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('プロジェクトの画面からピン留めを切り替えられる', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = VaultSnapshot(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-side-app')).last);
    await tester.pumpAndSettle();
    await openProjectMore(tester);
    expect(find.text('ピン留めする'), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('project-pin')));
    expect(find.text('ピン留めを外す'), findsOneWidget);
    expect(c.pinnedProjectIds, ['side-app']);
    await tapShown(tester, find.byKey(const Key('project-pin')));
    expect(c.pinnedProjectIds, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
