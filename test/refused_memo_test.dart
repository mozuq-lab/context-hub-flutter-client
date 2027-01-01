import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/parts.dart' show HubAlertDialog;
import 'package:context_hub_client/ui/undo.dart' show wordsKept;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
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

/// ファイルを選べる端末。[kept]の依頼は消せず、[hidden]の依頼は一覧に載らない（そのファイルだけを読めないとき）。
class _FileAccess extends SeedAccess {
  _FileAccess(super.files);
  final kept = <String>{}, hidden = <String>{};

  /// 一覧には載るが、1件ずつは読めない依頼。
  final unreadable = <String>{};

  /// 消すように頼むと、返事だけが切れる依頼。[reconnect]するまで、消えたか分からないものとして、一覧にも残る（iPad版と同じ）。
  final lost = <String>{};
  final _unsure = <String, String>{};

  /// つながり直し、頼んだとおりに消えていたと分かる。
  void reconnect() {
    lost.clear();
    _unsure.clear();
  }

  /// 消せない依頼を、消そうとした回数。
  int refusals = 0;

  /// 依頼を消すのにかかる時間。
  Duration slow = Duration.zero;

  /// 取り消しの記録だけを書けない。
  bool failWithdrawn = false;

  /// 書き直しの印を、付けることも外すこともできない（保存の記録を書けない）。
  bool keepMark = false;

  /// 依頼を消した直後の読み直しだけに失敗する。
  bool failRefresh = false;
  bool _failNext = false;

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (failWithdrawn && name == 'withdrawn.json' ||
        keepMark &&
            states[name] != null &&
            states[name]!.contains('"replaces"') !=
                raw.contains('"replaces"')) {
      throw StateError('端末の空きがありません。');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async {
    if (_failNext) {
      _failNext = false;
      throw StateError('Vaultを読めません。');
    }
    return await super.refreshSnapshot(location, previous);
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      unreadable.contains(id) || _unsure.containsKey(id)
      ? throw StateError('Vaultを読めません。')
      : await super.readRequest(l, id);

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async =>
      VaultSnapshot({
        for (final e in (await super.readSnapshot(location)).files.entries)
          if (!hidden.any((id) => e.key == 'Input/$id.md')) e.key: e.value,
        for (final e in _unsure.entries) 'Input/${e.key}.md': e.value,
      });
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
  ) async {
    if (slow > Duration.zero) await Future<void>.delayed(slow);
    if (kept.contains(id)) {
      refusals++;
      throw StateError('消せません。');
    }
    final raw = requests[id],
        done = await super.withdrawRequest(l, id, expectedSha256);
    if (lost.contains(id)) {
      if (raw != null) _unsure[id] = raw;
      throw StateError('返事が途中で切れました。');
    }
    _failNext = failRefresh;
    return done;
  }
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

/// 受け付けられなかったメモ[body]のカードを、「確認」に出す。[daysAgo]日前に書いたことにできる。[refuse]がfalseなら、まだ断られて
/// いない。
Future<(HubController, _FileAccess, String)> _start(
  WidgetTester t, {
  String body = '会場の下見に行く。昼からでも間に合う。',
  String? happenedOn,
  String? title,
  bool file = false,
  String project = 'context-hub',
  int daysAgo = 0,
  bool refuse = true,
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
  if (refuse) {
    access.refuse(sent.requestId);
    await c.reload();
    await settleCard(t);
    expect(text(t, 'confirm-kind'), startsWith('失敗'));
  }
  return (c, access, sent.requestId);
}

Future<void> _open(WidgetTester t) async {
  await press(t, at('confirm-rewrite'));
  await settleRows(t);
}

/// 面を閉じる（残さない設定で、保存できていなければ、消してよいかを聞かれる）。
Future<void> _close(WidgetTester t) async {
  await closeWrite(t);
  if (at('write-lose').evaluate().isNotEmpty) await press(t, at('write-lose'));
  await settleCard(t);
}

String _typed(WidgetTester t) =>
    t.widget<TextField>(at('memo-text')).controller!.text;

/// 画面の[key]に出ている知らせ。
String _notice(WidgetTester t, String key) => t.widget<WriteNote>(at(key)).text;

/// 「ほか」から、ファイルを選んで添える。
Future<void> _attach(WidgetTester t) async {
  await openWriteMore(t);
  await press(t, at('capture-attach'));
  await settleRows(t);
}

/// 書く面のプロジェクトを、[title]にする。
Future<void> _place(WidgetTester t, String title) async {
  await press(t, at('memo-project'));
  await t.tap(find.text(title).last);
  await settleRows(t);
}

/// 「ほか」の「いつのこと」で、その日を選んであるか。
Future<bool> _on(WidgetTester t, String day) async {
  await openWriteMore(t);
  return t.widget<ChoiceChip>(at('memo-happened-$day')).selected;
}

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

/// 「会場の下見に行く。朝から。」と書き直して保存する。[close]なら、閉じるところまで。書き直した方の受付IDを返す。
Future<String> _save(
  WidgetTester t,
  _FileAccess access, {
  bool close = true,
}) async {
  await _open(t);
  await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
  await t.pumpAndSettle();
  final before = {...access.requests.keys};
  await press(t, at('save-memo'));
  await settleRows(t);
  if (close) await settleCard(t);
  return access.requests.keys.singleWhere((id) => !before.contains(id));
}

/// 書き直しを送った操作[op]の、保存の記録と書きかけを、v0.10.0が残した形にする（保存の記録に印がなく、書きかけに操作が残る）。
Future<void> _asOld(
  HubController c,
  _FileAccess access,
  String id,
  String op,
) async {
  access.states['$op.json'] = jsonEncode(
    jsonDecode(access.states['$op.json']!) as Map
      ..remove('replaces')
      ..remove('leaves'),
  );
  await c.drafts.write(
    c.draftKey(refused: id)!,
    WritingDraft(
      text: '会場の下見に行く。朝から。',
      project: 'context-hub',
      operationId: op,
      updatedAt: DateTime.now(),
    ),
  );
}

/// 閉じずに、アプリを開き直す（「確認」を開いたところまで）。
Future<HubController> _again(WidgetTester t, _FileAccess access) async {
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
  return again;
}

/// 書いている文に近い記録を開き、「また読む日」を付けて戻る。
Future<void> _revisitRelated(WidgetTester t) async {
  await press(t, at('related-fold'));
  final open = find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('related-open-'),
  );
  await press(t, open.first);
  await settleRows(t);
  await pressRecordMore(t, 'revisit-set');
  await t.enterText(at('revisit-on'), addScheduleDays(hubToday(), 30));
  await press(t, at('revisit-submit'));
  await settleRows(t);
  await goBack(t);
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
    await settleCard(t);
    expect(access.requests, hasLength(2));
    expect(access.requests, contains(id));
    expect(noticeText(t), contains('添えていたファイル（案内.pdf）を選び直していないので、前の依頼は残しています'));
    expect(said('書き直して送った'), findsOneWidget);
    // もう一度開くと、もう送ってあると示して、前の依頼の文から書ける。
    await _open(t);
    expect(at('rewrite-sent'), findsOneWidget);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    await _attach(t);
    await press(t, at('save-memo'));
    await settleRows(t);
    await settleCard(t);
    expect(access.requests, hasLength(2));
    expect(access.requests, isNot(contains(id)));
  });

