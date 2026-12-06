import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/load_timing.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/snapshot_cache.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

const _location = {'handle': 'saved', 'name': '保存済み', 'identity': 'saved'};
const _delay = Duration(milliseconds: 5);

/// 前回の内容を残せる端末（Android）の代わり。Vaultのファイルと、ファイルごとの更新時刻と大きさ（stamp）を持ち、
/// 差分読取は端末と同じく、stampが同じファイルの本文を前回の内容から引き継ぐ。
class KeepingAccess extends MemoryUIAccess {
  KeepingAccess() {
    for (final path in files.keys) {
      stamps[path] = '1000:${files[path]!.length}';
    }
    // 端末は、Vault直下の方針・ふりかえりと、書かれた直後のファイルにstampを返さない。
    stamps.remove('POLICY.md');
  }
  bool supported = true, failWrite = false, failDelete = false;
  Uint8List? kept;
  int keptReads = 0, keptWrites = 0, keptDeletes = 0;
  int fullReads = 0, refreshes = 0;
  final files = Map<String, String>.of(fixture().files);
  final stamps = <String, String>{};

  /// 最後の読取で、本文を読んだファイル。
  List<String> opened = const [];

  void write(String path, String raw, {String? stamp}) {
    files[path] = raw;
    stamps[path] = stamp ?? '${2000 + files.length}:${raw.length}';
  }

  @override
  bool get snapshotCacheSupported => supported;
  @override
  Future<Uint8List?> readSnapshotCache() async {
    keptReads++;
    return kept;
  }

  @override
  Future<void> writeSnapshotCache(Uint8List? bytes) async {
    if (bytes == null) {
      if (failDelete) throw StateError('消せません');
      keptDeletes++;
    } else {
      if (failWrite) throw StateError('書けません');
      keptWrites++;
    }
    kept = bytes;
  }

  VaultSnapshot _read(Map<String, String> known, Map<String, String> previous) {
    final unchanged = [
      for (final path in files.keys)
        if (stamps[path] != null && known[path] == stamps[path]) path,
    ];
    opened = [
      for (final path in files.keys)
        if (!unchanged.contains(path)) path,
    ];
    return mergeSnapshot(
      files: {for (final path in opened) path: files[path]!},
      unchanged: unchanged,
      stamps: Map.of(stamps),
      warnings: const [],
      recognized: true,
      previous: previous,
    );
  }

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    fullReads++;
    return _read(const {}, const {});
  }

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async {
    refreshes++;
    return _read({
      for (final e in previous.stamps.entries)
        if (previous.files.containsKey(e.key)) e.key: e.value,
    }, previous.files);
  }
}

HubController _controller(KeepingAccess access) => HubController(
  access,
  sampleLoader: () async => fixture().files,
  snapshotCacheDelay: _delay,
);

/// 残すまでの待ち時間と、書き込みが終わるのを待つ。
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 40));

SnapshotCache? _kept(KeepingAccess access, {String identity = 'saved'}) =>
    access.kept == null
    ? null
    : decodeSnapshotCache(access.kept!, identity: identity);

