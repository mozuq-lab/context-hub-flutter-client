import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'blocks_day_close_withdraw_test.dart' show nextKey;
import 'capture_test.dart' show TempAccess, location;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'fixtures.dart';

/// 本体が書く形で、項目一覧の項目に資料を添える。
Map<String, String> withReferences(
  Map<String, String> files,
  int index,
  List<Object?>? references,
) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  if (references == null) {
    item.remove('references');
  } else {
    item['references'] = references;
  }
  return {...files, path: jsonEncode(items)};
}

/// 対応表から、資料の対応を外す（対応前の本体）。
Map<String, String> withoutItemReferences(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'item-references') o,
  ];
  features.remove('item_references');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 外部で開いたURLを覚える。
class _OpeningAccess extends MemoryUIAccess {
  final opened = <String>[];
  @override
  Future<void> openExternal(String url) async => opened.add(url);
}

void main() {
  const memo = 'IN-01M2DSFVRRA5MFS95MKFPP2CCM';

  test('対応表と項目一覧から資料を読み、不正な資料の一覧は使わない', () {
    final repo = HubRepository(
      fixture(
        withReferences(fixtureFiles(), 0, [
          {'kind': 'input', 'input_id': memo, 'title': '検索のメモ'},
          {'kind': 'url', 'url': 'https://example.com/a'},
        ]),
      ),
    );
    expect(repo.intakeFeatures.itemReferences, isTrue);
    expect(repo.intakeFeatures.itemReferenceLimits, (
      max: 5,
      titleMaxChars: 100,
      urlMaxChars: 500,
    ));
    final item = repo.projects[projectId]!.nowItems.first;
    expect(item.references, [
      const ItemReference.input(memo, title: '検索のメモ'),
      const ItemReference.url('https://example.com/a'),
    ]);
    expect(repo.projects[projectId]!.nowItems[1].references, isEmpty);
    expect(itemRecordLabel(item), contains('資料2件'));
    expect(repo.warnings, isEmpty);

    final old = HubRepository(fixture(withoutItemReferences(fixtureFiles())));
    expect(old.intakeFeatures.itemReferences, isFalse);

    for (final bad in [
      <Object?>[],
      [
        {'kind': 'url', 'url': 'ftp://example.com'},
      ],
      [
        {'kind': 'input', 'input_id': 'IN-x'},
      ],
      [
        {'kind': 'url', 'url': 'https://example.com', 'extra': 1},
      ],
      [
        {'kind': 'input', 'input_id': memo},
        {'kind': 'input', 'input_id': memo},
      ],
    ]) {
      final broken = HubRepository(
        fixture(withReferences(fixtureFiles(), 0, bad)),
      );
      expect(broken.warnings, isNotEmpty, reason: '$bad');
    }
  });

  test('資料の規則は本体と同じ', () {
    expect(validItemReferenceUrl('https://example.com/a?b=1#c'), isTrue);
    expect(validItemReferenceUrl('http://example.com'), isTrue);
    for (final bad in [
      'ftp://example.com',
      'https://',
      'https://example.com/a b',
      'https://example.com/​',
      'https://example.com/${'a' * 500}',
      'example.com',
    ]) {
      expect(validItemReferenceUrl(bad), isFalse, reason: bad);
    }
    expect(
      validItemReferences([
        for (var i = 0; i < 6; i++) ItemReference.url('https://example.com/$i'),
      ]),
      isFalse,
    );
    expect(
      validItemReferences([
        const ItemReference.url('https://example.com', title: ' 前後に空白 '),
      ]),
      isFalse,
    );
    expect(
      validItemReferences([
        const ItemReference.url('https://example.com'),
        const ItemReference.url('https://example.com', title: '同じURL'),
      ]),
      isFalse,
    );
    expect(
      const ItemReference.input(memo, title: '名前').toJson(),
      {'kind': 'input', 'input_id': memo, 'title': '名前'},
    );
  });

  test('Dartの資料の依頼を本体が受理し、項目一覧に届いて、NOWには件数だけが載る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(
            fixture(files),
          ).projects[projectId]!.nowItems.first;
      final service = CaptureService(access, location);
      await expectLater(
        service.saveItemReferences(
          'd1111111-2222-4333-8444-555555555555',
          projectId,
          item,
          [const ItemReference.url('ftp://example.com')],
        ),
        throwsFormatException,
      );
      // 添えていない資料は外せない。
      await expectLater(
        service.saveItemReferences(
          'd1111111-2222-4333-8444-555555555555',
          projectId,
          item,
          null,
        ),
        throwsFormatException,
      );
      final references = [
        ItemReference.input(item.inputId, title: '元のメモ'),
        const ItemReference.url('https://example.com/form'),
      ];
      final saved = await service.saveItemReferences(
        'd1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        references,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['references'], [
        {'kind': 'input', 'input_id': item.inputId, 'title': '元のメモ'},
        {'kind': 'url', 'url': 'https://example.com/form'},
      ]);
      final waiting = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(waiting.itemReferencesRequestIdFor(item.key), saved.requestId);
      expect(
        waiting.intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('資料の依頼（2件）'),
      );
      expect(waiting.pendingFor(item), contains('資料'));
      final synced = HubRepository(
        fixture(
          await protocol(access, saved.requestId, 'assets/sample.json', 'refs'),
        ),
      );
      expect(synced.itemReferencesRequestIdFor(item.key), isNull);
      expect(synced.latestItemReferenceIdFor(item.key), startsWith('IREF-'));
      final reflected = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(reflected.references, references);
      expect(
        synced.intake.firstWhere((i) => i.id == saved.requestId).state,
        isNot('error'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('項目の詳細から資料を添える依頼を出し、添えた資料を示す', (tester) async {
    tester.view.physicalSize = const Size(1280, 3200);
    tester.view.devicePixelRatio = 1;
    final access = _OpeningAccess();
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
    await tester.tap(find.byKey(const Key('project-$projectId')).last);
    await tester.pumpAndSettle();
    final tag = nextKey.substring(0, 12);
    await tester.ensureVisible(find.byKey(Key('item-detail-$tag')));
    await tester.tap(find.byKey(Key('item-detail-$tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail-references')), findsOneWidget);
    expect(find.text('まだ添えていません。'), findsOneWidget);

    await tester.tap(find.byKey(Key('detail-references-$tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item-references-dialog')), findsOneWidget);
    // 変えるまで依頼できない。
    FilledButton submit() => tester.widget<FilledButton>(
      find.byKey(const Key('item-references-submit')),
    );
    expect(submit().onPressed, isNull);
    // 不正なURLは足さずに理由を示す。
    await tester.enterText(
      find.byKey(const Key('item-reference-url')),
      'ftp://example.com',
    );
    await tester.tap(find.byKey(const Key('item-reference-url-add')));
    await tester.pump();
    expect(find.byKey(const Key('item-reference-error')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('item-reference-url')),
      'https://example.com/form',
    );
    await tester.enterText(
      find.byKey(const Key('item-reference-url-title')),
      '申請書',
    );
    // 「URLを足す」を押さずに依頼しても、書きかけのURLを足してから依頼する。
    expect(submit().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('item-references-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item-references-dialog')), findsNothing);
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-references');
    expect(request['item_key'], nextKey);
    expect(request['references'], [
      {'kind': 'url', 'url': 'https://example.com/form', 'title': '申請書'},
    ]);

    // 反映された資料を詳細に示す（名前のない記録は記録の題名で示す）。
    access.current = fixture(
      withReferences(files, 0, [
        {'kind': 'url', 'url': 'https://example.com/form', 'title': '申請書'},
        {'kind': 'input', 'input_id': memo},
      ]),
    );
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail-reference-0')), findsOneWidget);
    expect(find.byKey(const Key('detail-reference-1')), findsOneWidget);
    expect(find.textContaining('申請書'), findsOneWidget);
    await tester.tap(find.byKey(const Key('detail-reference-0')));
    await tester.pumpAndSettle();
    expect(access.opened, ['https://example.com/form']);
  });
}
