import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';

import 'blocks_day_close_withdraw_test.dart' show openKey, withResolved;
import 'day_view_test.dart' show withDays;
import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// 日付から振り返るのサンプル（完了1件・一覧にない完了1件・戻した項目1件）に、
/// 選択肢から決めた未解決と、誤りとして外した項目と、別のプロジェクトの片付けた項目を足す。
Map<String, String> withDone(Map<String, String> files) => {
  ...withResolved(withDays(files), openKey),
  ...Map.fromEntries([
    itemRecord(
      'item-options',
      'OPT-01KAXQZ0000000000000000001',
      openKey,
      '2026-11-26T03:00:00Z',
      {
        'options': {
          'since': '2026-11-20',
          'list': [
            {'label': '表計算で出す'},
            {'label': 'PDFで出す'},
          ],
        },
        'decision': {
          'chosen': 'PDFで出す',
          'reason': '相手が印刷する',
          'resolution': 'RES-01KAXQZ0000000000000000005',
        },
        'text': 'Discord実機接続は承認後に確認する。',
      },
      section: 'open',
    ),
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000005',
      openKey,
      '2026-11-26T03:00:00Z',
      {'action': 'resolve', 'text': 'Discord実機接続は承認後に確認する。'},
      section: 'open',
    ),
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000006',
      'c' * 64,
      '2026-11-27T03:00:00Z',
      {'action': 'exclude', 'reason': 'outdated', 'text': '見積書の古い話'},
    ),
  ]),
  '90_system/item-resolutions/RES-01KAXQZ0000000000000000007.json': jsonEncode({
    'schema_version': 1,
    'id': 'RES-01KAXQZ0000000000000000007',
    'project_id': '_unassigned',
    'item_key': 'd' * 64,
    'section': 'next',
    'text': '見積書を印刷する',
    'input_id': 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
    'action': 'resolve',
    'source': 'test',
    'created_at': '2026-11-28T03:00:00Z',
  }),
};

void main() {
  test('片付けた項目を探し、外した・戻した項目は出さず、選択肢から決めた案と理由でも探せる（本体のfind --kind doneと同じ）', () {
    final repo = HubRepository(fixture(withDone(fixtureFiles())));
    const done = SearchFilter(kinds: {'done'});
    // 絞り込みだけなら片付けた日の新しい順。戻した項目と誤りとして外した項目は出さない。
    expect(repo.searchDone('', done).map((d) => d.id).toList(), [
      'RES-01KAXQZ0000000000000000007',
      'RES-01KAXQZ0000000000000000005',
      'RES-01KAXQZ0000000000000000002',
      'RES-01KAXQZ0000000000000000001',
    ]);
    expect(repo.searchDone('戻した項目', done), isEmpty);
    expect(repo.searchDone('古い話', done), isEmpty);

    // 選んだ案と理由でも見つかる。見出しと決めた案を添える。
    final decided = repo.searchDone('相手が印刷', done).single;
    expect(decided.heading, '解決にした未解決');
    expect(decided.decision?.chosen, 'PDFで出す');
    expect(decided.item, isNotNull);
    final action = repo.searchDone('印刷する', done);
    expect(action.map((d) => d.heading), ['完了にした行動', '解決にした未解決']);
    expect(action.first.place, 'プロジェクト未定');
    // 本体と同じく、見出し（片付け方）でも引ける。
    expect(
      repo.searchDone('完了にした行動', done).map((d) => d.heading),
      ['完了にした行動'],
    );

    // 種類を指定しない検索にも出る。ほかの種類だけ・タグで絞ったときは出さない。
    expect(repo.searchDone('見積'), hasLength(1));
    expect(repo.searchDone('見積', const SearchFilter(kinds: {'memo'})), isEmpty);
    expect(repo.searchDone('見積', const SearchFilter(tag: '仕事')), isEmpty);
    // 記録の検索は片付けた項目だけの絞り込みでは何も返さない。
    expect(repo.search('見積', done), isEmpty);

    // プロジェクトと期間（片付けた日）で絞り込む。
    expect(
      repo
          .searchDone(
            '',
            SearchFilter(kinds: const {'done'}, project: projectId),
          )
          .map((d) => d.id),
      isNot(contains('RES-01KAXQZ0000000000000000007')),
    );
    expect(
      repo
          .searchDone(
            '',
            SearchFilter(
              kinds: const {'done'},
              since: DateTime.utc(2026, 11, 26),
              until: DateTime.utc(2026, 11, 27),
            ),
          )
          .map((d) => d.id)
          .toList(),
      ['RES-01KAXQZ0000000000000000005'],
    );
  });

  testWidgets('検索の種類「片付けた項目」で片付けた項目を一覧し、押すと項目の詳細を開く', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withDone(fixtureFiles());
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search-query')), '相手が印刷');
    await tester.pumpAndSettle();
    expect(find.text('1件（片付けた項目 1件を含む）'), findsOneWidget);
    expect(find.text('片付けた項目（1件）'), findsOneWidget);
    expect(find.textContaining('「PDFで出す」にした（理由: 相手が印刷する）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-kind-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-done-0')), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-done-0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Discord実機接続は承認後に確認する。'), findsWidgets);
    expect(find.textContaining('解決にした：「PDFで出す」にした'), findsOneWidget);
  });
}