  testWidgets('選び直したファイルは、保存できずに開き直すと、もう一度選んでもらう', (t) async {
    final (_, access, id) = await _start(t, file: true);
    await _open(t);
    await _attach(t);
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
      await openWriteMore(t);
      await t.enterText(at('capture-reference-title'), '新しい案内');
      await press(t, at('memo-happened-today'));
      await _place(t, '庭の手入れ');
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
      await openWriteMore(t);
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
    await _place(t, '庭の手入れ');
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
    await _place(t, '案内の冊子');
    expect(at('rewrite-not-carried'), findsNothing);
    expect((await _send(t, access, id))['project'], 'context-hub');
  });

  testWidgets('前の日に書いたメモは、書いた日のこととして書き直す', (t) async {
    final (_, access, id) = await _start(t, daysAgo: 2);
    await _open(t);
    final day = addScheduleDays(hubToday(), -2);
    expect(await _on(t, day), isTrue);
    expect((await _send(t, access, id))['happened_on'], day);
  });

  testWidgets('今日書いたメモは、今日のこととして書き直す', (t) async {
    final (_, access, id) = await _start(t);
    await _open(t);
    expect(await _on(t, 'today'), isTrue);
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

  for (final keep in [true, false]) {
    testWidgets(
      '書き直して保存した後、前の依頼を片付ける前にアプリが終わっても、次に開いたときに片付ける（書きかけを残す: $keep）',
      (t) async {
        final (c, access, id) = await _start(t);
        await c.drafts.setEnabled(keep);
        access.afterWrite = () => access.broken = true;
        final sent = await _save(t, access, close: false);
        access
          ..afterWrite = null
          ..broken = false;
        expect(access.requests.keys, [id, sent]);
        final again = await _again(t, access);
        expect(access.requests.keys, [sent]);
        expect(at('confirm-rewrite'), findsNothing);
        expect(await again.drafts.read(again.draftKey(refused: id)!), isNull);
        // 前の本文は、取り消した依頼の一覧にも残さない。
        expect(again.withdrawnRequests.single.title, '書き直す前のメモ');
      },
    );
  }

  testWidgets('添えていたファイルを選び直さずに送り、閉じる前にアプリが終わったら、送ってあると示してから、前の依頼の文で開く', (
    t,
  ) async {
    final (_, access, id) = await _start(t, file: true);
    final sent = await _save(t, access, close: false);
    await _again(t, access);
    // 前の依頼を片付けると、ファイルも一緒に消えるので、残しておく。
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(
      _notice(t, 'rewrite-sent'),
      startsWith('このメモは、もう書き直して送ってあります。添えていたファイルを選び直していなかったので、前の依頼が残っています。'),
    );
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    await _close(t);
    expect(access.requests.keys, [id, sent]);
  });

  testWidgets('ファイルを選び直さずに送ったことは、送った方を編集しても、開くたびに示し、取り消したら示さない', (t) async {
    final (c, access, id) = await _start(t, file: true);
    final sent = await _save(t, access);
    for (var i = 0; i < 2; i++) {
      await _open(t);
      expect(at('rewrite-sent'), findsOneWidget);
      await _close(t);
    }
    final edited = await c.rewritePending(
      '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
      sent,
      '会場の下見に行く。朝9時から。',
    );
    await settleCard(t);
    expect(access.requests.keys, [id, edited.requestId]);
    await _open(t);
    expect(at('rewrite-sent'), findsOneWidget);
    await _close(t);
    await c.withdrawRequest(edited.requestId);
    await settleCard(t);
    await _open(t);
    expect(at('rewrite-sent'), findsNothing);
  });

  for (final file in [false, true]) {
    testWidgets(
      '書き直しを保存した直後に読み直せなくても、同じメモを2度送らせず、読み直せたら前の依頼を片付ける（ファイルを添える: $file）',
      (t) async {
        final (c, access, id) = await _start(t, file: file);
        await _open(t);
        await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
        await t.pumpAndSettle();
        if (file) {
          await _attach(t);
        }
        access.afterWrite = () => access.broken = true;
        await press(t, at('save-memo'));
        await settleRows(t);
        await settleCard(t);
        access.afterWrite = null;
        // 書き直した方は保存できている。前の依頼が残っていることだけを伝える。
        expect(access.requests, hasLength(2));
        expect(
          noticeText(t),
          '書き直したメモを保存しました。Vaultを読み直せていないので、前の依頼は、読み直せたときに片付けます。',
        );
        // 読み直せない間も、送ってあることは分かる。
        await _open(t);
        expect(at('memo-text'), findsNothing);
        expect(
          noticeText(t),
          'このメモは、もう書き直して送ってあります。Vaultを読み直せていないので、前の依頼は、読み直せたときに片付けます。',
        );
        access.broken = false;
        await c.reload();
        await settleCard(t);
        expect(access.sent.single.body.trim(), '会場の下見に行く。朝から。');
        expect(
          access.sent.single.meta['attachment'],
          file ? isNotNull : isNull,
        );
        expect(access.requests, isNot(contains(id)));
        expect(at('confirm-rewrite'), findsNothing);
        expect(said('書き直して送った'), findsOneWidget);
      },
    );
  }

  testWidgets('書き直していないメモは、読み直せない間は書き直させない', (t) async {
    final (c, access, id) = await _start(t);
    access.broken = true;
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), contains('いまは書き直せません'));
    expect(access.requests.keys, [id]);
  });

