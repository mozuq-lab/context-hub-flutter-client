import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 「送ったものの一覧」（いちばん下に、保存したものが反映されるまでの様子を並べる画面）。
const _seeds = [
  Seed('会場の見積もりを頼む'),
  Seed('参加者に案内を送る', day: 2),
  Seed('名札を印刷する', day: 3),
  Seed('冊子の色を決める', kind: SeedKind.question, day: 4),
];

const _long =
    '今朝の散歩で思いついた。発表の最初の1枚は、文字ではなく写真1枚にする。\n\n'
    '- 1枚目: 売り場の写真\n- 2枚目: 困っていること';

const _phone = Size(390, 844);

Finder at(String key) => find.byKey(Key(key));

var _ops = 0;

/// 本人のメモを送り、受付IDを返す。
Future<String> memo(HubController c, String text, {String? project}) async =>
    (await c.save(
      CaptureDraft(
        operationId:
            '0b9f5c1e-6c0a-4a52-9a35-${(++_ops).toString().padLeft(12, '0')}',
        text: text,
        kind: 'memo',
        project: project,
      ),
    )).requestId;

/// [index]番目の行を片付ける報告を送り、受付IDを返す。
Future<String> done(HubController c, int index) async =>
    (await c.requestItemResolution(
      _seeds[index].project,
      seedKey(_seeds, index),
      'resolve',
    )).requestId;

/// 片付ける報告[id]を、Mac miniが受け取ったことにする。
void take(SeedAccess access, String id, {int record = 1}) {
  final asked = parseMarkdown(access.requests[id]!).meta;
  access.accept(
    id,
    result: {
      'projectId': asked['project_id'],
      'itemKey': asked['item_key'],
      'action': asked['action'],
      'resolutionId': ulidId('RES', record),
    },
  );
}

/// まとまり[name]の件数。出ていなければnull。
int? count(WidgetTester t, String name) {
  final head = find.byWidgetPredicate(
    (w) => w is HubSection && w.key == Key(name),
  );
  return head.evaluate().isEmpty ? null : t.widget<HubSection>(head).count;
}

HubRow row(WidgetTester t, String id, {bool withdrawn = false}) =>
    t.widget<HubRow>(at(withdrawn ? 'withdrawn-$id' : 'intake-row-$id'));

