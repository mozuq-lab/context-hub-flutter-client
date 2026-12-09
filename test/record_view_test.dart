import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart' show RecordView;
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

/// 記録の画面を、記録の種類ごとに描いて、出す欄と出さない欄を確かめる。
/// 画面を役目ごとのファイルに分けても、欄の出し分けと順序が変わらないことを見る。
void main() {
  Future<HubController> sample(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = fixtureFiles();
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
    return c;
  }

  HubRecord recordOf(HubController c, String kind, {String? sourceId}) => c
      .repository!
      .records
      .values
      .firstWhere(
        (r) => r.kind == kind && (sourceId == null || r.sourceId == sourceId),
      );

  Future<void> show(WidgetTester tester, HubController c, HubRecord r) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RecordView(controller: c, record: r),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool shown(String key) => find.byKey(Key(key)).evaluate().isNotEmpty;

  testWidgets('作業要約は本文・訂正と続きの操作・出典を出し、アイデアの欄は出さない', (tester) async {
    final c = await sample(tester);
    final r = recordOf(c, 'work-summary', sourceId: inputId);
    await show(tester, c, r);
    expect(find.text('記録の詳細'), findsOneWidget);
    expect(find.text(r.title), findsWidgets);
    expect(find.byKey(const Key('record-basket')), findsOneWidget);
    expect(find.byKey(const Key('write-correction')), findsOneWidget);
    expect(find.text('訂正を書く'), findsOneWidget);
    expect(shown('write-continuation'), c.repository!.intakeFeatures.continues);
    expect(find.text('出典・日時'), findsOneWidget);
    expect(find.textContaining(r.sourceId), findsWidgets);
    expect(find.byKey(const Key('idea-someday')), findsNothing);
    expect(find.byKey(const Key('organize-retry-panel')), findsNothing);
    expect(find.byKey(const Key('record-attachment')), findsNothing);
    // 欄の順序: 本文の面 → 訂正の操作 → 出典。
    final body = tester.getTopLeft(find.byType(Card).first).dy,
        correction = tester
            .getTopLeft(find.byKey(const Key('write-correction')))
            .dy,
        source = tester.getTopLeft(find.text('出典・日時')).dy;
    expect(body, lessThan(correction));
    expect(correction, lessThan(source));
  });

  testWidgets('メモを開くと最近開いたものに1回だけ残す', (tester) async {
    final c = await sample(tester);
    final r = recordOf(c, 'memo');
    await show(tester, c, r);
    expect(
      c.recents.where((e) => e.kind == 'record' && e.id == r.id),
      hasLength(1),
    );
    expect(c.recents.first.id, r.id);
    expect(find.byKey(const Key('write-correction')), findsOneWidget);
  });

  testWidgets('アイデアはいつかやるの操作を出し、訂正と続きの操作は出さない', (tester) async {
    final c = await sample(tester);
    final r = recordOf(c, 'idea');
    await show(tester, c, r);
    expect(find.byKey(const Key('record-basket')), findsOneWidget);
    expect(
      shown('idea-someday') ||
          shown('idea-someday-listed') ||
          shown('idea-closed'),
      c.repository!.intakeFeatures.someday,
    );
    expect(find.byKey(const Key('write-correction')), findsNothing);
    expect(find.byKey(const Key('write-continuation')), findsNothing);
    expect(find.byKey(const Key('reference-panel')), findsNothing);
    expect(find.text('出典・日時'), findsOneWidget);
  });

  testWidgets('プロジェクトの記録は本文と出典だけを出す', (tester) async {
    final c = await sample(tester);
    final r = recordOf(c, 'project');
    await show(tester, c, r);
    expect(find.byKey(const Key('record-basket')), findsOneWidget);
    for (final key in const [
      'write-correction',
      'write-continuation',
      'organize-retry-panel',
      'record-attachment',
      'reference-panel',
      'record-tags',
      'idea-someday',
    ]) {
      expect(find.byKey(Key(key)), findsNothing, reason: key);
    }
    expect(find.text('出典・日時'), findsOneWidget);
  });

  testWidgets('出典のリンクから元の記録を開ける', (tester) async {
    final c = await sample(tester);
    final r = c.repository!.records.values.firstWhere(
      (r) => r.references.any(c.repository!.records.containsKey),
      orElse: () => recordOf(c, 'idea'),
    );
    final target = r.references
        .map((id) => c.repository!.records[id])
        .whereType<HubRecord>()
        .firstOrNull;
    expect(target, isNotNull, reason: 'サンプルに出典のリンクを持つ記録がある');
    await show(tester, c, r);
    // 本文の面とは別の、出典の欄のボタン。一覧は描く範囲だけを作るので、出典の欄まで送ってから押す。
    final link = find.widgetWithText(TextButton, target!.title);
    await tester.scrollUntilVisible(
      link,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(link.last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<RecordView>(find.byType(RecordView).last).record.id,
      target.id,
    );
  });
}
