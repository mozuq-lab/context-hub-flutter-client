import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/secrets.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/work_support.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'guided_test.dart' show FakeModel, MemorySecrets;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'option_ideas_test.dart' show answer;
import 'record_vault.dart';
import 'work_fixture.dart';
import 'work_records_test.dart' show protocol;

const _memo = Memo(11, '🌸\n受付で配る。\n帰りに集める。', at: '2026-10-05T03:00:00Z');
const _source = Memo(3, '雨の日はどこで開く？', at: '2026-10-05T02:00:00Z');

Map<String, String> _files({String? waitingFor}) {
  final files = withMemoList(
    workFixture(
      edit: (s) {
        final ref = s['view']['candidates'][0]['source_ref'];
        ref['input_id'] = ref['revision'] = _source.id;
        if (waitingFor != null) {
          s['view']['items'][0]['waiting_for'] = waitingFor;
        }
      },
    ),
    [_memo, _source],
  );
  files[privacyPatternsPath] = jsonEncode({
    'schema_version': 1,
    'redact_secrets': true,
    'patterns': [
      {'label': '会場', 'pattern': '非公開の場所'},
    ],
  });
  final features = jsonDecode(files[intakeFeaturesPath]!);
  features['capture_kinds'] = ['memo'];
  features['references'] = {
    'memo_only': true,
    'title_max_chars': 100,
    'text_max_chars': 8000,
  };
  files[intakeFeaturesPath] = jsonEncode(features);
  return files;
}

