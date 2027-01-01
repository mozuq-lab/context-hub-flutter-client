import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ai/claude_client.dart';
import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/guided_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart' show HubSection;
import 'package:context_hub_client/ui/look/select.dart' show HubCheck, HubSelect;
import 'package:context_hub_client/ui/write_parts.dart' show WriteNote;
import 'fixtures.dart';
import 'guided_test.dart'
    show FakeModel, MemorySecrets, question, recordSummary;
import 'nav_helpers.dart';
import 'next_access.dart' show noticeText;
import 'widget_test.dart' show MemoryUIAccess;

/// 読み戻しを失敗させ、保存結果が不明な保存を作る（Inputには書く）。
class UncertainUIAccess extends MemoryUIAccess {
  bool failRead = false;
  @override
  Future<String?> readRequest(VaultLocation l, String id) async {
    if (failRead) throw StateError('読めない');
    return super.readRequest(l, id);
  }
}

void main() {
  late UncertainUIAccess access;
  late HubController c;
  late FakeModel model;
  late MemorySecrets secrets;

  Future<void> openApp(
    WidgetTester tester, {
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    access = UncertainUIAccess();
    await access.init();
    model = FakeModel();
    secrets = MemorySecrets();
    c = HubController(
      access,
      sampleLoader: () async => fixture().files,
      guided: GuidedServices(model: model, secrets: secrets),
    );
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    // 画面の外（スクロールの先）にある操作も、見える位置まで送ってから押す。
    await tester.ensureVisible(find.byKey(Key(key), skipOffstage: false));
    await settleRows(tester);
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  String typed(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('memo-text')))
      .controller!
      .text;

  /// AIの設定のモデルの一覧を開いて選ぶ。
  Future<void> pickModel(WidgetTester tester, String id) async {
    await tapKey(tester, 'guided-model');
    await tester.tap(find.byKey(Key('guided-model-$id')).last);
    await tester.pumpAndSettle();
  }

  /// AIの設定の欄で、いま選んでいるもの。
  String chosen(WidgetTester tester, String key) =>
      tester.widget<HubSelect<String>>(find.byKey(Key(key))).value;

  testWidgets('狭い画面でもAIの設定のモデルと考える深さがはみ出さずに選べる', (tester) async {
    await openApp(tester, size: const Size(360, 740));
    await openGuided(tester);
    await tapKey(tester, 'guided-settings');
    expect(tester.takeException(), isNull);
    await pickModel(tester, 'claude-sonnet-5-5');
    expect(chosen(tester, 'guided-model'), 'claude-sonnet-5-5');
    await tapKey(tester, 'guided-question-effort');
    await tester.tap(find.byKey(const Key('guided-question-effort-max')).last);
    await tester.pumpAndSettle();
    expect(chosen(tester, 'guided-question-effort'), 'max');
    expect(tester.takeException(), isNull);
  });

  testWidgets('キーを登録し、選んで答え、直したまとめをInputへ保存できる', (tester) async {
    await openApp(tester);
    await openGuided(tester);
    expect(find.byKey(const Key('guided-no-key')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('guided-start')))
          .onPressed,
      isNull,
    );

    await tapKey(tester, 'guided-settings');
    await tester.enterText(find.byKey(const Key('guided-key')), 'short');
    await tapKey(tester, 'guided-key-save');
    expect(find.text('APIキーの長さを確かめてください。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('guided-key')),
      ' sk-ant-test-key-0000000000 ',
    );
    await tapKey(tester, 'guided-key-save');
    expect(secrets.value, 'sk-ant-test-key-0000000000');
    expect(
      tester.widget<HubSection>(find.byKey(const Key('guided-key-state'))).note,
      '登録済み',
    );
    // モデルはAIの設定で選び、端末に残す。入力中のキーは消さない。
    await tester.enterText(find.byKey(const Key('guided-key')), '入力中');
    await pickModel(tester, 'claude-sonnet-5-5');
    expect(chosen(tester, 'guided-model'), 'claude-sonnet-5-5');
    expect(find.text('入力中'), findsOneWidget);
    expect(
      (jsonDecode(access.states[GuidedStore.fileName]!) as Map)['model'],
      'claude-sonnet-5-5',
    );
    await pickModel(tester, 'claude-haiku-5-5');
    expect(
      tester.widget<Text>(find.byKey(const Key('guided-model-note'))).data,
      contains('代わりのモデルはありません'),
    );
    await pickModel(tester, 'claude-opus-5-5');
    await tapKey(tester, 'guided-summary-effort');
    await tester.tap(find.byKey(const Key('guided-summary-effort-high')).last);
    await tester.pumpAndSettle();
    expect(chosen(tester, 'guided-summary-effort'), 'high');
    expect(
      (jsonDecode(access.states[GuidedStore.fileName]!)
          as Map)['summary_effort'],
      'high',
    );
    await tapKey(tester, 'guided-settings-close');
    expect(find.byKey(const Key('guided-no-key')), findsNothing);
    expect(
      find.textContaining('モデル: Opus 5.5・考える深さ: 問いlow／まとめhigh（AIの設定で変えられます）'),
      findsOneWidget,
    );

    // 資料は本人がオンにしたときだけ送る。送る全文は始める前に開いて見せ、そのまま送る。
    expect(
      tester
          .widget<HubCheck>(find.byKey(const Key('guided-include-context')))
          .value,
      isFalse,
    );
    expect(find.byKey(const Key('guided-context-preview')), findsNothing);
    await tapKey(tester, 'guided-include-context');
    expect(find.textContaining('# 進行中のプロジェクト'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('memo-text')), '今日の作業');
    model.replies.addAll([
      question('何をしましたか？', ['読取を直した', '画面を作った'], understanding: '今日の作業の記録'),
      question('当てはまるものは？', ['テスト', '文書', 'レビュー'], multi: true),
      question('次に何をしますか？', ['計測', '後回し']),
      recordSummary(),
    ]);
    await tapKey(tester, 'guided-start');
    expect(find.text('何をしましたか？'), findsOneWidget);
    expect(model.prompts.single.context, contains('# 進行中のプロジェクト'));
    expect(model.prompts.single.turn, contains('「今日の作業」'));
    await tapKey(tester, 'guided-option-0');
    expect(find.text('当てはまるものは？'), findsOneWidget);
    expect(find.text('今日の作業の記録'), findsOneWidget);
    await tapKey(tester, 'guided-option-0');
    await tapKey(tester, 'guided-option-2');
    await tapKey(tester, 'guided-next');
    expect(find.text('次に何をしますか？'), findsOneWidget);
    // 答えた分は、下に畳んである。
    expect(find.byKey(const Key('guided-step-1')), findsNothing);
    await tapKey(tester, 'guided-steps-fold');
    expect(find.byKey(const Key('guided-step-1')), findsOneWidget);
    await tapKey(tester, 'guided-other');
    await tester.enterText(
      find.byKey(const Key('guided-other-text')),
      '計測してから決める',
    );
    model.replies.insert(0, question('いつまでに？', ['今週', '来週']));
    await tapKey(tester, 'guided-other-send');
    expect(find.text('いつまでに？'), findsOneWidget);
    expect(
      model.prompts.last.turn,
      contains('3. 次に何をしますか？ → 「計測してから決める」（自由入力）'),
    );

    await tapKey(tester, 'guided-wrap');
    expect(find.byKey(const Key('guided-summary')), findsOneWidget);
    expect(model.prompts.first.effort, 'low');
    expect(model.prompts.last.effort, 'high');
    expect(model.prompts.last.model, 'claude-opus-5-5');
    await tester.enterText(
      find.byKey(const Key('guided-summary')),
      '## まとめ\n読取を直し、テストとレビューをした。',
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tapKey(tester, 'guided-log-fold');
    expect(find.textContaining('2. 当てはまるものは？ → テスト、レビュー（選択）'), findsOneWidget);
    await tapKey(tester, 'guided-save');
    // 保存できたら閉じて、下の画面で知らせる。
    expect(find.byKey(const Key('guided-summary')), findsNothing);
    expect(noticeText(tester), startsWith('保存しました。'));
    expect(c.composing, isFalse);
    final raw = access.requests.values.single;
    final packet = parseMarkdown(raw);
    expect(packet.meta['kind'], 'memo');
    expect((packet.meta['meta'] as Map)['capture_mode'], 'guided');
    expect((packet.meta['meta'] as Map)['guided_context'], 'vault');
    expect(packet.body, startsWith('## まとめ\n読取を直し、テストとレビューをした。\n\n## 問答の記録'));
    expect(packet.body, contains('1. 何をしましたか？ → 読取を直した（選択）'));
    final stored = jsonDecode(access.states[GuidedStore.fileName]!) as Map;
    expect(stored.containsKey('session'), isFalse);
    // きっかけにした文は、書きかけに残らない。
    await openWrite(tester);
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    expect(typed(tester), isEmpty);
  });

  testWidgets('確かめている間に資料が読み直されて変わったら、見せていない資料は送らない', (tester) async {
    await openApp(tester);
    secrets.value = 'sk-ant-test-key-0000000000';
    await openWrite(tester, 2);
    await tester.enterText(find.byKey(const Key('memo-text')), '前の問答');
    model.replies.addAll([
      question('何をしましたか？', ['読取を直した', '画面を作った']),
      question('次に何をしますか？', ['計測', '後回し']),
    ]);
    await tapKey(tester, 'guided-start');
    await closeWrite(tester);
    await openWrite(tester, 2);
    await tester.enterText(find.byKey(const Key('memo-text')), '今日の作業');
    await tapKey(tester, 'guided-include-context');
    expect(find.textContaining('# 進行中のプロジェクト'), findsOneWidget);
    Future<void> restart() async {
      await tapKey(tester, 'guided-start');
      expect(find.text('新しく始めますか？'), findsOneWidget);
    }

    await restart();
    const path = '00_inbox/2026-09-14_IN-01M2DSFVSNCJSF7XKRPW29TM7M.md';
    final files = fixtureFiles();
    access.current = fixture({
      ...files,
      path: files[path]!.replaceFirst('分けるにはどうする？', '別の場所に置く？'),
    });
    await c.reload();
    await tester.pumpAndSettle();
    await tapKey(tester, 'guided-confirm-action');
    expect(model.prompts, hasLength(1));
    expect(
      tester.widget<WriteNote>(find.byKey(const Key('guided-error'))).text,
      'Vaultの資料が更新されました。表示した資料を確かめてから、もう一度「始める」を押してください。',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('guided-context-preview')),
        matching: find.textContaining('別の場所に置く？'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    // 読み直しても中身が同じなら、そのまま始める。
    await restart();
    await c.reload();
    await tester.pumpAndSettle();
    await tapKey(tester, 'guided-confirm-action');
    expect(find.text('次に何をしますか？'), findsOneWidget);
    expect(model.prompts.last.context, contains('別の場所に置く？'));
  });

  testWidgets('プロジェクト画面から始め、答え直しと再開ができる', (tester) async {
    await openApp(tester);
    secrets.value = 'sk-ant-test-key-0000000000';
    await tester.tap(find.byKey(const Key('project-context-hub')).first);
    await tester.pumpAndSettle();
    await openProjectMore(tester);
    await tapKey(tester, 'project-guided');
    expect(
      tester
          .widget<HubSelect<String>>(find.byKey(const Key('guided-project')))
          .value,
      'context-hub',
    );
    // 資料を送る設定は既定でオフ。
    expect(find.byKey(const Key('guided-context-preview')), findsNothing);
    expect(find.textContaining('プロジェクトの名前などVaultの内容は送りません'), findsOneWidget);
    await tapKey(tester, 'guided-purpose-sparring');
    model.replies.addAll([
      question('何に迷っていますか？', ['順番', '範囲']),
      question('どちらが先？', ['A', 'B']),
    ]);
    await tapKey(tester, 'guided-start');
    expect(model.prompts.single.context, contains('資料は送っていません'));
    expect(model.prompts.single.turn, contains('壁打ち'));
    // 資料を送らないときは、プロジェクトの名前とIDも送らない。
    expect(model.prompts.single.turn, isNot(contains('context-hub')));
    expect(model.prompts.single.turn, isNot(contains('AI Context Hub')));
    await tapKey(tester, 'guided-option-1');
    expect(find.text('どちらが先？'), findsOneWidget);
    await tapKey(tester, 'guided-steps-fold');
    await tapKey(tester, 'guided-step-0');
    await tapKey(tester, 'guided-confirm-action');
    expect(find.text('何に迷っていますか？'), findsOneWidget);
    expect(find.byKey(const Key('guided-steps')), findsNothing);
    // 閉じても、次に開くと続きから再開できる。
    await closeWrite(tester);
    expect(c.composing, isFalse);
    expect(noticeText(tester), startsWith('問答は、残してあります。'));
    await tapKey(tester, 'project-guided');
    expect(find.byKey(const Key('guided-resume')), findsOneWidget);
    await tapKey(tester, 'guided-resume-continue');
    expect(find.text('何に迷っていますか？'), findsOneWidget);
    expect(model.prompts, hasLength(2));
  });

  testWidgets('狭い画面では「書く」から開き、Claudeの失敗を案内してやり直せる', (tester) async {
    await openApp(tester, size: const Size(360, 800));
    secrets.value = 'sk-ant-test-key-0000000000';
    // 下のタブの「書く」を開いて、切り替える。
    await openGuided(tester);
    model.replies.add(
      const ModelException('Claudeが混み合っているか、一時的に使えません（529）。', retryable: true),
    );
    await tapKey(tester, 'guided-start');
    expect(find.textContaining('混み合っている'), findsOneWidget);
    model.replies.add(question('何を思いつきましたか？', ['道具', '仕組み']));
    await tapKey(tester, 'guided-retry');
    expect(find.text('何を思いつきましたか？'), findsOneWidget);
  });

  testWidgets('保存結果が不明なまま破棄するときは、保存済みの可能性を伝える', (tester) async {
    await openApp(tester);
    secrets.value = 'sk-ant-test-key-0000000000';
    await openGuided(tester);
    model.replies.addAll([
      question('何をしましたか？', ['読取を直した', '画面を作った']),
      question('次に何をしますか？', ['計測', '後回し']),
      recordSummary(),
    ]);
    await tapKey(tester, 'guided-start');
    await tapKey(tester, 'guided-option-0');
    await tapKey(tester, 'guided-wrap');
    access.failRead = true;
    await tapKey(tester, 'guided-save');
    expect(find.byKey(const Key('guided-uncertain')), findsOneWidget);
    expect(access.requests, hasLength(1));
    // 確かめるまでは破棄できない。
    expect(find.byKey(const Key('guided-discard')), findsNothing);
    await tapKey(tester, 'guided-confirm');
    await tapKey(tester, 'guided-discard');
    expect(find.textContaining('保存済みの可能性があるため'), findsOneWidget);
    expect(find.textContaining('Vaultには何も書いていません'), findsNothing);
    await tapKey(tester, 'guided-confirm-action');
    expect(find.byKey(const Key('guided-start')), findsOneWidget);
    // 操作の記録は残り、受付状況で確かめられる。
    expect(c.pending, hasLength(1));
  });

  testWidgets('APIキーを読み出せないときは理由を示し、読み出し直せる', (tester) async {
    await openApp(tester);
    secrets
      ..value = 'sk-ant-test-key-0000000000'
      ..fail = true;
    await openGuided(tester);
    expect(find.byKey(const Key('guided-key-problem')), findsOneWidget);
    expect(find.byKey(const Key('guided-no-key')), findsNothing);
    secrets.fail = false;
    await tapKey(tester, 'guided-key-retry');
    expect(find.byKey(const Key('guided-key-problem')), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('guided-start')))
          .onPressed,
      isNotNull,
    );
    expect(secrets.reads, 2);
  });
}