void main() {
  Future<void> reload(WidgetTester t, HubController c) async {
    await c.reload();
    await settleRows(t);
  }

  group('一覧', () {
    testWidgets('手当て・反映待ち・取り消した・受け取られた、の順にまとめ、行を押すと中身が出る', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final taken = await done(c, 0);
      take(access, taken);
      final refused = await memo(c, '母の通院の日を確かめる。');
      access.refuse(refused);
      final gone = await done(c, 1);
      await c.withdrawRequest(gone);
      final waiting = await memo(c, _long);
      await openDirect(t, 'intake');
      double top(String key) => t.getTopLeft(at(key)).dy;
      expect(count(t, 'intake-trouble'), 1);
      expect(count(t, 'intake-waiting'), 1);
      expect(count(t, 'intake-withdrawn'), 1);
      expect(count(t, 'intake-taken'), 1);
      expect(
        [
          'intake-row-$refused',
          'intake-row-$waiting',
          'withdrawn-$gone',
          'intake-row-$taken',
        ].map(top),
        orderedEquals(
          [
            'intake-row-$refused',
            'intake-row-$waiting',
            'withdrawn-$gone',
            'intake-row-$taken',
          ].map(top).toList()..sort(),
        ),
      );
      // 行には、何の依頼かと、まとまりの名前だけでは分からない様子を添える。
      expect(row(t, refused).note, '受け付けられませんでした');
      expect(row(t, waiting).note, isNull);
      expect(row(t, taken).note, '完了');
      expect(row(t, gone, withdrawn: true).note, isNull);
      expect(
        row(t, refused).semanticLabel,
        startsWith('母の通院の日を確かめる。、受け付けられませんでした、今日 '),
      );
      expect(
        row(t, taken).semanticLabel,
        startsWith('会場の見積もりを頼む、完了、Mac miniが受け取り済み、今日 '),
      );
      // 何も選んでいない間は、行を押すと何ができるかを示す。
      expect(at('intake-help'), findsOneWidget);
      await openSent(t, waiting);
      expect(row(t, waiting).selected, isTrue);
      expect(at('intake-help'), findsNothing);
      // 長い文は全部を出し、同じ文を題に重ねない。
      expect(t.widget<SelectableText>(at('intake-words')).data, _long);
      expect(
        find.descendant(of: at('next-pane'), matching: find.text('メモ')),
        findsOneWidget,
      );
      expect(sentState(t), startsWith('Mac miniの受け取り待ち。\nこの端末に保存してあります。'));
      expect(t.takeException(), isNull);
    });

    testWidgets('まだ何も送っていなければ、そう示し、まとまりの見出しを出さない', (t) async {
      final (c, access) = await startNext(t, _seeds);
      access.files = {
        for (final MapEntry(:key, :value) in access.files.entries)
          if (!key.startsWith('Input/')) key: value,
      };
      await c.reload();
      await openDirect(t, 'intake');
      expect(c.repository!.intake, isEmpty);
      expect(at('intake-empty'), findsOneWidget);
      for (final name in ['trouble', 'waiting', 'withdrawn', 'taken']) {
        expect(count(t, 'intake-$name'), isNull);
      }
      expect(at('intake-archive-note'), findsNothing);
    });

    testWidgets('受け取られたものは20件ずつ出し、本体が古いものをまとめるなら、消えることを先に知らせる', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await done(c, 0), raw = access.requests.remove(id)!;
      // 同じ形の依頼を、25件受け取ったことにする。
      for (var i = 0; i < 25; i++) {
        final other = 'REQ-${i.toString().padLeft(32, '0')}';
        access.requests[other] = raw.replaceAll(id, other);
        take(access, other, record: i);
      }
      access.files = {
        ...access.files,
        intakeFeaturesPath: jsonEncode({
          ...jsonDecode(access.files[intakeFeaturesPath]!) as Map,
          'intake_archive': {'after_days': 45},
        }),
      };
      await c.reload();
      await openDirect(t, 'intake');
      expect(count(t, 'intake-taken'), 25);
      int shown() => find
          .byWidgetPredicate(
            (w) =>
                w is HubRow &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('intake-row-'),
            skipOffstage: false,
          )
          .evaluate()
          .length;
      expect(shown(), 20);
      await press(t, at('intake-taken-more'));
      expect(shown(), 25);
      expect(at('intake-taken-more'), findsNothing);
      await showInNext(t, at('intake-archive-note'));
      expect(
        t.widget<PhraseText>(at('intake-archive-note')).data,
        startsWith('受け取られてから45日を過ぎたものは'),
      );
    });

    testWidgets('取り消した依頼は新しい5件を出し、間に合わなかったものは古くても畳まない', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final late = await done(c, 0), raw = access.requests[late]!;
      await c.withdrawRequest(late);
      final ids = <String>[];
      for (var i = 0; i < 7; i++) {
        final id = await memo(c, 'やめたメモ$i');
        await c.withdrawRequest(id);
        ids.add(id);
      }
      await openDirect(t, 'intake');
      expect(count(t, 'intake-withdrawn'), 8);
      int shown() => find
          .byWidgetPredicate(
            (w) =>
                w is HubRow &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('withdrawn-'),
          )
          .evaluate()
          .length;
      expect(shown(), 5);
      expect(at('withdrawn-${ids.last}'), findsOneWidget);
      expect(at('withdrawn-$late'), findsNothing);
      // 先に受け取られていたと分かったら、いちばん古くても見えるところに出す。
      access.requests[late] = raw;
      access.accept(late);
      access.requests.remove(late);
      await reload(t, c);
      expect(shown(), 8);
      expect(row(t, late, withdrawn: true).note, '取り消しが間に合いませんでした');
      expect(t.takeException(), isNull);
    });
  });

  group('取り消す', () {
    testWidgets('印だけの依頼はすぐに取り消し、右の欄は、取り消した依頼の中身に替わる', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await done(c, 0);
      await openDirect(t, 'intake');
      await openSent(t, id);
      expect(sentState(t), contains('それまでは、取り消せます。'));
      await press(t, at('withdraw-$id'));
      expect(at('confirm-action'), findsNothing);
      expect(access.requests, isEmpty);
      expect(noticeText(t), '「会場の見積もりを頼む」を取り消しました。');
      expect(at('intake-row-$id'), findsNothing);
      expect(row(t, id, withdrawn: true).selected, isTrue);
      expect(at('withdraw-$id'), findsNothing);
      expect(sentState(t), startsWith('Mac miniが先に受け取っていたら、'));
      expect(t.takeException(), isNull);
    });

    testWidgets('書いた文のある依頼は確かめてから取り消し、やめれば何も変えない', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await memo(c, _long);
      await openDirect(t, 'intake');
      await openSent(t, id);
      await press(t, at('withdraw-$id'));
      expect(find.text('取り消しますか'), findsOneWidget);
      await press(t, find.text('やめる'));
      expect(access.requests.keys, [id]);
      expect(at('intake-words'), findsOneWidget);
      await press(t, at('withdraw-$id'));
      await press(t, at('confirm-action'));
      expect(access.requests, isEmpty);
      expect(row(t, id, withdrawn: true).selected, isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('狭い画面では、下から出る面に出し、取り消せたら面を閉じる', (t) async {
      final (c, access) = await startNext(t, _seeds, size: _phone);
      final id = await memo(c, '帰りに牛乳を買う。');
      await openDirect(t, 'intake');
      expect(at('intake-help'), findsNothing);
      await openSent(t, id);
      expect(at('next-sheet'), findsOneWidget);
      await press(t, at('withdraw-$id'));
      await press(t, find.text('やめる'));
      expect(at('next-sheet'), findsOneWidget);
      await press(t, at('withdraw-$id'));
      await press(t, at('confirm-action'));
      expect(at('next-sheet'), findsNothing);
      expect(access.requests, isEmpty);
      expect(topTitle(t), '送ったものの一覧');
      expect(at('withdrawn-$id'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('ほかの端末から送ったものは、取り消せないと示す', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await memo(c, '冷蔵庫の中身を見る。'),
          raw = access.requests.remove(id)!,
          other = id.replaceRange(id.length - 1, null, 'F');
      access.files = {
        ...access.files,
        'Input/$other.md': raw.replaceAll(id, other),
      };
      await c.reload();
      await openDirect(t, 'intake');
      expect(row(t, other).note, 'ほかの端末から');
      await openSent(t, other);
      expect(at('withdraw-$other'), findsNothing);
      expect(sentState(t), endsWith('ここからは取り消せません。'));
    });

    testWidgets('受け取られていた依頼のファイルが残っていれば、2つの行を、それぞれの中身で開く', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await done(c, 0), raw = access.requests[id]!;
      await c.withdrawRequest(id);
      // 取り消す前にMac miniが受け取っていて、同期でファイルも戻ってきた。
      access.requests[id] = raw;
      take(access, id);
      await c.reload();
      await openDirect(t, 'intake');
      expect(at('intake-row-$id'), findsOneWidget);
      expect(at('withdrawn-$id'), findsOneWidget);
      await openSent(t, id);
      expect(row(t, id).selected, isTrue);
      expect(row(t, id, withdrawn: true).selected, isFalse);
      expect(sentState(t), startsWith('Mac miniが受け取り済み。'));
      await openSent(t, id, withdrawn: true);
      expect(row(t, id).selected, isFalse);
      expect(row(t, id, withdrawn: true).selected, isTrue);
      expect(sentState(t), startsWith('取り消しが間に合いませんでした。'));
      expect(t.takeException(), isNull);
    });
  });

  group('うまくいかなかったもの', () {
    testWidgets('次にすることを示し、「確認」の先頭の手当てへ移れる', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await memo(c, '母の通院の日を確かめる。');
      access.refuse(id);
      await c.reload();
      await openDirect(t, 'intake');
      await openSent(t, id);
      expect(sentState(t), startsWith('受け付けられませんでした。\n'));
      expect(sentState(t), contains('要らなければ、「片付ける」で消せます。'));
      await press(t, at('intake-confirm'));
      await settleRows(t);
      expect(topTitle(t), '確認');
      expect(cardTitle(t), contains('母の通院の日を確かめる。'));
      expect(t.takeException(), isNull);
    });

    testWidgets('同期の競合は、待って読み直すことを示し、取り消す・片付けるは出さない', (t) async {
      final (c, access) = await startNext(t, _seeds);
      final id = await done(c, 0);
      access.refuse(id, conflict: true);
      await c.reload();
      await openDirect(t, 'intake');
      expect(row(t, id).note, '完了・同期が競合しています');
      await openSent(t, id);
      expect(sentState(t), contains('同期が終わるのを待って、読み直してください。'));
      expect(at('withdraw-$id'), findsNothing);
      expect(at('intake-confirm'), findsNothing);
    });
  });

  group('保存を確かめていない操作', () {
    testWidgets('一覧の先頭に出し、確かめ直すと、待っているものに替わる', (t) async {
      final (c, access) = await startNext(t, _seeds);
      access.unsure = true;
      final id = await memo(c, '帰りに牛乳を買う。');
      await c.reload();
      await openDirect(t, 'intake');
      expect(find.text('保存を確かめていない操作'), findsOneWidget);
      expect(at('pending-discard-$id'), findsNothing);
      expect(row(t, id).note, '保存を確かめていません');
      await openSent(t, id);
      expect(at('withdraw-$id'), findsNothing);
      expect(sentState(t), contains('一覧の上の「同じ操作を確認」を押してください。'));
      await press(t, at('pending-confirm-$id'));
      expect(noticeText(t), startsWith('まだ保存を確かめられません。'));
      access.unsure = false;
      await press(t, at('pending-confirm-$id'));
      expect(noticeText(t), 'この端末に保存されています。');
      expect(find.text('保存を確かめていない操作'), findsNothing);
      expect(row(t, id).note, isNull);
      expect(at('withdraw-$id'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('届いた記録を開き、「戻る」で、開いていた行に戻る', (t) async {
    final (c, access) = await startNext(t, _seeds);
    final id = await memo(c, '会場は駅の近くがいい。');
    access.accept(id, input: seedInput(1));
    await c.reload();
    await openDirect(t, 'intake');
    final record = c.repository!.inputOfRequest(id)!;
    expect(record.sourceId, seedInput(1));
    await openSent(t, id);
    await press(t, at('intake-record'));
    await settleRows(t);
    expect(recordPage, findsOneWidget);
    await t.binding.handlePopRoute();
    await settleRows(t);
    expect(topTitle(t), '送ったものの一覧');
    expect(row(t, id).selected, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('キーボードだけで、行を開き、取り消し、閉じられる', (t) async {
    final (c, access) = await startNext(t, _seeds);
    final id = await memo(c, '帰りに牛乳を買う。');
    await openDirect(t, 'intake');
    await focusOn(t, 'intake-row-$id');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(at('intake-request'), findsOneWidget);
    await focusOn(t, 'withdraw-$id');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    // 確かめる画面でやめたら、押したボタンに戻る。
    expect(find.text('取り消しますか'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('取り消しますか'), findsNothing);
    expect(focusedIn('withdraw-$id'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    await focusOn(t, 'confirm-action');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleRows(t);
    expect(access.requests, isEmpty);
    // 押したボタンがなくなっても、同じ欄の「閉じる」に止まっている。
    expect(focusedIn('pane-close'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(at('intake-request'), findsNothing);
    expect(focusedIn('withdrawn-$id'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(topTitle(t), '送ったものの一覧');
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
