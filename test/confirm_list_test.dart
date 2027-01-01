import 'dart:convert';

import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/reflection.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backup_status_test.dart' show check;
import 'concerns_looking_back_test.dart' show twoConcerns;
import 'fixtures.dart' show inputId, nowPath;
import 'item_notes_resumes_test.dart' show withPaused;
import 'item_questions_test.dart' show withQuestion;
import 'milestones_revisits_test.dart' show withRevisit;
import 'next_list_test.dart' show delegated, promised, someday, waitMark;
import 'next_vault.dart';

import 'package:context_hub_client/core/parser.dart';

import 'review_test.dart' show reviewFiles;
import 'work_records_test.dart' show draftJson, draftPath;

const _project = 'context-hub';
const _itemsPath = '90_system/now-items/$_project.json';

/// [index]番目の見本の行を待っている、返事らしいメモ（[input]番目の行のもとのメモ）の一覧を足す。
Map<String, String> withSeedReply(
  Map<String, String> files,
  List<Seed> seeds,
  int index, {
  required int input,
  required String since,
}) => {
  ...files,
  waitRepliesPath: jsonEncode({
    'schema_version': 1,
    'generated_at': '2026-11-30T00:00:00.000Z',
    'max': 10,
    'replies': [
      {
        'project_id': seeds[index].project,
        'item_key': seedKey(seeds, index),
        'section': seedSection(seeds[index]),
        'text': seeds[index].text,
        'since': since,
        'who': '佐藤さん',
        'input_id': seedInput(input),
        'on': '2026-11-28',
        'excerpt': '佐藤さんから見積もりが届いた',
      },
    ],
  }),
};

/// 項目一覧の[index]番目の項目に、[fields]を足す。
Map<String, String> withItemFields(
  Map<String, String> files,
  int index,
  Map<String, Object?> fields,
) {
  final list = jsonDecode(files[_itemsPath]!) as Map<String, dynamic>;
  ((list['items'] as List)[index] as Map).addAll(fields);
  return {...files, _itemsPath: jsonEncode(list)};
}

HubRepository _repo(Map<String, String> files) {
  final repo = HubRepository(nextSnapshot(files));
  expect(repo.warnings, isEmpty);
  return repo;
}

List<ConfirmCard> _cards(
  HubRepository repo, {
  bool Function(IntakeStatus)? mine,
  DateTime? now,
}) => confirmCardsOf(
  repo,
  reflection: Reflection.of(repo, mine: mine ?? (_) => true),
  now: now ?? nextNow,
);

