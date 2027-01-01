import 'dart:convert';

import 'package:context_hub_client/core/option_ideas.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_list_test.dart' show listOf;
import 'next_vault.dart';

void main() {
  test('独立した前の文も読める。言い回しが違うときは推測せず、伏せ字の抜粋を添える', () {
    const seeds = [
      Seed('いい感じに変えたい。', kind: SeedKind.open),
      Seed('これを変えるべきか', kind: SeedKind.open),
      Seed('どうする？', kind: SeedKind.open),
      Seed('これを決める', kind: SeedKind.question, marks: {'title': 'AIの見出し'}),
    ];
    final files = nextVault(seeds);
    for (final (i, body) in [
      '画面遷移のスライド。いい感じに変えたい。',
      '受付の配置を考え直す。password=example123。',
      'password=example123。どうする？',
    ].indexed) {
      final path = '00_inbox/2026-11-01_${seedInput(i)}.md';
      files[path] = files[path]!.replaceFirst('もとのメモ$i。${seeds[i].text}', body);
    }
    final rows = listOf(files, section: 'open').projects.single.rows;
    expect(rows[0].line, contains('画面遷移のスライド'));
    expect(rows[1].line, contains('受付の配置を考え直す'));
    expect(rows[1].line, contains(seeds[1].text));
    expect(rows[2].line, contains('伏せ字'));
    expect(rows.map((r) => r.line).join(), isNot(contains('example123')));
    expect(rows[3].line, seeds[3].text);
  });

  test('読み取りから外したメモは補足にもAIへの送信にも使わない', () {
    const seeds = [Seed('どうする？', kind: SeedKind.open)];
    final files = nextVault(seeds),
        input = seedInput(0),
        skip = 'OSK-${'1' * 26}';
    files.remove('90_system/receipts/$input.json');
    files['90_system/organize-skips/$skip.json'] = jsonEncode({
      'schema_version': 1,
      'id': skip,
      'input_id': input,
      'action': 'skip',
      'attempts': 0,
      'decided_at': '2026-11-21T00:00:00Z',
    });
    final row = listOf(files, section: 'open').projects.single.rows.single;
    expect(row.line, seeds.first.text);
    final repo = HubRepository(nextSnapshot(files));
    expect(
      () => ideaInput(repo, row.scope, row.item!.key),
      throwsFormatException,
    );
  });

  test('自分で加えた問いは引き取り元があっても問いだけ。作業の記録も本文は渡さない', () {
    final seeds = [
      const Seed('予定を変えるか', kind: SeedKind.open),
      Seed(
        '会場を変えるか',
        kind: SeedKind.question,
        marks: {
          'action': {
            'from': {'input_id': seedInput(0), 'text': '予定を変えるか'},
          },
        },
      ),
      const Seed('集まるか', kind: SeedKind.open),
    ];
    final files = nextVault(seeds),
        path = '00_inbox/2026-11-01_${seedInput(2)}.md';
    files[path] = files[path]!
        .replaceFirst('kind: memo', 'kind: work-summary')
        .replaceFirst('origin: user-note', 'origin: ai-self-report');
    final repo = HubRepository(nextSnapshot(files));
    for (final i in [1, 2]) {
      final userInput = ideaInput(repo, 'context-hub', seedKey(seeds, i));
      expect(userInput, (question: seeds[i].text, memo: ''));
    }
  });

  test('AIが末尾だけ拾った既存の問いをもとの文で補い、識別と根拠・本人の言葉を保つ', () {
    const seeds = [
      Seed('いい感じに変えたい。', kind: SeedKind.open),
      Seed('あとそれぞれの状態表示がちょっとずれている。', kind: SeedKind.open),
      Seed('これをどうする？', kind: SeedKind.question),
      Seed('それをどうする？', kind: SeedKind.open),
      Seed('どの画面から開くか', kind: SeedKind.open),
    ];
    final files = nextVault(seeds);
    void prefix(int i, String text) {
      final path = '00_inbox/2026-11-01_${seedInput(i)}.md';
      files[path] = files[path]!.replaceFirst('もとのメモ$i。', text);
    }

    prefix(0, '画面遷移のスライドを、');
    prefix(1, '「最近のメモ」と「送ったものの一覧」を見比べた。');
    prefix(3, '会場はまだ未定。');
    final rows = listOf(files, section: 'open').projects.single.rows;
    expect(rows[0].line, '画面遷移のスライドをどう改善するか');
    expect(rows[1].line, '『最近のメモ』と『送ったものの一覧』の状態表示のずれをどう直すか');
    expect(rows[2].line, seeds[2].text);
    expect(rows[3].line, contains('会場はまだ未定。それをどうする？'));
    expect(rows[4].line, seeds[4].text);
    for (final (i, row) in rows.indexed) {
      expect(row.shown, seeds[i].text);
      expect(row.item!.key, seedKey(seeds, i));
      expect(row.item!.inputId, seedInput(i));
      expect(row.item!.resolved, isFalse);
      expect(row.entry!.references, isNotEmpty);
    }
  });
}
