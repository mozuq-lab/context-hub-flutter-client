import 'dart:async';

import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/dialogs/guide_dialog.dart' show loadGuide;
import 'package:context_hub_client/ui/look/facts.dart';
import 'package:context_hub_client/ui/look/marks.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/select.dart';
import 'package:context_hub_client/ui/notice_box.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, phone, startConfirm, text;
import 'confirm_vault.dart';
import 'layout_sweep.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show noticeText, passTime;
import 'policy_test.dart' show scopedFiles, scopedPolicyId;
import 'policy_views_test.dart' show folded;
import 'proposal_requests_test.dart' show request, withIndex;
import 'review_test.dart' show reviewFiles;
import 'unassigned_proposals_test.dart' show inboxFiles, leadOf;

/// 「候補の一覧」と、候補1件の詳細。
final _policy = scopedPolicyId;

/// 外した候補を、[count]件増やした見本。
Map<String, String> _manyDropped(int count) =>
    withIndex(reviewFiles(), (items) {
      final old = items.singleWhere((i) => i['title'] == '毎日すべてを削除する');
      for (var i = 1; i <= count; i++) {
        final id = 'CAN-01MATSH1413TNWEGH9AMF3${'$i'.padLeft(4, '0')}';
        items.add({
          ...old,
          'id': id,
          'path': '90_system/candidates/$id.md',
          'title': '外した候補$i',
        });
      }
    });

/// 一覧の行（上から順に、文と、添えた短い語）。
List<(String, String)> _rows(WidgetTester t) => [
  for (final row in t.widgetList<HubRow>(
    find.byType(HubRow, skipOffstage: false),
  ))
    (row.text, row.note!),
];

/// 候補[id]の行の、左の印。
T _mark<T extends Widget>(WidgetTester t, String id) => t.widget<T>(
  find.descendant(of: at('review-$id'), matching: find.byType(T)),
);

HubSelect<String?> _place(WidgetTester t) => t.widget(at('review-target'));