void main() {
  late SeedAccess access;
  late FakeModel model;
  late HubController hub;
  late BuildContext context;
  late List<Map<String, dynamic>> sent;
  Future<void> send(Map<String, dynamic> command) async {
    sent.add(command);
  }

  Finder by(String key) => find.byKey(Key(key));
  Future<void> start(
    WidgetTester t, {
    bool wide = false,
    String? waitingFor,
  }) async {
    sent = [];
    access = SeedAccess(_files(waitingFor: waitingFor));
    model = FakeModel();
    hub = HubController(
      access,
      sampleLoader: () async => access.files,
      guided: GuidedServices(model: model, secrets: MemorySecrets('fake')),
    );
    addTearDown(hub.dispose);
    await t.binding.setSurfaceSize(
      wide ? const Size(1150, 850) : const Size(390, 820),
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(ContextHubApp(controller: hub));
    await t.pumpAndSettle();
    await hub.useSample();
    await hub.refreshWork();
    await t.pumpAndSettle();
    context = t.element(find.byType(Scaffold).first);
  }

  Future<void> advice(WidgetTester t, {bool candidate = false}) async {
    final view = hub.work.view.screen!['view'];
    unawaited(
      showWorkAdvice(
        context,
        hub,
        candidate ? view['candidates'][0] : view['items'][1],
        send,
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('T16 問い候補では案を比べるだけ。閉じても採用しない', (t) async {
    await start(t);
    await advice(t, candidate: true);
    expect(model.prompts, isEmpty);
    model.replies.add(answer);
    await tapShown(t, by('ideas-send'));
    expect(model.prompts.single.turn, contains('雨の日はどこで開く？'));
    expect(find.textContaining('遠くても届けられるため'), findsOneWidget);
    expect(by('ideas-edit'), findsNothing);
    await tapShown(t, by('ideas-close'));
    expect(sent, isEmpty);
    expect(access.sent, isEmpty);
  });

  testWidgets('T16 別の項目の相手や登録した呼び名が含まれる問いは送らない', (t) async {
    await start(t, waitingFor: '雨の日');
    await advice(t, candidate: true);
    expect(by('ideas-send'), findsNothing);
    expect(model.prompts, isEmpty);
    await advice(t);
    access.files['40_people/display/person.md'] =
        '---\nid: display\nname: 展示係\naliases:\n  - 頼む?\n---\n# 展示係\n';
    await tapShown(t, by('ideas-send'));
    await tapShown(t, by('ideas-send'));
    expect(
      find.descendant(
        of: by('ideas-dialog'),
        matching: find.textContaining('相手の名前を含む'),
      ),
      findsOneWidget,
    );
    expect(model.prompts, isEmpty);
  });

  testWidgets('T16 画面より先に届いた訂正・読み取り除外・資料専用の印を見て送信を止める', (t) async {
    await start(t);
    await advice(t, candidate: true);
    final original = {...access.files};
    final skip = 'OSK-${'1' * 26}';
    for (final changed in [
      withMemoList(original, [
        const Memo(5, '会場を決めた', at: '2026-10-05T09:00:00Z', edits: 3),
      ]),
      {
        ...original,
        '90_system/organize-skips/$skip.json': jsonEncode({
          'schema_version': 1,
          'id': skip,
          'input_id': _source.id,
          'action': 'skip',
          'attempts': 0,
          'decided_at': '2026-11-21T00:00:00Z',
        }),
      },
      withMemoList(original, [
        Memo(
          3,
          _source.text,
          at: _source.at,
          meta: const {'reference_only': true},
        ),
      ]),
      {
        ...original,
        _source.path: original[_source.path]!.replaceFirst('雨の日', '晴れた日'),
      },
      {...original}..remove(_source.path),
    ]) {
      access.files = changed;
      await tapShown(t, by('ideas-send'));
      // 同期時点の差を検出した後も、古い問いを再度送ってしまわない。
      await tapShown(t, by('ideas-send'));
      expect(find.textContaining('元のメモを送れません'), findsOneWidget);
      expect(model.prompts, isEmpty);
    }
    expect(access.sent, isEmpty);
    expect(sent, isEmpty);
  });

  testWidgets('T16 本人の問いだけを送り、案を編集して明示した時だけ選択肢を更新する', (t) async {
    await start(t, wide: true);
    await advice(t);
    model.replies.add(answer);
    await tapShown(t, by('ideas-send'));
    final prompt = model.prompts.single;
    expect(prompt.context + prompt.turn, isNot(contains('照明の準備')));
    expect(prompt.context + prompt.turn, isNot(contains('展示係サンプル')));
    await tapShown(t, by('ideas-edit'));
    expect(sent, isEmpty);
    expect(
      t.widget<TextField>(by('work-options')).controller!.text,
      '照明の準備\n看板の準備\n手渡し\n郵送',
    );
    await t.enterText(by('work-options'), '照明の準備\n看板の準備\n郵送');
    await tapShown(t, by('work-submit'));
    expect(sent.single, {
      'action': 'edit',
      'item_id': workExample('screen')['view']['items'][1]['item_id'],
      'expected_revision': 2,
      'options': ['照明の準備', '看板の準備', '郵送'],
    });
    expect(access.sent, isEmpty);
  });

  testWidgets('T16 手で入力した案は送れなかったときにも残る。AIは呼び出さない', (t) async {
    await start(t);
    final question = workExample('screen')['view']['items'][1];
    unawaited(
      showWorkOptions(
        context,
        hub,
        question,
        (_) async => throw StateError('反映待ちです。'),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(by('work-options'), '入口の確認');
    await tapShown(t, by('work-submit'));
    expect(find.text('反映待ちです。'), findsOneWidget);
    expect(find.text('入口の確認'), findsOneWidget);
    expect(model.prompts, isEmpty);
    expect(access.sent, isEmpty);
  });

  test('T05 資料専用の依頼を本体で受け付け、原文に専用の印を残す', () async {
    final storage = TempAccess();
    await storage.init();
    addTearDown(() => storage.directory.delete(recursive: true));
    final saved = await CaptureService(storage, location).saveReferenceOnly(
      'a1111111-2222-4333-8444-666666666666',
      '展示の資料を作った。いつ配るか？',
      title: '配布記録',
      titleMax: 100,
      textMax: 8000,
    );
    final files = await protocol(
      storage,
      saved.requestId,
      'assets/sample.json',
      'reference',
    );
    final record = files.entries
        .where((e) => e.key.startsWith('00_inbox/'))
        .map((e) => parseMarkdown(e.value))
        .singleWhere((doc) => doc.meta['source_event_id'] == saved.requestId);
    expect(record.meta['reference_only'], isTrue);
  });

  testWidgets('T16 中止・形式不明・送信前の変更は自動で再送せず、項目を更新しない', (t) async {
    await start(t);
    await advice(t);
    await tapShown(t, by('ideas-close'));
    expect(model.prompts, isEmpty);
    await advice(t);
    model.replies.add('{}');
    await tapShown(t, by('ideas-send'));
    expect(find.textContaining('案の形式'), findsOneWidget);
    await tapShown(t, by('ideas-close'));
    await advice(t);
    access.files.remove('90_system/work/current.json');
    await tapShown(t, by('ideas-send'));
    expect(model.prompts, hasLength(1));
    expect(sent, isEmpty);
    expect(access.sent, isEmpty);
  });

  testWidgets('T05 関連メモの抜粋から本人の問いを作り、絵文字も原文の1文字として数える', (t) async {
    await start(t);
    unawaited(showWorkRecords(context, hub, null, send));
    await t.pumpAndSettle();
    await t.enterText(by('work-search'), '帰りに');
    await t.pumpAndSettle();
    await tapShown(t, by('work-record-${_memo.id}'));
    await tapShown(t, by('work-excerpt-1'));
    await tapShown(t, by('work-question'));
    await t.enterText(by('work-text'), '受付で何を配るか？');
    expect(sent, isEmpty);
    await tapShown(t, by('work-submit'));
    expect(sent.single, {
      'action': 'create',
      'kind': 'question',
      'text': '受付で何を配るか？',
      'project_id': null,
      'source_ref': {
        'input_id': _memo.id,
        'revision': _memo.id,
        'start': 2,
        'end': 8,
      },
    });
    expect(access.sent, isEmpty);
  });

  testWidgets('T05・T15 資料は専用の新規メモだけ。未対応・秘密情報の場合は止めて入力を残す', (t) async {
    await start(t);
    unawaited(showWorkRecords(context, hub, null, send));
    await t.pumpAndSettle();
    await tapShown(t, by('work-reference'));
    await t.enterText(by('work-title'), '配布の資料');
    await t.enterText(by('work-text'), '非公開の場所');
    await tapShown(t, by('work-submit'));
    expect(access.sent, isEmpty);
    await t.enterText(by('work-text'), '資料を受付で配る。');
    final before = access.files[intakeFeaturesPath]!;
    access.files[intakeFeaturesPath] = before.replaceFirst(
      '"memo_only":true',
      '"memo_only":false',
    );
    await tapShown(t, by('work-submit'));
    expect(access.sent, isEmpty);
    expect(find.text('資料を受付で配る。'), findsOneWidget);
    access.files[intakeFeaturesPath] = before;
    await tapShown(t, by('work-submit'));
    final request = access.sent.single;
    expect(request.body.trim(), '資料を受付で配る。');
    expect(request.meta, containsPair('operation', 'capture'));
    expect(request.meta, containsPair('kind', 'memo'));
    expect(request.meta, containsPair('reference', true));
    expect(request.meta, containsPair('reference_only', true));
    expect(request.meta, containsPair('reference_title', '配布の資料'));
    expect(request.meta.containsKey('meta'), isFalse);
    expect(sent, isEmpty);
  });
}
