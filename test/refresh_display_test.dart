import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

class _PartialAccess extends SeedAccess {
  _PartialAccess(super.files);
  String? warning;

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    final snapshot = await super.readSnapshot(location);
    return VaultSnapshot(snapshot.files, warnings: [?warning]);
  }
}

void main() {
  const seeds = [Seed('会場を予約する')];
  final refresh = find.byTooltip('表示を更新');

  for (final (size, platform) in const [
    (Size(360, 800), TargetPlatform.android),
    (Size(900, 800), TargetPlatform.macOS),
    (Size(1280, 800), TargetPlatform.macOS),
  ]) {
    testWidgets('主な画面から1回で表示を更新できる（幅${size.width}）', (t) async {
      final (_, access) = await startNext(t, seeds, size: size);
      for (final page in hubMainPages) {
        await openPage(t, page);
        final reads = access.reads;
        expect(refresh.hitTestable(), findsOne, reason: page);
        expect(
          find.semantics.byPredicate(
            (n) =>
                n.flagsCollection.isButton &&
                (n.label == '表示を更新' || n.tooltip == '表示を更新'),
          ),
          findsOne,
          reason: page,
        );
        if (platform == TargetPlatform.android) {
          final size = t.getSize(refresh);
          expect(size.shortestSide, greaterThanOrEqualTo(48));
        }
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(access.reads, reads + 1, reason: page);
        expect(find.text('表示を更新しました。'), findsOne);
        expect(access.sent, isEmpty);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('一部を読めなかったときは、更新の案内で知らせる', (t) async {
    final access = _PartialAccess(nextVault(seeds));
    await startNext(t, seeds, using: access);
    access.warning = 'ファイルを読み込めませんでした。';
    await t.tap(refresh);
    await t.pumpAndSettle();
    expect(find.text('読めた記録だけで表示を更新しました。'), findsOne);
    expect(find.text('表示を更新しました。'), findsNothing);
    access.warning = snapshotLimitWarningPrefix;
    await t.tap(refresh);
    await t.pumpAndSettle();
    expect(find.text('読み込みの上限まで表示を更新しました。読めていない記録があります。'), findsOne);
  });

  testWidgets('読み込み中は重ねて更新せず、失敗しても前の表示と書きかけを残す', (t) async {
    final (c, access) = await startNext(t, seeds, size: const Size(390, 844));
    final draft = find.byKey(const Key('next-quick-add'));
    await t.enterText(draft, '片付けの手順');
    await t.pumpAndSettle();
    access.broken = true;
    access.delay = const Duration(seconds: 1);
    final reads = access.reads;
    await t.tap(refresh);
    await t.pump();
    final busy = find.byTooltip('表示を更新しています…');
    expect(busy, findsOne);
    await t.tap(busy);
    await t.pumpAndSettle();
    expect(access.reads, reads + 1);
    expect(c.error, isNotNull);
    expect(find.byKey(const Key('notice-reload')), findsOne);
    expect(find.text('表示を更新できませんでした。'), findsOne);
    expect(find.text('会場を予約する'), findsOne);
    expect(find.text('片付けの手順'), findsOne);
    access.broken = false;
    access.files = nextVault(const [Seed('招待状を書く')]);
    await t.tap(refresh);
    await t.pumpAndSettle();
    expect(c.error, isNull);
    expect(find.text('表示を更新しました。'), findsOne);
    expect(find.text('招待状を書く'), findsOne);
    expect(find.text('片付けの手順'), findsOne);
    expect(access.sent, isEmpty);
  });
}