void main() {
  testWidgets('3つに分けて並べ、行には種類と様子だけを短く添える', (t) async {
    final (c, _) = await startConfirm(t, files: reviewFiles());
    await openDirect(t, 'candidates');
    expect(
      [
        for (final name in ['open', 'attention', 'history'])
          sectionCount(t, 'candidates-$name'),
      ],
      [4, 2, 2],
    );
    expect(_rows(t), [
      ('短い説明を好む', '好み'),
      ('同期とバックアップを分ける', '知識'),
      ('正本はMarkdownとする', '方針'),
      ('ノート管理の改善', 'プロジェクト案'),
      ('古い方針', '方針・古くなった候補'),
      ('候補の確認が必要です', '要確認・同期か形式を確かめてください'),
      ('毎日すべてを削除する', '知識・外しました'),
      ('原文を残す', '知識にしました・反映済み'),
    ]);
    // 読めない候補だけに、手当ての印を付ける。メモから拾った候補は点線、自分で作った候補は実線のひし形。
    final broken = c.review!.attention.last;
    expect(find.byType(AlertMark), findsOne);
    _mark<AlertMark>(t, broken.id);
    for (final item in c.review!.pendingRows) {
      expect(
        _mark<DiamondMark>(t, item.id).state,
        item.inputIds.isEmpty ? DiamondState.own : DiamondState.candidate,
        reason: item.title,
      );
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('狭い画面では、いま有効な方針を、前に決めたものの上に出す', (t) async {
    await startConfirm(t, size: phone, files: scopedFiles());
    await openDirect(t, 'candidates');
    expect(at('next-pane'), findsNothing);
    double top(String key) => t.getTopLeft(at(key)).dy;
    expect(top('candidates-open'), lessThan(top('confirm-policies')));
    expect(top('confirm-policies'), lessThan(top('candidates-history')));
    expect(sectionCount(t, 'confirm-policies'), 2);
    // 空の節（確かめが要るもの）は、見出しも出さない。
    expect(at('candidates-attention'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('前に決めたものは20件まで並べ、続きを開ける', (t) async {
    final (c, _) = await startConfirm(t, files: _manyDropped(23));
    await openDirect(t, 'candidates');
    final ids = [for (final item in c.review!.history) item.id];
    expect(ids, hasLength(25));
    await showInNext(t, at('candidates-history-more'));
    expect(at('review-${ids[19]}'), findsOne);
    expect(at('review-${ids[20]}'), findsNothing);
    await tapShown(t, at('candidates-history-more'));
    expect(at('review-${ids[20]}'), findsOne);
    await showInNext(t, at('review-${ids.last}'));
    expect(at('candidates-history-more'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('キーボードだけで、行を選んで詳細を開き、同じ行へ戻れる', (t) async {
    final (c, _) = await startConfirm(t, files: reviewFiles());
    await openDirect(t, 'candidates');
    final rows = c.review!.pendingRows;
    await focusOn(t, 'review-${rows[0].id}');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(focusedIn('review-${rows[1].id}'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(topTitle(t), '候補の詳細');
    expect(find.text(rows[1].claim), findsWidgets);
    await goBack(t);
    await t.pumpAndSettle();
    expect(topTitle(t), '候補の一覧');
    expect(focusedIn('review-${rows[1].id}'), isTrue);
    expect(t.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('答えを送った直後に出た「取り消す」には、続けて押した分が当たらない', (t) async {
    final (_, access) = await startConfirm(t, files: scopedFiles());
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-$_policy'));
    await choose(t, 'review-target', 'review-place-');
    final button = t.getCenter(at('review-approve'));
    await t.tapAt(button);
    await t.tapAt(button);
    await t.pump(const Duration(milliseconds: 60));
    final id = access.requests.keys.single, withdraw = at('pane-withdraw-$id');
    await t.tapAt(t.getCenter(withdraw));
    await settleRows(t);
    expect(access.requests.keys, [id]);
    expect(text(t, 'review-state'), '方針・答えは反映待ち');
    expect(waitingText(t), '答えは、まだ反映されていません。');
    expect(at('review-approve'), findsNothing);
    expect(at('review-target'), findsNothing);
    // 間を置けば取り消せて、選んだ場所のまま戻る。
    await tapShown(t, withdraw);
    await settleRows(t);
    expect(access.requests, isEmpty);
    expect(at('review-requested'), findsNothing);
    expect(_place(t).value, '');
    expect(t.takeException(), isNull);
  });

  testWidgets('「まだ有効」を送った直後に、位置のずれた「使うのをやめる」に当たらない', (t) async {
    final (c, access) = await startConfirm(t, files: scopedFiles());
    await openDirect(t, 'candidates');
    final item = c.review!.history.firstWhere((i) => i.keepable);
    await tapShown(t, at('review-${item.id}'));
    await tapShown(t, at('policy-keep'));
    await t.tapAt(t.getCenter(at('review-retire')));
    await t.pump(const Duration(milliseconds: 60));
    expect(at('confirm-action'), findsNothing);
    await settleRows(t);
    expect(access.sent.map((r) => r.meta['operation']), ['policy-keep']);
    expect(at('policy-keep'), findsNothing);
    // 間を置けば、押せる。
    await tapShown(t, at('review-retire'));
    expect(at('confirm-action'), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('決められない候補は、本体の言葉のままでなく、なぜかと次にすることを1度だけ言う', (t) async {
    final (c, _) = await startConfirm(t, files: reviewFiles());
    for (final (status, said) in [
      ('stale', 'もとのメモを、後から編集しています。編集した後の文から作った候補があれば、そちらで決めてください。'),
      ('unavailable', '候補か、そのもとになる記録を読めません。同期の途中なら、済んだ後に、もう一度確かめてください。'),
    ]) {
      final item = c.review!.attention.singleWhere((i) => i.status == status);
      await openDirect(t, 'candidates');
      await tapShown(t, at('review-${item.id}'));
      final notices = [
        for (final box in t.widgetList<NoticeBox>(find.byType(NoticeBox)))
          box.text,
      ];
      expect(notices.where((n) => n == said), hasLength(1), reason: status);
      expect(
        notices.toSet().intersection(item.warnings.toSet()),
        isEmpty,
        reason: status,
      );
      expect(at('review-approve'), findsNothing);
      await goBack(t);
      await t.pumpAndSettle();
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('先に確かめる設定のときだけ、送る前に聞く', (t) async {
    final (_, access) = await startConfirm(t, files: scopedFiles(), sure: true);
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-$_policy'));
    await tapShown(t, at('review-reject'));
    expect(find.text('「新しい採用候補」を、候補から外します。メモは残ります。'), findsOne);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    // やめた後は、待たずにもう一度押せる。
    await t.tap(at('review-approve'));
    await t.pumpAndSettle();
    expect(
      find.text('「新しい採用候補」を、「対象の例」で使います。合わなくなったら、いつでも使うのをやめられます。'),
      findsOne,
    );
    await t.tap(at('confirm-action'));
    await settleRows(t);
    expect(access.sent.single.meta['operation'], 'knowledge-approve');
    expect(at('review-requested'), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('読み込みを待つ間に「戻る」を押したら、戻った先に、確かめる画面を出さない', (t) async {
    final (c, access) = await startConfirm(t, files: scopedFiles(), sure: true);
    await openDirect(t, 'candidates');
    // 画面が閉じていく動きの途中に読み込みが終わるときと、閉じ終えてから終わるとき。
    for (final wait in const [500, 2000]) {
      await tapShown(t, at('review-$_policy'));
      access.delay = Duration(milliseconds: wait);
      final reading = c.reload();
      await t.tap(at('review-approve'));
      await passTime(t, const Duration(milliseconds: 300));
      await goBack(t);
      await passTime(t, Duration(milliseconds: wait));
      await reading;
      await t.pumpAndSettle();
      expect(at('confirm-action'), findsNothing, reason: '$wait');
      expect(topTitle(t), '候補の一覧', reason: '$wait');
      expect(access.requests, isEmpty, reason: '$wait');
      access.delay = Duration.zero;
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('読み込みを待つ間にVaultが切り替わったら、切り替えた先のVaultには送らない', (t) async {
    final (c, access) = await startConfirm(t, files: scopedFiles());
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-$_policy'));
    access.delay = const Duration(milliseconds: 300);
    unawaited(c.reload());
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(at('review-reject'));
    await t.pump();
    unawaited(c.activate(const VaultLocation('other', '別のVault')));
    await passTime(t, const Duration(seconds: 2));
    access.delay = Duration.zero;
    await t.pumpAndSettle();
    expect(noticeText(t), 'Vaultが切り替わったため、送っていません。一覧へ戻って、選び直してください。');
    expect(access.requests, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('「確認」で選んだ使う場所を詳細に引き継ぎ、詳細で選んだ場所も「確認」に残る', (t) async {
    final (c, _) = await startConfirm(t, files: reviewFiles());
    final item = c.review!.pending.firstWhere((i) => i.kind == 'decision'),
        project = c.review!.projects.single,
        picker = at('policy-place-${item.id}');
    await tapShown(t, at('confirm-group-policy'));
    await settleRows(t);
    await tapShown(t, picker);
    await t.tap(find.text('すべてのメモ').last);
    await t.pumpAndSettle();
    await tapShown(t, at('policy-more-${item.id}'));
    expect(_place(t).value, '');
    await choose(t, 'review-target', 'review-place-${project['id']}');
    await goBack(t);
    await settleRows(t);
    expect(
      find.descendant(
        of: picker,
        matching: find.text(project['title'] as String),
      ),
      findsOne,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('ほかの端末から、まとめた答えが届いたら、開いている案に、一緒に送ったことを出す', (t) async {
    final files = inboxFiles(),
        lead = leadOf(HubRepository(VaultSnapshot(files)).review);
    final (c, access) = await startConfirm(t, files: files);
    final member = c.review!.groupMembers(lead).first;
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-${lead.id}'));
    await tapShown(t, at('review-member-${member.id}'));
    expect(at('review-grouped'), findsOne);
    final sent = (await t.runAsync(
      () => request(1, lead, 'reject', covers: c.review!.groupMembers(lead)),
    ))!;
    access.files = {...access.files, sent.key: sent.value};
    await c.reload();
    await t.pumpAndSettle();
    expect(waitingText(t), '「${lead.title}」とまとめて送った答えは、まだ反映されていません。');
    // もう送った後なので、「この案だけに記録します」とは言わない。
    expect(at('review-grouped'), findsNothing);
    expect(at('review-reject'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('受け取られた答えは、依頼のファイルが残っていても、反映待ちと言わない', (t) async {
    final (c, access) = await startConfirm(t, files: scopedFiles());
    final item = c.review!.history.firstWhere(
      (i) => i.retirable && i.kind == 'decision',
    );
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-${item.id}'));
    await tapShown(t, at('review-retire'));
    await t.tap(at('confirm-action'));
    await settleRows(t);
    expect(at('review-retiring'), findsOne);
    // 本体が記録し、一覧を作り直した。依頼のファイルは、しばらく残る。
    access.files = withIndex(access.files, (items) {
      items.singleWhere((i) => i['id'] == item.id).addAll({
        'retired': true,
        'retiredAt': '2026-12-28T00:00:00.000Z',
      });
    });
    await c.reload();
    await t.pumpAndSettle();
    expect(access.requests, hasLength(1));
    expect(text(t, 'review-state'), '方針にしました・いまは使っていません');
    expect(at('review-retiring'), findsNothing);
    expect(at('review-retire'), findsNothing);
    expect(
      t.widget<HubFacts>(find.byType(HubFacts)).facts.map((f) => f.label),
      ['使う場所', 'やめた日'],
    );
    await goBack(t);
    await t.pumpAndSettle();
    expect(candidateNote(t, item.id), '方針にしました・いまは使っていません');
    expect(t.takeException(), isNull);
  });

  testWidgets('前の答えが受け付けられなかった候補には、一覧でも手当ての印を付ける', (t) async {
    final (c, access) = await startConfirm(t, files: scopedFiles());
    await openDirect(t, 'candidates');
    await tapShown(t, at('review-$_policy'));
    await tapShown(t, at('review-reject'));
    await settleRows(t);
    await goBack(t);
    await t.pumpAndSettle();
    expect(_mark<DiamondMark>(t, _policy).state, DiamondState.sent);
    access.refuse(access.requests.keys.single);
    await c.reload();
    await t.pumpAndSettle();
    _mark<AlertMark>(t, _policy);
    expect(candidateNote(t, _policy), '方針・前の答えは受け付けられませんでした');
    expect(t.takeException(), isNull);
  });

  testWidgets('使い方の「?」から、候補の決め方の説明を開ける', (t) async {
    await t.runAsync(() => loadGuide(rootBundle));
    await startConfirm(t, files: scopedFiles());
    await openDirect(t, 'candidates');
    for (final where in ['一覧', '詳細']) {
      if (where == '詳細') await tapShown(t, at('review-$_policy'));
      await tapShown(t, at('page-guide').hitTestable());
      expect(at('guide-dialog'), findsOne, reason: where);
      expect(find.text('プロジェクト案と方針の候補を決める'), findsWidgets, reason: where);
      await tapShown(t, at('dialog-close'));
    }
    expect(t.takeException(), isNull);
  });

  // どの種類の候補も、狭い画面・大きな文字で、はみ出さない。
  final vaults = <String, Map<String, String> Function()>{
    'ひととおり': reviewFiles,
    'まとめた案': inboxFiles,
    '有効な方針': scopedFiles,
    'ほぼ同じ候補': () => folded().$1,
    '長い名前': () => _long(confirmVault(long: true)),
  };
  for (final at in const <LayoutCase>[
    (width: 320, scale: 1.3),
    (width: 360, scale: 2.0),
    (width: 900, scale: 2.0),
    (width: 1280, scale: 1.3),
  ]) {
    for (final MapEntry(key: name, value: files) in vaults.entries) {
      testWidgets('幅${at.width.round()}・文字${at.scale}倍で、一覧と詳細がはみ出さない（$name）', (
        t,
      ) async {
        final sweep = LayoutSweep(t, at, vault: files());
        await sweep.run(() async {
          expect(await sweep.candidates(), greaterThan(2));
        });
      });
    }
  }
}

/// 候補の名前・内容・理由・別名を、どれも長くした見本。
Map<String, String> _long(Map<String, String> files) {
  const more = '、来年の春に向けて、いまの手順を1つずつ見直しながら、家族と相談して続けていくことにする';
  return withIndex(files, (items) {
    for (final item in items) {
      item['title'] = '${item['title']}$more';
      if ('${item['claim']}'.isNotEmpty) {
        item['claim'] = '${item['claim']}$more$more';
      }
      item['rationale'] = '続けて書いているため$more';
      if (item['kind'] == 'project') {
        item['aliases'] = ['春の計画$more', '見直し$more'];
      }
    }
  });
}
