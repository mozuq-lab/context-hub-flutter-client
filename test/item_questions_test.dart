import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/attention.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show withoutOperations;
import 'nav_helpers.dart';
import 'promises_delegations_test.dart' show withDelegation;
import 'recurring_ask_preferences_test.dart' show openMore;
import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const askId = 'QST-01KB0000000000000000000001';
const _questionText = '見積もりは税込みで書きますか、税抜きで書きますか';

/// 質問の中身（本体の記録と項目一覧で同じ形）。
Map<String, Object?> questionOf({
  String state = 'open',
  String askedOn = '2026-11-12',
  String ask = askId,
  String? answer,
  List<String>? choices = const ['税込みで', '税抜きで、税額を別に書く'],
}) => {
  'ask_id': ask,
  'state': state,
  'text': _questionText,
  'choices': ?choices,
  'by': 'claude-code',
  'asked_on': askedOn,
  'answer': ?answer,
  if (state != 'open') 'answered_on': '2026-11-13',
};

/// 本体が書く形で、項目に「AIに任せる」の印と質問を付ける（項目一覧と、印の記録の両方）。
Map<String, String> withQuestion(
  Map<String, String> files,
  int index, {
  Map<String, Object?>? question,
  bool delegated = true,
}) {
  final path = '90_system/now-items/$projectId.json',
      marked = delegated ? withDelegation(files, index) : files,
      items = jsonDecode(marked[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>,
      q = question ?? questionOf(),
      id = 'QST-01KB${'0' * 20}${(index + 10).toString()}';
  item['question'] = {'id': id, ...q};
  Map<String, Object?> record(String id, Map<String, Object?> fields) => {
    'schema_version': 1,
    'id': id,
    'project_id': projectId,
    'item_key': item['key'],
    'section': item['section'],
    'text': item['text'],
    'input_id': item['input_id'],
    ...fields,
    'source': 'test',
    'created_at': '2026-11-12T00:00:00.000Z',
  };
  final delegation = item['delegation'] as Map?;
  return {
    ...marked,
    path: jsonEncode(items),
    '90_system/item-questions/$id.json': jsonEncode(
      record(id, {'question': q}),
    ),
    if (delegation != null)
      '90_system/item-delegations/${delegation['id']}.json': jsonEncode(
        record(delegation['id'] as String, {
          'delegation': {...delegation}..remove('id'),
        }),
      ),
  };
}

NowItemRef _first(HubRepository repo) =>
    repo.projects[projectId]!.nowItems.first;

/// 架空の記録でアプリを開く。
Future<(HubController, MemoryUIAccess)> _open(
  WidgetTester tester,
  Map<String, String> files, {
  Size size = const Size(1280, 1600),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  final access = MemoryUIAccess();
  await access.init();
  access.current = fixture(files);
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  await tester.pumpAndSettle();
  return (c, access);
}

/// 保存した依頼が同期された（Mac miniはまだ受け付けていない）状態にする。
Future<void> _sync(
  WidgetTester tester,
  HubController c,
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  access.current = fixture({
    ...files,
    for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
  });
  await c.reload();
  await tester.pumpAndSettle();
}

/// 項目の「…」から、質問に答える画面を開く。
Future<void> _openAnswer(WidgetTester tester, String tag) async {
  await tester.tap(find.byKey(const Key('project-$projectId')).first);
  await tester.pumpAndSettle();
  await openMore(tester, tag);
  await tester.tap(find.byKey(Key('answer-$tag')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('question-dialog')), findsOneWidget);
}

void main() {
  test('項目一覧のAIからの質問を読み、任せたままで答えていないものだけを古い順に集める', () {
    final files = withQuestion(
      withQuestion(fixtureFiles(), 0, question: questionOf()),
      1,
      question: questionOf(
        askedOn: '2026-11-11',
        ask: 'QST-01KB0000000000000000000002',
      ),
    );
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.questionAnswers, isTrue);
    expect(repo.intakeFeatures.questionLimits, (
      answerMaxChars: 500,
      answerMaxLines: 20,
    ));
    final items = repo.projects[projectId]!.nowItems;
    final q = items[0].question!;
    expect((q.askId, q.state, q.by), (askId, 'open', 'claude-code'));
    expect(q.choices, ['税込みで', '税抜きで、税額を別に書く']);
    expect(
      [for (final r in repo.waitingQuestions) r.item.key],
      [items[1].key, items[0].key],
    );
    expect(repo.latestQuestionIdFor(items[0].key), q.id);
    expect(
      repo.itemTimeline(projectId, items[0]).map((e) => e.label),
      contains('AIからの質問: $_questionText（Claude Code）'),
    );

    // 任せるのをやめた項目の質問・答えた質問は、答えを待っていない。
    for (final other in [
      withQuestion(fixtureFiles(), 0, delegated: false),
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(state: 'answered', answer: '税込みで'),
      ),
      withQuestion(fixtureFiles(), 0, question: questionOf(state: 'dismissed')),
    ]) {
      final r = HubRepository(fixture(other));
      expect(r.warnings, isEmpty);
      expect(_first(r).question, isNotNull);
      expect(r.waitingQuestions, isEmpty);
    }
    final old = HubRepository(
      fixture(withoutOperations(files, ['item-answer'])),
    );
    expect(old.intakeFeatures.questionAnswers, isFalse);
    expect(attentionItems(old).where((i) => i.kind == 'question'), isEmpty);
  });

  test('形の合わない質問は質問だけを出さず、項目一覧は使う', () {
    for (final bad in <Map<String, Object?>>[
      {'state': 'later'},
      {'state': 'answered'},
      {'answer': '税込みで'},
      {'answered_on': '2026-11-13'},
      {'text': '改行\nあり'},
      {'text': ' '},
      {'ask_id': 'DELEG-01KB0000000000000000000001'},
      {'asked_on': '2026-13-01'},
      {
        'choices': ['a', 1],
      },
      {'by': ''},
    ]) {
      final repo = HubRepository(
        fixture(
          withQuestion(fixtureFiles(), 0, question: {...questionOf(), ...bad}),
        ),
      );
      final item = _first(repo);
      expect(item.question, isNull, reason: '$bad');
      expect(item.delegated, isTrue);
    }
  });

  test('任せてからの動きに、質問した日と答えた日を数え、答えを待つ間は止まっていると数えない', () {
    NowItemRef item(Map<String, Object?> q) => _first(
      HubRepository(fixture(withQuestion(fixtureFiles(), 0, question: q))),
    );
    final open = item(questionOf()),
        answered = item(questionOf(state: 'answered', answer: 'はい'));
    expect(delegationMoved(open), '2026-11-12');
    expect(delegationStale(open, '2026-12-23', 14), isFalse);
    expect(delegationMoved(answered), '2026-11-13');
    expect(delegationStale(answered, '2026-11-26', 14), isFalse);
    expect(delegationStale(answered, '2026-11-27', 14), isTrue);
  });

  for (final (name, answer) in [
    ('answer', '税込みで。\n送料は別に書いてください。'),
    ('dismiss', null),
  ]) {
    test('Dartの質問への答え（$name）を本体が受理し、項目一覧と経緯に反映される', () async {
      final access = TempAccess();
      await access.init();
      try {
        final files = withQuestion(fixtureFiles(), 0),
            item = _first(HubRepository(fixture(files)));
        final service = CaptureService(access, location);
        for (final bad in ['', ' 税込みで\n', 'あ' * 501, 'a\u0007']) {
          await expectLater(
            service.saveItemAnswer(
              'e1111111-2222-4333-8444-555555555555',
              projectId,
              item,
              bad,
            ),
            throwsFormatException,
          );
        }
        final saved = await service.saveItemAnswer(
          'e1111111-2222-4333-8444-555555555555',
          projectId,
          item,
          answer,
        );
        final raw = (await access.readRequest(location, saved.requestId))!;
        expect(parseMarkdown(raw).meta['operation'], 'item-answer');
        final pending = HubRepository(
          fixture({...files, 'Input/${saved.requestId}.md': raw}),
        );
        expect(pending.warnings, isEmpty);
        expect(pending.answerRequestIdFor(item.key), saved.requestId);
        expect(pending.pendingFor(item), contains('AIからの質問への答え'));
        expect(pending.waitingQuestions, isEmpty);
        expect(
          pending.intake.firstWhere((i) => i.id == saved.requestId).title,
          startsWith(
            answer == null ? 'AIからの質問に「答えなくてよい」: ' : 'AIからの質問への答え「税込みで。',
          ),
        );
        final synced = HubRepository(
          fixture(
            await protocol(
              access,
              saved.requestId,
              await writeFixture(access, files),
              name,
            ),
          ),
        );
        expect(synced.warnings, isEmpty);
        final now = synced.projects[projectId]!.nowItems.firstWhere(
          (i) => i.key == item.key,
        );
        expect(
          (now.question!.askId, now.question!.state, now.question!.answer),
          (askId, answer == null ? 'dismissed' : 'answered', answer),
        );
        expect(synced.answerRequestIdFor(item.key), isNull);
        expect(synced.waitingQuestions, isEmpty);
        expect(
          synced.itemTimeline(projectId, now).map((e) => e.label),
          contains(
            answer == null ? '質問に答えなくてよいことにした' : startsWith('質問に答えた: 税込みで。 送料'),
          ),
        );
      } finally {
        await access.directory.delete(recursive: true);
      }
    });
  }

  test('受け取り済みの答えは項目一覧に出るまで待ち、断られた理由は本体と同じ文で示す', () async {
    final files = withQuestion(fixtureFiles(), 0);
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final key = _first(c.repository!).key;
    await c.requestItemAnswer(projectId, key, askId, '税込みで', seen: null);
    final MapEntry(key: id, value: raw) = a.requests.entries.single;
    Map<String, String> accepted(Map<String, String> base) => {
      ...base,
      'Input/$id.md': raw,
      '90_system/intake/$id.json': jsonEncode({
        'schema_version': 1,
        'request_id': id,
        'request_hash': digest(raw),
        'path': 'Input/$id.md',
        'operation': 'item-answer',
        'status': 'accepted',
        'received_at': '2099-01-01T00:00:01.000Z',
        'result': {
          'projectId': projectId,
          'itemKey': key,
          'questionId': askId,
          'state': 'answered',
          'deduped': false,
        },
      }),
    };
    final waiting = HubRepository(fixture(accepted(files)));
    expect(waiting.intake.firstWhere((i) => i.id == id).state, 'accepted');
    expect(waiting.answerRequestIdFor(key), id);
    // 答えが項目一覧に出れば、時刻に関わらず反映済み。
    final shown = HubRepository(
      fixture(
        accepted(
          withQuestion(
            fixtureFiles(),
            0,
            question: questionOf(state: 'answered', answer: '税込みで'),
          ),
        ),
      ),
    );
    expect(shown.answerRequestIdFor(key), isNull);
    expect(
      shown.intake.firstWhere((i) => i.id == id).detail,
      '質問への答えをMac miniが反映しました。',
    );
    // 断られたら、もう一度答えられる。
    final refused = HubRepository(
      fixture({
        ...files,
        'Input/$id.md': raw,
        '90_system/intake-errors/${digest('Input/$id.md')}.json': jsonEncode({
          'schema_version': 1,
          'path': 'Input/$id.md',
          'file_hash': digest(raw),
          'status': 'error',
          'code': 'x',
          'reason': {'code': 'question-refused', 'cause': 'changed'},
          'updated_at': '2026-11-21T00:00:01.000Z',
        }),
      }),
    );
    final status = refused.intake.firstWhere((i) => i.id == id);
    expect(status.state, 'rejected');
    expect(status.detail, 'この質問は、別の質問に変わっていました。読み直して、今の質問を確かめてください。');
    expect(refused.answerRequestIdFor(key), isNull);

    // 受け付けた後に作り直された項目一覧に別の質問が載っていたら（別の端末で答え直した・次の質問が来た）、反映済みとする。
    final next = accepted(
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(ask: 'QST-01KB0000000000000000000009'),
      ),
    );
    final ackPath = '90_system/intake/$id.json',
        generated = HubRepository(fixture(next))
            .projects[projectId]!
            .nowItemsGeneratedAt!;
    Map<String, String> receivedAt(Duration offset) => {
      ...next,
      ackPath: jsonEncode({
        ...jsonDecode(next[ackPath]!) as Map<String, dynamic>,
        'received_at': generated.add(offset).toUtc().toIso8601String(),
      }),
    };
    final before = HubRepository(
      fixture(receivedAt(const Duration(seconds: 1))),
    );
    expect(before.answerRequestIdFor(key), id);
    final after = HubRepository(
      fixture(receivedAt(const Duration(seconds: -1))),
    );
    expect(after.answerRequestIdFor(key), isNull);
    expect(after.waitingQuestions, hasLength(1));
  });

  test('休止中のプロジェクトの質問も集め、完了の報告が反映待ちの項目の質問は出さない', () async {
    final files = withQuestion(fixtureFiles(), 0);
    final path = '10_projects/$projectId/project.md',
        paused = {
          ...files,
          path: files[path]!.replaceFirst('status: active', 'status: paused'),
        };
    expect(paused[path], isNot(files[path]));
    final repo = HubRepository(fixture(paused));
    expect(repo.projects[projectId]!.lifecycle, 'paused');
    expect(repo.delegatedItems, isEmpty);
    expect(repo.waitingQuestions, hasLength(1));

    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await c.requestItemResolution(
      projectId,
      _first(c.repository!).key,
      'resolve',
    );
    a.current = fixture({
      ...files,
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    expect(c.repository!.waitingQuestions, isEmpty);
    expect(
      attentionItems(c.repository!).where((i) => i.kind == 'question'),
      isEmpty,
    );
  });

  test('別の質問に変わった・答えた質問の取り下げ・変わらない答え・長すぎる答えは依頼しない', () async {
    final files = withQuestion(
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(state: 'answered', answer: '税込みで'),
      ),
      1,
    );
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final items = c.repository!.projects[projectId]!.nowItems;
    Future<void> refused(
      int index,
      String? answer,
      String message, {
      String ask = askId,
    }) => expectLater(
      () => c.requestItemAnswer(
        projectId,
        items[index].key,
        ask,
        answer,
        seen: items[index].question?.answer,
      ),
      throwsA(isA<StateError>().having((e) => e.message, 'message', message)),
    );
    await refused(0, null, '取り消せるのは、答えていない質問だけです。');
    await refused(0, ' \n税込みで \n', '答えは変わっていません。');
    await refused(1, 'あ' * 501, '答えは500文字・20行までで入力してください。');
    const changed = 'この質問は、別の質問に変わっています。今の質問を確かめてください。';
    await refused(1, '税込みで', changed, ask: 'QST-01KB0000000000000000000009');
    // 質問のない項目には答えられない。
    await refused(2, '税込みで', changed);
    expect(a.requests, isEmpty);
    // 答えは後から直せる。
    await c.requestItemAnswer(
      projectId,
      items[0].key,
      askId,
      '税抜きで',
      seen: items[0].question!.answer,
    );
    final request = parseMarkdown(a.requests.values.single);
    expect(request.meta['action'], 'answer');
    expect(request.meta['question_id'], askId);
    expect(request.body.trim(), '税抜きで');
  });

  test('答えを待っている質問は、判断待ちの先頭に数え、答えを依頼したら数えない', () async {
    final files = withQuestion(fixtureFiles(), 0);
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final items = attentionItems(c.repository!);
    expect(items.first.kind, 'question');
    await c.requestItemAnswer(
      projectId,
      _first(c.repository!).key,
      askId,
      null,
      seen: null,
    );
    a.current = fixture({
      ...files,
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    expect(
      attentionItems(c.repository!).where((i) => i.kind == 'question'),
      isEmpty,
    );
  });

  Finder key(String name) => find.byKey(Key(name));

  testWidgets('「確認」のカードで候補を1回押すと答えになり、反映待ちの間は重ねて出さない', (tester) async {
    final files = withQuestion(fixtureFiles(), 0);
    final (c, access) = await _open(tester, files);
    final item = _first(c.repository!), tag = item.key.substring(0, 12);
    expect(key('badge-review'), findsOneWidget);
    await openPage(tester, 'review');
    expect(tester.widget<Text>(key('confirm-kind')).data, endsWith('からの質問'));
    await tester.tap(key('confirm-choice-0'));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single);
    expect(request.meta['operation'], 'item-answer');
    expect(request.meta['item_key'], item.key);
    expect(request.body.trim(), '税込みで');

    await _sync(tester, c, access, files);
    await settleRows(tester);
    expect(key('confirm-choice-0'), findsNothing);
    expect(key('badge-review'), findsNothing);
    await tester.tap(key('project-$projectId'));
    await tester.pumpAndSettle();
    await openNextRow(tester, tag);
    // 答えを送った後は、「答える」も「あなたの答え待ち」も出さない。
    expect(key('question-label-$tag'), findsNothing);
    expect(find.textContaining('あなたの答え待ち'), findsNothing);
    expect(
      find.descendant(
        of: key('asked-label-$tag'),
        matching: find.text('答えを送りました（反映待ち）'),
      ),
      findsOneWidget,
    );
    await openMore(tester, tag);
    expect(key('answer-$tag'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('「確認」のカードでは、自分の言葉でも、答えなくてよいとも答えられる', (tester) async {
    final files = withQuestion(fixtureFiles(), 0);
    final (c, access) = await _open(tester, files);
    await openPage(tester, 'review');
    OutlinedButton send() => tester.widget(key('confirm-send'));
    expect(send().onPressed, isNull);
    // 長すぎれば送れない。
    await tester.enterText(key('confirm-words'), 'あ' * 501);
    await tester.pumpAndSettle();
    expect(send().onPressed, isNull);
    expect(find.textContaining('500文字・20行までで書いてください'), findsOneWidget);
    await tester.enterText(key('confirm-words'), ' 税込みで、端数は切り捨て ');
    await tester.pumpAndSettle();
    await tester.tap(key('confirm-send'));
    await tester.pumpAndSettle();
    var request = parseMarkdown(access.requests.values.single);
    expect(request.meta['action'], 'answer');
    expect(request.body.trim(), '税込みで、端数は切り捨て');

    // 依頼がなくなると、同じ質問がもう一度出る（取り消したときに文が欄へ戻ることは、confirm_answers_test が確かめる）。
    access.requests.clear();
    await _sync(tester, c, access, files);
    await settleRows(tester);
    expect(
      tester.widget<TextField>(key('confirm-words')).controller!.text,
      isEmpty,
    );
    await tester.tap(key('confirm-dismiss'));
    await tester.pumpAndSettle();
    request = parseMarkdown(access.requests.values.single);
    expect(request.meta['action'], 'dismiss');
    expect(request.body.trim(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('「確認」のカードで送れなかったら、理由を示して、書いた内容を欄に残す', (tester) async {
    final (c, access) = await _open(tester, withQuestion(fixtureFiles(), 0));
    await openPage(tester, 'review');
    await tester.enterText(key('confirm-words'), '税込みで');
    await tester.pumpAndSettle();
    // 書いている間に、別の質問に変わったVaultが同期された。
    access.current = fixture(
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(ask: 'QST-01KB0000000000000000000009'),
      ),
    );
    await tester.tap(key('confirm-send'));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(find.text('この質問は、別の質問に変わっています。今の質問を確かめてください。'), findsOneWidget);
    TextField words() => tester.widget(key('confirm-words'));
    expect(words().controller!.text, '税込みで');
    // 読み直して、質問が替わった後も残す（送るのは、押したときだけ）。
    await c.reload();
    await settleRows(tester);
    expect(words().controller!.text, '税込みで');
    expect(access.requests, isEmpty);
  });

  testWidgets('項目から開く答えの画面では、候補を選ぶと入力欄に入り、書き足して送れる', (tester) async {
    final (c, access) = await _open(tester, withQuestion(fixtureFiles(), 0));
    final tag = _first(c.repository!).key.substring(0, 12);
    await _openAnswer(tester, tag);
    FilledButton submit() => tester.widget(key('question-submit'));
    expect(submit().onPressed, isNull);
    await tester.tap(key('question-choice-1'));
    await tester.pumpAndSettle();
    expect(submit().onPressed, isNotNull);
    await tester.enterText(key('question-answer'), 'あ' * 501);
    await tester.pumpAndSettle();
    expect(submit().onPressed, isNull);
    expect(find.text('500文字・20行までの文章で入力してください。'), findsOneWidget);
    await tester.tap(key('question-choice-0'));
    await tester.pumpAndSettle();
    await tester.tap(key('question-submit'));
    await tester.pumpAndSettle();
    expect(parseMarkdown(access.requests.values.single).body.trim(), '税込みで');
    expect(tester.takeException(), isNull);
  });

  testWidgets('項目の「…」から質問を取り下げ、答えた質問は詳細に出して答えを直せる', (tester) async {
    final files = withQuestion(fixtureFiles(), 0);
    final (c, access) = await _open(tester, files);
    final tag = _first(c.repository!).key.substring(0, 12);
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    await openNextRow(tester, tag);
    expect(find.byKey(Key('question-label-$tag')), findsOneWidget);
    await openMore(tester, tag);
    await tester.tap(find.byKey(Key('answer-$tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('question-dismiss')));
    await tester.pumpAndSettle();
    var request = parseMarkdown(access.requests.values.single);
    expect(request.meta['action'], 'dismiss');
    expect(request.body.trim(), isEmpty);

    // 反映後に答えた状態になったら、詳細に質問と答えが並び、答えを直せる。
    access.requests.clear();
    await _sync(
      tester,
      c,
      access,
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(state: 'answered', answer: '税込みで'),
      ),
    );
    expect(find.byKey(Key('question-label-$tag')), findsNothing);
    await openMore(tester, tag);
    await tester.tap(find.byKey(Key('answer-$tag')));
    await tester.pumpAndSettle();
    expect(find.text('質問への答えを直す'), findsWidgets);
    expect(find.byKey(const Key('question-dismiss')), findsNothing);
    await tester.enterText(find.byKey(const Key('question-answer')), '税抜きで');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('question-submit')));
    await tester.pumpAndSettle();
    request = parseMarkdown(access.requests.values.single);
    expect(request.body.trim(), '税抜きで');
    expect(tester.takeException(), isNull);
  });

  testWidgets('任せるのをやめた項目の質問は「あなたの答え待ち」とせず、答えさせない', (tester) async {
    final (c, access) = await _open(
      tester,
      withQuestion(fixtureFiles(), 0, delegated: false),
    );
    final item = _first(c.repository!), tag = item.key.substring(0, 12);
    c.openPage('project:$projectId');
    await tester.pumpAndSettle();
    await openNextRow(tester, tag);
    expect(find.byKey(Key('question-label-$tag')), findsNothing);
    expect(find.byKey(Key('asked-label-$tag')), findsOneWidget);
    expect(find.textContaining('答えないまま、任せるのをやめた'), findsOneWidget);
    expect(find.textContaining('あなたの答え待ち'), findsNothing);
    expect(access.requests, isEmpty);
  });

  testWidgets('答えを送れなかったら、理由を示して書いた内容のまま開き直す', (tester) async {
    final files = withQuestion(fixtureFiles(), 0);
    final (c, access) = await _open(tester, files);
    final tag = _first(c.repository!).key.substring(0, 12);
    await _openAnswer(tester, tag);
    await tester.enterText(find.byKey(const Key('question-answer')), '税込みで');
    // 書いている間に、別の質問に変わったVaultが同期された。
    access.current = fixture(
      withQuestion(
        fixtureFiles(),
        0,
        question: questionOf(ask: 'QST-01KB0000000000000000000009'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('question-submit')));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(find.text('この質問は、別の質問に変わっています。今の質問を確かめてください。'), findsOneWidget);
    expect(find.byKey(const Key('question-dialog')), findsOneWidget);
    expect(find.text('税込みで'), findsWidgets);
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('question-dialog')), findsNothing);
  });

  testWidgets('秘密情報らしい答えは確かめ、書き直すを選ぶと書いた内容に戻る', (tester) async {
    final files = withQuestion(fixtureFiles(), 0);
    final (c, access) = await _open(tester, files);
    final tag = _first(c.repository!).key.substring(0, 12);
    await _openAnswer(tester, tag);
    const secret = 'password: hunter2-example-value';
    await tester.enterText(find.byKey(const Key('question-answer')), secret);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('question-submit')));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(find.byKey(const Key('question-dialog')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('question-dialog')), findsOneWidget);
    expect(find.text(secret), findsOneWidget);
  });

  testWidgets('狭い画面と大きな文字でも、「確認」のカードと答えるダイアログがあふれない', (tester) async {
    final files = withQuestion(
      fixtureFiles(),
      0,
      question: questionOf(choices: ['あ' * 60, 'い' * 60, 'う' * 60, 'え' * 60]),
    );
    final (c, _) = await _open(
      tester,
      files,
      size: const Size(360, 760),
      textScale: 1.6,
    );
    final tag = _first(c.repository!).key.substring(0, 12);
    await openPage(tester, 'review');
    expect(key('confirm-choice-3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    c.openPage('project:$projectId');
    await tester.pumpAndSettle();
    await openNextRow(tester, tag);
    await tapShown(tester, key('question-label-$tag'));
    expect(key('question-dialog'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
