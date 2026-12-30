import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/attention_check.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/attention.dart';
import 'package:context_hub_client/core/background_check.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';

import 'fixtures.dart';
import 'nav_helpers.dart';
import 'review_test.dart' show reviewFiles;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show draftJson, draftPath, draftId;

const conflictPath =
    '90_system/conflicts/NOW.context-hub.01M2DSFVRRA5MFS95MKFPP2CCZ.md';

/// 確認を待っている候補（4件）のあるVault。
Map<String, String> baseFiles() => {...fixtureFiles(), ...reviewFiles()};

/// コミット履歴の下書きを1件足す。
Map<String, String> withDraft(Map<String, String> files) => {
  ...files,
  draftPath: draftJson(),
};

/// NOWを手で書き換えて更新が止まった状態にする。
Map<String, String> withConflict(Map<String, String> files) => {
  ...files,
  conflictPath: files[nowPath]!,
  nowPath: files[nowPath]!.replaceFirst('- サンプルの検索を確認する。', '- 手で直した次の一手'),
};

/// ドックのバッジ（Mac）と、確認することの通知（Android）の代わり。渡された内容を記録する。
class AttentionAccess extends MemoryUIAccess {
  AttentionAccess({this.mac = false, this.android = false});
  final bool mac, android;
  final badges = <int>[];
  final notices = <(String, String, String)>[];
  final toggles = <({bool enabled, bool request})>[];

  /// 期日の通知と、各呼び出しの通知の種類・有効にしている種類（[toggles]と同じ順）。
  final dueNotices = <(String, String, String)>[];
  final kinds = <String>[];
  final actives = <Set<String>>[];
  int cleared = 0, dueCleared = 0, snapshots = 0, finished = 0;
  bool granted = true;

  /// 期日のお知らせの種類だけが端末の設定で止められている。
  bool dueBlocked = false;
  String? action;

  /// 読み込んだ時刻。nullなら今。
  DateTime? loadedAt;
  void Function()? onAction;
  @override
  void listenLaunchActions(void Function() onAction) =>
      this.onAction = onAction;

  /// 保存した依頼を次の読込に含める（同期済みの端末のInputと同じ見え方）。
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    snapshots++;
    return VaultSnapshot(
      {
        ...current.files,
        for (final e in requests.entries) 'Input/${e.key}.md': e.value,
      },
      warnings: current.warnings,
      loadedAt: loadedAt,
    );
  }

  @override
  bool get dockBadgeSupported => mac;

  /// 端末の設定で止められている通知の種類。
  final blockedKinds = <String>{};
  @override
  Future<void> setDockBadge(int count) async => badges.add(count);
  @override
  bool get attentionNotificationsSupported => android;
  @override
  bool get homeScreenSupported => android;
  @override
  Future<String?> takeLaunchAction() async {
    final value = action;
    action = null;
    return value;
  }

  @override
  Future<bool> setAttentionNotifications({
    required bool enabled,
    bool request = false,
    String kind = 'attention',
    Set<String>? active,
  }) async {
    toggles.add((enabled: enabled, request: request));
    kinds.add(kind);
    actives.add(active ?? {kind});
    return enabled && granted && !(kind == 'due' && dueBlocked);
  }

  @override
  Future<bool> showAttentionNotification({
    required String key,
    required String title,
    required String text,
    String kind = 'attention',
  }) async {
    if (blockedKinds.contains(kind)) return false;
    (kind == 'due' ? dueNotices : notices).add((key, title, text));
    return true;
  }

  @override
  Future<void> clearAttentionNotification({String kind = 'attention'}) async {
    if (kind == 'due') {
      dueCleared++;
    } else {
      cleared++;
    }
  }

  @override
  Future<void> finishBackgroundCheck({String? result, String? detail}) async =>
      finished++;
}

Map<String, dynamic> settingsOf(AttentionAccess access) =>
    jsonDecode(access.states['settings.json']!) as Map<String, dynamic>;

