import 'dart:async';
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
  bool failRead = false;
  Uint8List? kept;
  int keptReads = 0, keptWrites = 0, keptDeletes = 0;
  int fullReads = 0, refreshes = 0;
  final files = Map<String, String>.of(fixture().files);
  final stamps = <String, String>{};

  /// 端末を呼んだ順（残した内容の読み書きと、Vaultの読取）。
  final calls = <String>[];

  /// 次の書き込み・消去・差分読取を、テストが渡すまで止める。
  Completer<void>? holdWrite, holdDelete, holdRefresh;

  /// 最後の読取で、本文を読んだファイル。
  List<String> opened = const [];

  /// Vaultのファイルを書く。[fresh]は書かれた直後で、端末がstampを返さないファイル（次も必ず読み直す）。
  void write(String path, String raw, {bool fresh = false}) {
    files[path] = raw;
    if (fresh) {
      stamps.remove(path);
    } else {
      stamps[path] = '${2000 + files.length}:${raw.length}';
    }
  }

  @override
  bool get snapshotCacheSupported => supported;
  @override
  Future<Uint8List?> readSnapshotCache() async {
    calls.add('readKept');
    keptReads++;
    return kept;
  }

  @override
  Future<void> writeSnapshotCache(Uint8List? bytes) async {
    calls.add(bytes == null ? 'deleteKept' : 'writeKept');
    if (bytes == null) {
      await holdDelete?.future;
      if (failDelete) throw StateError('消せません');
      keptDeletes++;
    } else {
      await holdWrite?.future;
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
    calls.add('readAll');
    if (failRead) throw StateError('フォルダーを読めません。');
    fullReads++;
    return _read(const {}, const {});
  }

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async {
    calls.add('refresh');
    if (failRead) throw StateError('フォルダーを読めません。');
    refreshes++;
    await holdRefresh?.future;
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

    test('Vaultを読めなかったら、その内容の写しも端末に残さない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      first.dispose();
      expect(access.kept, isNotNull);
      // 権限が外れた・フォルダーがなくなったなどで、起動時にVaultを読めない。
      // この状態では設定の画面を開けないので、写しはその場で消す。
      access.failRead = true;
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(c.error, isNotNull);
      expect(c.repository, isNull);
      expect(access.kept, isNull);
      // 読めるようになったら、全体を読んで残し直す。
      access.failRead = false;
      await c.reload();
      await _settle();
      expect(c.error, isNull);
      expect(access.fullReads, 2);
      expect(_kept(access)!.snapshot.stamps, access.stamps);
      // 開いている間に本人が読み直して読めなかったときも、残さない。
      access.failRead = true;
      await c.reload();
      await _settle();
      expect(c.error, isNotNull);
      expect(access.kept, isNull);
    });

    test('使えない写しは、Vaultを読めなくてもその場で消す', () async {
      final other = encodeSnapshotCache(
        identity: 'other',
        snapshot: VaultSnapshot({'00_inbox/x.md': '別の内容'}, stamps: {
          '00_inbox/x.md': '1:4',
        }),
        fullReadAt: DateTime.now(),
      )!;
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location)
        ..kept = other
        ..failRead = true;
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(c.error, isNotNull);
      expect(access.kept, isNull);
    });

    test('保存先がない起動では、残っていた写しを消す', () async {
      final access = KeepingAccess()..kept = Uint8List.fromList([1, 2, 3]);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(c.location, isNull);
      expect(access.kept, isNull);
    });

    test('書かれた直後でstampのないファイルは残さず、次の起動で読み直す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      access.write('00_inbox/fresh.md', '書いたばかり', fresh: true);
      await first.reload();
      await _settle();
      first.dispose();
      expect(first.repository!.snapshot.files['00_inbox/fresh.md'], '書いたばかり');
      // 残す対象は何も変わっていないので、書き直さない。
      expect(access.keptWrites, 1);
      expect(
        _kept(access)!.snapshot.files.containsKey('00_inbox/fresh.md'),
        isFalse,
      );
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      expect(access.opened.toSet(), {'00_inbox/fresh.md', 'POLICY.md'});
      expect(c.repository!.snapshot.files, access.files);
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
      // 6日前に全体を読んだ内容が残っている。
      final old = DateTime.now().toUtc().subtract(const Duration(days: 6));
      access.kept = encodeSnapshotCache(
        identity: 'saved',
        snapshot: VaultSnapshot(access.files, stamps: access.stamps),
        fullReadAt: old,
      );
      final first = _controller(access);
      await first.restore();
      expect((access.fullReads, access.refreshes), (0, 1));
      // 差分読取で内容が入れ替わっても、起点は変えない（引き継いだ本文は6日前に確かめたままなので）。
      access.write('00_inbox/new.md', '新しいメモ');
      await first.reload();
      await _settle();
      expect(access.keptWrites, 1);
      expect(_kept(access)!.fullReadAt, old);
      first.dispose();
      // 次の起動で引き継いだ後も同じ。
      access.write('00_inbox/newer.md', 'さらに新しいメモ');
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(access.keptWrites, 2);
      expect(_kept(access)!.fullReadAt, old);
      // 確認のためにVault全体を読み直すと、起点はそのときになる
      // （足したメモは形の合わない記録なので、読み直した後でコピーは止まる）。
      final before = DateTime.now().toUtc();
      await expectLater(c.context('context-hub'), throwsFormatException);
      await _settle();
      expect(access.keptWrites, 3);
      expect(_kept(access)!.fullReadAt.isBefore(before), isFalse);
      // その後の差分読取は、新しい起点を継ぐ。
      final renewed = _kept(access)!.fullReadAt;
      access.write('00_inbox/newest.md', 'いちばん新しいメモ');
      await c.reload();
      await _settle();
      expect(access.keptWrites, 4);
      expect(_kept(access)!.fullReadAt, renewed);
    });

    test('確認の読み直しの後で遅れて終わった自動の読込は、残した内容も起点も変えない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final old = DateTime.now().toUtc().subtract(const Duration(days: 6));
      access.kept = encodeSnapshotCache(
        identity: 'saved',
        snapshot: VaultSnapshot(access.files, stamps: access.stamps),
        fullReadAt: old,
      );
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      // 自動の読込が、6日前の内容を元にした差分読取を始めて止まっている。
      access.write('30_knowledge/note.md', '# 覚え書き\n');
      access.holdRefresh = Completer<void>();
      final quiet = c.refreshQuietly();
      await pumpEventQueue();
      // その間に、確認のための全体の読み直しが終わる（起点は今になる）。
      await expectLater(c.context('context-hub'), throwsStateError);
      final confirmed = c.repository!.snapshot;
      expect(confirmed.reused, 0);
      await _settle();
      final renewed = _kept(access)!.fullReadAt;
      expect(renewed.isAfter(old), isTrue);
      // 遅れて終わった差分読取（6日前の内容が元）は使わない。残した内容と起点もそのまま。
      access.holdRefresh!.complete();
      expect(await quiet, isFalse);
      await _settle();
      expect(c.repository!.snapshot, same(confirmed));
      expect(_kept(access)!.fullReadAt, renewed);
      expect(_kept(access)!.snapshot.stamps, access.stamps);
    });

    test('上限を超えるVaultになったら、残してあった内容を消す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(access.kept, isNotNull);
      for (var i = 0; i < 9; i++) {
        access.write('30_knowledge/big$i.md', 'x' * (1024 * 1024 - 1));
      }
      await c.reload();
      await _settle();
      expect(access.kept, isNull);
      expect(c.error, isNull);
    });

    test('Vaultを選び直したら、前のVaultの内容をすぐに消す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      expect(access.kept, isNotNull);
      // 架空サンプルは残さない。前のVaultの内容は、新しいVaultを読み始める前に消す。
      access.calls.clear();
      await c.useSample();
      expect(access.calls.take(2), ['deleteKept', 'readAll']);
      expect(access.kept, isNull);
      await _settle();
      expect(access.kept, isNull);
      expect(access.keptWrites, 1);
    });

    test('選び直したときに消せなかった内容は、次の起動で消す', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final first = _controller(access);
      await first.restore();
      await _settle();
      access.failDelete = true;
      await first.useSample();
      await _settle();
      // 消せなくても、選んだVaultの読み込みは続ける。
      expect(first.error, isNull);
      expect(first.repository, isNotNull);
      expect(access.kept, isNotNull);
      first.dispose();
      access.failDelete = false;
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      expect(c.location!.handle, 'sample');
      expect(access.kept, isNull);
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

    test('書き込みの途中で設定を外しても、消した後に残っていることにしない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location)
        ..holdWrite = Completer<void>();
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      // 書き込みが終わる前に設定を外す。消すのは、書き込みの後になる。
      expect(access.calls.last, 'writeKept');
      final off = c.setKeepSnapshot(false);
      access.holdWrite!.complete();
      await off;
      expect(access.kept, isNull);
      // 内容が変わらないまま設定を戻しても、残し直す。
      await c.reload();
      await c.setKeepSnapshot(true);
      await _settle();
      expect(_kept(access)!.snapshot.stamps, access.stamps);
    });

    test('消すのに時間がかかっている間に内容が入れ替わっても、残し直さない', () async {
      final access = KeepingAccess()
        ..states['settings.json'] = jsonEncode(_location);
      final c = _controller(access);
      addTearDown(c.dispose);
      await c.restore();
      await _settle();
      access.holdDelete = Completer<void>();
      final off = c.setKeepSnapshot(false);
      await pumpEventQueue();
      access.write('00_inbox/new.md', '新しいメモ');
      await c.reload();
      await _settle();
      access.holdDelete!.complete();
      await off;
      await _settle();
      expect(c.keepSnapshot, isFalse);
      expect(access.kept, isNull);
      expect(access.keptWrites, 1);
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