  testWidgets('前の依頼を片付けられなくても、同じメモを2度送らせず、片付けられるようになったら片付ける', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    expect(access.requests.keys, [id, sent]);
    expect(noticeText(t), '書き直したメモを保存しました。前の依頼を片付けられませんでした。消せません。');
    // 残った依頼を、読み込みのたびに消そうとし続けない。
    final tried = access.refusals;
    await c.reload();
    await c.reload();
    await settleCard(t);
    expect(access.refusals, tried);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けられませんでした。消せません。');
    access.kept.clear();
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
    expect(access.requests.keys, [sent]);
    // 書き直す前の文は、取り消した依頼の一覧にも残さない（秘密情報を消すための書き直しもある）。
    expect(c.withdrawnRequests.single.title, '書き直す前のメモ');
    // 「今回の答え」には、1行だけ残す。
    expect(said('書き直して送った'), findsOneWidget);
  });

  testWidgets('書き直した方を編集しても、前の依頼を書き直させない', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    final edited = await c.rewritePending(
      '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
      sent,
      '会場の下見に行く。朝9時から。',
    );
    await settleCard(t);
    expect(access.requests.keys, [id, edited.requestId]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), startsWith('このメモは、もう書き直して送ってあります。'));
    // 編集した方が受け取られた後に開き直しても、前の依頼だけを片付ける。
    access.kept.clear();
    access.accept(edited.requestId);
    await _again(t, access);
    expect(access.requests.keys, [edited.requestId]);
  });

  testWidgets('書き直した方の編集をやめたときも、前の依頼を書き直させない', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    // 書き直した方を消せないので、編集した方は残さない。
    access.kept.add(sent);
    await expectLater(
      c.rewritePending(
        '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
        sent,
        '会場の下見に行く。朝9時から。',
      ),
      throwsA(isA<RewriteDropped>()),
    );
    await settleCard(t);
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), startsWith('このメモは、もう書き直して送ってあります。'));
  });

  testWidgets('書き直した方も断られたら、その続きだけを書き直させ、前の依頼も一緒に片付ける', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.refuse(sent);
    await c.reload();
    await settleCard(t);
    // 新しい方のカードから書き直す。
    expect(text(t, 'confirm-title'), contains('朝から。'));
    await _open(t);
    expect(_typed(t), '会場の下見に行く。朝から。');
    await t.enterText(at('memo-text'), '会場の下見に行く。朝9時から。');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    await settleCard(t);
    final last = access.requests.keys.last;
    expect(access.requests.keys, [id, last]);
    expect(last, isNot(sent));
    expect(text(t, 'confirm-title'), contains('昼からでも間に合う。'));
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), startsWith('このメモは、もう書き直して送ってあります。'));
    access.kept.clear();
    await _again(t, access);
    expect(access.requests.keys, [last]);
  });

  testWidgets('書き直した方が一覧に載らないだけでは、送っていないものとして扱わない', (t) async {
    final (_, access, id) = await _start(t);
    access.afterWrite = () => access.broken = true;
    final sent = await _save(t, access, close: false);
    access
      ..afterWrite = null
      ..broken = false
      ..hidden.add(sent)
      ..unreadable.add(sent);
    final c = await _again(t, access);
    expect(access.requests.keys, [id, sent]);
    // 送った依頼のファイルも読めない間は、前の依頼を残す。
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(
      noticeText(t),
      'このメモは、もう書き直して送ってあります。送った方が、いまの一覧に見当たらないので、前の依頼は残しています。',
    );
    expect(access.requests.keys, [id, sent]);
    expect(c.pending, isEmpty);
    // 一覧になくても、ファイルがあると確かめられれば、前の依頼を片付ける。
    access.unreadable.clear();
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
    expect(access.requests.keys, [sent]);
  });

  testWidgets('書き直した方のファイルがなくなっていたら、破棄してから書き直せる', (t) async {
    final (_, access, id) = await _start(t);
    access.afterWrite = () => access.broken = true;
    final sent = await _save(t, access, close: false);
    access
      ..afterWrite = null
      ..broken = false
      ..requests.remove(sent);
    final c = await _again(t, access);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼を、保存できたかまだ確かめられません。「反映待ち」で確かめてください。');
    expect(access.requests.keys, [id]);
    expect(c.pending.single.missing, isTrue);
    await c.discardPending(c.pending.single.operationId);
    await settleCard(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('種類を替えて書き直しても、前の依頼を片付ける', (t) async {
    final (_, access, id) = await _start(t, title: '下見の案内');
    await _open(t);
    await openWriteMore(t);
    await press(t, at('memo-kind-work-summary'));
    expect((await _send(t, access, id))['kind'], 'work-summary');
    expect(access.requests, isNot(contains(id)));
    expect(said('書き直して送った'), findsOneWidget);
  });

  testWidgets('保存できたか確かめられなかった書き直しを、「反映待ち」で確かめると、前の依頼も片付ける', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    access.unsure = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.unsure = false;
    expect(access.requests, hasLength(2));
    await c.confirm(c.pending.single.operationId);
    await settleCard(t);
    expect(access.requests, isNot(contains(id)));
    expect(access.sent.single.body.trim(), '会場の下見に行く。朝から。');
    expect(at('confirm-rewrite'), findsNothing);
  });

  // 書きかけを残す設定は、保存を試みたときと、破棄するときで違うことがある。文が残っているかだけで伝える。
  for (final (name, before, after, clear, left) in const [
    ('残っている', true, true, false, '書き直した文は、「確認」の「書き直す」に残っています。'),
    ('残さない設定で試みた', false, true, false, '書いた文は、この端末に残っていません。'),
    ('残さない設定に替えた', true, false, false, '書いた文は、この端末に残っていません。'),
    ('前の依頼を片付けた', true, true, true, null),
  ]) {
    testWidgets('保存できていない書き直しを破棄する前に、書いた文が残っているかを伝える（$name）', (t) async {
      final (c, access, _) = await _start(t);
      await c.drafts.setEnabled(before);
      await _open(t);
      await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
      await t.pumpAndSettle();
      await _uncertain(t, access);
      await c.drafts.setEnabled(after);
      if (clear) {
        await press(t, at('confirm-clear'));
        await press(t, at('confirm-action'));
        await settleCard(t);
      }
      await openIntake(t);
      await settleRows(t);
      await press(t, at('pending-discard-${c.pending.single.requestId}'));
      final said = t
          .widget<Text>(
            find.descendant(
              of: find.byType(HubAlertDialog),
              matching: find.textContaining('破棄すると、ほかの操作'),
            ),
          )
          .data!
          .split('もう一度操作して送り直してください。')
          .last;
      expect(said, left ?? isEmpty);
    });
  }

  for (final (name, follows, left) in const [
    ('ふつうのメモ', false, '書いた文は、「書く」に残っています。'),
    ('前のメモの続き', true, '書いた文は残っています。同じところをもう一度開くと、続きから書けます。'),
  ]) {
    testWidgets('保存できていない$nameを破棄する前に、書いた文がどこに残っているかを伝える', (t) async {
      final (c, access, _) = await _start(t);
      const op = '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33';
      final memo = RegExp(r'IN-\w+').stringMatch(questionPath)!;
      await c.drafts.write(
        c.draftKey(continues: follows ? memo : null)!,
        WritingDraft(
          text: '雨なら来週にずらす。',
          operationId: op,
          updatedAt: DateTime.now(),
        ),
      );
      access.full = true;
      await c.save(
        CaptureDraft(
          operationId: op,
          text: '雨なら来週にずらす。',
          continues: follows ? memo : null,
        ),
      );
      access.full = false;
      await openIntake(t);
      await settleRows(t);
      await press(t, at('pending-discard-${c.pending.single.requestId}'));
      expect(
        t
            .widget<Text>(
              find.descendant(
                of: find.byType(HubAlertDialog),
                matching: find.textContaining('破棄すると、ほかの操作'),
              ),
            )
            .data,
        endsWith('もう一度操作して送り直してください。$left'),
      );
    });
  }

  for (final (name, size) in const [
    ('電話', Size(390, 844)),
    ('Mac', Size(1280, 832)),
  ]) {
    // 押しても何も変わらないように見えると、もう一度送ってしまう。
    testWidgets('保存や確かめの結果は、低い画面でも、押した直後に見える（$name）', (t) async {
      final (_, access, id) = await _start(t);
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      final unsaved = find.textContaining('保存できていません。');
      await _open(t);
      access.full = true;
      await t.tap(at('save-memo'));
      await settleRows(t);
      expect(unsaved.hitTestable(), findsOneWidget);
      await _close(t);
      await _open(t);
      // 開いたときは、いちばん上の案内から読める。
      expect(at('draft-restored').hitTestable(), findsOneWidget);
      await t.tap(at('confirm-same'));
      await settleRows(t);
      expect(unsaved.hitTestable(), findsOneWidget);
      expect(at('discard-unsaved').hitTestable(), findsOneWidget);
      await t.tap(at('discard-unsaved'));
      await settleRows(t);
      if (at('confirm-action').evaluate().isNotEmpty) {
        await t.tap(at('confirm-action'));
        await settleRows(t);
      }
      access.full = false;
      await t.ensureVisible(at('memo-text'));
      await t.pumpAndSettle();
      await t.tap(at('save-memo'));
      await settleRows(t);
      // 保存できると面が閉じ、下の画面で知らせる。
      expect(at('memo-text'), findsNothing);
      expect(
        find.textContaining('書き直したメモを保存しました。').hitTestable(),
        findsOneWidget,
      );
      expect(access.requests, hasLength(1));
      expect(access.requests, isNot(contains(id)));
    });

    testWidgets('ふつうのメモでも、結果と、次に押すものが、押した直後に見える（$name）', (t) async {
      final (_, access, _) = await _start(t);
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      await press(t, at('new-memo'));
      await settleRows(t);
      await t.enterText(at('memo-text'), '買い物の帰りに寄る。');
      await t.pumpAndSettle();
      access.unsure = true;
      await t.tap(at('save-memo'));
      await settleRows(t);
      expect(
        find.textContaining('同じ操作を確認してください。').hitTestable(),
        findsOneWidget,
      );
      await _close(t);
      await press(t, at('new-memo'));
      await settleRows(t);
      await t.tap(at('confirm-same'));
      await settleRows(t);
      expect(at('draft-leave').hitTestable(), findsOneWidget);
      access.unsure = false;
      await t.tap(at('confirm-same'));
      await settleRows(t);
      expect(at('memo-text'), findsNothing);
      expect(find.textContaining('保存しました。').hitTestable(), findsOneWidget);
    });

    testWidgets('直してほしいことも、押すたびに見える（$name）', (t) async {
      final (_, access, _) = await _start(t);
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      await _open(t);
      // 何も書いていなければ、押せない。
      await t.enterText(at('memo-text'), '');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(at('save-memo')).onPressed, isNull);
      await t.enterText(at('memo-text'), '会場の下見に行く。\n' * 40);
      await openWriteMore(t);
      await press(t, at('capture-reference'));
      final name = at('capture-reference-title');
      final long = find.textContaining('資料の名前は1行');
      for (var i = 0; i < 2; i++) {
        await t.ensureVisible(name);
        await t.enterText(name, '長い名前' * 40);
        // 書く欄の先頭まで戻っていても、押せば見えるところへ出す。
        await t.ensureVisible(at('memo-project'));
        await t.pumpAndSettle();
        await t.tap(at('save-memo'));
        await settleRows(t);
        expect(long.hitTestable(), findsOneWidget);
      }
      expect(access.requests, hasLength(1));
    });
  }

  testWidgets('日をまたいで書き直しの続きを開いても、書いていた日のことのままにする', (t) async {
    final (c, access, id) = await _start(t, daysAgo: 1);
    final day = addScheduleDays(hubToday(), -1);
    // 昨日、日付を「今日」のまま書きかけて、閉じた。
    await c.drafts.write(
      c.draftKey(refused: id)!,
      WritingDraft(
        text: '会場の下見に行く。朝から。',
        project: 'context-hub',
        updatedAt: DateTime.now().subtract(const Duration(days: 1)),
      ),
    );
    await _open(t);
    expect(_typed(t), '会場の下見に行く。朝から。');
    expect(await _on(t, day), isTrue);
    expect((await _send(t, access, id))['happened_on'], day);
  });

  testWidgets('その日のうちに書き直しの続きを開いたら、選んだ「今日」のままにする', (t) async {
    final (_, access, id) = await _start(t, daysAgo: 2);
    await _open(t);
    await openWriteMore(t);
    await press(t, at('memo-happened-today'));
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    await _close(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。朝から。');
    expect(await _on(t, 'today'), isTrue);
    expect(await _send(t, access, id), isNot(contains('happened_on')));
  });

  testWidgets('ふつうのメモの書きかけは、日をまたいで開いたら、開いた日のこととする', (t) async {
    final (c, _, _) = await _start(t);
    await c.drafts.write(
      c.draftKey()!,
      WritingDraft(
        text: '買い物の帰りに寄る。',
        updatedAt: DateTime.now().subtract(const Duration(days: 1)),
      ),
    );
    await press(t, at('new-memo'));
    await settleRows(t);
    expect(_typed(t), '買い物の帰りに寄る。');
    expect(await _on(t, 'today'), isTrue);
  });

  for (final kept in [false, true]) {
    testWidgets('送った依頼を1度だけ読めなくても、送ったことを忘れない（前の依頼を消せない: $kept）', (t) async {
      final (_, access, id) = await _start(t);
      if (kept) {
        access.kept.add(id);
      } else {
        // 保存した直後に、Vaultを読み直せないまま、アプリが終わった。
        access.afterWrite = () => access.broken = true;
      }
      final sent = await _save(t, access, close: kept);
      access
        ..afterWrite = null
        ..broken = false
        ..unreadable.add(sent);
      final c = await _again(t, access);
      access.unreadable.clear();
      expect(access.requests.keys, [id, sent]);
      // もう保存を確かめた操作を、確かめていない操作に戻さない。
      expect(c.ownRequests, contains(sent));
      expect(c.pending, isEmpty);
      access.kept.clear();
      await _open(t);
      expect(at('memo-text'), findsNothing);
      expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
      expect(access.requests.keys, [sent]);
    });
  }

  testWidgets('保存できたか確かめられない間は、同じメモを初めから書き直させない', (t) async {
    final (_, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    // 書き込めているが、読み戻せない。
    access.unsure = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    await _open(t);
    await press(t, at('confirm-same'));
    await settleRows(t);
    // 離れて書き直すと、同じメモを2度送ることになる。
    expect(at('draft-discard'), findsNothing);
    access.unsure = false;
    await press(t, at('confirm-same'));
    await settleRows(t);
    await settleCard(t);
    expect(access.requests, isNot(contains(id)));
    expect(access.sent.single.body.trim(), '会場の下見に行く。朝から。');
  });

  testWidgets('書き直した方も断られていたら、保存を確かめられていなくても、前の依頼の文から書き直せる', (t) async {
    final (c, access, id) = await _start(t, refuse: false);
    access.afterWrite = () => access.unsure = true;
    final edited = await c.rewritePending(
      '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
      id,
      '会場の下見に行く。朝から。',
    );
    access
      ..afterWrite = null
      ..unsure = false
      ..refuse(id)
      ..refuse(edited.requestId);
    await c.reload();
    await settleCard(t);
    expect(c.pending, hasLength(1));
    // どちらも受け取られないので、書き直しても、同じメモが2件にはならない。
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('編集を保存できたか確かめられないまま断られたメモは、確かめるまで書き直させない', (t) async {
    final (c, access, id) = await _start(t, refuse: false);
    access.afterWrite = () => access.unsure = true;
    final edited = await c.rewritePending(
      '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
      id,
      '会場の下見に行く。朝から。',
    );
    expect(edited.saved, isFalse);
    access
      ..afterWrite = null
      ..unsure = false
      ..refuse(id);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼を、保存できたかまだ確かめられません。「反映待ち」で確かめてください。');
    expect(access.requests.keys, [id, edited.requestId]);
    await c.confirm(edited.operationId);
    await settleCard(t);
    expect(access.requests.keys, [edited.requestId]);
    expect(at('confirm-rewrite'), findsNothing);
  });

  testWidgets('書き直した方の取り消しを始められなくても、送ったことを忘れない', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.failWithdrawn = true;
    await expectLater(c.withdrawRequest(sent), throwsStateError);
    access
      ..failWithdrawn = false
      ..kept.clear();
    await settleCard(t);
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
    expect(access.requests.keys, [sent]);
  });

  testWidgets('書き直した方の取り消しが終わったか分からない間は、書き直させず、終わったら書き直せる', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access
      ..kept.add(sent)
      ..unreadable.add(sent);
    await expectLater(c.withdrawRequest(sent), throwsStateError);
    access
      ..kept.clear()
      ..unreadable.clear();
    await c.reload();
    await settleCard(t);
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
    await c.withdrawRequest(sent);
    await settleCard(t);
    expect(access.requests.keys, [id]);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('rewrite-sent'), findsNothing);
  });

  testWidgets('書き直した方を取り消した返事だけが切れて、取り消せたか分からなくても、前の依頼を残す', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access
      ..kept.clear()
      ..lost.add(sent);
    await openIntake(t);
    await openSent(t, sent);
    await press(t, at('withdraw-$sent'));
    await press(t, at('confirm-action'));
    await settleRows(t);
    expect(noticeText(t), contains('取り消せたか、まだ確かめられません。'));
    // 取り消せたか分からない操作は、送ったものに数えない。開き直しても、前の依頼を片付けず、もう1件送らせることもない。
    expect(access.requests.keys, [id]);
    final again = await _again(t, access);
    expect(access.requests.keys, [id]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
    // 消えたと分かったら、前の依頼の文から書き直せる。取り消した記録が流れても、送ってあるものに戻さない。
    access.reconnect();
    await again.reload();
    await settleCard(t);
    expect(access.requests.keys, [id]);
    expect(
      access.states['${CaptureServiceCapture.operationOf(sent)}.json'],
      isNot(contains('"replaces"')),
    );
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('前の依頼を片付けた返事が切れたら、片付けられなかったとは言わない', (t) async {
    final (c, access, id) = await _start(t);
    access.lost.add(id);
    final sent = await _save(t, access);
    expect(
      noticeText(t),
      '書き直したメモを保存しました。前の依頼を片付けられたか、まだ確かめられません。返事が途中で切れました。',
    );
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(
      noticeText(t),
      'このメモは、もう書き直して送ってあります。前の依頼を片付けられたか、まだ確かめられません。返事が途中で切れました。',
    );
    access.reconnect();
    await c.reload();
    await settleCard(t);
    expect(at('confirm-rewrite'), findsNothing);
    expect(access.requests.keys, [sent]);
  });

  testWidgets('書き直した方を取り消せなければ、「今回の答え」に残し、取り消し直せる', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.kept.add(sent);
    final row = at('answer-cancel-$sent');
    Future<void> cancel() async {
      await press(t, row);
      await settleRows(t);
    }

    await cancel();
    expect(noticeText(t), '消せません。');
    expect(access.requests.keys, [id, sent]);
    expect(row, findsOneWidget);
    expect(find.text('取り消し中'), findsOneWidget);
    access.kept.remove(sent);
    await cancel();
    expect(access.requests.keys, [id]);
    expect(row, findsNothing);
    expect(c.repository!.intake.map((s) => s.id), contains(id));
    // 前の依頼が残っているので、書いた文は「書き直す」に戻る。
    expect(noticeText(t), '取り消しました。$wordsKept');
    await _open(t);
    expect(_typed(t), '会場の下見に行く。朝から。');
  });

  for (final (name, cancel) in <(String, Finder Function(String sent))>[
    (
      '下の知らせ',
      (_) => find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('取り消す'),
      ),
    ),
    ('「今回の答え」', (sent) => at('answer-cancel-$sent')),
  ]) {
    testWidgets('書き直した方を$nameから取り消すと、書いた文は「書く」に戻る', (t) async {
      final (_, access, _) = await _start(t);
      final sent = await _save(t, access);
      // 前の依頼は、もう片付いている。
      expect(access.requests.keys, [sent]);
      expect(noticeText(t), '書き直したメモを保存しました。次の反映で、AIが読みます。');
      await t.tap(cancel(sent));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), '取り消しました。書いたことは、「書く」に残っています。');
      await openWrite(t);
      expect(_typed(t), '会場の下見に行く。朝から。');
    });
  }

  testWidgets('作業記録の下書きを直して送った後に取り消すと、直した文が残る', (t) async {
    final (_, access, id) = await _start(t);
    await decide(t, 'draft', 'draft-use-$draftId');
    await settleRows(t);
    await t.enterText(at('memo-text'), '$draftText\n直したところ。');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    final sent = access.requests.keys.singleWhere((k) => k != id);
    expect(noticeText(t), '保存しました。次の反映で、AIが読みます。');
    await openPage(t, 'review');
    await settleRows(t);
    await press(t, at('answer-cancel-$sent'));
    await settleRows(t);
    expect(access.requests.keys, [id]);
    expect(noticeText(t), '取り消しました。$wordsKept');
    await decide(t, 'draft', 'draft-use-$draftId');
    await settleRows(t);
    expect(_typed(t), '$draftText\n直したところ。');
  });

  testWidgets('「片付ける」で消せたか分からない間は、書きかけた文を残し、片付けられたら消す', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '書きかけた文');
    await t.pumpAndSettle();
    await _close(t);
    final key = c.draftKey(refused: id)!;
    // 消せず、残っているかも読めない。
    access
      ..kept.add(id)
      ..unreadable.add(id);
    Future<void> clear() async {
      await press(t, at('confirm-clear'));
      await press(t, at('confirm-action'));
      await settleRows(t);
    }

    await clear();
    expect(noticeText(t), contains('取り消せたか、まだ確かめられません。'));
    expect((await c.drafts.read(key))?.text, '書きかけた文');
    access
      ..kept.clear()
      ..unreadable.clear();
    await c.reload();
    await settleCard(t);
    await clear();
    expect(access.requests, isEmpty);
    expect(await c.drafts.read(key), isNull);
  });

  testWidgets('取り消しに失敗した書き直しが、一覧に出ないだけなら、もう1件送らせない', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.kept.add(sent);
    await expectLater(c.withdrawRequest(sent), throwsStateError);
    access.hidden.add(sent);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
    // もうないと確かめられたら、書き直せる。
    access.requests.remove(sent);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
  });

  testWidgets('書き直した方の取り消しに1度失敗しても、取り消し直したときに、両方の文を失わない', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.kept.add(sent);
    await expectLater(c.withdrawRequest(sent), throwsStateError);
    access.kept.clear();
    // 取り消すつもりの間は、前の依頼を片付けない。
    await _again(t, access);
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), '書き直して送った依頼の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
    await openPage(t, 'intake');
    expect(find.text('取り消し中'), findsOneWidget);
    await openSent(t, sent);
    expect(sentState(t), contains('もう一度「取り消す」を押してください。'));
    await press(t, at('withdraw-$sent'));
    await press(t, at('confirm-action'));
    await settleRows(t);
    expect(access.requests.keys, [id]);
    await openPage(t, 'review');
    await settleCard(t);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
  });

  testWidgets('書き直した方の取り消しに失敗したまま受け取られたら、前の依頼を片付ける', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.kept.add(sent);
    await expectLater(c.withdrawRequest(sent), throwsStateError);
    access
      ..kept.clear()
      ..accept(sent);
    final again = await _again(t, access);
    expect(access.requests.keys, [sent]);
    expect(at('confirm-rewrite'), findsNothing);
    // 受け取られていても、保存を確かめていない操作には戻さない。
    expect(again.pending, isEmpty);
  });

  testWidgets('書き直した方を取り消せたら、書き直しの印を外せなくても、前の依頼の文から書き直せる', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.keepMark = true;
    await c.withdrawRequest(sent);
    access
      ..keepMark = false
      ..kept.clear();
    await c.reload();
    await settleCard(t);
    expect(access.requests.keys, [id]);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('保存を確かめられないまま受け取られていたら、送ったものとして、前の依頼を片付ける', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    access.unsure = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.unsure = false;
    final sent = c.pending.single.requestId;
    access.accept(sent);
    await c.reload();
    await settleCard(t);
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
    expect(access.requests.keys, [sent]);
  });

  testWidgets('前の依頼を片付けた直後に読み直せず、古いカードが残っても、同じメモを2度送らせない', (t) async {
    final (_, access, id) = await _start(t);
    // 書き直して送った直後に読み直せないまま、アプリが終わる。
    access.afterWrite = () => access.broken = true;
    final sent = await _save(t, access, close: false);
    access
      ..afterWrite = null
      ..broken = false
      ..failRefresh = true;
    final c = await _again(t, access);
    access.failRefresh = false;
    expect(access.requests.keys, [sent]);
    expect(c.repository!.intake.map((s) => s.id), contains(id));
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'この依頼は、もう片付いています。');
    await settleCard(t);
    expect(at('confirm-rewrite'), findsNothing);
    expect(access.requests.keys, [sent]);
  });

  testWidgets('前の依頼のファイルを確かめられないだけなら、書き直せる', (t) async {
    final (_, access, id) = await _start(t);
    access.unreadable.add(id);
    await _open(t);
    expect(_typed(t), '会場の下見に行く。昼からでも間に合う。');
    expect(at('save-memo'), findsOneWidget);
  });

  testWidgets('前の依頼を片付けた直後に読み直せなくても、片付けられなかったとは言わない', (t) async {
    final (_, access, id) = await _start(t);
    access.failRefresh = true;
    final sent = await _save(t, access);
    expect(access.requests.keys, [sent]);
    expect(noticeText(t), isNot(contains('片付けられませんでした')));
    expect(at('withdraw-$id'), findsNothing);
    expect(at('confirm-rewrite'), findsNothing);
  });

  testWidgets('前の依頼を片付けている間に「書き直す」を押したら、もう片付いていると示す', (t) async {
    final (_, access, _) = await _start(t);
    access.afterWrite = () => access.broken = true;
    final sent = await _save(t, access, close: false);
    access
      ..afterWrite = null
      ..broken = false
      ..slow = const Duration(seconds: 3);
    await t.pumpWidget(const SizedBox());
    final c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(c.dispose);
    await t.pumpWidget(ContextHubApp(controller: c));
    for (var i = 0; i < 50 && at('confirm-rewrite').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(c.saving, isTrue);
    await t.ensureVisible(at('confirm-rewrite'));
    await t.tap(at('confirm-rewrite'));
    await t.pump(const Duration(seconds: 4));
    await settleCard(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'この依頼は、もう片付いています。');
    expect(access.requests.keys, [sent]);
  });

  testWidgets('前の依頼を片付けるときに、まだ送っていない別の文を消さない', (t) async {
    final (c, access, id) = await _start(t);
    final key = c.draftKey(refused: id)!;
    await c.drafts.write(
      key,
      WritingDraft(
        text: '雨なら来週にずらす。',
        project: 'context-hub',
        updatedAt: DateTime.now(),
      ),
    );
    final sent = await CaptureService(access, c.location!).save(
      CaptureDraft(
        operationId: '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
        text: '会場の下見に行く。朝から。',
        project: 'context-hub',
        replaces: id,
      ),
    );
    await c.reload();
    await settleCard(t);
    expect(access.requests.keys, [sent.requestId]);
    expect((await c.drafts.read(key))?.text, '雨なら来週にずらす。');
  });

  for (final file in [false, true]) {
    testWidgets('v0.10.0で送り、前の依頼が残っているときも、同じメモを2度送らせない（ファイルを添える: $file）', (
      t,
    ) async {
      final (c, access, id) = await _start(t, file: file);
      access.kept.add(id);
      final sent = await _save(t, access);
      access.kept.clear();
      await _asOld(c, access, id, CaptureServiceCapture.operationOf(sent));
      final again = await _again(t, access);
      if (file) {
        // ファイルも一緒に消えるので、前の依頼は残す。
        expect(access.requests.keys, [id, sent]);
        await _open(t);
        expect(at('rewrite-sent'), findsOneWidget);
        return;
      }
      // 「書き直す」を押さなくても、開いたときに片付く。
      expect(access.requests.keys, [sent]);
      expect(at('confirm-rewrite'), findsNothing);
      expect(await again.drafts.read(again.draftKey(refused: id)!), isNull);
    });
  }

  for (final refused in [false, true]) {
    testWidgets(
      'v0.10.0で書き直して送ったものを、直してもう一度送っても、前の依頼を書き直させない（送ったものが断られた: $refused）',
      (t) async {
        final (first, access, id) = await _start(t);
        access.kept.add(id);
        final sent = await _save(t, access);
        await _asOld(
          first,
          access,
          id,
          CaptureServiceCapture.operationOf(sent),
        );
        if (refused) access.refuse(sent);
        final c = await _again(t, access);
        expect(access.requests.keys, [id, sent]);
        if (refused) {
          expect(text(t, 'confirm-title'), contains('朝から。'));
          await _open(t);
          await t.enterText(at('memo-text'), '会場の下見に行く。朝9時から。');
          await t.pumpAndSettle();
          await press(t, at('save-memo'));
          await settleRows(t);
        } else {
          await c.rewritePending(
            '5d0f2c3a-9b1e-4f6d-8a2b-7c4e1f0a9d33',
            sent,
            '会場の下見に行く。朝9時から。',
          );
        }
        await settleCard(t);
        final last = access.requests.keys.last;
        expect(access.requests.keys, [id, last]);
        expect(last, isNot(sent));
        await _open(t);
        expect(at('memo-text'), findsNothing);
        expect(noticeText(t), startsWith('このメモは、もう書き直して送ってあります。'));
        access.kept.clear();
        await _again(t, access);
        expect(access.requests.keys, [last]);
      },
    );
  }

  for (final file in [false, true]) {
    for (final close in [true, false]) {
      testWidgets('v0.10.0で保存を確かめられなかった書き直しを確かめても、同じメモを2度送らせず、添えていたファイルも消さない'
          '（ファイルを添える: $file、確かめた後に閉じる: $close）', (t) async {
        final (c, access, id) = await _start(t, file: file);
        await _open(t);
        await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
        await t.pumpAndSettle();
        // 書き込めているが、読み戻せない。
        access.unsure = true;
        await press(t, at('save-memo'));
        await settleRows(t);
        await _close(t);
        access.unsure = false;
        final CaptureResult(:operationId, requestId: sent) = c.pending.single;
        await _asOld(c, access, id, operationId);
        await _again(t, access);
        expect(access.requests.keys, [id, sent]);
        await _open(t);
        expect(_typed(t), '会場の下見に行く。朝から。');
        await press(t, at('confirm-same'));
        await settleRows(t);
        if (close) {
          await settleCard(t);
        } else {
          // 閉じる前に、アプリが終わった。
          await _again(t, access);
        }
        if (!file) {
          expect(access.requests.keys, [sent]);
          expect(at('confirm-rewrite'), findsNothing);
          return;
        }
        expect(access.requests.keys, [id, sent]);
        if (close) {
          expect(
            noticeText(t),
            contains('添えていたファイル（案内.pdf）を選び直していないので、前の依頼は残しています'),
          );
        }
        await _open(t);
        expect(at('rewrite-sent'), findsOneWidget);
        expect(access.requests.keys, [id, sent]);
      });
    }
  }

  testWidgets('v0.10.0で保存を確かめられなかった書き直しを確かめて、すぐに読み直せなくても、前の依頼を片付ける', (t) async {
    final (c, access, id) = await _start(t);
    await _open(t);
    await t.enterText(at('memo-text'), '会場の下見に行く。朝から。');
    await t.pumpAndSettle();
    access.unsure = true;
    await press(t, at('save-memo'));
    await settleRows(t);
    await _close(t);
    access.unsure = false;
    final CaptureResult(:operationId, requestId: sent) = c.pending.single;
    await _asOld(c, access, id, operationId);
    await _again(t, access);
    await _open(t);
    access.broken = true;
    await press(t, at('confirm-same'));
    await settleRows(t);
    await settleCard(t);
    expect(access.requests.keys, [id, sent]);
    access.broken = false;
    await _again(t, access);
    expect(access.requests.keys, [sent]);
    expect(at('confirm-rewrite'), findsNothing);
  });

  testWidgets('v0.10.0で送ったものに印を付けられなかったら、「書き直す」を押したときに片付ける', (t) async {
    final (c, access, id) = await _start(t);
    access.kept.add(id);
    final sent = await _save(t, access);
    access.kept.clear();
    await _asOld(c, access, id, CaptureServiceCapture.operationOf(sent));
    access.keepMark = true;
    final again = await _again(t, access);
    expect(again.captureWarning, isNull);
    expect(access.requests.keys, [id, sent]);
    access.keepMark = false;
    await _open(t);
    expect(at('memo-text'), findsNothing);
    expect(noticeText(t), 'このメモは、もう書き直して送ってあります。前の依頼を片付けました。');
    expect(access.requests.keys, [sent]);
  });

  testWidgets('v0.10.0でファイルを選び直さずに送った前の依頼が、一覧に出ないときがあっても残す', (t) async {
    final (c, access, id) = await _start(t, file: true);
    final sent = await _save(t, access);
    await _asOld(c, access, id, CaptureServiceCapture.operationOf(sent));
    access.hidden.add(id);
    await _again(t, access);
    access.hidden.clear();
    await _again(t, access);
    expect(access.requests.keys, [id, sent]);
    await _open(t);
    expect(at('rewrite-sent'), findsOneWidget);
  });

  testWidgets('v0.10.0でファイルを選び直して送ってあれば、前の依頼を片付ける', (t) async {
    final (c, access, id) = await _start(t, file: true);
    access.kept.add(id);
    await _open(t);
    await _attach(t);
    await press(t, at('save-memo'));
    await settleRows(t);
    await settleCard(t);
    final sent = access.requests.keys.last;
    expect(access.requests.keys, [id, sent]);
    access.kept.clear();
    await _asOld(c, access, id, CaptureServiceCapture.operationOf(sent));
    await _again(t, access);
    expect(access.requests.keys, [sent]);
    expect(at('confirm-rewrite'), findsNothing);
  });

  testWidgets('v0.10.0でファイルを選び直したかを読めなければ、前の依頼を残す', (t) async {
    final (c, access, id) = await _start(t, file: true);
    final sent = await _save(t, access);
    expect(access.requests.keys, [id, sent]);
    await _asOld(c, access, id, CaptureServiceCapture.operationOf(sent));
    access.unreadable.add(sent);
    await _again(t, access);
    await _open(t);
    expect(at('rewrite-sent'), findsOneWidget);
    await _close(t);
    access.unreadable.clear();
    await _again(t, access);
    expect(access.requests.keys, [id, sent]);
  });

  testWidgets('書き直した方を取り消した後は、前の依頼の文から書き直せる', (t) async {
    final (c, access, id) = await _start(t);
    // 前の依頼を消せない（端末の権限など）と、両方が残る。
    access.kept.add(id);
    final sent = await _save(t, access);
    expect(access.requests.keys, [id, sent]);
    await c.withdrawRequest(sent);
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
    await openSent(t, id);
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
      _notice(t, 'memo-happened-lost'),
      startsWith('前の依頼の日付（$day）は、いまは選べません（7日前まで）。'),
    );
    await openWriteMore(t);
    await press(t, at('memo-happened-today'));
    expect(at('memo-happened-lost'), findsNothing);
  });
}
