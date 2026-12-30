import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_answers_test.dart' show said;
import 'confirm_page_test.dart' show at, decide, settleCard, text;
import 'confirm_vault.dart';
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart';
import 'related_test.dart' show draftText, questionPath;
import 'work_records_test.dart' show draftId;

/// 受け付けられなかったメモを「書き直す」とき、書き直した方を保存できるまで前の依頼を失わないことを確かめる。

/// ファイルを選べる端末。[kept]の依頼は、消せない。
class _FileAccess extends SeedAccess {
  _FileAccess(super.files);
  final kept = <String>{};
  @override
  bool get attachmentsSupported => true;
  @override
  Future<PickedAttachment?> pickAttachment() async =>
      const PickedAttachment('t1', '案内.pdf', 1500);
  @override
  Future<StagedAttachment> stageAttachment(
    VaultLocation l,
    String requestId,
    PickedAttachment file, {
    required int maxBytes,
  }) async => StagedAttachment(1500, 'a' * 64);
  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async => kept.contains(id)
      ? throw StateError('消せません。')
      : await super.withdrawRequest(l, id, expectedSha256);
}

/// 本体の設定で、さかのぼれる日数を[days]日にする。
Map<String, String> _backdate(Map<String, String> files, int days) => {
  ...files,
  intakeFeaturesPath: jsonEncode({
    ...jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>,
    'max_backdate_days': days,
  }),
};

/// 受け付けられなかったメモ[body]のカードを、「確認」に出す。
Future<(HubController, _FileAccess, String)> _start(
  WidgetTester t, {
  String body = '会場の下見に行く。昼からでも間に合う。',
  String? happenedOn,
  bool file = false,
}) async {
  t.view.physicalSize = const Size(1280, 2000);
  t.view.devicePixelRatio = 1;
  // 書いている文に近いメモが1件あるVault。
  final access = _FileAccess({
        ...confirmVault(),
        questionPath: fixtureFiles()[questionPath]!,
      }),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  // ファイルを添えられるのは、架空サンプルでないVaultだけ。
  await c.activate(const VaultLocation('vault', 'テスト'));
  await t.pumpAndSettle();
  await openPage(t, 'review');
  await settleRows(t);
  final sent = await c.save(
    CaptureDraft(
      operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c41',
      text: body,
      project: 'context-hub',
      happenedOn: happenedOn,
      reference: file,
      attachment: file ? const PickedAttachment('t0', '案内.pdf', 1500) : null,
      attachmentMaxBytes: 1 << 20,
    ),
  );
  access.refuse(sent.requestId);
  await c.reload();
  await settleCard(t);
  expect(text(t, 'confirm-kind'), startsWith('失敗'));
  return (c, access, sent.requestId);
}

Future<void> _open(WidgetTester t) async {
  await press(t, at('confirm-rewrite'));
  await settleRows(t);
}

Future<void> _close(WidgetTester t) async {
  await t.tap(find.text('フォームを閉じる'));
  await settleCard(t);
}

String _typed(WidgetTester t) =>
    t.widget<TextField>(at('memo-text')).controller!.text;

/// 保存できていない操作を破棄する。
Future<void> _discard(WidgetTester t) async {
  await press(t, at('discard-unsaved'));
  await settleRows(t);
  if (at('confirm-action').evaluate().isNotEmpty) {
    await press(t, at('confirm-action'));
    await settleRows(t);
  }
}

/// 書いている文に近い記録を開き、「また読む日」を付けて戻る。
Future<void> _revisitRelated(WidgetTester t) async {
  final open = find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('related-open-'),
  );
  await press(t, open.first);
  await settleRows(t);
  await press(t, at('revisit-set'));
  await t.enterText(at('revisit-on'), addScheduleDays(hubToday(), 30));
  await press(t, at('revisit-submit'));
  await settleRows(t);
  await t.pageBack();
  await t.pumpAndSettle();
}

