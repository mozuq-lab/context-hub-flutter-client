import 'dart:convert';

import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/guided.dart';
import 'package:context_hub_client/core/option_ideas.dart';
import 'package:context_hub_client/storage/guided_store.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'guided_test.dart' show FakeModel, MemorySecrets;
import 'item_options_test.dart' show withOptions;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

const seeds = [
  Seed('どう渡せばよい？', kind: SeedKind.open),
  Seed('ほかの問いは送らない', kind: SeedKind.question),
];
final tag = seedKey(seeds, 0).substring(0, 12);
final answer = jsonEncode({
  'choices': [
    {'label': '手渡し', 'pros': '確実に渡せる', 'cons': '移動が必要'},
    {'label': '郵送', 'pros': '移動不要', 'cons': '日数が必要'},
  ],
  'recommended': '郵送',
  'reason': '遠くても届けられるため',
});

void main() {
  late SeedAccess access;
  late FakeModel model;
  late HubController hub;
  Finder by(String key) => find.byKey(Key(key));
  Future<void> start(
    WidgetTester t, {
    String? key = 'fake',
    int limit = 3,
    bool fromList = false,
  }) async {
    final files = nextVault(seeds);
    final path = '00_inbox/2026-11-01_${seedInput(0)}.md';
    files[path] = files[path]!.replaceFirst(
      'もとのメモ0。',
      '案内状。password=example123。',
    );
    access = SeedAccess(fromList ? withOptions(files, 0) : files);
    await GuidedStore(access).write(
      GuidedState(
        usage: GuidedUsage(GuidedUsage.monthOf(DateTime.now())),
        monthlyLimit: limit,
        session: GuidedSession(
          id: '00000000-0000-4000-8000-000000000001',
          vault: 'sample',
          purpose: GuidedPurpose.record,
          seed: '別の問答の書きかけ',
          startedAt: DateTime.now(),
        ),
      ),
    );
    model = FakeModel();
    hub = HubController(
      access,
      sampleLoader: () async => files,
      guided: GuidedServices(model: model, secrets: MemorySecrets(key)),
    );
    addTearDown(hub.dispose);
    await t.pumpWidget(ContextHubApp(controller: hub));
    await t.pumpAndSettle();
    await hub.useSample();
    await t.pumpAndSettle();
    if (fromList) {
      await openPage(t, 'review');
      await tapShown(t, by('confirm-group-open'));
      await settleRows(t);
      await tapShown(t, by('ideas-$tag'));
      return;
    }
    await openItemPane(
      t,
      'context-hub',
      hub.repository!.projects['context-hub']!.nowItems.first,
    );
    await tapShown(t, by('pane-ideas-$tag'));
  }

  testWidgets('送信範囲を確認してから1回だけ呼び、編集後に選択肢だけを依頼する', (t) async {
    await start(t);
    expect(model.prompts, isEmpty);
    Finder preview(String text) => find.descendant(
      of: by('ideas-dialog'),
      matching: find.textContaining(text),
    );
    expect(preview('案内状'), findsOneWidget);
    expect(preview('example123'), findsNothing);
    expect(preview('[伏せ字:'), findsOneWidget);
    model.replies.add(answer);
    await tapShown(t, by('ideas-send'));
    final prompt = model.prompts.single;
    final sent = prompt.context + prompt.turn;
    expect(sent, contains('案内状'));
    expect(sent, contains(seeds.first.text));
    expect(sent, isNot(contains(seeds.last.text)));
    expect(sent, isNot(contains('example123')));
    expect(sent, contains('伏せ字'));
    expect(sent, isNot(contains('別の問答の書きかけ')));
    final state = await GuidedStore(access).read(DateTime.now());
    expect(state.session?.seed, '別の問答の書きかけ');
    expect(state.usage.calls, 1);
    expect(find.textContaining('遠くても届けられるため'), findsOneWidget);
    expect(access.sent, isEmpty);
    expect(access.states['guided.json'], isNot(contains('郵送')));
    await tapShown(t, by('ideas-edit'));
    expect(access.sent, isEmpty);
    await t.enterText(by('option-label-0'), '直接届ける');
    await t.pumpAndSettle();
    await tapShown(t, by('options-submit'));
    final request = access.sent.single.meta;
    expect(request['operation'], 'item-options');
    expect(request['item_key'], seedKey(seeds, 0));
    expect((request['options'] as List).first, {
      'label': '直接届ける',
      'pros': '確実に渡せる',
      'cons': '移動が必要',
    });
  });

  test('おすすめや案の形式が合わない結果は使わない', () {
    for (final invalid in [
      '[]',
      answer.replaceFirst('"recommended":"郵送"', '"recommended":"別案"'),
      answer.replaceFirst('移動が必要', ''),
      answer.replaceFirst('遠くても届けられるため', '長' * 201),
    ]) {
      expect(() => parseOptionIdeas(invalid), throwsFormatException);
    }
  });

  testWidgets('確認の一覧から相談でき、前の案を送らず、編集画面には前の案も残す', (t) async {
    await start(t, fromList: true);
    model.replies.add(answer);
    await tapShown(t, by('ideas-send'));
    final prompt = model.prompts.single;
    expect(prompt.context + prompt.turn, isNot(contains('直接渡す')));
    await tapShown(t, by('ideas-edit'));
    for (final (i, label) in ['直接渡す', '郵送する', '手渡し', '郵送'].indexed) {
      expect(
        t.widget<TextField>(by('option-label-$i')).controller!.text,
        label,
      );
    }
    expect(access.sent, isEmpty);
  });

  testWidgets('案を確認して閉じても保存しない', (t) async {
    await start(t);
    model.replies.add(answer);
    await tapShown(t, by('ideas-send'));
    await tapShown(t, by('ideas-close'));
    expect(access.sent, isEmpty);
    expect(access.states['guided.json'], isNot(contains('手渡し')));
    expect(
      hub.repository!.projects['context-hub']!.nowItems.first.resolved,
      isFalse,
    );
  });

  testWidgets('キーがなければAIの設定へ案内し送らない', (t) async {
    await start(t, key: null);
    expect(find.textContaining('APIキー'), findsWidgets);
    expect(find.text('AIの設定'), findsWidgets);
    expect(model.prompts, isEmpty);
    expect(access.sent, isEmpty);
  });

  testWidgets('不正な応答を取り込まず、自動再試行せず、月上限を守る', (t) async {
    await start(t, limit: 1);
    model.replies.add(answer.replaceAll('手渡し', '郵送'));
    await tapShown(t, by('ideas-send'));
    expect(find.textContaining('案の形式'), findsWidgets);
    expect(by('ideas-edit'), findsNothing);
    expect(model.prompts, hasLength(1));
    expect(find.textContaining('上限'), findsWidgets);
    expect(t.widget<FilledButton>(by('ideas-send')).onPressed, isNull);
    expect(access.sent, isEmpty);
  });

  testWidgets('確認してからメモが変わったら、変更前も変更後も送らない', (t) async {
    await start(t);
    final path = '00_inbox/2026-11-01_${seedInput(0)}.md';
    access.files[path] = access.files[path]!.replaceFirst('案内状', '予定表');
    await tapShown(t, by('ideas-send'));
    expect(model.prompts, isEmpty);
    expect(access.sent, isEmpty);
    expect(find.textContaining('開き直し'), findsWidgets);
  });
}
