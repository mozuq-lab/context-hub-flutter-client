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

/// 本体が、依頼の欄[fields]に対応していないことにする。
Map<String, String> _without(Map<String, String> files, List<String> fields) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  return {
    ...files,
    intakeFeaturesPath: jsonEncode({
      ...features,
      'capture_fields': [
        for (final f in features['capture_fields'] as List)
          if (!fields.contains(f)) f,
      ],
    }),
  };
}

/// 受け付けられなかったメモ[body]のカードを、「確認」に出す。[daysAgo]日前に書いたことにできる。
Future<(HubController, _FileAccess, String)> _start(
  WidgetTester t, {
  String body = '会場の下見に行く。昼からでも間に合う。',
  String? happenedOn,
  String? title,
  bool file = false,
  String project = 'context-hub',
  int daysAgo = 0,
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
  const op = '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c41';
  final sent = await c.save(
    CaptureDraft(
      operationId: op,
      text: body,
      project: project,
      happenedOn: happenedOn,
      reference: file || title != null,
      referenceTitle: title,
      attachment: file ? const PickedAttachment('t0', '案内.pdf', 1500) : null,
      attachmentMaxBytes: 1 << 20,
    ),
  );
  if (daysAgo > 0) {
    final at = DateTime.now()
            .toUtc()
            .subtract(Duration(days: daysAgo))
            .toIso8601String(),
        doc = parseMarkdown(access.requests[sent.requestId]!),
        raw = encodePacket({...doc.meta, 'occurred_at': at}, doc.body);
    access.requests[sent.requestId] = raw;
    access.states['$op.json'] = jsonEncode({
      ...jsonDecode(access.states['$op.json']!) as Map<String, dynamic>,
      'rawHash': digest(raw),
      'occurredAt': at,
    });
  }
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

/// 画面の[key]に出ている知らせ。
String _notice(WidgetTester t, String key) => t
    .widgetList<Text>(find.descendant(of: at(key), matching: find.byType(Text)))
    .map((w) => w.data)
    .join();

/// 保存できたか確かめられないまま閉じる。
Future<void> _uncertain(WidgetTester t, _FileAccess access) async {
  access.full = true;
  await press(t, at('save-memo'));
  await settleRows(t);
  await _close(t);
  access.full = false;
}

/// 保存して閉じ、送った依頼の先頭の項目を返す。
Future<Map<String, dynamic>> _send(
  WidgetTester t,
  _FileAccess access,
  String id,
) async {
  await press(t, at('save-memo'));
  await settleRows(t);
  await t.tap(find.text('閉じる'));
  await settleCard(t);
  final (key: _, :value) = access.requests.entries
      .map((e) => (key: e.key, value: e.value))
      .singleWhere((e) => e.key != id);
  return parseMarkdown(value).meta;
}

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

  testWidgets('ファイルを添えた依頼は、選び直さずに書き直したら、片付けずに残す', (t) async {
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
    expect(noticeText(t), contains('添えていたファイル（案内.pdf）を選び直していないので、前の依頼は残しています'));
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

  for (final (name, elsewhere) in const [('この画面で', false), ('「反映待ち」で', true)]) {
    testWidgets('書きかけを残さない設定で、開き直して$name破棄したら、前の依頼の内容に戻し、直した内容が残っていないと示す', (
      t,
    ) async {
      final day = addScheduleDays(hubToday(), -3);
      final (c, access, id) = await _start(t, happenedOn: day, title: '下見の案内');
      await c.drafts.setEnabled(false);
      await _open(t);
      await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
      await t.enterText(at('capture-reference-title'), '新しい案内');
      await press(t, at('memo-happened-today'));
      await press(t, find.byType(DropdownButtonFormField<String>));
      await t.tap(find.text('庭の手入れ').last);
      await settleRows(t);
      await _uncertain(t, access);
      if (elsewhere) {
        await c.discardPending(c.pending.single.operationId);
        await t.pumpAndSettle();
      }
      await _open(t);
      if (!elsewhere) {
        // 確かめている間は、残っていないものを、残っているようには見せない。
        expect(_typed(t), isEmpty);
        expect(_notice(t, 'draft-restored'), contains('書いた内容は、この端末に残っていません'));
        await press(t, at('confirm-same'));
        await settleRows(t);
        expect(find.textContaining('書いた内容は残ります'), findsNothing);
        expect(find.textContaining('書いた内容を残したまま'), findsNothing);
        await _discard(t);
      }
      expect(at('draft-restored'), findsNothing);
      expect(
        _notice(t, elsewhere ? 'draft-not-kept' : 'memo-split-info'),
        '直した内容は、この端末に残っていません。前の依頼の内容に戻しました。',
      );
      expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
      expect(
        t.widget<TextField>(at('capture-reference-title')).controller!.text,
        '下見の案内',
      );
      final sent = await _send(t, access, id);
      expect(access.requests, isNot(contains(id)));
      expect(sent['happened_on'], day);
      expect(sent['reference'], isTrue);
      expect(sent['reference_title'], '下見の案内');
      expect(sent['project'], 'context-hub');
    });
  }

  testWidgets('書きかけを残さない設定の、ふつうのメモを破棄したら、書いた内容が残っていないと示す', (t) async {
    final (c, access, _) = await _start(t);
    await c.drafts.setEnabled(false);
    await press(t, at('new-memo'));
    await settleRows(t);
    await t.enterText(at('memo-text'), '買い物の帰りに寄る。');
    await press(t, find.byType(DropdownButtonFormField<String>));
    await t.tap(find.text('庭の手入れ').last);
    await settleRows(t);
    await _uncertain(t, access);
    await press(t, at('new-memo'));
    await settleRows(t);
    await press(t, at('confirm-same'));
    await settleRows(t);
    await _discard(t);
    expect(_typed(t), isEmpty);
    expect(_notice(t, 'memo-split-info'), '書いた内容は、この端末に残っていません。');
    // 端末に残っていたプロジェクトは、そのまま。
    expect(find.text('庭の手入れ'), findsWidgets);
  });

  testWidgets('本体が対応していない日付や資料の名前は、引き継げないと示す', (t) async {
    final day = addScheduleDays(hubToday(), -3);
    final (c, access, _) = await _start(
      t,
      happenedOn: day,
      title: '下見の案内',
      file: true,
    );
    access.files = _without(access.files, [
      'happened_on',
      'reference',
      'reference_title',
      'attachment',
    ]);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(
      _notice(t, 'rewrite-not-carried'),
      '前の依頼の日付（$day）・資料の印と名前（下見の案内）・ファイル（案内.pdf）は、いまは引き継げません。'
      'このまま送ると、付けずに送ります。',
    );
  });

  testWidgets('なくなったプロジェクトは、引き継げないと示し、選び直すと消える', (t) async {
    final (c, access, id) = await _start(t, project: 'garden');
    access.files = {
      for (final e in access.files.entries)
        if (!e.key.contains('garden')) e.key: e.value,
    };
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(
      _notice(t, 'rewrite-not-carried'),
      startsWith('前の依頼のプロジェクトは、いまは引き継げません。'),
    );
    await press(t, find.byType(DropdownButtonFormField<String>));
    await t.tap(find.text('案内の冊子').last);
    await settleRows(t);
    expect(at('rewrite-not-carried'), findsNothing);
    expect((await _send(t, access, id))['project'], 'context-hub');
  });

  testWidgets('前の日に書いたメモは、書いた日のこととして書き直す', (t) async {
    final (_, access, id) = await _start(t, daysAgo: 2);
    await _open(t);
    final day = addScheduleDays(hubToday(), -2);
    expect(t.widget<ChoiceChip>(at('memo-happened-$day')).selected, isTrue);
    expect((await _send(t, access, id))['happened_on'], day);
  });

  testWidgets('今日書いたメモは、今日のこととして書き直す', (t) async {
    final (_, access, id) = await _start(t);
    await _open(t);
    expect(t.widget<ChoiceChip>(at('memo-happened-today')).selected, isTrue);
    expect(await _send(t, access, id), isNot(contains('happened_on')));
  });

  testWidgets('書き直しかけの文があるまま片付けるときは、その文も消えると聞く', (t) async {
    final (_, access, id) = await _start(t);
    const also = '「書き直す」で書きかけた文も消えます';
    await press(t, at('confirm-clear'));
    await settleRows(t);
    expect(find.textContaining('書いた文や添えたファイルも消えます'), findsOneWidget);
    expect(find.textContaining(also), findsNothing);
    await t.tap(find.text('やめる'));
    await settleRows(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    await _uncertain(t, access);
    await press(t, at('confirm-clear'));
    await settleRows(t);
    expect(find.textContaining(also), findsOneWidget);
    await press(t, at('confirm-action'));
    await settleRows(t);
    expect(access.requests, isNot(contains(id)));
  });

  testWidgets('書きかけを残さない設定で、開き直してから破棄しても、添えていたファイルを選び直してもらう', (t) async {
    final (c, access, id) = await _start(t, file: true);
    await c.drafts.setEnabled(false);
    await _open(t);
    access.full = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.full = false;
    await _open(t);
    await press(t, at('confirm-same'));
    await settleRows(t);
    await _discard(t);
    expect(
      find.descendant(
        of: at('capture-attachment-lost'),
        matching: find.textContaining('前の依頼に添えたファイル（案内.pdf）は、引き継げません'),
      ),
      findsOneWidget,
    );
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

  testWidgets('閉じる前にアプリが終わった後に開くと、送ったとおりの日付と資料の名前を見せ、ファイルのある前の依頼は残すと示す', (
    t,
  ) async {
    final (_, access, id) = await _start(
      t,
      happenedOn: addScheduleDays(hubToday(), -3),
      title: '下見の案内',
      file: true,
    );
    await _open(t);
    final day = addScheduleDays(hubToday(), -1);
    await press(t, at('memo-happened-$day'));
    await t.enterText(at('capture-reference-title'), '新しい案内');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    // 閉じずに、アプリを開き直す。
    await t.pumpWidget(const SizedBox());
    final again = HubController(access, sampleLoader: () async => access.files);
    addTearDown(again.dispose);
    await t.pumpWidget(ContextHubApp(controller: again));
    await t.pumpAndSettle();
    await openPage(t, 'review');
    await settleCard(t);
    await _open(t);
    expect(find.textContaining('もう書き直して、この端末に保存してあります'), findsOneWidget);
    expect(find.textContaining('前の依頼は残します'), findsOneWidget);
    expect(find.textContaining('前の依頼を片付けます'), findsNothing);
    expect(t.widget<ChoiceChip>(at('memo-happened-$day')).selected, isTrue);
    expect(
      t.widget<TextField>(at('capture-reference-title')).controller!.text,
      '新しい案内',
    );
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests, contains(id));
    expect(access.requests, hasLength(2));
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
      startsWith('前の依頼の日付（$day）は、いまは選べません（7日前まで）。'),
    );
    await press(t, at('memo-happened-today'));
    expect(at('memo-happened-lost'), findsNothing);
  });
}