void main() {
  testWidgets('書いている間に開いた記録で、ほかの依頼を保存しても、書き直していなければ、前の依頼を残す', (t) async {
    final (c, access, id) = await _start(t, body: draftText);
    await _open(t);
    await t.enterText(at('memo-text'), '$draftText\n');
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    await _revisitRelated(t);
    await t.enterText(at('memo-text'), '$draftText\n\n書きかけの続き。');
    await t.pumpAndSettle();
    await _close(t);
    // 「また読む日」の依頼は保存され、メモの依頼は、前のまま残る。
    expect(access.requests, hasLength(2));
    expect(access.requests, contains(id));
    expect(said('書き直して送った'), findsNothing);
    expect(at('confirm-rewrite'), findsOneWidget);
    // 書いた文も残り、続きから送れる。
    await _open(t);
    expect(_typed(t), '$draftText\n\n書きかけの続き。');
    await press(t, at('save-memo'));
    await settleRows(t);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests, isNot(contains(id)));
    expect(said('書き直して送った'), findsOneWidget);
    // 取り消せるのは、書き直したメモだけ。
    final memo = access.requests.entries
        .singleWhere((e) => parseMarkdown(e.value).body.contains('書きかけの続き'))
        .key;
    expect(at('answer-cancel-$memo'), findsOneWidget);
    expect(c.pending, isEmpty);
  });

  testWidgets('作業記録の下書きも、書いている間に開いた記録で保存した依頼は、答えに数えない', (t) async {
    final (_, access, id) = await _start(t);
    await decide(t, 'draft', 'draft-use-$draftId');
    await settleRows(t);
    await t.enterText(at('memo-text'), '$draftText\n');
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    await _revisitRelated(t);
    await _close(t);
    expect(access.requests, hasLength(2));
    expect(access.requests, contains(id));
    expect(said('メモにした'), findsNothing);
    expect(at('draft-use-$draftId'), findsOneWidget);
  });

  testWidgets('ファイルを添えた依頼は、選び直さずに書き直したら、ファイルごと残す', (t) async {
    final (_, access, id) = await _start(t, file: true);
    expect(parseMarkdown(access.requests[id]!).meta['attachment'], isNotNull);
    await _open(t);
    expect(
      find.descendant(
        of: at('capture-attachment-lost'),
        matching: find.textContaining('前の依頼に添えたファイル（案内.pdf）は、引き継げません'),
      ),
      findsOneWidget,
    );
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests, hasLength(2));
    expect(access.requests, contains(id));
    expect(noticeText(t), contains('添えたファイル（案内.pdf）があるので残しています'));
    expect(said('書き直して送った'), findsOneWidget);
    // もう一度開くと、前の依頼の文から書ける。
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    await press(t, at('capture-attach'));
    await settleRows(t);
    await press(t, at('save-memo'));
    await settleRows(t);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests, hasLength(2));
    expect(access.requests, isNot(contains(id)));
  });

  testWidgets('選び直したファイルは、保存できずに開き直すと、もう一度選んでもらう', (t) async {
    final (_, access, id) = await _start(t, file: true);
    await _open(t);
    await press(t, at('capture-attach'));
    await settleRows(t);
    expect(at('capture-attachment-lost'), findsNothing);
    access.full = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.full = false;
    await _open(t);
    // 保存できたかを確かめるまでは、ファイルを失ったとは言わない。
    expect(at('capture-attachment-lost'), findsNothing);
    await press(t, at('confirm-same'));
    await settleRows(t);
    await _discard(t);
    expect(at('capture-attachment-lost'), findsOneWidget);
    expect(access.requests.keys, [id]);
  });

  testWidgets('書きかけを残さない設定で保存できなくても、前の依頼の文から書き直せる', (t) async {
    final (c, access, id) = await _start(t);
    await c.drafts.setEnabled(false);
    await _open(t);
    access.full = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.full = false;
    // 別の画面で破棄したとき。
    await c.discardPending(c.pending.single.operationId);
    await t.pumpAndSettle();
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('draft-restored'), findsNothing);
    // この画面で破棄したとき。
    access.full = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.full = false;
    await _open(t);
    expect(_typed(t), isEmpty);
    await press(t, at('confirm-same'));
    await settleRows(t);
    await _discard(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(access.requests.keys, [id]);
  });

  testWidgets('書き直して保存した後、閉じる前にアプリが終わっても、送ってあると示して、前の依頼を片付ける', (t) async {
    final (_, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    expect(access.requests, hasLength(2));
    // 閉じずに、アプリを開き直す。
    await t.pumpWidget(const SizedBox());
    final again = HubController(access, sampleLoader: () async => access.files);
    addTearDown(again.dispose);
    await t.pumpWidget(ContextHubApp(controller: again));
    await t.pumpAndSettle();
    if (again.location?.handle != 'vault') {
      await again.activate(const VaultLocation('vault', 'テスト'));
      await t.pumpAndSettle();
    }
    await openPage(t, 'review');
    await settleCard(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。朝から。');
    expect(find.textContaining('もう書き直して、この端末に保存してあります'), findsOneWidget);
    expect(at('save-memo'), findsNothing);
    expect(at('confirm-same'), findsNothing);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.sent.single.body.trim(), '会場の下見に行く。朝から。');
    expect(access.requests, isNot(contains(id)));
    expect(said('書き直して送った'), findsOneWidget);
  });

  testWidgets('書き直した方を取り消した後は、前の依頼の文から書き直せる', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    // 前の依頼を消せない（端末の権限など）と、両方が残る。
    access.kept.add(id);
    await press(t, at('save-memo'));
    await settleRows(t);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests, hasLength(2));
    final other = access.requests.keys.singleWhere((k) => k != id);
    await c.withdrawRequest(other);
    await settleCard(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('「送ったものの一覧」で片付けても、書き直しかけの文を端末に残さない', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    await _close(t);
    expect(await c.drafts.read(c.draftKey(refused: id)!), isNotNull);
    await openPage(t, 'intake');
    await press(t, at('withdraw-$id'));
    await press(t, at('confirm-action'));
    await settleRows(t);
    expect(access.requests, isEmpty);
    expect(await c.drafts.read(c.draftKey(refused: id)!), isNull);
  });

  testWidgets('選べなくなった日付は、今日のことになると示す', (t) async {
    final day = addScheduleDays(hubToday(), -20);
    final (c, access, _) = await _start(t, happenedOn: day);
    // 本体の設定で、さかのぼれる日数が短くなった。
    access.files = _backdate(access.files, 7);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(
      t.widget<Text>(at('memo-happened-lost')).data,
      startsWith('選んでいた日付（$day）は、いまは選べません（7日前まで）。'),
    );
    await press(t, at('memo-happened-today'));
    expect(at('memo-happened-lost'), findsNothing);
  });
}
