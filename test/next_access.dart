import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_vault.dart';
import 'widget_test.dart' show MemoryUIAccess;

/// 見本のVaultを読む保存先。保存した依頼は、実際のVaultと同じくInputのファイルとして読める。
class SeedAccess extends MemoryUIAccess {
  SeedAccess(this.files);
  Map<String, String> files;

  /// Vaultを読めない（同期の途中など）。
  bool broken = false;

  /// 保存した依頼を読み直しても見つからない（保存できたか確かめられない）。
  bool unsure = false;

  /// 取り消しの返事が届かない（依頼は消えているが、消えたかを確かめられない）。
  bool loseReply = false;

  /// 取り消しが届いたかも分からない（依頼は、まだ残っている）。
  bool noReply = false;

  /// 依頼を書き込めない（空き容量がないなど）。
  bool full = false;

  /// 端末に、操作の記録を書けない（依頼を書く前に止まるので、何も送られない）。
  bool noJournal = false;

  /// 書けない・読めないことにする、端末の状態のファイルの名前。
  final noWrite = <String>{}, noRead = <String>{};

  /// Vaultを読むのにかかる時間。保存は先にVaultを読むので、保存を待つ間のことを確かめるのに使う。
  Duration delay = Duration.zero;

  /// Vaultを読んだ回数。
  int reads = 0;

  /// 依頼を書き込んだ直後に行うこと（保存した後の読み直しだけを失敗させるなど）。
  void Function()? afterWrite;

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    reads++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (broken) throw StateError('Vaultを読めません。');
    return VaultSnapshot({
      ...files,
      for (final MapEntry(:key, :value) in requests.entries)
        'Input/$key.md': value,
    });
  }

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (noJournal && exclusive || noWrite.contains(name)) {
      throw StateError('端末の空きがありません。');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }

  @override
  Future<String?> readState(String name) async => noRead.contains(name)
      ? throw StateError('端末のファイルを読めません。')
      : super.readState(name);

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      unsure ? throw StateError('読取不可') : requests[id];

  @override
  Future<String> withdrawRequest(VaultLocation l, String id, String sha256) async {
    final result = noReply ? '' : await super.withdrawRequest(l, id, sha256);
    if (!loseReply && !noReply) return result;
    unsure = true;
    throw StateError('途中で切れました。');
  }

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (full) throw StateError('空き容量がありません。');
    await super.writeRequest(l, id, raw);
    afterWrite?.call();
  }

  /// 保存した依頼[id]を、Mac miniが受け取ったことにする。[input]は、足した行動などが載った入力ID、
  /// [result]は、依頼の種類ごとの受領結果。
  void accept(
    String id, {
    String? input,
    Map<String, Object?> result = const {},
  }) {
    final raw = requests[id]!;
    files = {
      for (final MapEntry(:key, :value) in files.entries)
        // 本体は、依頼から作った原文に受付IDを残す。
        key: input != null && key.endsWith('_$input.md')
            ? value.replaceFirst(
                RegExp(r'^source_event_id: .*$', multiLine: true),
                'source_event_id: $id',
              )
            : value,
      '90_system/intake/$id.json': jsonEncode({
        'schema_version': 1,
        'request_id': id,
        'path': 'Input/$id.md',
        'operation': parseMarkdown(raw).meta['operation'] ?? 'capture',
        'request_hash': digest(raw),
        'status': 'accepted',
        'accepted_at': '2026-12-01T00:00:00Z',
        'result': <String, Object?>{
          'inputId': ?input,
          'deduped': false,
          ...result,
        },
      }),
    };
  }

  /// 保存した依頼[id]を、Mac miniが受け付けられなかったことにする。[conflict]なら、同期の競合として。[code]を渡すと、理由の記号の
  /// ない失敗として、本体がその文を書いたことにする（[stuckCode]・[unreadableCode]）。
  void refuse(String id, {bool conflict = false, String? code}) {
    final path = 'Input/$id.md';
    files = {
      ...files,
      '90_system/intake-errors/${digest(path)}.json': jsonEncode({
        'schema_version': 1,
        'path': path,
        'file_hash': digest(requests[id]!),
        'status': conflict ? 'conflict' : 'error',
        // 本体は、断った理由があるとき（同じ内容なら受け付けない）だけ`reason`を書く。
        'code': code ?? (conflict ? '同じ依頼が別の内容で届きました。' : '項目が見つかりません。'),
        'updated_at': '2026-12-01T00:00:00Z',
        if (!conflict && code == null) 'reason': {'code': 'item-missing'},
      }),
    };
  }

  /// 保存した依頼の、先頭の項目と本文（古い順）。
  List<MarkdownDocument> get sent => [
    for (final raw in requests.values) parseMarkdown(raw),
  ];
}