void main() {
  test('返事待ちは、返事らしいメモがあるものと、見直す日が来たものだけを1件ずつ聞く', () {
    final seeds = [
      Seed('見積もりを待つ', marks: waitMark('2026-11-20', who: '佐藤さん')),
      Seed(
        '資料の確認を待つ',
        marks: waitMark('2026-11-10', review: '2026-12-01'),
        day: 2,
      ),
      Seed(
        '来週まで待つ',
        marks: waitMark('2026-11-10', review: '2026-12-02'),
        day: 3,
      ),
      Seed(
        '未定の返事を待つ',
        project: unassignedScope,
        marks: waitMark('2026-11-05', review: '2026-11-30'),
        day: 4,
      ),
      // 任せたこと・頼まれたことは、返事待ちとして聞かない。
      Seed(
        '任せたこと',
        marks: {
          ...waitMark('2026-11-10', review: '2026-12-01'),
          ...delegated,
        },
        day: 5,
      ),
      Seed(
        '頼まれたこと',
        marks: {
          ...waitMark('2026-11-10', review: '2026-12-01'),
          ...promised,
        },
        day: 6,
      ),
      const Seed('もとのメモ', kind: SeedKind.summary, day: 28),
    ];
    final cards = _cards(
      _repo(
        withSeedReply(
          nextVault(seeds),
          seeds,
          0,
          input: 6,
          since: '2026-11-20',
        ),
      ),
    );
    expect(
      [
        for (final c in cards)
          (c.runtimeType, c is ItemCard ? c.item.text.trim() : null),
      ],
      [
        (ReplyCard, '見積もりを待つ'),
        // 待ち始めた日の古い順。
        (WaitCheckCard, '未定の返事を待つ'),
        (WaitCheckCard, '資料の確認を待つ'),
      ],
    );
    final reply = cards.first as ReplyCard;
    expect((reply.scope, reply.reply.excerpt), (_project, '佐藤さんから見積もりが届いた'));
    expect((cards[1] as WaitCheckCard).scope, unassignedScope);
    // 同じ件は、読み直しても同じ名前になり、名前は重ならない。
    expect({for (final c in cards) c.id}, hasLength(cards.length));
  });

  test('失敗と止まったものを先に、任せたAIからの質問、日が来たものの順に並べる', () {
    final backup = check(
      'A',
      archivedAt: '2026-10-01T00:00:00.000Z',
      checkedAt: '2026-10-02T00:00:00.000Z',
    );
    var files = nextVault(const [
      Seed('見積もりを書く', marks: delegated),
      Seed('掲示の文面', kind: SeedKind.summary, day: 2),
    ]);
    files = withQuestion(files, 0);
    files = twoConcerns(files: files, reviewOn: '2026-12-01');
    files = withRevisit(files, n: 1, input: inputId, on: '2026-12-01');
    files = {
      ...files,
      backup.key: backup.value,
      '90_system/conflicts/NOW.$_project.01M2DSFVRRA5MFS95MKFPP2CCZ.md':
          files[nowPath]!,
      nowPath: files[nowPath]!.replaceFirst('- 不明', '- 手で直した現在地'),
      '90_system/receipts/${seedInput(1)}.json': jsonEncode({
        ...jsonDecode(files['90_system/receipts/${seedInput(1)}.json']!)
            as Map<String, dynamic>,
        'status': 'failed',
        'attempts': 2,
        'result': null,
        'error': 'モデルの応答を読めませんでした',
      }),
    };
    final repo = HubRepository(nextSnapshot(files));
    IntakeStatus refused(String id) => IntakeStatus(
      id: id,
      path: 'Input/$id.md',
      title: '依頼$id',
      operation: 'item-effort',
      state: 'rejected',
    );
    repo.intake
      ..clear()
      ..addAll([refused('A'), refused('B')]);
    final cards = _cards(
      repo,
      // ほかの端末が送った依頼は、この端末では手当てできないので聞かない。
      mine: (s) => s.id == 'A',
      now: nextNow,
    );
    expect(
      [for (final c in cards) c.runtimeType],
      [
        RefusedCard,
        UnreadCard,
        BackupCard,
        ConflictCard,
        QuestionCard,
        RevisitCard,
        ConcernCard,
      ],
    );
    expect((cards.first as RefusedCard).status.id, 'A');
    expect({for (final c in cards) c.id}, hasLength(cards.length));

    // 日が来るまでは聞かない。
    final before = _cards(
      HubRepository(nextSnapshot(files)),
      now: nextNow.subtract(const Duration(days: 1)),
    );
    expect(before.whereType<RevisitCard>(), isEmpty);
    expect(before.whereType<ConcernCard>(), isEmpty);
  });

  test('休んでいるプロジェクトは、また始めるかを考える日が来たら聞く', () {
    final files = withPaused(resumeOn: '2026-12-01');
    HubRepository repo() => HubRepository(nextSnapshot(files));
    final cards = _cards(repo());
    expect(cards.whereType<ResumeCard>().single.project.id, _project);
    expect(
      _cards(
        repo(),
        now: nextNow.subtract(const Duration(days: 1)),
      ).whereType<ResumeCard>(),
      isEmpty,
    );
  });

  group('まとめて見るもの', () {
    test('種類ごとに数え、中身のある種類だけを決まった順に並べる', () {
      final seeds = [
        const Seed('本人の行動'),
        const Seed('AIが拾った行動', kind: SeedKind.summary, day: 3),
        const Seed('印刷所をどこにするか', kind: SeedKind.question, day: 4),
        const Seed('紙の種類', kind: SeedKind.open, day: 5),
        // 未解決の欄の返事待ちは「次の一手」に並ぶので、決めていないことには入れない。
        Seed(
          '返事待ちの問い',
          kind: SeedKind.question,
          marks: waitMark('2026-11-20'),
          day: 6,
        ),
        const Seed('いつかやる問い', kind: SeedKind.question, marks: someday, day: 7),
      ];
      var files = {
        // 候補の一覧は、確認待ちの候補（プロジェクト案1件とほか3件）のある見本のものを使う。
        ...nextVault(
          seeds,
          projects: {
            'garden': (title: '庭の手入れ', moved: '2026-11-01T09:00:00+09:00'),
          },
        )..remove('90_system/review/index.json'),
        draftPath: draftJson(),
      };
      files = {...reviewFiles(), ...files};
      files = withItemFields(files, 0, {
        'hints': [
          {
            'input_id': seedInput(1),
            'quote': '本人の行動は済んだ',
            'at': '2026-11-03T00:00:00.000Z',
          },
        ],
      });
      final groups = ConfirmGroups(
        HubRepository(nextSnapshot(files)),
        now: nextNow,
      );
      expect(groups.present, [
        ConfirmGroup.done,
        ConfirmGroup.stall,
        ConfirmGroup.proposal,
        ConfirmGroup.candidate,
        ConfirmGroup.policy,
        ConfirmGroup.open,
        ConfirmGroup.draft,
      ]);
      expect(groups.done.single.item.text.trim(), '本人の行動');
      expect(groups.done.single.hints.single.quote, '本人の行動は済んだ');
      expect([for (final p in groups.stalled) p.id], ['garden']);
      expect([for (final r in groups.candidates) r.text], ['AIが拾った行動']);
      expect([
        for (final r in groups.open) r.text,
      ], unorderedEquals(['印刷所をどこにするか', '紙の種類']));
      expect((groups.proposals.length, groups.policies.length), (1, 3));
      expect(groups.count(ConfirmGroup.someday), 0);
    });

    test('決めなくてよい・決まったと答えたものは、反映を待たずに「まだ決めていないこと」から外す', () {
      final seeds = [
        const Seed('印刷所をどこにするか', kind: SeedKind.question),
        const Seed('紙の種類', kind: SeedKind.open, day: 3),
      ];
      final id = 'REQ-${'1' * 32}', files = nextVault(seeds);
      files['Input/$id.md'] = encodePacket({
        'schema_version': 1,
        'request_id': id,
        'source': 'context-hub-client/test',
        'occurred_at': '2026-12-01T00:00:00Z',
        'operation': 'item-resolution',
        'project_id': _project,
        'item_key': seedKey(seeds, 1),
        'action': 'exclude',
        'reason': 'outdated',
        'confirmed': true,
      }, '');
      final groups = ConfirmGroups(_repo(files), now: nextNow);
      expect([for (final r in groups.open) r.text], ['印刷所をどこにするか']);
      expect(groups.count(ConfirmGroup.open), 1);
    });

    test('AIの読み取り（確かめていない現在地・前の作業の記録にだけある文）は、決めることに数えず分けて持つ', () {
      const difference = '過去の報告との差異（矛盾・時点差は未確認）: ';
      final seeds = [
        const Seed('紙の種類', kind: SeedKind.open),
        const Seed('登録の画面ができた', kind: SeedKind.reading, day: 2),
        const Seed('前の版で動いた', kind: SeedKind.open, label: difference, day: 3),
        // 次の一手の読み取りは、今までどおり「やることの候補」に並ぶ。
        const Seed('写真を撮り直す', kind: SeedKind.unverified, day: 4),
        // 本人の印を付けたものは、本人のものとして並べる。
        Seed(
          '期日を付けた読み取り',
          kind: SeedKind.reading,
          marks: dueMark('2026-12-10'),
          day: 5,
        ),
      ];
      final files = nextVault(seeds);
      final groups = ConfirmGroups(_repo(files), now: nextNow);
      expect([for (final r in groups.open) r.text], ['期日を付けた読み取り', '紙の種類']);
      expect(groups.count(ConfirmGroup.open), 2);
      expect(
        [for (final r in groups.readings) r.text],
        ['登録の画面ができた', '前の版で動いた'],
      );
      expect([for (final r in groups.candidates) r.text], ['写真を撮り直す']);
      // 押した行を右の欄に出せるよう、並びからも見つかる。
      expect(groups.openList.find(groups.readings.first.id), isNotNull);

      // 外した読み取りは、反映を待たずに消える。
      final id = 'REQ-${'1' * 32}';
      files['Input/$id.md'] = encodePacket({
        'schema_version': 1,
        'request_id': id,
        'source': 'context-hub-client/test',
        'occurred_at': '2026-12-01T00:00:00Z',
        'operation': 'item-resolution',
        'project_id': _project,
        'item_key': seedKey(seeds, 1),
        'action': 'exclude',
        'reason': 'outdated',
        'confirmed': true,
      }, '');
      expect(
        [
          for (final r in ConfirmGroups(_repo(files), now: nextNow).readings)
            r.text,
        ],
        ['前の版で動いた'],
      );
    });

    test('AIの読み取りしかなければ、「まだ決めていないこと」は並べない', () {
      final groups = ConfirmGroups(
        _repo(nextVault([const Seed('登録の画面ができた', kind: SeedKind.reading)])),
        now: nextNow,
      );
      expect(groups.present, isEmpty);
      expect(groups.readings, hasLength(1));
    });

    test('同じメモの同じ文が、現在地と決めることの両方に抜き出されていたら、決めることの1件にする', () {
      const seeds = [
        Seed('支払いは8月末', kind: SeedKind.reading),
        Seed('紙の種類', kind: SeedKind.open, day: 2),
      ];
      final files = nextVault(seeds);
      // 本体はNOWに2行載せ、項目一覧には先の1件（「未確認」）だけを載せる。
      final now = '10_projects/$_project/NOW.md',
          row = files[now]!
              .split('\n')
              .singleWhere((l) => l.startsWith('- 未確認: 支払いは8月末'));
      for (final rows in [
        [row, row.replaceFirst('未確認: ', '未解決: ')],
        [row, row.replaceFirst('未確認: ', '提案・判断待ち: ')],
      ]) {
        final repo = _repo({
              ...files,
              now: files[now]!.replaceFirst(row, rows.join('\n')),
            }),
            groups = ConfirmGroups(repo, now: nextNow);
        expect(
          [for (final r in groups.open) (r.text, r.item?.key)],
          [('支払いは8月末', seedKey(seeds, 0)), ('紙の種類', seedKey(seeds, 1))],
        );
        expect(groups.readings, isEmpty);
        expect(groups.count(ConfirmGroup.open), 2);
        // プロジェクトの画面にも、1行だけ並ぶ。
        expect(repo.projects[_project]!.sections['open'], hasLength(2));
      }
    });

    test('現在地と次の一手の両方に抜き出された文は候補に、処理記録が届くまでの文は決めることに置く', () {
      const seeds = [
        Seed('写真を撮り直す', kind: SeedKind.unverified),
        Seed('登録の画面ができた', kind: SeedKind.reading, day: 2),
      ];
      final files = nextVault(seeds),
          receipt = '90_system/receipts/${seedInput(0)}.json',
          read = jsonDecode(files[receipt]!) as Map<String, dynamic>;
      final extracted = (read['result'] as Map)['extracted'] as Map;
      extracted['current'] = extracted['next'];
      final both = ConfirmGroups(
        _repo({...files, receipt: jsonEncode(read)}),
        now: nextNow,
      );
      expect([for (final r in both.candidates) r.text], ['写真を撮り直す']);
      expect([for (final r in both.readings) r.text], ['登録の画面ができた']);
      // 処理記録が後から届く間は、何の文か分からないので、隠さずに並べる。
      final late = ConfirmGroups(
        _repo({...files}..remove('90_system/receipts/${seedInput(1)}.json')),
        now: nextNow,
      );
      expect([for (final r in late.open) r.text], ['登録の画面ができた']);
      expect(late.readings, isEmpty);
    });

    test('見直す日まで休ませた問いと、順番待ちの問いは、数えずに分けて持つ', () {
      final seeds = [
        const Seed('紙の種類', kind: SeedKind.open),
        Seed(
          '休ませた問い',
          kind: SeedKind.question,
          marks: dueMark(null, review: '2026-12-20'),
          day: 2,
        ),
        const Seed('見積もりを取る', day: 3),
        const Seed('順番待ちの問い', kind: SeedKind.question, day: 4),
      ];
      seeds[3] = Seed(
        '順番待ちの問い',
        kind: SeedKind.question,
        marks: {
          'after': {
            'id': 'BLK-${'1' * 26}',
            'items': [
              {
                'project_id': _project,
                'item_key': seedKey(seeds, 2),
                'section': 'next',
                'text': seeds[2].text,
                'input_id': seedInput(2),
              },
            ],
          },
        },
        day: 4,
      );
      final groups = ConfirmGroups(_repo(nextVault(seeds)), now: nextNow);
      expect([for (final r in groups.open) r.text], ['紙の種類']);
      expect(groups.count(ConfirmGroup.open), 1);
      expect([for (final r in groups.shelved) r.text], ['順番待ちの問い', '休ませた問い']);
    });

    test('見直していない「いつかやる」は、休むのをやめる日を決めたものを除いて数える', () {
      final stale = ConfirmGroups(
        HubRepository(nextSnapshot(withPaused())),
        now: nextNow,
      );
      expect(stale.someday.single.id, _project);
      final decided = ConfirmGroups(
        HubRepository(nextSnapshot(withPaused(resumeOn: '2026-12-24'))),
        now: nextNow,
      );
      expect(decided.someday, isEmpty);
    });
  });
}
