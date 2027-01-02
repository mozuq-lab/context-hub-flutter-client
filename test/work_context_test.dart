import 'dart:convert';

import 'package:context_hub_client/ai/guided_services.dart';
import 'package:context_hub_client/core/guided.dart';
import 'package:context_hub_client/storage/vault_access.dart';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/app/guided_controller.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/secrets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'guided_test.dart' show FakeModel, MemorySecrets, question;
import 'next_access.dart';
import 'people_test.dart' show personFiles;
import 'work_activation_test.dart' show declare, open;
import 'work_fixture.dart';

const _project = 'context-hub';
const _old = 'サンプルの検索を確認する';
const _task = '案内図を印刷する';

// 旧まとめと、新しい一覧だけにある項目が同じプロジェクトにある。
SeedAccess _example({void Function(Map<String, dynamic> screen)? edit}) {
  final work = workFixture(
    edit: (screen) {
      final view = screen['view'];
      view['project_ids'] = [_project];
      for (final field in ['items', 'decisions', 'candidates']) {
        for (final row in view[field]) {
          row['project_id'] = _project;
        }
      }
      edit?.call(screen);
    },
  );
  return SeedAccess({...fixtureFiles(), ...work});
}

void main() {
  test('利用開始後は本人の一覧の項目だけを使い、非公開欄と提案はコピーしない', () async {
    final access = _example();
    final c = await open(access);
    expect(await c.context(_project), contains(_old));
    declare(access);
    await c.reload();
    await c.enableWork();
    final text = await c.context(_project);
    expect(text, contains(_task));
    expect(text, contains('やること（1）'));
    expect(text, contains('検討中（1）'));
    expect(text, contains('決めたこと（1）'));
    expect(text, contains('（非公開）'));
    for (final word in [
      _old,
      '次の一手',
      '展示係サンプル',
      '展示の順番',
      '季節順に並べる',
      '色の変化を見せたい',
      '試し刷りは青い紙',
      '照明の準備',
      '雨の日',
    ]) {
      expect(text, isNot(contains(word)), reason: word);
    }
    expect(text.length, lessThanOrEqualTo(6000));
  });

  test('切り替えの途中と未確認、停止中には旧まとめを渡さず、明示的な復帰後だけ元に戻す', () async {
    final access = _example();
    declare(access, 'staging', 1);
    final c = await open(access);
    await expectLater(c.context(_project), throwsFormatException);
    declare(access);
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
    await c.enableWork();
    expect(await c.context(_project), contains(_task));
    declare(access, 'paused', 3);
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
    declare(access, 'legacy', 4);
    await c.reload();
    expect(await c.context(_project), contains(_old));
  });

  test('画面が切り替わった後の文脈かごからも旧まとめは送れない', () async {
    final access = _example();
    final c = await open(access);
    final now = c.repository!.projects[_project]!.nowRecordId!;
    await c.toggleBasket(now);
    expect((await c.bundleContext()).text, contains(_old));
    declare(access);
    await c.reload();
    await c.enableWork();
    await expectLater(c.bundleContext(), throwsFormatException);
    expect(c.inBasket(now), isTrue);
    expect(() => c.repository!.context(_project), throwsFormatException);
  });

  test('かごの原文は履歴として示し、過去の印の相手名を伏せて旧解釈を省く', () async {
    final access = _example(
      edit: (s) {
        s['view']['items'][0]['legacy_marks'] = {'agenda': '原文保存'};
      },
    );
    declare(access);
    final c = await open(access);
    await c.enableWork();
    await c.toggleBasket(c.repository!.inputRecord(inputId)!.id);
    final text = (await c.bundleContext()).text;
    expect(text, isNot(contains(_old)));
    expect(text, contains('（非公開）'));
    expect(text, isNot(contains('有効解釈')));
    expect(text, contains('履歴'));
    access.files.remove(privacyPatternsPath);
    await c.reload();
    await expectLater(c.bundleContext(), throwsFormatException);
    declare(access, 'paused', 3);
    await c.reload();
    await expectLater(c.bundleContext(), throwsFormatException);
  });

  test('かごの出所にも追加規則を適用し、形式の違う旧印は読み飛ばさない', () async {
    final access = _example();
    access.files[privacyPatternsPath] = jsonEncode({
      'schema_version': 1,
      'redact_secrets': true,
      'patterns': [
        {'label': '出所', 'pattern': 'fixture-source'},
      ],
    });
    access.files[inputPath] = access.files[inputPath]!.replaceFirst(
      RegExp(r'^source: .*$', multiLine: true),
      'source: fixture-source',
    );
    declare(access);
    final c = await open(access);
    await c.enableWork();
    await c.toggleBasket(c.repository!.inputRecord(inputId)!.id);
    expect((await c.bundleContext()).text, contains('[伏せ字:出所]'));
    final malformed = _example(
      edit: (s) {
        s['view']['items'][0]['legacy_marks'] = {'wait': '従来の係'};
      },
    );
    declare(malformed);
    final other = await open(malformed);
    await other.enableWork();
    await expectLater(other.context(_project), throwsFormatException);
  });

  test('相手名の表記揺れと同期した追加規則を本文全体で検査する', () async {
    final access = _example(
      edit: (screen) {
        final rows = screen['view']['items'];
        rows[0]['text'] = 'ＳＡＭＰＬＥ係に依頼する';
        rows[1]['text'] = '招待札の文を確認する？';
        rows[1]['waiting_for'] = 'sample係';
      },
    );
    access.files[privacyPatternsPath] = jsonEncode({
      'schema_version': 1,
      'redact_secrets': true,
      'patterns': [
        {'label': '見本', 'pattern': '招待札'},
      ],
    });
    declare(access);
    final c = await open(access);
    await c.enableWork();
    final text = await c.context(_project);
    expect(text, isNot(contains('ＳＡＭＰＬＥ係')));
    expect(text, contains('（非公開）'));
    expect(text, contains('[伏せ字:見本]'));
    expect(text, isNot(contains('招待札')));
    access.files.remove(privacyPatternsPath);
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
  });
  test('プロジェクトのAI相談にも同じ資料を使い、別のプロジェクトの項目を混ぜない', () async {
    final access = _example(
      edit: (s) {
        final v = s['view'];
        v['project_ids'].add('gallery');
        v['items'][1]['project_id'] = 'gallery';
      },
    );
    declare(access);
    final c = await open(access);
    final guided = GuidedController(c);
    addTearDown(guided.dispose);
    expect(guided.buildContext(_project).text, isEmpty);
    expect(guided.buildContext(null).text, isEmpty);
    await c.enableWork();
    final all = guided.buildContext(null).text;
    expect(all, contains('進行中のプロジェクト'));
    expect(all, isNot(contains(_old)));
    expect(all, isNot(contains(_task)));
    final text = guided.buildContext(_project).text;
    expect(text, contains(_task));
    expect(text, contains('検討中（0）'));
    expect(text, isNot(contains(_old)));
    expect(text, isNot(contains('展示係サンプル')));
    expect(text, await c.context(_project));
    access.files['POLICY.md'] = '同期途中';
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
  });

  test('人の別名と以前の印に含まれる相手も伏せ、人の定義を読めない間は渡さない', () async {
    final access = _example(
      edit: (s) {
        final items = s['view']['items'];
        items[0]['text'] = '案内係Ａに依頼する';
        items[1]['text'] = '印刷係サンプルに聞く？';
      },
    );
    final people = personFiles(
      id: 'guide-sample',
      name: '案内係見本',
      aliases: ['案内係A'],
      body: '',
    );
    access.files.addAll(people);
    final id = 'WAIT-${'1' * 26}';
    access.files['90_system/item-waits/$id.json'] = jsonEncode({
      'schema_version': 1,
      'id': id,
      'item_key': '0' * 64,
      'created_at': '2026-09-01T00:00:00Z',
      'waiting': {'who': '印刷係サンプル', 'since': '2026-09-01'},
    });
    declare(access);
    final c = await open(access);
    await c.enableWork();
    final text = await c.context(_project);
    expect('（非公開）'.allMatches(text), hasLength(2));
    expect(text, isNot(contains('印刷係サンプル')));
    expect(text, isNot(contains('案内係Ａ')));
    access.files['40_people/guide-sample/person.md'] = '未着';
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
  });

  test('コピーの直前に届いた欠損・停止で前の一覧や旧まとめを使わない', () async {
    final access = _example();
    declare(access);
    final c = await open(access);
    await c.enableWork();
    final home = access.files.remove('90_system/work/views/a/HOME.md');
    await expectLater(c.context(_project), throwsStateError);
    await expectLater(c.context(_project), throwsFormatException);
    access.files['90_system/work/views/a/HOME.md'] = home!;
    await c.reload();
    expect(await c.context(_project), contains(_task));
    declare(access, 'paused', 3);
    await expectLater(c.context(_project), throwsStateError);
    await expectLater(c.context(_project), throwsFormatException);
    await c.reload();
    declare(access, 'active', 4);
    await c.reload();
    await expectLater(c.context(_project), throwsFormatException);
    await c.enableWork();
    expect(await c.context(_project), contains(_task));
  });

  test('保留を別枠にし、撤回した決定は数えない', () async {
    final access = _example(
      edit: (s) {
        final v = s['view'], summary = s['summary'];
        final question = v['items'][1];
        question.remove('waiting_for');
        question['text'] = 'どの棚を使う？';
        question['state'] = 'held';
        summary['held'] = [question['item_id']];
        summary['counts']['questions'] = 0;
        summary['waiting'] = [];
        v['series'][0]['head_id'] = null;
        v['decisions'][0]['state'] = 'withdrawn';
        v['active_decision_ids'] = [];
        summary['counts']['decisions'] = 0;
        summary['decision_ids'] = [];
      },
    );
    declare(access);
    final c = await open(access);
    await c.enableWork();
    final text = await c.context(_project);
    expect(text, contains('検討中（0）'));
    expect(text, contains('保留中（1）'));
    expect(text, contains('どの棚を使う？'));
    expect(text, contains('決めたこと（0）'));
    expect(text, isNot(contains('WD-')));
    expect(text, isNot(contains('季節順に並べる')));
  });
  test('再開・続き・まとめの送信前にも資料を照合し、古ければ問答を残して止める', () async {
    final access = _example();
    final model = FakeModel()
      ..replies.addAll([
        question('何から始める？', ['確認', '調査']),
        question('いつにする？', ['朝', '昼']),
      ]);
    final c = HubController(
      access,
      sampleLoader: () async => {},
      guided: GuidedServices(model: model, secrets: MemorySecrets('fixture')),
    );
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('trial', '展示会の見本'));
    final g = GuidedController(c);
    await g.load();
    final legacy = g.buildContext(_project);
    await g.start(
      GuidedPurpose.record,
      project: _project,
      context: GuidedContext(
        legacy.text.replaceFirst(
          RegExp(r'出力時点: .* JST'),
          '出力時点: 2020-01-01 00:00 JST',
        ),
        legacy.label,
      ),
    );
    expect(model.prompts.single.context, contains(_old));
    g.dispose();
    declare(access);
    await c.reload();
    await c.enableWork();
    final resumed = GuidedController(c);
    addTearDown(resumed.dispose);
    await resumed.load();
    resumed.resume();
    await resumed.answer(GuidedAnswer.selected(['確認']));
    expect(model.prompts, hasLength(1));
    expect(resumed.active!.steps, hasLength(1));
    expect(resumed.usage!.calls, 1);
    await resumed.ask();
    expect(model.prompts, hasLength(1));
    expect(resumed.error, contains('資料'));
    await resumed.useUpdatedMaterial(resumed.updatedMaterial!);
    expect(model.prompts, hasLength(2));
    expect(model.prompts.last.context, contains(_task));
    expect(model.prompts.last.context, isNot(contains(_old)));
    declare(access, 'paused', 3);
    await resumed.summarize();
    expect(model.prompts, hasLength(2));
    expect(resumed.usage!.calls, 2);
  });
}