/// 理由の記号のない失敗で、本体が記録に書く文。途中で止まったもの（受付の写しが残り、動くたびに続きから試す）と、依頼の形を
/// 読めなかったもの（同じ内容では変わらない）。
const stuckCode = '受付操作が未完了です。`ctx doctor`で確認してください。',
    unreadableCode = '受付形式・容量・UTF-8・パスを確認してください';

/// 見本の行[seeds]を開いたアプリを、[size]の画面で「次の一手」から始める。[using]を渡すと、その保存先をそのまま使う。
Future<(HubController, SeedAccess)> startNext(
  WidgetTester tester,
  List<Seed> seeds, {
  Size size = const Size(1280, 1600),
  Map<String, ({String title, String moved})> projects = const {},
  Map<String, String> Function(Map<String, String> files)? change,
  void Function(SeedAccess access)? before,
  SeedAccess? using,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final files = nextVault(seeds, projects: projects),
      access = using ?? SeedAccess(change?.call(files) ?? files),
      c = HubController(access, sampleLoader: () async => access.files);
  before?.call(access);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  await tester.pumpAndSettle();
  await openPage(tester, 'next');
  return (c, access);
}

/// [index]番目の見本の行の鍵に付く、項目キーの頭。
String seedTag(List<Seed> seeds, int index) =>
    seedKey(seeds, index).substring(0, 12);

/// 見本の行[seeds]のうち[indexes]を、昨日の「今日やること」に選んだままにした、端末の設定（[SeedAccess.states]の`settings.json`）。
/// 開くと、前の日の残りになる。
String leftFromYesterday(List<Seed> seeds, List<int> indexes) => jsonEncode({
  'handle': 'sample',
  'name': 'サンプル',
  'identity': 'sample',
  'today': {
    'sample': {
      'date': addScheduleDays(hubToday(), -1),
      'picks': [
        for (final i in indexes)
          {'p': seeds[i].project, 'k': seedKey(seeds, i), 't': seeds[i].text},
      ],
    },
  },
});

/// 見えるところまで送ってから押す。
Future<void> press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// マウスを[finder]に重ねる。
Future<void> hover(WidgetTester tester, Finder finder) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(finder));
  await tester.pumpAndSettle();
}

/// 続きが動いている間（Vaultを読むのに時間がかかるときなど）の画面を、[time]だけ進める。
Future<void> passTime(WidgetTester tester, Duration time) async {
  const step = Duration(milliseconds: 100);
  for (var left = time; left > Duration.zero; left -= step) {
    await tester.pump(step);
  }
}

/// 押した操作が依頼を1件保存し終えて、元のVaultを読み直している間に、もう別のVaultを開き終えている。押す前に、[SeedAccess.delay]を
/// 付けておく。
Future<void> switchWhileReading(
  WidgetTester tester,
  HubController c,
  SeedAccess access,
) async {
  for (var i = 0; i < 200 && (access.requests.isEmpty || c.saving); i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(access.requests, hasLength(1));
  access.delay = Duration.zero;
  unawaited(c.activate(const VaultLocation('other', '別のVault')));
  await passTime(tester, const Duration(seconds: 1));
  await tester.pumpAndSettle();
  expect(c.location?.identity, 'other');
}

/// 画面下に出ている案内の文。出ていなければnull。
String? noticeText(WidgetTester tester) => tester
    .widgetList<PhraseText>(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(PhraseText),
      ),
    )
    .firstOrNull
    ?.data;

/// 依頼を保存している間に設定を開き、保存が終わるまでに出た案内を集める（案内は、しばらくすると消える）。
Future<Set<String>> leaveWhileSending(
  WidgetTester tester,
  HubController c,
  SeedAccess access,
) async {
  c.openPage('settings');
  final notices = <String>{};
  for (var i = 0; i < 24; i++) {
    await passTime(tester, const Duration(milliseconds: 500));
    notices.add(noticeText(tester) ?? '');
  }
  access.delay = Duration.zero;
  await tester.pumpAndSettle();
  return notices;
}
