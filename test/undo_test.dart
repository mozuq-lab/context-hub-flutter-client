import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/notice.dart';
import 'package:context_hub_client/ui/undo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show nextKey, openKey;
import 'continuation_effort_test.dart' show withEffort;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show noticeText, press, seedTag, startNext;
import 'next_list_test.dart' show daily;
import 'next_vault.dart'
    show Seed, SeedKind, dueMark, nextSnapshot, nextVault, seedKey;
import 'recurring_ask_preferences_test.dart' show openMore;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

const _resolution = 'RES-01KAXQZ0000000000000000001';

/// 見本の一覧より後にできた記録のID（2099年1月2日）。
const _later = 'RES-03PFDDVKWR0000000000000001';
const _itemsPath = '90_system/now-items/$projectId.json';
final _next = nextKey.substring(0, 12), _open = openKey.substring(0, 12);

/// 保存した依頼が、実際のVaultと同じくInputのファイルとして読める保存先。
class _InputAccess extends MemoryUIAccess {
  /// 作業要約から拾った行は「やることの候補」に並ぶので、手間の目安を付けて、自分のやることとして並べる。
  Map<String, String> files = withEffort(fixtureFiles(), 0, 'hour');

  /// 保存した依頼を読み直しても見つからない（保存できたか確かめられない）。
  bool unsure = false;

  /// 読み取りを待たせる（保存に時間がかかっている間）。
  Completer<void>? hold;

  /// 取り消しの返事が切れる依頼（消えているが、確かめられない）。
  String? loses;

  /// Mac miniが受付を始めている依頼と、ファイルが保存したときから変わっている依頼。
  final startedIds = <String>{}, changedIds = <String>{};

  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async {
    if (startedIds.contains(id)) return 'started';
    if (changedIds.contains(id)) return 'changed';
    final result = await super.withdrawRequest(l, id, expectedSha256);
    return id == loses ? throw StateError('途中で切れました。') : result;
  }

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    await hold?.future;
    return fixture({
      ...files,
      for (final MapEntry(:key, :value) in requests.entries)
        'Input/$key.md': value,
    });
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      unsure || id == loses ? throw StateError('読取不可') : requests[id];

  Map<String, dynamic> get lastMeta => parseMarkdown(requests.values.last).meta;

  /// Mac miniが[id]の報告を受け取った。[reflected]なら、項目一覧も作り直されている。
  /// [record]は、報告の記録のID。
  void acceptResolution(
    String id, {
    required bool reflected,
    String record = _resolution,
  }) {
    const at = '2099-01-02T03:00:00Z';
    final raw = requests[id]!, m = parseMarkdown(raw).meta;
    files = {
      ...files,
      '90_system/intake/$id.json': jsonEncode({
        'schema_version': 1,
        'request_id': id,
        'path': 'Input/$id.md',
        'operation': 'item-resolution',
        'request_hash': digest(raw),
        'status': 'accepted',
        'accepted_at': at,
        'result': {
          'projectId': m['project_id'],
          'itemKey': m['item_key'],
          'action': m['action'],
          'resolutionId': record,
          'deduped': false,
        },
      }),
      '90_system/item-resolutions/$record.json': jsonEncode({
        'schema_version': 1,
        'id': record,
        'project_id': m['project_id'],
        'item_key': m['item_key'],
        'action': m['action'],
        'created_at': at,
      }),
    };
    if (reflected) reflect(m['item_key'] as String, record: record);
  }

  void reflect(String key, {String record = _resolution}) {
    final items = jsonDecode(files[_itemsPath]!) as Map<String, dynamic>;
    items['generated_at'] = '2099-01-02T03:00:05Z';
    for (final i in items['items'] as List) {
      if ((i as Map)['key'] == key) {
        i['resolution'] = {'id': record, 'at': '2099-01-02T03:00:00Z'};
      }
    }
    files = {...files, _itemsPath: jsonEncode(items)};
  }
}

