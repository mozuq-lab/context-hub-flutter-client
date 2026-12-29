import 'dart:convert';

import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/wait_replies.dart';

import 'backup_status_test.dart' show check;
import 'concerns_looking_back_test.dart' show twoConcerns;
import 'decisions_test.dart' show decision, repeat, withDecisions;
import 'fixtures.dart' show inputId, nowPath;
import 'item_questions_test.dart' show withQuestion;
import 'milestones_revisits_test.dart' show ulidId, withRevisit;
import 'next_list_test.dart' show waitMark;
import 'next_vault.dart';
import 'review_test.dart' show reviewFiles;
import 'work_records_test.dart' show draftJson, draftPath;

/// 「確認」に並ぶものの見本。答えるカード（受け付けられなかった依頼を除く9種類）と、まとめて見るもの9種類が、
/// どれも1件以上そろった架空のVaultを作る。日が来たものは、テストを動かす日を今日として作る。

const confirmProject = 'context-hub';
const _itemsPath = '90_system/now-items/$confirmProject.json';

/// 見本の行。並びは[ConfirmSeed]の順。[long]なら、文を長くする（はみ出しを探すとき）。
enum ConfirmSeed {
  /// 済んだと読めるメモがある行動。
  settled('会場の見積もりを頼む'),

  /// 返事らしいメモがある返事待ちと、見直す日が来た返事待ち。
  replied('校正の返事を待つ'),
  overdue('印刷所の返事を待つ'),

  /// AIに任せて、質問が来ている行動。
  asked('掲示の文面をまとめる'),

  /// まだ決めていないこと（選択肢を並べた自分の問い・AIが拾った問い）。
  choosing('冊子の部数をどうするか'),
  undecided('紙の種類をどうするか'),

  /// 決めて、答え合わせの日が来た問い。
  decided('配る場所をどうするか'),

  /// やることの候補（AIが拾っただけの行）。
  candidate('案内の文に地図を載せる'),
  offered('見積もりを2社から取る'),

  /// もとのメモ（済んだと読める文・返事かもしれない文・AIが読めなかったメモ）。
  doneMemo('会場の見積もりは昨日もらった'),
  replyMemo('佐藤さんから校正が戻ってきた'),
  unread('AIが読めなかった覚え書き'),

  /// 止まっているプロジェクトの行動。
  stalled('苗を注文する'),

  /// 決めることの欄に載る、AIの読み取り（確かめていない現在地）。
  reading('冊子の下書きができた');

  const ConfirmSeed(this.text);
  final String text;
}

const _tail = '。決まったことを冊子の最後のページと掲示物の両方に書き足し、印刷所に渡す前に、もう一度みんなで読み合わせる';

List<Seed> confirmSeeds({bool long = false}) {
  final today = hubToday();
  String day(int days) => addScheduleDays(today, days);
  return [
    for (final (i, s) in ConfirmSeed.values.indexed)
      Seed(
        long ? '${s.text}$_tail' : s.text,
        day: i + 1,
        project: s == ConfirmSeed.stalled ? 'garden' : confirmProject,
        kind: switch (s) {
          ConfirmSeed.choosing || ConfirmSeed.decided => SeedKind.question,
          ConfirmSeed.undecided || ConfirmSeed.reading => SeedKind.open,
          ConfirmSeed.candidate => SeedKind.unverified,
          ConfirmSeed.offered => SeedKind.proposal,
          ConfirmSeed.doneMemo ||
          ConfirmSeed.replyMemo ||
          ConfirmSeed.unread => SeedKind.summary,
          _ => SeedKind.own,
        },
        label: s == ConfirmSeed.reading ? '未確認: ' : null,
        marks: switch (s) {
          ConfirmSeed.settled => {
            'hints': [
              {
                'input_id': seedInput(ConfirmSeed.doneMemo.index),
                'quote': ConfirmSeed.doneMemo.text,
                'at': '2026-11-20T00:00:00.000Z',
              },
            ],
          },
          ConfirmSeed.replied => waitMark(day(-12), who: '佐藤さん'),
          ConfirmSeed.overdue => waitMark(day(-20), review: today),
          ConfirmSeed.choosing => {
            'options': {
              'id': 'OPT-${'1' * 26}',
              'since': day(-20),
              'list': [
                {'label': '300部', 'pros': '去年の残りと合わせて足りる'},
                {
                  'label': long ? '500部を2回に分けて刷り、残りは次の年に回す' : '500部',
                  'cons': '余るかもしれない',
                },
              ],
            },
          },
          ConfirmSeed.decided => {
            'resolution': {'id': confirmDecision, 'at': '2026-10-01T00:00:00Z'},
          },
          _ => const {},
        },
      ),
  ];
}

