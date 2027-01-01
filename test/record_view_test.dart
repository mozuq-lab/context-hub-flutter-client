import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/views.dart' show RecordView;
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId;
import 'record_vault.dart';

/// 記録1件の画面を、記録の種類ごとに描いて、出す欄・出さない欄と、上からの順を確かめる。
void main() {
  Future<HubController> sample(
    WidgetTester tester, [
    Map<String, String>? vault,
  ]) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = vault ?? fixtureFiles();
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

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  /// 出ている欄を、上からの順に返す。
  List<String> parts(WidgetTester tester) {
    final found = [
      for (final key in const [
        'record-kind',
        'record-body',
        'record-attachment',
        'record-ai',
        'record-tags',
        'write-correction',
        'record-pending',
        'record-values',
        'memo-split',
        'memo-mixed-split',
        'record-reading',
        'organize-retry-panel',
        'record-idea',
        'record-ties',
        'record-related',
        'record-info',
      ])
        if (shown(key)) (key, tester.getTopLeft(find.byKey(Key(key))).dy),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final (key, _) in found) key];
  }

  testWidgets('AIの作業の記録は、本文・編集と続きの操作・読み取り・くわしい情報を並べ、アイデアの操作は出さない', (
    tester,
  ) async {
    final c = await sample(tester);
    final r = recordOf(c, 'work-summary', sourceId: inputId);
    await show(tester, c, r);
    expect(find.text('記録の詳細'), findsOneWidget);
    expect(parts(tester), [
      'record-kind',
      'record-body',
      'write-correction',
      'record-values',
      'record-reading',
      'record-info',
    ]);
    expect(find.text('編集'), findsOneWidget);
    expect(c.repository!.intakeFeatures.continues, isTrue);
    expect(shown('write-continuation'), isTrue);
    // 題名は本文の1行目と同じ文になるので、別には出さない。
    expect(find.text('くわしい情報'), findsOneWidget);
    expect(find.textContaining(r.sourceId), findsNothing);
    await tap(tester, 'record-info');
    expect(
      tester
          .widget<SelectableText>(find.byKey(const Key('record-source')))
          .data,
      allOf(contains(r.sourceId), contains(r.path)),
    );
    await tap(tester, 'record-more');
    expect(shown('record-basket'), isTrue);
    for (final key in ['idea-someday', 'idea-close', 'record-attachment']) {
      expect(shown(key), isFalse, reason: key);
    }
    // 1画面で読んでいるので、「広げて読む」は出さない。
    expect(shown('record-widen'), isFalse);
  });

  testWidgets('メモは、開くと最近開いたものの先頭に残す。アイデアの操作は、アイデアのあるメモにだけ出す', (tester) async {
    final c = await sample(tester);
    for (final (r, idea) in [
      (recordOf(c, 'memo', sourceId: 'IN-01M2DSFVQMH65989604KSVE1PV'), true),
      (recordOf(c, 'memo', sourceId: 'IN-01M2DSFVSNCJSF7XKRPW29TM7M'), false),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await show(tester, c, r);
      expect(parts(tester).take(3), [
        'record-kind',
        'record-body',
        'write-correction',
      ]);
      expect(parts(tester).last, 'record-info');
      expect(shown('record-ai'), isFalse);
      expect(
        c.recents.where((e) => e.kind == 'record' && e.id == r.id),
        hasLength(1),
      );
      expect(c.recents.first.id, r.id);
      expect(shown('write-continuation'), isTrue);
      await tap(tester, 'record-more');
      expect(shown('record-basket'), isTrue);
      expect(shown('idea-someday'), idea, reason: r.sourceId);
    }
  });

  testWidgets('アイデアは、AIがまとめた文だと示し、いつかやるの操作ともとのメモを出す。編集と続きの操作は出さない', (
    tester,
  ) async {
    final c = await sample(tester);
    final r = recordOf(c, 'idea');
    await show(tester, c, r);
    expect(parts(tester), [
      'record-kind',
      'record-body',
      'record-ai',
      'record-values',
      'record-ties',
      'record-info',
    ]);
    expect(c.repository!.intakeFeatures.someday, isTrue);
    expect(c.repository!.somedayGeneratedAt, isNotNull);
    await tap(tester, 'record-more');
    expect(shown('idea-someday'), isTrue);
    expect(shown('record-basket'), isTrue);
    for (final key in const [
      'write-correction',
      'write-continuation',
      'reference-add',
      'excerpt-add',
      'revisit-set',
    ]) {
      expect(shown(key), isFalse, reason: key);
    }
  });

  testWidgets('プロジェクトの記録は、本文ともとのメモとくわしい情報だけを出す', (tester) async {
    final c = await sample(tester);
    final r = recordOf(c, 'project');
    await show(tester, c, r);
    expect(parts(tester), [
      'record-kind',
      'record-body',
      'record-ties',
      'record-info',
    ]);
    await tap(tester, 'record-more');
    expect(shown('record-basket'), isTrue);
    for (final key in const [
      'write-correction',
      'write-continuation',
      'organize-retry-panel',
      'record-attachment',
      'reference-add',
      'record-tags',
      'idea-someday',
    ]) {
      expect(shown(key), isFalse, reason: key);
    }
  });

  group('編集したメモ', () {
    const root = Memo(
          801,
          '窓を開けて寝ると、よく眠れた。',
          at: '2026-11-01T00:00:00Z',
          idea: '窓を開けて寝る',
        ),
        edit = Memo(
          802,
          '窓を閉めて寝ると、よく眠れた。',
          at: '2026-11-02T00:00:00Z',
          edits: 801,
        ),
        read = '2026-11-02T01:00:00Z';
    final before = withMemoList(fixtureFiles(), const [root, edit]),
        late = find.byWidgetPredicate((w) => w is HubNote && w.late);
    HubRecord of(HubController c, String sourceId) =>
        c.repository!.records.values.firstWhere((r) => r.sourceId == sourceId);

    testWidgets('AIが読み終えた後は、手当てが要るようには見せず、自分自身を「もとのメモ」に並べない', (tester) async {
      final c = await sample(
        tester,
        withReadEdit(before, root, edit, at: read),
      );
      for (final sourceId in [root.id, edit.id]) {
        await tester.pumpWidget(const SizedBox());
        await show(tester, c, of(c, sourceId));
        expect(find.textContaining('窓を閉めて寝ると'), findsWidgets);
        expect(late, findsNothing);
        expect(shown('record-before-edit'), isFalse);
        expect(shown('record-unread'), isFalse);
        expect(shown('record-origins'), isFalse);
      }
    });

    testWidgets('アイデアは、編集する前のメモから作ったときだけ知らせ、もとのメモは1回だけ並べる', (tester) async {
      for (final (files, old) in [
        (before, true),
        (withReadEdit(before, root, edit, at: read, idea: '窓を閉めて寝る'), false),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final c = await sample(tester, files);
        await show(tester, c, of(c, ulidId('IDEA', root.n)));
        expect(shown('record-before-edit'), old);
        expect(late, findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => switch (w.key) {
              ValueKey<String>(:final value) => value.startsWith(
                'record-origin-',
              ),
              _ => false,
            },
          ),
          findsOneWidget,
        );
      }
    });
  });

  testWidgets('もとのメモの行から、元の記録を開ける', (tester) async {
    final c = await sample(tester);
    final r = c.repository!.records.values.firstWhere(
      (r) => r.references.any(c.repository!.records.containsKey),
      orElse: () => recordOf(c, 'idea'),
    );
    final target = r.references
        .map((id) => c.repository!.records[id])
        .whereType<HubRecord>()
        .firstOrNull;
    expect(target, isNotNull, reason: 'サンプルに、もとのメモを持つ記録がある');
    await show(tester, c, r);
    await tap(tester, 'record-origin-${target!.sourceId}');
    expect(
      tester.widget<RecordView>(find.byType(RecordView).last).record.id,
      target.id,
    );
  });
}