void main() {
  test('通知で知らせるものを種類ごとに数え、端末には短い鍵だけを残す', () {
    final repo = HubRepository(fixture(withConflict(withDraft(baseFiles()))));
    final items = attentionItems(repo);
    expect(items.where((i) => i.kind == 'candidate'), hasLength(4));
    expect(items.map((i) => i.kind).where((k) => k != 'candidate'), [
      'draft',
      'conflict',
    ]);
    // 要確認（古い根拠・未同期）や判断済みの候補は数えない。
    expect(repo.review.attention, isNotEmpty);
    expect(repo.review.history, isNotEmpty);
    // 鍵は短いhashで、IDそのものを端末に残さない。
    for (final i in items) {
      expect(i.key, matches(RegExp(r'^[a-f0-9]{12}$')));
    }
    expect(items.map((i) => i.key).toSet(), hasLength(items.length));
    expect(
      jsonEncode(items.map((i) => i.key).toList()),
      isNot(contains('CAN-')),
    );
    // 止まっている間に手で書き換え直しても、同じ判断待ちとして扱う（知らせ直さない）。
    final edited = withConflict(withDraft(baseFiles()));
    edited[nowPath] = edited[nowPath]!.replaceFirst('手で直した', 'もう一度直した');
    final again = attentionItems(HubRepository(fixture(edited)));
    expect(again.map((i) => i.key), items.map((i) => i.key));
  });

  test('同期の途中や読取の失敗で判断待ちが欠けて見えるときを見分ける', () {
    bool complete(Map<String, String> files, {bool recognized = true}) =>
        attentionComplete(
          HubRepository(VaultSnapshot(files, recognized: recognized)),
        );
    expect(complete(baseFiles()), isTrue);
    expect(complete(withConflict(withDraft(baseFiles()))), isTrue);
    // 候補の一覧がまだ届いていない。
    expect(
      complete({...baseFiles()}..remove('90_system/review/index.json')),
      isFalse,
    );
    // 候補の根拠がまだ届いていない・変わっている。
    final candidate = HubRepository(fixture(baseFiles())).review.pending.first;
    expect(complete({...baseFiles(), candidate.path: '変更'}), isFalse);
    // 読めない記録がある。
    expect(complete({...baseFiles(), '00_inbox/broken.md': '壊れた記録'}), isFalse);
    // 一覧を作った後にプロジェクトの定義が変わっただけで、それに依る候補がなければ、候補は欠けていない。
    const index = '90_system/review/index.json';
    final stale = {...baseFiles()};
    stale[index] = jsonEncode({
      ...jsonDecode(stale[index]!) as Map<String, dynamic>,
      'projects': [
        {
          'id': 'context-hub',
          'title': 'AI Context Hub',
          'path': '10_projects/context-hub/project.md',
          'hash': '0' * 64,
        },
      ],
      'items': <Object>[],
    });
    expect(HubRepository(fixture(stale)).review.warnings, [
      ReviewRepository.projectsStaleWarning,
    ]);
    expect(complete(stale), isTrue);
  });

  test('見つからない鍵を残すときは上限に収め、古いものから捨てる', () {
    AttentionItem item(int i) => AttentionItem('draft', 'GDR-$i');
    var state = const AttentionState().sync('vault-1', [item(0)]);
    // 読取に注意が出続けるVaultでは消さずに残るが、上限を超えて覚えきれない状態にはしない。
    for (var i = 1; i < attentionMaxKeys + 30; i++) {
      state = state.sync('vault-1', [item(i)], prune: false);
    }
    expect(state.keys, hasLength(attentionMaxKeys));
    expect(state.full, isFalse);
    expect(state.unknown([item(0)]), hasLength(1));
    expect(
      state.unknown([item(attentionMaxKeys + 29), item(attentionMaxKeys + 28)]),
      isEmpty,
    );
    // 新しく届いたものは、これまでどおり通知の対象になる。
    expect(state.unknown([item(9999)]), hasLength(1));
  });

  test('初めてのVaultにあるものは通知せず、アプリを閉じている間に増えた分だけを通知の対象にする', () {
    final a = AttentionItem('candidate', 'CAN-A'),
        b = AttentionItem('draft', 'GDR-B'),
        c = AttentionItem('candidate', 'CAN-C');
    final first = const AttentionState().sync('vault-1', [a]);
    expect(first.unknown([a]), isEmpty);
    // まだ読み込んでいない判断待ちは、通知の対象。アプリで読み込むと外れる。
    expect(first.unknown([a, b]), [b]);
    final loaded = first.sync('vault-1', [a, b]);
    expect(loaded.unknown([a, b]), isEmpty);
    // 片付いたものは記録から消し、もう一度現れたら知らせる。
    final gone = loaded.sync('vault-1', [a]);
    expect(gone.keys, {a.key});
    expect(gone.unknown([a, b]), [b]);
    // 読取が途中で終わったときは、見つからない記録を消さない。
    final partial = loaded.sync('vault-1', [a], prune: false);
    expect(partial.unknown([a, b]), isEmpty);
    // 別のVaultを開いたら、記録を作り直す。
    final switched = loaded.sync('vault-2', [c], prune: false);
    expect(switched.identity, 'vault-2');
    expect(switched.keys, {c.key});
  });

  test('覚えきれない数になったら、覚えていない分を通知の対象にしない', () {
    final many = [
      for (var i = 0; i < attentionMaxKeys + 20; i++)
        AttentionItem('candidate', 'CAN-$i'),
    ];
    final base = const AttentionState().sync('vault-1', many.take(3).toList());
    final full = base.sync('vault-1', many);
    expect(full.full, isTrue);
    expect(full.keys, hasLength(attentionMaxKeys));
    expect(full.unknown(many), isEmpty);
    expect(
      utf8.encode(jsonEncode(full.toJson())).length,
      lessThan(8 * 1024),
      reason: '設定ファイルの容量を圧迫しない',
    );
    // 覚えられる数に戻ったら、通常の扱いに戻す。
    final few = full.sync('vault-1', many.take(5).toList());
    expect(few.full, isFalse);
    expect(few.unknown([many.last]), [many.last]);
  });

  test('もう出たものの記録は設定ファイルから復元し、読めない値は記録なしとして扱う', () {
    final a = AttentionItem('candidate', 'CAN-A'),
        b = AttentionItem('draft', 'GDR-B');
    final state = const AttentionState().sync('vault-1', [a, b]);
    final restored = AttentionSettings.fromJson(
      jsonDecode(jsonEncode(AttentionSettings(state, true).toJson())),
    );
    expect(restored.notify, isTrue);
    expect(restored.state, state);
    expect(restored.state.unknown([a, b]), isEmpty);
    for (final broken in [
      null,
      'x',
      {'vault': 1, 'keys': {}},
      {'vault': 'v', 'keys': []},
    ]) {
      final value = AttentionSettings.fromJson(broken);
      expect(value.notify, isFalse);
      expect(value.state.identity, isNull);
      expect(value.state.keys, isEmpty);
    }
    // 形式の違う鍵は捨て、通知の設定は保つ。
    final odd = AttentionSettings.fromJson({
      'vault': 'v',
      'notify': true,
      'keys': {'CAN-RAW-ID': 1, a.key: 1},
    });
    expect(odd.notify, isTrue);
    expect(odd.state.keys, {a.key});
  });

  test('前の版が残した記録（画面で見たかの印つき）も、もう出たものとして読む', () {
    final seen = AttentionItem('candidate', 'CAN-A'),
        unseen = AttentionItem('draft', 'GDR-B');
    final state = AttentionState.fromJson({
      'vault': 'vault-1',
      'keys': {seen.key: 1, unseen.key: 0},
    });
    // 見ていない印（0）のものも、アプリを開いている間に出ていたので、版を上げただけで通知しない。
    expect(state.unknown([seen, unseen]), isEmpty);
    // 書く形は前の版と同じにして、前の版へ戻しても設定を読めるようにする。
    expect(state.toJson(), {
      'vault': 'vault-1',
      'keys': {seen.key: 1, unseen.key: 1},
    });
  });

  test('通知の文は件数と種類だけで、同じ内容には同じ鍵を付ける', () {
    expect(attentionNotice(const []), isNull);
    final items = attentionItems(
      HubRepository(fixture(withConflict(withDraft(baseFiles())))),
    );
    final notice = attentionNotice(items)!;
    expect(notice.title, '確認することが6件増えています');
    expect(notice.text, '候補 4件 · コミット履歴の下書き 1件 · 更新が止まったまとめ 1件（この端末に同期済みの内容）');
    expect(notice.key, attentionNotice(items.reversed.toList())!.key);
    expect(notice.key, isNot(attentionNotice(items.skip(1).toList())!.key));
    // 端末側の上限（題名80字・本文200字・鍵64字）に収まる。
    expect(notice.title.length, lessThanOrEqualTo(80));
    expect(notice.text.length, lessThanOrEqualTo(200));
    expect(notice.key.length, lessThanOrEqualTo(64));
  });

  group('アプリを閉じている間の確認', () {
    late AttentionAccess access;
    late HubController c;
    setUp(() async {
      access = AttentionAccess(android: true)..current = fixture(baseFiles());
      c = HubController(access, sampleLoader: () async => baseFiles());
      await c.useSample();
      access.snapshots = 0;
    });
    tearDown(() => c.dispose());

    test('通知の設定が無効なら、Vaultを読まない', () async {
      expect(await runAttentionCheck(access), AttentionOutcome.off);
      expect(access.snapshots, 0);
      expect(access.notices, isEmpty);
    });

    test('アプリで出していない判断待ちが増えたときだけ、件数と種類を通知する', () async {
      expect(await c.setAttentionNotify(true), isTrue);
      expect(access.toggles.last, (enabled: true, request: true));
      expect(settingsOf(access)['attention']['notify'], isTrue);
      // 増えていなければ通知せず、出したままの通知があれば消す。
      final none = access.cleared;
      expect(await runAttentionCheck(access), AttentionOutcome.nothing);
      expect(access.snapshots, 1);
      expect(access.notices, isEmpty);
      expect(access.cleared, none + 1);
      // 下書きが同期されてきたら通知する。本文は出さない。
      access.current = fixture(withDraft(baseFiles()));
      final before = access.states['settings.json'];
      expect(await runAttentionCheck(access), AttentionOutcome.shown);
      final (key, title, text) = access.notices.single;
      expect(title, '確認することが1件増えています');
      expect(text, 'コミット履歴の下書き 1件（この端末に同期済みの内容）');
      expect('$title$text', isNot(contains('画面を追加')));
      expect('$title$text', isNot(contains(draftId)));
      // 確認は設定ファイルを書き換えない。同じ内容なら同じ鍵で、端末側が出し直さない。
      expect(access.states['settings.json'], before);
      expect(await runAttentionCheck(access), AttentionOutcome.shown);
      expect(access.notices.last.$1, key);
      // アプリで読み込むと通知を消し、次の確認では通知しない。
      final cleared = access.cleared;
      await c.reload();
      expect(access.cleared, greaterThan(cleared));
      access.notices.clear();
      expect(await runAttentionCheck(access), AttentionOutcome.nothing);
      expect(access.notices, isEmpty);
    });

    test('読取が途中で終わって候補が欠けて見えても、戻ったときに通知しない', () async {
      await c.setAttentionNotify(true);
      access.current = VaultSnapshot(
        baseFiles(),
        warnings: const ['読取できないファイル: 00_inbox/x.md'],
      );
      await c.reload();
      expect(attentionItems(c.repository!), isEmpty);
      access.current = fixture(baseFiles());
      expect(await runAttentionCheck(access), AttentionOutcome.nothing);
      expect(access.notices, isEmpty);
    });

    test('同期の途中で候補が見えなくなっても、同期が済んだ後に知らせ直さない', () async {
      await c.setAttentionNotify(true);
      final candidate = c.review!.pending.first;
      for (final partial in [
        // 候補の一覧がまだ届いていない。
        {...baseFiles()}..remove('90_system/review/index.json'),
        // 候補の根拠がまだ届いていない。
        {...baseFiles(), candidate.path: '変更'},
      ]) {
        access.current = fixture(partial);
        await c.reload();
        expect(attentionItems(c.repository!).length, lessThan(4));
        access.current = fixture(baseFiles());
        expect(await runAttentionCheck(access), AttentionOutcome.nothing);
        expect(access.notices, isEmpty);
        await c.reload();
        expect(attentionItems(c.repository!), hasLength(4));
      }
    });

    test('確認の読取が途中で終わったときは通知しない', () async {
      await c.setAttentionNotify(true);
      access.current = VaultSnapshot(
        withDraft(baseFiles()),
        warnings: const ['読取できないファイル: 90_system/git-drafts/x.json'],
      );
      final cleared = access.cleared;
      expect(await runAttentionCheck(access), AttentionOutcome.unreadable);
      expect(access.notices, isEmpty);
      // 読み切れていないので、出ている通知も消さない。
      expect(access.cleared, cleared);
    });

    test('設定が壊れている・アプリでまだ開いていないVaultでは通知しない', () async {
      await c.setAttentionNotify(true);
      access.current = fixture(withDraft(baseFiles()));
      final settings = settingsOf(access);
      access.states['settings.json'] = jsonEncode({
        ...settings,
        'identity': 'another-vault',
      });
      expect(await runAttentionCheck(access), AttentionOutcome.off);
      access.states['settings.json'] = '[]';
      expect(await runAttentionCheck(access), AttentionOutcome.off);
      access.states.remove('settings.json');
      expect(await runAttentionCheck(access), AttentionOutcome.off);
      expect(access.notices, isEmpty);
    });

    test('端末で通知が許可されていなければ、設定を有効にしない', () async {
      access.granted = false;
      expect(await c.setAttentionNotify(true), isFalse);
      expect(c.attentionNotify, isFalse);
      expect(settingsOf(access)['attention']['notify'], isNull);
      // 無効にするときは、確認の登録を消す。
      access.granted = true;
      await c.setAttentionNotify(true);
      expect(await c.setAttentionNotify(false), isTrue);
      expect(access.toggles.last, (enabled: false, request: false));
      expect(settingsOf(access)['attention']['notify'], isNull);
    });

    test('次の起動で設定を復元し、許可画面を出さずに確認を登録し直す', () async {
      await c.setAttentionNotify(true);
      access.toggles.clear();
      final next = HubController(access, sampleLoader: () async => baseFiles());
      addTearDown(next.dispose);
      await next.restore();
      expect(next.attentionNotify, isTrue);
      expect(access.toggles, [(enabled: true, request: false)]);
      // 再読込のたびには登録し直さない。
      await next.reload();
      expect(access.toggles, hasLength(1));
      expect(next.attentionNotifyBlocked, isFalse);
      // 端末の設定で通知を止められていたら、設定は残したまま、止まっていることを示す。
      access.granted = false;
      final blocked = HubController(
        access,
        sampleLoader: () async => baseFiles(),
      );
      addTearDown(blocked.dispose);
      await blocked.restore();
      await Future<void>.delayed(Duration.zero);
      expect(blocked.attentionNotify, isTrue);
      expect(blocked.attentionNotifyBlocked, isTrue);
    });
  });

  group('アプリを開いている間の件数と記録', () {
    late AttentionAccess access;
    late HubController c;
    setUp(() async {
      access = AttentionAccess(mac: true)..current = fixture(baseFiles());
      c = HubController(access, sampleLoader: () async => baseFiles());
      await c.useSample();
    });
    tearDown(() => c.dispose());

    Set<String> kept() =>
        ((settingsOf(access)['attention'] as Map)['keys'] as Map).keys
            .cast<String>()
            .toSet();
    Set<String> shown() => {
      for (final i in attentionItems(c.repository!)) i.key,
    };

    test('読み込んだものは、もう出たものとして残す。Macでは通知の操作をしない', () async {
      expect(shown(), hasLength(4));
      expect(kept(), shown());
      expect(settingsOf(access)['attention']['vault'], c.location!.identity);
      expect(access.cleared, 0);
      expect(access.toggles, isEmpty);
      // 届いた分を足し、片付いた分を消す。
      access.current = fixture(withDraft(baseFiles()));
      await c.reload();
      expect(kept(), hasLength(5));
      expect(kept(), shown());
      access.current = fixture(baseFiles());
      await c.reload();
      expect(kept(), hasLength(4));
      expect(kept(), shown());
    });

    test('Macのドックには、「確認」で1件ずつ答えるものの数を出す', () async {
      // 急がない候補と下書きは、種類ごとにまとめて決めるものなので数えない。
      expect(c.confirmCount, 0);
      expect(access.badges.last, 0);
      access.current = fixture(withDraft(baseFiles()));
      await c.reload();
      expect(access.badges.last, 0);
      access.current = fixture(withConflict(withDraft(baseFiles())));
      await c.reload();
      expect(c.confirmCount, 1);
      expect(access.badges.last, 1);
      // 同じ件数は渡し直さない。
      final sent = access.badges.length;
      await c.reload();
      expect(access.badges, hasLength(sent));
    });

    test('確認のための読み直しで記録が入れ替わっても、件数を数え直す', () async {
      access.current = fixture(withConflict(baseFiles()));
      // 候補に答える前に読み直すと、届いていた別の記録も画面に出る（見せていた候補は同じなので、答えは止めない）。
      final id = c.review!.pending.first.id;
      expect((await c.prepareReview(id)).candidate.id, id);
      expect(c.repository!.projects['context-hub']!.nowConflict, isNotNull);
      expect(access.badges.last, 1);
      await pumpEventQueue();
      expect(kept(), shown());
    });

    test('この端末から採用・却下を依頼した候補は、反映を待つ間は通知の対象にしない', () async {
      final item = c.review!.pending.first;
      await c.submitReview(await c.prepareReview(item.id), 'reject');
      await c.reload();
      expect(c.review!.pending, hasLength(4));
      expect(attentionItems(c.repository!), hasLength(3));
      expect(kept(), hasLength(3));
    });

    test('Vaultを開けなかった後の再読込でも、残した記録と通知の設定を上書きしない', () async {
      access.current = fixture(withDraft(baseFiles()));
      await c.reload();
      final saved = settingsOf(access);
      (saved['attention'] as Map)['notify'] = true;
      access.states['settings.json'] = jsonEncode(saved);
      final keys = kept();
      // 起動時の読込に失敗し、その後の再読込で読めた場合。
      final failing = _FailOnce(access);
      final next = HubController(
        failing,
        sampleLoader: () async => baseFiles(),
      );
      addTearDown(next.dispose);
      await next.restore();
      expect(next.error, isNotNull);
      await next.reload();
      expect(next.error, isNull);
      expect(next.attentionNotify, isTrue);
      expect(kept(), keys);
      expect(settingsOf(access)['attention']['notify'], isTrue);
    });
  });

  testWidgets('左の並びの「確認」に答えるものの数を出し、答えを送ると減る', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    final access = AttentionAccess(mac: true)..current = fixture(baseFiles());
    final c = HubController(access, sampleLoader: () async => baseFiles());
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    // 答えるものがなければ、数は出さない。
    final badge = find.byKey(const Key('badge-review'));
    expect(badge, findsNothing);
    expect(find.text('反映待ちなし'), findsOneWidget);
    // 手で書き換えて止まったまとめが同期されてきたら、数を出す。
    access.current = fixture(withConflict(withDraft(baseFiles())));
    await c.reload();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(badge).data, '1');
    expect(find.semantics.byLabel('確認、1件'), findsOne, reason: '読み上げでも数がわかる');
    // 生成版に戻す依頼を送ると、反映を待つ間は数えない。
    await c.requestConflictResolve(
      'context-hub',
      c.repository!.projects['context-hub']!.nowConflict!.nowHash,
    );
    await c.reload();
    await tester.pumpAndSettle();
    expect(badge, findsNothing);
    expect(access.badges.last, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ウインドウを閉じている間に届いたものも、ドックの件数に入る', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    final access = AttentionAccess(mac: true)..current = fixture(baseFiles());
    final c = HubController(access, sampleLoader: () async => baseFiles());
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    access.current = fixture(withConflict(withDraft(baseFiles())));
    expect(await c.refreshQuietly(), isTrue);
    await tester.pump();
    expect(access.badges.last, 1);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('通知から「確認」を開き、通知の設定は許可されなければ有効にしない', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    final access = AttentionAccess(android: true)
      ..current = fixture(baseFiles());
    final c = HubController(access, sampleLoader: () async => baseFiles());
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await c.useSample();
    // 下書きが増えた後に通知を押すと、「確認」を開き、下書きをまとめて見る入口が並ぶ。
    access.current = fixture(withDraft(baseFiles()));
    await c.reload();
    access.action = 'attention';
    final loaded = access.snapshots;
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    expect(topTitle(tester), '確認');
    expect(find.byKey(const Key('confirm-group-draft')), findsOneWidget);
    // 起動時の読込（1回）で読み込んだばかりなので、通知のためには読み直さない。
    expect(access.snapshots, loaded + 1);
    // アプリを開いたままだった場合は、同期済みの内容を読み込んでから開く。
    await openPage(tester, 'home');
    access.loadedAt = DateTime.now().subtract(const Duration(minutes: 5));
    await c.reload();
    await tester.pumpAndSettle();
    access.current = fixture(withConflict(withDraft(baseFiles())));
    final reads = access.snapshots;
    access.action = 'attention';
    access.onAction!();
    await tester.pumpAndSettle();
    expect(access.snapshots, reads + 1);
    expect(topTitle(tester), '確認');
    expect(find.byKey(const Key('confirm-card')), findsOneWidget);
    // Androidでは、Macのドックの件数は出さない。
    expect(access.badges, isEmpty);
    // 通知の設定は「設定」から開く。
    await openPage(tester, 'settings');
    await tapShown(tester, find.byKey(const Key('attention-settings')));
    expect(find.textContaining('本文は出しません'), findsOneWidget);
    access.granted = false;
    await tester.tap(find.byKey(const Key('attention-notify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attention-problem')), findsOneWidget);
    expect(c.attentionNotify, isFalse);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('attention-notify')))
          .value,
      isFalse,
    );
    access.granted = true;
    await tester.tap(find.byKey(const Key('attention-notify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attention-problem')), findsNothing);
    expect(c.attentionNotify, isTrue);
    expect(access.toggles.last, (enabled: true, request: true));
    expect(tester.takeException(), isNull);
  });
}

/// 最初の読込だけ失敗する（起動時にVaultへ届かなかった場合）。状態ファイルは元の端末と共有する。
class _FailOnce extends AttentionAccess {
  _FailOnce(this.inner) : super(mac: true) {
    current = inner.current;
  }
  final AttentionAccess inner;
  bool failed = false;
  @override
  Future<String?> readState(String name) => inner.readState(name);
  @override
  Future<void> writeState(String name, String raw, {bool exclusive = false}) =>
      inner.writeState(name, raw, exclusive: exclusive);
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) {
    if (!failed) {
      failed = true;
      throw StateError('Vaultへ届きません');
    }
    return super.readSnapshot(location);
  }
}