/// 答え合わせの日が来た、解決の記録。
final confirmDecision = ulidId('RES', 1);

/// 見本のVault。[long]なら、行・プロジェクト名・質問・選択肢を長くする。
Map<String, String> confirmVault({bool long = false}) {
  final today = hubToday(), seeds = confirmSeeds(long: long);
  String day(int days) => addScheduleDays(today, days);
  String moved(int days) => '${day(days)}T09:00:00+09:00';
  String name(String title) =>
      long ? '$titleと、春の地域イベントで配る冊子と掲示物をまとめて作り直す計画' : title;
  String key(ConfirmSeed s) => seedKey(seeds, s.index);
  var files = {
    ...reviewFiles(),
    // 候補の一覧（プロジェクト案と方針の候補）は、確認待ちの見本のものを使う。
    ...nextVault(
      seeds,
      projects: {
        confirmProject: (title: name('案内の冊子'), moved: moved(-1)),
        'garden': (title: name('庭の手入れ'), moved: moved(-40)),
        'novel': (title: name('小説'), moved: moved(-60)),
        'zine': (title: name('小冊子'), moved: moved(-90)),
      },
    )..remove('90_system/review/index.json'),
    draftPath: draftJson(),
  };
  files = withQuestion(
    files,
    ConfirmSeed.asked.index,
    question: long
        ? {
            'ask_id': ulidId('QST', 1),
            'state': 'open',
            'text': '掲示の文面は、会場の案内と冊子の配り方のどちらを先に書きますか。どちらも同じ大きさの紙に載せる前提です',
            'choices': ['会場の案内を先に書いて、冊子の配り方は裏の面に回す', '冊子の配り方を先に', '分けて2枚'],
            'by': 'claude-code',
            'asked_on': day(-1),
          }
        : null,
  );
  if (long) {
    // 前に似た問いを決めている問い（問いの下に、前の結論と3つの返事が出る）。
    files = withDecisions(
      files,
      decisions: [decision(1)],
      repeats: [repeat(key(ConfirmSeed.undecided))],
    );
  }
  files = twoConcerns(files: files, reviewOn: today);
  files = withRevisit(files, n: 1, input: inputId, on: today, note: '続きを考える');
  // AIが読めなかったメモ。
  final receipt =
      '90_system/receipts/${seedInput(ConfirmSeed.unread.index)}.json';
  files[receipt] = jsonEncode({
    ...jsonDecode(files[receipt]!) as Map<String, dynamic>,
    'status': 'failed',
    'attempts': 2,
    'result': null,
    'error': 'モデルの応答を読めませんでした',
  });
  // 休んでいるプロジェクト。片方は、また始めるかを考える日が来ていて、もう片方は、長く見直していない。
  for (final id in ['novel', 'zine']) {
    final path = '10_projects/$id/project.md',
        doc = parseMarkdown(files[path]!);
    files[path] = encodePacket({...doc.meta, 'status': 'paused'}, doc.body);
  }
  files['90_system/someday.json'] = jsonEncode({
    'schema_version': 1,
    'generated_at': '2026-11-30T00:00:00.000Z',
    'review_days': 30,
    'entries': [
      for (final (id, title, resume) in [
        ('novel', '小説', today),
        ('zine', '小冊子', null),
      ])
        {
          'kind': 'project',
          'project_id': id,
          'title': name(title),
          'since': day(-80),
          'reviewed': day(-80),
          'resume_on': ?resume,
        },
    ],
  });
  // 候補の一覧は、いまのプロジェクトの定義に合わせる（ずれていると、「使う場所」に選べない）。
  const index = '90_system/review/index.json';
  files[index] = jsonEncode({
    ...jsonDecode(files[index]!) as Map<String, dynamic>,
    'projects': [
      for (final id in [confirmProject, 'garden', 'novel', 'zine'])
        {
          'id': id,
          'title': parseMarkdown(files['10_projects/$id/project.md']!)
              .meta['title'],
          'path': '10_projects/$id/project.md',
          'hash': digest(files['10_projects/$id/project.md']!),
        },
    ],
  });
  final backup = check(
    'A',
    archivedAt: '${day(-40)}T00:00:00.000Z',
    checkedAt: '${day(-39)}T00:00:00.000Z',
  );
  return {
    ...files,
    backup.key: backup.value,
    waitRepliesPath: jsonEncode({
      'schema_version': 1,
      'generated_at': '2026-11-30T00:00:00.000Z',
      'max': 10,
      'replies': [
        {
          'project_id': confirmProject,
          'item_key': key(ConfirmSeed.replied),
          'section': 'next',
          'text': seeds[ConfirmSeed.replied.index].text,
          'since': day(-12),
          'who': '佐藤さん',
          'input_id': seedInput(ConfirmSeed.replyMemo.index),
          'on': '2026-11-${ConfirmSeed.replyMemo.index + 1}',
          'excerpt': ConfirmSeed.replyMemo.text,
        },
      ],
    }),
    // 決めたことと、答え合わせの日。
    '90_system/item-resolutions/$confirmDecision.json': jsonEncode({
      'schema_version': 1,
      'id': confirmDecision,
      'project_id': confirmProject,
      'item_key': key(ConfirmSeed.decided),
      'section': 'open',
      'text': seeds[ConfirmSeed.decided.index].text,
      'input_id': seedInput(ConfirmSeed.decided.index),
      'action': 'resolve',
      'source': 'test',
      'created_at': '2026-10-01T00:00:00.000Z',
    }),
    '90_system/decision-checks/${ulidId('DCK', 1)}.json': jsonEncode({
      'schema_version': 1,
      'id': ulidId('DCK', 1),
      'project_id': confirmProject,
      'item_key': key(ConfirmSeed.decided),
      'section': 'open',
      'text': seeds[ConfirmSeed.decided.index].text,
      'input_id': seedInput(ConfirmSeed.decided.index),
      'resolution': confirmDecision,
      'check_on': today,
      'source': 'test',
      'created_at': '2026-10-01T00:00:00.000Z',
    }),
    // 手で書き換えて、更新が止まったまとめ。
    '90_system/conflicts/NOW.$confirmProject.01M2DSFVRRA5MFS95MKFPP2CCZ.md':
        files[nowPath]!,
    nowPath: files[nowPath]!.replaceFirst('- 不明', '- 手で直した現在地'),
  };
}

/// [confirmVault]に並ぶはずの、まとめて見るもの。
const confirmVaultGroups = ConfirmGroup.values;

/// 項目一覧の、見本の行[seed]の中身を変える。
Map<String, String> withConfirmItem(
  Map<String, String> files,
  ConfirmSeed seed,
  Map<String, Object?> fields,
) {
  final list = jsonDecode(files[_itemsPath]!) as Map<String, dynamic>,
      seeds = confirmSeeds(),
      key = seedKey(seeds, seed.index);
  for (final item in list['items'] as List) {
    if ((item as Map)['key'] == key) item.addAll(fields);
  }
  return {...files, _itemsPath: jsonEncode(list)};
}

/// 対応表から[operations]の対応を外した、古い本体の見本にする。
Map<String, String> withoutOperation(
  Map<String, String> files,
  String operation,
) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != operation) o,
  ];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}