void main() {
  group('端末に残す形', () {
    final at = DateTime.utc(2026, 12, 6, 1);
    final snapshot = VaultSnapshot(
      {'a.md': '本文A', 'b.json': '{"b":1}', 'POLICY.md': '方針'},
      stamps: {'a.md': '10:3', 'b.json': '20:7', 'gone.md': '30:1'},
    );
    Uint8List encode([VaultSnapshot? s]) => encodeSnapshotCache(
      identity: 'vault-1',
      snapshot: s ?? snapshot,
      fullReadAt: at,
    )!;
    SnapshotCache? decode(Uint8List bytes, {String identity = 'vault-1'}) =>
        decodeSnapshotCache(
          bytes,
          identity: identity,
          now: at.add(const Duration(hours: 1)),
        );
    Uint8List json(Object? value) =>
        Uint8List.fromList(utf8.encode(jsonEncode(value)));

    test('stampの分かっているファイルの本文とstampだけを残し、同じ内容で読み出せる', () {
      final cache = decode(encode())!;
      // stampのないファイル（次も必ず読み直す）と、本文のないstampは残さない。
      expect(cache.snapshot.files, {'a.md': '本文A', 'b.json': '{"b":1}'});
      expect(cache.snapshot.stamps, {'a.md': '10:3', 'b.json': '20:7'});
      expect(cache.fullReadAt, at);
      expect(snapshotCacheStamps(snapshot), cache.snapshot.stamps);
    });

    test('別のVaultのもの・版の違うもの・形の合わないものは使わない', () {
      final bytes = encode();
      expect(decode(bytes, identity: 'vault-2'), isNull);
      final value = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(decode(json({...value, 'version': 2})), isNull);
      expect(decode(json({...value, 'fullReadAt': 'きのう'})), isNull);
      expect(decode(json({...value, 'files': 'x'})), isNull);
      // 1件でも形が違えば、全体を使わない（一部だけを信じない）。
      expect(
        decode(
          json({
            ...value,
            'files': {
              'a.md': ['10:3', '本文A'],
              'b.json': ['20:7'],
            },
          }),
        ),
        isNull,
      );
      expect(
        decode(
          json({
            ...value,
            'files': {
              'a.md': ['10:3', 1],
            },
          }),
        ),
        isNull,
      );
      expect(decode(json([1, 2])), isNull);
      // 途中で切れた書きかけ・UTF-8でないもの。
      expect(decode(Uint8List.sublistView(bytes, 0, bytes.length - 5)), isNull);
      expect(decode(Uint8List.fromList([0xC3, 0x28])), isNull);
      expect(decode(Uint8List(0)), isNull);
    });

    test('最後にVault全体を読んでから7日を過ぎたもの・時刻が先のものは使わない', () {
      final bytes = encode();
      SnapshotCache? after(Duration d) =>
          decodeSnapshotCache(bytes, identity: 'vault-1', now: at.add(d));
      expect(after(const Duration(days: 7)), isNotNull);
      expect(after(const Duration(days: 7, seconds: 1)), isNull);
      // 端末の時計が戻ったときは、期間を確かめられない。
      expect(after(const Duration(seconds: -1)), isNull);
    });

    test('上限を超えるVaultでは残さない', () {
      final big = VaultSnapshot(
        {
          for (var i = 0; i < 9; i++) 'f$i.md': 'x' * (1024 * 1024),
        },
        stamps: {for (var i = 0; i < 9; i++) 'f$i.md': '1:1048576'},
      );
      expect(
        encodeSnapshotCache(identity: 'v', snapshot: big, fullReadAt: at),
        isNull,
      );
      // 上限を超える内容は、読み出すときも使わない。
      final files = {
        for (var i = 0; i < 9; i++)
          'f$i.md': ['1:1048576', 'x' * (1024 * 1024)],
      };
      expect(
        decode(
          json({
            'version': snapshotCacheVersion,
            'identity': 'vault-1',
            'fullReadAt': at.toIso8601String(),
            'files': files,
          }),
        ),
        isNull,
      );
    });
  });

  group('起動時の読込', () {
    test('残した内容がなければVault全体を読み、読んだ内容を端末に残す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      expect((access.keptReads, access.fullReads, access.refreshes), (1, 1, 0));
      expect(c.repository!.snapshot.files, access.files);
      // 読み込んだ直後には書かず、少し後で残す。
      expect(access.keptWrites, 0);
      await _settle();
      expect(access.keptWrites, 1);
      final kept = _kept(access)!;
      expect(kept.snapshot.stamps, access.stamps);
      expect(kept.snapshot.files.containsKey('POLICY.md'), isFalse);
      expect(kept.snapshot.files.length, access.files.length - 1);
    });

    test('残した内容があれば、変わったファイルだけを読む', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      first.dispose();
      expect(access.keptWrites, 1);

      // アプリを閉じている間に、1件が変わり、1件が増え、1件が消えた。
      final changed = access.files.keys.firstWhere(
        (p) => p.startsWith('00_inbox/'),
      );
      final removed = access.files.keys.lastWhere(
        (p) => p.startsWith('00_inbox/') && p != changed,
      );
      access.write(changed, '${access.files[changed]!}\n追記');
      access.write('00_inbox/new.md', '新しいメモ');
      access.files.remove(removed);
      access.stamps.remove(removed);

      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      // Vault全体は読まない。開くのは変わった分と、stampのないファイルだけ。
      expect((access.fullReads, access.refreshes), (1, 1));
      expect(access.opened.toSet(), {changed, '00_inbox/new.md', 'POLICY.md'});
      // 結果は、全体を読んだときと同じ。
      expect(c.repository!.snapshot.files, access.files);
      final startup = c.startupLoad!;
      expect(startup.read, 3);
      expect(startup.reused, access.files.length - 3);
      expect(startup.keptMs, isNotNull);
      expect(
        loadTimingLines(startup),
        contains(startsWith('　端末に残した前回の内容の読み出し: ')),
      );
      // 変わった内容で、残した内容を新しくする。
      await _settle();
      expect(access.keptWrites, 2);
      final kept = _kept(access)!;
      expect(kept.snapshot.files[changed], access.files[changed]);
      expect(kept.snapshot.files['00_inbox/new.md'], '新しいメモ');
      expect(kept.snapshot.files.containsKey(removed), isFalse);
    });

    test('何も変わっていなければ、残した内容を書き直さない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      first.dispose();
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      // stampのないファイルは毎回読み直すが、残す対象ではない。
      expect(access.opened, ['POLICY.md']);
      await c.reload();
      await _settle();
      expect(access.keptWrites, 1);
      expect(c.repository!.snapshot.files, access.files);
    });

    test('別のVaultの内容・壊れた内容・古すぎる内容は使わず、Vault全体を読む', () async {
      Future<void> check(Uint8List kept) async {
        final access = KeepingAccess()
          ..states['settings.json'] = jsonEncode(_location)
          ..kept = kept;
        final c = _controller(access);
        addTearDown(c.dispose);
        await c.restore();
        expect((access.keptReads, access.fullReads, access.refreshes), (
          1,
          1,
          0,
        ));
        expect(c.repository!.snapshot.files, access.files);
        expect(c.error, isNull);
        // 読み直した内容で置き換える。
        await _settle();
        expect(_kept(access)!.snapshot.stamps, access.stamps);
      }

      final stale = VaultSnapshot({'00_inbox/x.md': '別の内容'}, stamps: {
        '00_inbox/x.md': '1:4',
      });
      await check(
        encodeSnapshotCache(
          identity: 'other',
          snapshot: stale,
          fullReadAt: DateTime.now(),
        )!,
      );
      await check(Uint8List.fromList(utf8.encode('{"version":1,')));
      await check(
        encodeSnapshotCache(
          identity: 'saved',
          snapshot: stale,
          fullReadAt: DateTime.now().subtract(const Duration(days: 8)),
        )!,
      );
    });

    test('残した内容を読めない・残せない端末でも、読み込みは続ける', () async {
      final access = _FailingAccess()
        ..states['settings.json'] = jsonEncode(_location)
        ..failWrite = true;
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(c.error, isNull);
      expect(c.repository!.snapshot.files, access.files);
      expect((access.fullReads, access.keptWrites), (1, 0));
      // 次に内容が入れ替わったときに、もう一度残す。
      access.failWrite = false;
      access.write('00_inbox/new.md', '新しいメモ');
      await c.reload();
      await _settle();
      expect(access.keptWrites, 1);
      expect(_kept(access)!.snapshot.files['00_inbox/new.md'], '新しいメモ');
    });

    test('残せない端末（Mac）では、読みも書きもしない', () async {
      final access = KeepingAccess()
        ..supported = false
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await c.reload();
      await _settle();
      expect(
        (access.keptReads, access.keptWrites, access.keptDeletes),
        (0, 0, 0),
      );
      expect(c.startupLoad!.keptMs, isNull);
      expect(c.snapshotCacheSupported, isFalse);
    });
  });

  group('残した内容を新しく保つ', () {
    test('確認のためにVault全体を読み直したら、stampが同じでも残した内容を置き換える', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      first.dispose();
      // 更新時刻と大きさが同じまま、中身だけが変わった（時刻の粒度が粗い保存先で起こりうる）。
      final path = access.files.keys.firstWhere(
        (p) => p.startsWith('10_projects/') && p.endsWith('NOW.md'),
      );
      final before = access.files[path]!;
      final at = before.lastIndexOf('。');
      final after = before.replaceRange(at, at + 1, '！');
      expect((after.length, after == before), (before.length, false));
      access.files[path] = after;

      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      // 起動時の差分読取では見分けられない（開いている間の再読込と同じ限界）。
      expect(c.repository!.snapshot.files[path], before);
      // コピーの前の確認はVault全体を読むので、ここで気づいて表示を新しくする。
      await expectLater(c.context('context-hub'), throwsStateError);
      expect(c.repository!.snapshot.files[path], after);
      // 残した内容も、読み直した内容に置き換わる。
      await _settle();
      expect(access.keptWrites, 2);
      expect(_kept(access)!.snapshot.files[path], after);
    });

    test('残した内容を使える期間は、最後にVault全体を読んだ時刻から数える', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      final fullReadAt = _kept(access)!.fullReadAt;
      // 差分読取で内容が入れ替わっても、起点は変えない。
      access.write('00_inbox/new.md', '新しいメモ');
      await first.reload();
      await _settle();
      expect(access.keptWrites, 2);
      expect(_kept(access)!.fullReadAt, fullReadAt);
      first.dispose();
      // 次の起動で引き継いだ後も同じ。
      access.write('00_inbox/newer.md', 'さらに新しいメモ');
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(access.keptWrites, 3);
      expect(_kept(access)!.fullReadAt, fullReadAt);
    });

    test('Vaultを選び直したら、前のVaultの内容をすぐに消す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(access.kept, isNotNull);
      // 架空サンプルは残さない。
      await c.useSample();
      expect(access.keptDeletes, 1);
      expect(access.kept, isNull);
      await _settle();
      expect(access.kept, isNull);
      expect(access.keptWrites, 1);
    });

    test('残す前にVaultを選び直したら、前のVaultの内容を残さない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      // 残すのを待っている間に切り替える。
      await c.useSample();
      await _settle();
      expect(access.keptWrites, 0);
      expect(access.kept, isNull);
    });
  });

  group('残すかどうかの設定', () {
    test('残さない設定にすると、残した内容を消し、次の起動でも使わない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      expect(access.kept, isNotNull);
      await first.setKeepSnapshot(false);
      expect(access.kept, isNull);
      expect(first.keepSnapshot, isFalse);
      expect(
        (jsonDecode(access.states['settings.json']!) as Map)['keepSnapshot'],
        false,
      );
      access.write('00_inbox/new.md', '新しいメモ');
      await first.reload();
      await _settle();
      expect((access.kept, access.keptWrites), (null, 1));
      first.dispose();

      final c = _controller(access);
      addTearDown(c.dispose);
      final reads = access.keptReads;
      await c.restore();
      await _settle();
      expect(c.keepSnapshot, isFalse);
      expect(access.keptReads, reads);
      expect((access.kept, access.keptWrites), (null, 1));
      expect(c.startupLoad!.keptMs, isNull);

      // 残す設定に戻すと、いま表示している内容から残し始める。
      await c.setKeepSnapshot(true);
      await _settle();
      expect(access.keptWrites, 2);
      expect(_kept(access)!.snapshot.stamps, access.stamps);
      expect(
        (jsonDecode(access.states['settings.json']!) as Map).containsKey(
          'keepSnapshot',
        ),
        isFalse,
      );
    });

    test('残した内容を消せなかったら、設定を変えない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      access.failDelete = true;
      await expectLater(c.setKeepSnapshot(false), throwsStateError);
      expect(c.keepSnapshot, isTrue);
      expect(access.kept, isNotNull);
    });

    testWidgets('残せる端末でだけ、設定に切り替えを出す', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final supported in [true, false]) {
        final access = KeepingAccess()
          ..supported = supported
          ..states['settings.json'] = jsonEncode(_location);
        // 画面のテストでは時間が進まないので、残すまでの待ちは長くして動かさない。
        final c = HubController(
          access,
          sampleLoader: () async => fixture().files,
          snapshotCacheDelay: const Duration(days: 1),
        );
        await tester.pumpWidget(ContextHubApp(controller: c));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nav-settings')));
        await tester.pumpAndSettle();
        final toggle = find.byKey(const Key('keep-snapshot'));
        expect(toggle, supported ? findsOneWidget : findsNothing);
        if (supported) {
          await tester.ensureVisible(toggle);
          expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
          expect(access.keptDeletes, 1);
        }
        await tester.pumpWidget(const SizedBox());
        c.dispose();
      }
    });
  });

  group('端末とのやり取り', () {
    test('Androidでだけ、決めた名前と形で端末を呼ぶ', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(NativeVaultAccess.channel, (
        call,
      ) async {
        calls.add(call);
        return call.method == 'readSnapshotCache'
            ? Uint8List.fromList([1, 2, 3])
            : null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(NativeVaultAccess.channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      final access = NativeVaultAccess();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(access.snapshotCacheSupported, isTrue);
      expect(await access.readSnapshotCache(), [1, 2, 3]);
      await access.writeSnapshotCache(Uint8List.fromList([4, 5]));
      await access.writeSnapshotCache(null);
      expect(calls.map((c) => c.method), [
        'readSnapshotCache',
        'writeSnapshotCache',
        'writeSnapshotCache',
      ]);
      expect((calls[1].arguments as Map)['bytes'], [4, 5]);
      expect((calls[2].arguments as Map)['bytes'], isNull);
      // Macはファイルを直接読めて速いので、残さない。
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(access.snapshotCacheSupported, isFalse);
      expect(await access.readSnapshotCache(), isNull);
      await access.writeSnapshotCache(Uint8List.fromList([4, 5]));
      expect(calls, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

/// 残した内容を読み出せない端末。
class _FailingAccess extends KeepingAccess {
  @override
  Future<Uint8List?> readSnapshotCache() async {
    keptReads++;
    throw StateError('読めません');
  }
}