void main() {
  test('送った後の案内は、項目の種類と理由に合わせて、起きたことだけを言う', () {
    NowItemRef item(String section, {RepeatRule? repeat}) => NowItemRef(
      key: 'key',
      section: section,
      label: '',
      text: '会場に電話する',
      inputId: 'IN-01KB0000000000000000000000',
      due: repeat == null ? null : '2026-12-01',
      repeat: repeat,
    );
    final next = item('next'), open = item('open');
    expect(settledNotice(next, 'resolve'), '「会場に電話する」を完了にしました。');
    expect(settledNotice(open, 'resolve'), '「会場に電話する」を、決まったことにしました。');
    expect(
      settledNotice(
        item('next', repeat: const RepeatRule('week', 1)),
        'resolve',
      ),
      '「会場に電話する」の繰り返しをやめました。',
    );
    // やらないと決めたものは、外した理由（AIの読み違いなど）と分けて言う。
    expect(settledNotice(next, 'exclude'), '「会場に電話する」を、やらないことにしました。');
    expect(
      settledNotice(next, 'exclude', reason: 'outdated'),
      '「会場に電話する」を、やらないことにしました。',
    );
    expect(settledNotice(open, 'exclude'), '「会場に電話する」を、決めなくてよいことにしました。');
    expect(
      settledNotice(next, 'exclude', reason: 'misread'),
      '「会場に電話する」を外しました。反映されると、AIがメモを読み直します。',
    );
    expect(
      settledNotice(next, 'exclude', reason: 'wrong-project'),
      '「会場に電話する」を外しました。反映されると、AIがメモの行き先を見直します。',
    );
  });

  late _InputAccess access;
  late HubController c;

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    access = _InputAccess();
    c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await openPage(tester, 'next');
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final undo = find.widgetWithText(SnackBarAction, '取り消す');

  test('案内に入れる名前は、全部がかぎかっこに入っているときだけ、重ねない', () {
    const long = 'とても長いやることの文をここに書いておいて、四十文字より後ろのほうを案内では切って見せる';
    for (final (text, said) in [
      ('封筒を買う', '「封筒を買う」'),
      ('「封筒を買う」', '「封筒を買う」'),
      ('「封筒を買う」など', '「封筒を買う」など'),
      // かぎかっこで始まっていても、途中で閉じる文。
      ('「秋の会」の案内を刷る', '「「秋の会」の案内を刷る」'),
      ('「秋の会」と「春の会」', '「「秋の会」と「春の会」」'),
      ('「「秋の会」の案内を刷る」など', '「「秋の会」の案内を刷る」など'),
      ('案内は「秋の会」', '「案内は「秋の会」」'),
      ('「', '「「」'),
      ('', '「」'),
      // 長い文を切っても、閉じるかぎかっこと「など」は残す。
      (long, '「${clip(long, 40)}」'),
      ('「$long」など', '「${clip(long, 40)}」など'),
    ]) {
      expect(quoted(text), said, reason: text);
    }
  });

  testWidgets('次の一手は1回で完了し、受け付け前なら取り消せて、もう一度の完了は新しい依頼になる', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    // 確認の画面は出さず、すぐ保存する。
    expect(find.byKey(const Key('confirm-action')), findsNothing);
    final first = access.requests.keys.single;
    expect(access.lastMeta['item_key'], nextKey);
    expect(access.lastMeta['action'], 'resolve');
    expect(find.textContaining('」を完了にしました。'), findsOneWidget);
    // 行は残し、反映されるまで待っていることを示す。
    expect(find.text('反映待ち'), findsOneWidget);
    await tap(tester, undo);
    expect(access.requests, isEmpty);
    expect(find.textContaining('」は元の欄に戻りました。'), findsOneWidget);
    expect(find.text('反映待ち'), findsNothing);
    expect(undo, findsNothing);
    expect(c.withdrawnRequests.single.requestId, first);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    expect(access.requests.keys.single, isNot(first));
    expect(tester.takeException(), isNull);
  });

  testWidgets('「送ったものの一覧」にも、画面の行と同じ文で出す（本体の区分の語を付けない）', (tester) async {
    final seeds = [
      const Seed('会場の見積もりを頼む'),
      const Seed('冊子の色を決める', kind: SeedKind.question, day: 2),
    ];
    final (c, _) = await startNext(tester, seeds);
    await press(tester, find.byKey(Key('resolve-${seedTag(seeds, 0)}')));
    await c.requestItemResolution(
      seeds[1].project,
      seedKey(seeds, 1),
      'resolve',
    );
    await tester.pumpAndSettle();
    await openIntake(tester);
    expect(find.textContaining('完了報告: 会場の見積もりを頼む'), findsOneWidget);
    expect(find.textContaining('決まった報告: 冊子の色を決める'), findsOneWidget);
    expect(find.textContaining(actionLabel), findsNothing);
    expect(find.textContaining(questionLabel), findsNothing);
  });

  test('項目が一覧からなくなった依頼は、項目の記号ではなく、いまの一覧にないことを見出しに出す', () {
    final id = 'REQ-${'1' * 32}', files = nextVault(const [Seed('会場の見積もりを頼む')]);
    files['Input/$id.md'] = encodePacket({
      'schema_version': 1,
      'request_id': id,
      'source': 'context-hub-client/test',
      'occurred_at': '2026-12-01T00:00:00Z',
      'operation': 'item-resolution',
      'project_id': 'context-hub',
      'item_key': 'f' * 64,
      'action': 'resolve',
      'confirmed': true,
    }, '');
    final title = HubRepository(nextSnapshot(files)).intake
        .singleWhere((s) => s.id == id)
        .title;
    expect(title, endsWith(': いまの一覧にない項目'));
    expect(title, isNot(contains('ffff')));
  });

  testWidgets('受け付けられて反映済みなら、元に戻すかをその場で聞く', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    final id = access.requests.keys.single;
    // 押す前にMac miniが処理し、同期で届いた（画面はまだ読み直していない）。
    access.acceptResolution(id, reflected: true);
    await tap(tester, undo);
    expect(access.requests.keys, [id]);
    expect(find.byKey(const Key('undo-reopen')), findsOneWidget);
    await tap(tester, find.byKey(const Key('undo-reopen')));
    expect(access.requests, hasLength(2));
    expect(access.lastMeta['item_key'], nextKey);
    expect(access.lastMeta['action'], 'reopen');
    // 戻す報告も、受け付け前なら取り消せる。
    expect(undo, findsOneWidget);
    await tap(tester, undo);
    expect(access.requests.keys, [id]);
    expect(find.text('依頼を取り消しました。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('受け付けられて反映待ちなら、反映されてから「元に戻す」を出す', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    final id = access.requests.keys.single;
    access.acceptResolution(id, reflected: false);
    await tap(tester, undo);
    expect(find.byKey(const Key('undo-reopen')), findsNothing);
    expect(find.textContaining('反映を待っています'), findsOneWidget);
    expect(access.requests.keys, [id]);
    // まだ反映されていなければ、読み直しても出さない。
    await c.reload();
    await tester.pumpAndSettle();
    final reopen = find.widgetWithText(SnackBarAction, '元に戻す');
    expect(reopen, findsNothing);
    access.reflect(nextKey);
    await c.reload();
    await tester.pumpAndSettle();
    expect(reopen, findsOneWidget);
    // 頼まれて待っていた案内なので、時間では消さない。
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    await tap(tester, reopen);
    expect(access.requests, hasLength(2));
    expect(access.lastMeta['action'], 'reopen');
    // 案内するのは1回だけ。
    await c.reload();
    expect(c.takeReversalOffer(), isNull);
    expect(tester.takeException(), isNull);
  });

  test('取り消しが間に合わなかった完了は、受け取りの知らせが一覧より先に届いたら、反映を待ってから戻せる', () async {
    final access = _InputAccess(),
        c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(c.dispose);
    await c.useSample();
    final id = (await c.requestItemResolution(
      projectId,
      nextKey,
      'resolve',
    )).requestId;
    access.acceptResolution(id, reflected: false, record: _later);
    access.requests.remove(id);
    ReversalState? state() => c.repository!.reversalOf(id)?.state;
    await c.reload();
    expect(state(), ReversalState.waiting);
    access.reflect(nextKey, record: _later);
    await c.reload();
    expect(state(), ReversalState.ready);
    await c.requestItemResolution(projectId, nextKey, 'reopen');
    expect(state(), ReversalState.sent);
  });

  testWidgets('受け取られた後に、もう元の欄に戻っていたら、そう伝える', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    final id = access.requests.keys.single;
    access.acceptResolution(id, reflected: false);
    // 別の端末から戻した後の一覧が届いた。
    final items = jsonDecode(access.files[_itemsPath]!) as Map;
    items['generated_at'] = '2099-01-03T00:00:00Z';
    access.files = {...access.files, _itemsPath: jsonEncode(items)};
    await tap(tester, undo);
    expect(find.textContaining('は、もう元に戻っています。'), findsOneWidget);
    expect(access.requests.keys, [id]);
    expect(c.takeReversalOffer(), isNull);
  });

  testWidgets('印の依頼が受け取られていたら、取り消せないことと直し方を伝える', (tester) async {
    await start(tester);
    await openMore(tester, _next);
    await tap(tester, find.byKey(Key('effort-$_next')));
    await tap(tester, find.byKey(const Key('effort-choice-quick')));
    await tap(tester, find.byKey(const Key('effort-submit')));
    final MapEntry(key: id, value: raw) = access.requests.entries.single;
    access.files = {
      ...access.files,
      '90_system/intake/$id.json': jsonEncode({
        'schema_version': 1,
        'request_id': id,
        'path': 'Input/$id.md',
        'operation': 'item-effort',
        'request_hash': digest(raw),
        'status': 'accepted',
        'accepted_at': '2099-01-02T03:00:00Z',
        'result': {
          'projectId': projectId,
          'itemKey': nextKey,
          'effort': 'quick',
          'effortId': 'EFF-01KAXQZ0000000000000000001',
          'deduped': false,
        },
      }),
    };
    await tap(tester, undo);
    expect(
      find.text('Mac miniが既に受け取っているため、取り消せません。反映されてから、もう一度操作して直してください。'),
      findsOneWidget,
    );
    expect(access.requests.keys, [id]);
  });

  testWidgets('設定で、完了の前の確認を元に戻せる', (tester) async {
    await start(tester);
    expect(c.confirmComplete, isFalse);
    await c.setConfirmComplete(true);
    expect(
      (jsonDecode(access.states['settings.json']!) as Map)['confirmComplete'],
      isTrue,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(Key('resolve-$_next')));
    expect(access.requests, isEmpty);
    await tap(tester, find.byKey(const Key('confirm-action')));
    expect(access.requests, hasLength(1));
    expect(undo, findsOneWidget);
    // 端末に残した設定を、次に開いたときにも使う。
    final again = HubController(access, sampleLoader: () async => access.files);
    addTearDown(again.dispose);
    await again.useSample();
    expect(again.confirmComplete, isTrue);
  });

  testWidgets('繰り返しの項目の「もうやらない」は、今回の分だけでないことを確かめてから送る', (tester) async {
    final seeds = [
      Seed('鉢に水をやる', marks: dueMark('2026-12-01', repeat: daily)),
      const Seed('鉢を植え替える'),
    ];
    final (_, access) = await startNext(tester, seeds);
    for (final (i, asked) in [(0, true), (1, false)]) {
      final tag = seedTag(seeds, i);
      await press(tester, find.byKey(Key('next-row-$tag')));
      await press(tester, find.byKey(Key('item-more-$tag')));
      await press(tester, find.byKey(Key('exclude-$tag')));
      await settleRows(tester);
      expect(
        find.textContaining('「今回を見送る」を使ってください'),
        asked ? findsOneWidget : findsNothing,
      );
      if (asked) {
        expect(access.sent, isEmpty);
        await press(tester, find.byKey(const Key('confirm-action')));
        await settleRows(tester);
      }
      expect(access.sent, hasLength(i + 1));
      expect(access.sent.last.meta['action'], 'exclude');
    }
  });

  testWidgets('設定の画面に、完了の前に確認するスイッチがある', (tester) async {
    await start(tester);
    await openPage(tester, 'settings');
    await tap(tester, find.byKey(const Key('confirm-complete')));
    expect(c.confirmComplete, isTrue);
  });

  testWidgets('「決まったことにする」は、右の欄で確かめてから送り、送った後に取り消せる', (tester) async {
    await start(tester);
    await openPage(tester, 'review');
    await tap(tester, find.byKey(const Key('confirm-group-open')));
    await settleRows(tester);
    // 行を押して、もとのメモを見てから決まったことにもできる。
    expect(find.byKey(Key('resolve-$_open')), findsNothing);
    await openEntry(tester, _open);
    await tap(tester, find.byKey(const Key('pane-done')));
    expect(access.requests, isEmpty);
    await tap(tester, find.widgetWithText(FilledButton, '決まったことにする'));
    expect(access.lastMeta['item_key'], openKey);
    await tap(tester, undo);
    expect(access.requests, isEmpty);
  });

  testWidgets('連絡待ちと見直す日を続けて送ったら、2つとも取り消す', (tester) async {
    await start(tester);
    await openMore(tester, _next);
    await tap(tester, find.byKey(Key('wait-$_next')));
    await tap(tester, find.byKey(const Key('wait-review-7')));
    await tap(tester, find.byKey(const Key('wait-submit')));
    expect([
      for (final r in access.requests.values)
        parseMarkdown(r).meta['operation'],
    ], unorderedEquals(['item-wait', 'item-schedule']));
    await tap(tester, undo);
    expect(access.requests, isEmpty);
    expect(find.text('依頼を取り消しました。'), findsOneWidget);
  });

  testWidgets('保存できたか確かめられない依頼には「取り消す」を出さない', (tester) async {
    await start(tester);
    access.unsure = true;
    await tap(tester, find.byKey(Key('resolve-$_next')));
    expect(undo, findsNothing);
    expect(find.text(unsavedNotice), findsOneWidget);
  });

  testWidgets('「取り消す」の案内は長めに出し、時間が来たら消える', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    await tester.pump(const Duration(seconds: 11));
    expect(undo, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
    expect(access.requests, hasLength(1));
  });

  testWidgets('案内の操作の中で出した案内（断る理由など）は、すぐに閉じずに残す', (tester) async {
    final messenger = GlobalKey<ScaffoldMessengerState>();
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: messenger,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    final context = tester.element(find.byType(SizedBox).last);
    notice(
      context,
      '選択肢を並べられます。',
      action: (
        label: '並べる',
        onPressed: () => notice(context, 'この項目は、もう欄にありません。'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('並べる'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('選択肢を並べられます。'), findsNothing);
    expect(find.text('この項目は、もう欄にありません。'), findsOne);
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(noticeHeld.value, isFalse);
  });

  testWidgets('続けて選ぶ操作の一覧からも、直前の依頼を取り消せる', (tester) async {
    await start(tester);
    await c.keepItemOpsOpen(true);
    // 「次の一手」では右の欄を開いたまま続けて選べるので、操作の一覧はプロジェクトの画面で確かめる。
    await tap(tester, find.byKey(const Key('project-$projectId')).last);
    await openMore(tester, _next);
    await tap(tester, find.byKey(Key('effort-$_next')));
    await tap(tester, find.byKey(const Key('effort-choice-quick')));
    await tap(tester, find.byKey(const Key('effort-submit')));
    expect(access.lastMeta['operation'], 'item-effort');
    await tap(tester, find.byKey(const Key('item-actions-result-action')));
    expect(access.requests, isEmpty);
    expect(find.byKey(const Key('item-actions-result-action')), findsNothing);
    expect(find.text('依頼を取り消しました。'), findsWidgets);
  });

  testWidgets('次の操作を始めたら、前の操作の「取り消す」は下げる', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    final first = access.requests.keys.single;
    final old = tester.widget<SnackBarAction>(undo);
    // 次の操作の保存に時間がかかっている間。
    final hold = access.hold = Completer<void>();
    final item = c.repository!.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == openKey,
    );
    final second = c.requestItemEffort(projectId, item.key, 'quick');
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
    old.onPressed();
    hold.complete();
    access.hold = null;
    await second;
    await tester.pumpAndSettle();
    expect(access.requests, hasLength(2));
    expect(access.requests, contains(first));
  });

  testWidgets('保存と同時に届いた知らせは、「取り消す」が閉じてから出す', (tester) async {
    await start(tester);
    final memo = await c.save(
      const CaptureDraft(
        operationId: 'f1111111-2222-4333-8444-555555555555',
        text: 'メモ',
      ),
    );
    await tester.pumpAndSettle();
    final raw = access.requests[memo.requestId]!;
    access.files = {
      ...access.files,
      '90_system/intake/${memo.requestId}.json': jsonEncode({
        'schema_version': 1,
        'request_id': memo.requestId,
        'path': 'Input/${memo.requestId}.md',
        'operation': 'capture',
        'request_hash': digest(raw),
        'status': 'accepted',
        'accepted_at': '2026-11-24T00:00:00Z',
        'result': {
          'inputId': 'IN-01KAXQZ0000000000000000000',
          'deduped': false,
        },
      }),
    };
    await tap(tester, find.byKey(Key('resolve-$_next')));
    expect(undo, findsOneWidget);
    expect(c.hasCaptureNotices, isTrue);
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(undo, findsNothing);
    expect(c.hasCaptureNotices, isFalse);
    expect(find.widgetWithText(SnackBarAction, '送ったものの一覧'), findsOneWidget);
  });

  testWidgets('「元に戻す」の案内は、Vaultを切り替えた後に押しても別のVaultへ書かない', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    access.acceptResolution(access.requests.keys.single, reflected: false);
    await tap(tester, undo);
    access.reflect(nextKey);
    await c.reload();
    await tester.pumpAndSettle();
    final reopen = find.widgetWithText(SnackBarAction, '元に戻す');
    expect(reopen, findsOneWidget);
    final action = tester.widget<SnackBarAction>(reopen);
    await c.activate(const VaultLocation('two', '写し'));
    await tester.pumpAndSettle();
    action.onPressed();
    await tester.pumpAndSettle();
    expect(access.requests, hasLength(1));
    expect(find.textContaining('Vaultが切り替わったため'), findsOneWidget);
  });

  testWidgets('一緒に送った依頼の一部だけを取り下げたときは、残ったことを伝える', (tester) async {
    await start(tester);
    final context = tester.element(find.byKey(Key('resolve-$_next')));
    final item = c.repository!.projects[projectId]!.nowItems.first;
    final other = await c.requestItemEffort(projectId, item.key, 'quick');
    final report = await c.requestItemResolution(
      projectId,
      item.key,
      'resolve',
    );
    // 先に送ったほうだけ、Mac miniが受付を始めている。
    access.startedIds.add(other.requestId);
    if (!context.mounted) return;
    requestNotice(
      context,
      c,
      report,
      '保存しました。',
      reported: item.shown,
      also: [other],
    );
    await tester.pumpAndSettle();
    await tap(tester, undo);
    expect(access.requests.keys, [other.requestId]);
    expect(find.textContaining('は元の欄に戻りましたが、一緒に送った依頼が残っています'), findsOneWidget);
  });

  testWidgets('受け取られていた依頼と、ほかの理由で取り消せなかった依頼が混ざったら、ほかの理由を先に知らせる', (
    tester,
  ) async {
    await start(tester);
    final context = tester.element(find.byKey(Key('resolve-$_next')));
    final item = c.repository!.projects[projectId]!.nowItems.first;
    final report = await c.requestItemResolution(
      projectId,
      item.key,
      'resolve',
    );
    final other = await c.requestItemEffort(projectId, openKey, 'quick');
    access
      ..startedIds.add(report.requestId)
      ..changedIds.add(other.requestId);
    if (!context.mounted) return;
    requestNotice(context, c, report, '保存しました。', also: [other]);
    await tester.pumpAndSettle();
    await tap(tester, undo);
    expect(access.requests, hasLength(2));
    expect(c.hasReversalOffer, isFalse);
    expect(find.textContaining('反映を待っています'), findsNothing);
    expect(find.textContaining('変わっている'), findsOneWidget);
  });

  testWidgets('まとめて送った依頼の一部しか取り消せなくても・確かめられなくても、書いた文を戻す', (tester) async {
    await start(tester);
    final context = tester.element(find.byKey(Key('resolve-$_next')));
    final item = c.repository!.projects[projectId]!.nowItems.first;
    for (final lost in [false, true]) {
      access
        ..requests.clear()
        ..startedIds.clear();
      await c.reload();
      final other = await c.requestItemEffort(projectId, item.key, 'quick'),
          words = await c.requestItemResolution(projectId, item.key, 'resolve');
      access
        ..startedIds.add(other.requestId)
        ..loses = lost ? words.requestId : null;
      if (!context.mounted) return;
      var restored = 0;
      requestNotice(
        context,
        c,
        words,
        '保存しました。',
        also: [other],
        undone: () {
          restored++;
          return '書いた文は、欄に戻しました。';
        },
      );
      await tester.pumpAndSettle();
      await tap(tester, undo);
      expect(access.requests.keys, [other.requestId]);
      expect(restored, 1);
      final said = noticeText(tester)!;
      // 確かに取り消せなかった依頼があることも、必ず伝える。
      expect(said, contains(takenNotice));
      expect(said, contains('書いた文は、欄に戻しました。'));
      expect(said.contains('まだ確かめられません'), lost);
      expect(said, isNot(contains('送り直すのは')));
    }
  });

  testWidgets('取り消せたか確かめられない理由に、記号や英語をそのまま出さない', (tester) async {
    expect(
      HubController.message(
        WithdrawUnsureError(PlatformException(code: 'io', message: 'x')),
      ),
      'アクセスに失敗しました。保存先と権限を確認してください。',
    );
  });

  testWidgets('Mac miniが受付を始めている報告は、反映を待って「元に戻す」を出す', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    access.startedIds.addAll(access.requests.keys);
    await tap(tester, undo);
    expect(find.textContaining('反映を待っています'), findsOneWidget);
    expect(c.hasReversalOffer, isTrue);
  });

  testWidgets('受け取られた報告が、一覧に反映されないまま断られていたら、待つのをやめる', (tester) async {
    await start(tester);
    await tap(tester, find.byKey(Key('resolve-$_next')));
    final id = access.requests.keys.single, raw = access.requests[id]!;
    access.startedIds.add(id);
    await tap(tester, undo);
    expect(c.hasReversalOffer, isTrue);
    access.files = {
      ...access.files,
      '90_system/intake-errors/${digest('Input/$id.md')}.json': jsonEncode({
        'schema_version': 1,
        'path': 'Input/$id.md',
        'file_hash': digest(raw),
        'status': 'error',
        'code': '項目が見つかりません。',
        'updated_at': '2026-12-01T00:00:00Z',
        'reason': {'code': 'item-missing'},
      }),
    };
    await c.reload();
    // 出ている案内が閉じてから確かめ、戻すものがないので何も出さない。
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(c.hasReversalOffer, isFalse);
    expect(find.widgetWithText(SnackBarAction, '元に戻す'), findsNothing);
  });
}
