import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart'
    show digest, hubToday, addScheduleDays;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart' show RecordView;

import 'bundle_test.dart' show withCorrection;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'milestones_revisits_test.dart' show ulidId, withoutOperations;

import 'package:context_hub_client/ui/look/buttons.dart';

import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const quote = 'サンプルで原文保存を確認した。';

/// 本体が書く形の、抜き書きの記録を足す。
Map<String, String> withExcerpt(
  Map<String, String> files, {
  required int n,
  String input = inputId,
  String? text = quote,
  String? note,
  String? project,
  String? removes,
}) {
  final id = ulidId('EXC', n);
  return {
    ...files,
    '90_system/record-excerpts/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'input_id': input,
      'source': 'cli',
      'created_at': '2026-12-01T00:00:00.000Z',
      if (removes == null) ...{
        'action': 'add',
        'quote': text,
        'note': ?note,
        'project': ?project,
      } else ...{
        'action': 'remove',
        'removes': removes,
      },
    }),
  };
}

final mt1 = ulidId('MT', 1), mt2 = ulidId('MT', 2);

/// 本体が書く形の、数字の並びの記録を足す。
Map<String, String> withMetrics(
  Map<String, String> files,
  List<Map<String, Object?>> metrics, {
  int n = 1,
  String? base,
  String changedAt = '2026-11-01T00:00:00.000Z',
}) {
  final id = ulidId('PMT', n);
  return {
    ...files,
    '90_system/project-metrics/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': projectId,
      'metrics': metrics,
      'base': base,
      'source': 'cli',
      'changed_at': changedAt,
    }),
  };
}

/// 本体が書く形の、数字の値の記録を足す。
Map<String, String> withValue(
  Map<String, String> files, {
  required int n,
  String? metric,
  required String on,
  required num? value,
  String? note,
}) {
  final id = ulidId('MVAL', n);
  return {
    ...files,
    '90_system/metric-values/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': projectId,
      'metric': metric ?? mt1,
      'on': on,
      'value': value,
      'note': ?note,
      'source': 'cli',
      'created_at': '2026-12-01T00:00:00.000Z',
    }),
  };
}

/// 原稿（増やす・目標300枚・目標日あり）1つの並び。
Map<String, String> oneMetric([Map<String, String>? files]) =>
    withMetrics(files ?? fixtureFiles(), [
      {
        'id': mt1,
        'name': '原稿',
        'unit': '枚',
        'direction': 'up',
        'target': 300,
        'target_on': '2027-02-01',
      },
    ]);

void main() {
  test('数字のまとめと値の示し方は本体（metricSummary・metricNumber）と同じ', () {
    const metric = Metric(
      id: 'MT-01KB0000000000000000000001',
      name: '原稿',
      unit: '枚',
      direction: 'up',
      target: 300,
      targetOn: '2027-02-01',
    );
    final series = <MetricPoint>[
      (on: '2026-11-20', value: 60, note: null),
      (on: '2026-12-01', value: 100, note: null),
      (on: '2026-12-07', value: 102, note: null),
      (on: '2026-12-14', value: 120, note: null),
    ];
    final s = metricSummary(metric, series, '2026-12-14');
    // 本体で同じ値から求めた結果。
    expect(
      (
        s.change,
        s.remaining,
        s.reached,
        s.projectedOn,
        s.onTrack,
        s.daysSince,
        s.stale,
      ),
      (18, 180, false, '2027-02-24', false, 0, false),
    );
    expect(s.label, '原稿 120/300枚（7日で+18）・今の進み方では目標日に届かない見込み（2027-02-24ごろ）');
    const down = Metric(
      id: 'MT-01KB0000000000000000000002',
      name: '残り',
      direction: 'down',
      target: 0,
    );
    final s2 = metricSummary(down, const [
      (on: '2026-11-01', value: 40.5, note: null),
      (on: '2026-11-10', value: 33.25, note: null),
    ], '2026-12-14');
    expect(
      (s2.change, s2.remaining, s2.projectedOn, s2.onTrack, s2.daysSince),
      (null, 33.25, '2026-12-22', null, 34),
    );
    expect(s2.stale, isTrue);
    expect(s2.label, '残り 33.25/0');
    expect(metricSummary(down, const [], '2026-12-14').label, '残り: まだ記録なし');
    // 直近の値が1つだけなら見込みを示さず、逆向きに進んでいれば届かない見込み（本体と同じ）。
    final single = metricSummary(metric, const [
      (on: '2026-12-14', value: 100, note: null),
    ], '2026-12-14');
    expect(
      (single.projectedOn, single.onTrack, single.label),
      (null, null, '原稿 100/300枚'),
    );
    expect(
      metricSummary(metric, const [
        (on: '2026-12-01', value: 100, note: null),
        (on: '2026-12-14', value: 90, note: null),
      ], '2026-12-14').onTrack,
      isFalse,
    );
    expect(
      metricSummary(down, const [
        (on: '2026-12-01', value: 0, note: null),
      ], '2026-12-14').label,
      '残り 0/0・目標に届きました',
    );
    expect([2.005, -2.5, 1e12, 0.1 + 0.2, 7].map(metricNumber), [
      '2.01',
      '-2.5',
      '1000000000000',
      '0.3',
      '7',
    ]);
    expect(parseMetricInput('１,２００'), 1200);
    expect(parseMetricInput(' -3.5 '), -3.5);
    expect(parseMetricInput('12枚'), isNull);
    // カンマは3桁ごとの区切りだけ。
    expect(parseMetricInput('1,5'), isNull);
    expect(parseMetricInput('1,234.5'), 1234.5);
    // 2099年より先になる見込みは示さず、届かない見込みとする。7日の変化は14日前までの値と比べる（本体と同じ）。
    final slow = metricSummary(
      const Metric(
        id: 'MT-01KB0000000000000000000001',
        name: '貯金',
        direction: 'up',
        target: 1e9,
        targetOn: '2027-03-01',
      ),
      const [
        (on: '2026-11-20', value: 100, note: null),
        (on: '2026-12-14', value: 101, note: null),
      ],
      '2026-12-14',
    );
    expect((slow.projectedOn, slow.onTrack), (null, false));
    expect(
      metricSummary(metric, const [
        (on: '2026-10-01', value: 60, note: null),
        (on: '2026-12-14', value: 120, note: null),
      ], '2026-12-14').change,
      isNull,
    );
  });

  test('抜き書きを読み、外したものを除き、訂正で本文から消えた文を示す', () {
    final plain = HubRepository(fixture());
    expect(plain.intakeFeatures.excerpts, isTrue);
    expect(plain.intakeFeatures.excerptLimits, (
      quoteMaxChars: 600,
      noteMaxChars: 80,
      minLetters: 2,
    ));
    expect(plain.excerptsOf(inputId), isEmpty);

    var files = withExcerpt(fixtureFiles(), n: 1, note: '確認の記録');
    files = withExcerpt(files, n: 2, text: '[確認済み] サンプルの検索を確認する。');
    files = withExcerpt(files, n: 3, removes: ulidId('EXC', 2));
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    final list = repo.excerptsOf(inputId);
    expect(list.map((e) => e.excerpt.id), [ulidId('EXC', 1)]);
    expect(
      (list.single.excerpt.note, list.single.projectId, list.single.changed),
      ('確認の記録', projectId, false),
    );
    expect(
      repo.excerptEntries(projectId: projectId).entries.single.excerpt.id,
      ulidId('EXC', 1),
    );
    expect(repo.excerptEntries(projectId: 'other').entries, isEmpty);

    // 訂正で文が消えると「変わった」と示す。訂正のIDからも元の記録の抜き書きを引く。
    final corrected = HubRepository(
      fixture(withExcerpt(withCorrection(), n: 1)),
    );
    final view = corrected.excerptsOf(inputId).single;
    expect(view.changed, isTrue);
    final correction = corrected.records.values.firstWhere(
      (r) => r.kind == 'correction',
    );
    expect(corrected.excerptsOf(correction.sourceId), hasLength(1));

    // 本体が読まない形（ひとことの改行・外す記録の本文）は使わず、注意に出す。
    for (final broken in [
      withExcerpt(fixtureFiles(), n: 1, note: '一行目\n二行目'),
      withExcerpt(fixtureFiles(), n: 1, text: '。。'),
      {
        ...fixtureFiles(),
        '90_system/record-excerpts/${ulidId('EXC', 1)}.json': jsonEncode({
          'schema_version': 1,
          'id': ulidId('EXC', 1),
          'input_id': inputId,
          'source': 'cli',
          'created_at': '2026-12-01T00:00:00.000Z',
          'action': 'remove',
          'removes': ulidId('EXC', 2),
          'quote': quote,
        }),
      },
    ]) {
      final r = HubRepository(fixture(broken));
      expect(r.excerptsOf(inputId), isEmpty);
      expect(r.problemPaths, isNotEmpty);
    }
  });

  test('数字の並びと値を読み、同じ日は後の値を使い、取り消した日を除く', () {
    var files = oneMetric();
    files = withValue(files, n: 1, on: '2026-12-01', value: 100);
    files = withValue(files, n: 2, on: '2026-12-07', value: 101);
    files = withValue(files, n: 3, on: '2026-12-07', value: 102);
    files = withValue(files, n: 4, on: '2026-12-14', value: 120, note: '章3');
    files = withValue(files, n: 5, on: '2026-11-20', value: 60);
    files = withValue(files, n: 6, on: '2026-11-25', value: 70);
    files = withValue(files, n: 7, on: '2026-11-25', value: null);
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.metrics, isTrue);
    expect(repo.metricsOf(projectId)!.metrics.single.name, '原稿');
    final s = repo.metricSummariesOf(projectId, '2026-12-14').single;
    expect(s.series.map((p) => (p.on, p.value)), [
      ('2026-11-20', 60),
      ('2026-12-01', 100),
      ('2026-12-07', 102),
      ('2026-12-14', 120),
    ]);
    expect(s.label, '原稿 120/300枚（7日で+18）・今の進み方では目標日に届かない見込み（2027-02-24ごろ）');
    expect(repo.metricValueOn(mt1, '2026-12-14')?.note, '章3');
    expect(repo.metricValueOn(mt1, '2026-11-25'), isNull);

    // まだ値のない数字は、置いた日から28日で古いとみなす。
    final empty = HubRepository(fixture(oneMetric()));
    expect(
      empty.metricSummariesOf(projectId, '2026-11-28').single.stale,
      isFalse,
    );
    expect(
      empty.metricSummariesOf(projectId, '2026-11-29').single.stale,
      isTrue,
    );

    // 本体が読まない形（目標値のない目標日・上限を超える数・ひとことだけの取り消し）は使わない。
    for (final broken in [
      withMetrics(fixtureFiles(), [
        {'id': mt1, 'name': '原稿', 'direction': 'up', 'target_on': '2027-01-01'},
      ]),
      withMetrics(fixtureFiles(), [
        for (var i = 1; i <= 4; i++)
          {'id': ulidId('MT', i), 'name': '数字$i', 'direction': 'up'},
      ]),
    ]) {
      final r = HubRepository(fixture(broken));
      expect(r.metricsOf(projectId), isNull);
      expect(r.problemPaths, isNotEmpty);
    }
    final badValue = HubRepository(
      fixture(
        withValue(oneMetric(), n: 1, on: '2026-12-01', value: null, note: 'x'),
      ),
    );
    expect(
      badValue.metricSummariesOf(projectId, '2026-12-14').single.current,
      isNull,
    );
    expect(badValue.problemPaths, isNotEmpty);
  });

  test('Dartの抜き書きの依頼（足す・外す）を本体が受理し、REFERENCES.mdに載る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 字の少ない抜き書き・2行のひとことは送らない。
      await expectLater(
        service.saveRecordExcerpt(
          'e1111111-2222-4333-8444-555555555555',
          inputId,
          '。',
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveRecordExcerpt(
          'e1111111-2222-4333-8444-555555555555',
          inputId,
          quote,
          note: '一\n二',
        ),
        throwsFormatException,
      );
      final saved = await service.saveRecordExcerpt(
        'e1111111-2222-4333-8444-555555555555',
        inputId,
        quote,
        note: '原文保存の確認',
        project: projectId,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.excerptAddRequestsFor(inputId), 1);
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('抜き書きの依頼: サンプルで原文保存'),
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'excerpt',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.excerptAddRequestsFor(inputId), 0);
      final added = synced.excerptsOf(inputId).single;
      expect(
        (added.excerpt.quote, added.excerpt.note, added.projectId),
        (quote, '原文保存の確認', projectId),
      );
      expect(
        synced.intake.firstWhere((i) => i.id == saved.requestId).detail,
        '抜き書きをMac miniが反映しました。',
      );

      // 外す依頼。
      final withAdded = withExcerpt(files, n: 1);
      final removed = await service.saveRecordExcerptRemoval(
        'e2222222-2222-4333-8444-555555555555',
        ulidId('EXC', 1),
      );
      final removing = HubRepository(
        fixture({
          ...withAdded,
          'Input/${removed.requestId}.md': (await access.readRequest(
            location,
            removed.requestId,
          ))!,
        }),
      );
      expect(
        removing.excerptRemovalRequestIdFor(ulidId('EXC', 1)),
        removed.requestId,
      );
      final after = HubRepository(
        fixture(
          await protocol(
            access,
            removed.requestId,
            await writeFixture(access, withAdded),
            'excerpt-remove',
          ),
        ),
      );
      expect(after.warnings, isEmpty);
      expect(after.excerptsOf(inputId), isEmpty);
      expect(after.excerptRemovalRequestIdFor(ulidId('EXC', 1)), isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('Dartの数字の並びと値の依頼を本体が受理し、今の並びとその日の値になる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 目標値のない目標日・同じ名前の数字は送らない。
      await expectLater(
        service.saveProjectMetrics(
          'f1111111-2222-4333-8444-555555555555',
          projectId,
          null,
          const [
            Metric(
              id: null,
              name: '原稿',
              direction: 'up',
              targetOn: '2027-01-01',
            ),
          ],
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveProjectMetrics(
          'f1111111-2222-4333-8444-555555555555',
          projectId,
          null,
          const [
            Metric(id: null, name: '原稿', direction: 'up'),
            Metric(id: null, name: '原稿 ', direction: 'down'),
          ],
        ),
        throwsFormatException,
      );
      final saved = await service.saveProjectMetrics(
        'f1111111-2222-4333-8444-555555555555',
        projectId,
        null,
        const [
          Metric(
            id: null,
            name: '原稿',
            unit: '枚',
            direction: 'up',
            target: 300,
            targetOn: '2027-02-01',
          ),
          Metric(id: null, name: '未返信', direction: 'down', target: 0.5),
        ],
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.metricsRequestIdFor(projectId), saved.requestId);
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'metrics',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.metricsRequestIdFor(projectId), isNull);
      final metrics = synced.metricsOf(projectId)!.metrics;
      expect(metrics.map((m) => (m.name, m.unit, m.direction, m.target)), [
        ('原稿', '枚', 'up', 300),
        ('未返信', null, 'down', 0.5),
      ]);

      // 値を記録し、その日の値を取り消す。
      final base = oneMetric(files);
      final value = await service.saveMetricValue(
        'f2222222-2222-4333-8444-555555555555',
        projectId,
        mt1,
        '2026-12-10',
        12.5,
        note: '1章',
      );
      final valued = HubRepository(
        fixture(
          await protocol(
            access,
            value.requestId,
            await writeFixture(access, base),
            'metric-value',
          ),
        ),
      );
      expect(valued.warnings, isEmpty);
      expect(valued.metricValueOn(mt1, '2026-12-10'), (
        on: '2026-12-10',
        value: 12.5,
        note: '1章',
      ));
      final cancel = await service.saveMetricValue(
        'f3333333-2222-4333-8444-555555555555',
        projectId,
        mt1,
        '2026-12-01',
        null,
      );
      final cancelled = HubRepository(
        fixture(
          await protocol(
            access,
            cancel.requestId,
            await writeFixture(
              access,
              withValue(base, n: 1, on: '2026-12-01', value: 100),
            ),
            'metric-cancel',
          ),
        ),
      );
      expect(cancelled.metricValueOn(mt1, '2026-12-01'), isNull);
      expect(cancelled.metricValueRequestIdFor(mt1), isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・本文にない文・同じ抜き書き・先の日付・変わらない値は依頼しない', () async {
    Future<String> refusal(
      Map<String, String> files,
      Future<Object?> Function(HubController c) op,
    ) async {
      final access = MemoryUIAccess();
      await access.init();
      access.current = fixture(files);
      final c = HubController(access, sampleLoader: () async => files);
      try {
        await c.useSample();
        await op(c);
        return '';
      } catch (e) {
        return HubController.message(e);
      } finally {
        c.dispose();
      }
    }

    expect(
      await refusal(
        withoutOperations(fixtureFiles(), ['record-excerpt']),
        (c) => c.requestRecordExcerpt(inputId, quote),
      ),
      contains('抜き書きに対応していません'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) => c.requestRecordExcerpt(inputId, '本文にない文です'),
      ),
      contains('本文に見つかりません'),
    );
    expect(
      await refusal(
        withExcerpt(fixtureFiles(), n: 1),
        (c) => c.requestRecordExcerpt(inputId, ' サンプルで原文保存を確認した。 '),
      ),
      contains('同じ文を既に抜き書きしています'),
    );
    // 同じ文を足す依頼が反映待ちなら、重ねて依頼しない。
    final access = TempAccess();
    await access.init();
    try {
      final pendingAdd = await CaptureService(access, location)
          .saveRecordExcerpt(
            'b1111111-2222-4333-8444-555555555555',
            inputId,
            quote,
          );
      expect(
        await refusal({
          ...fixtureFiles(),
          'Input/${pendingAdd.requestId}.md': (await access.readRequest(
            location,
            pendingAdd.requestId,
          ))!,
        }, (c) => c.requestRecordExcerpt(inputId, quote)),
        contains('同じ文を抜き書きする依頼が反映待ち'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
    expect(
      await refusal(
        withoutOperations(oneMetric(), ['metric-value']),
        (c) => c.requestMetricValue(projectId, mt1, '2026-12-01', 1),
      ),
      contains('数字に対応していません'),
    );
    expect(
      await refusal(
        oneMetric(),
        (c) => c.requestMetricValue(
          projectId,
          mt1,
          addScheduleDays(hubToday(), 1),
          1,
        ),
      ),
      contains('先の日付の値は記録できません'),
    );
    expect(
      await refusal(
        withValue(oneMetric(), n: 1, on: '2026-12-01', value: 100),
        (c) => c.requestMetricValue(projectId, mt1, '2026-12-01', 100),
      ),
      contains('その日の値は変わっていません'),
    );
    expect(
      await refusal(
        oneMetric(),
        (c) => c.requestMetricValue(projectId, mt1, '2026-12-01', null),
      ),
      contains('その日の値は記録されていません'),
    );
    expect(
      await refusal(
        oneMetric(),
        (c) => c.requestMetricValue(projectId, mt2, '2026-12-01', 1),
      ),
      contains('選んだ数字がありません'),
    );
    expect(
      await refusal(
        oneMetric(),
        (c) => c.requestProjectMetrics(projectId, null, const []),
      ),
      contains('別の端末などで変わっています'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) => c.requestProjectMetrics(projectId, null, const [
          Metric(id: null, name: 'a', direction: 'up'),
          Metric(id: null, name: 'b', direction: 'up'),
          Metric(id: null, name: 'c', direction: 'up'),
          Metric(id: null, name: 'd', direction: 'up'),
        ]),
      ),
      contains('3つまで'),
    );
  });

  test('断られた抜き書き・数字の依頼の理由を、画面の言葉で示す', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final saved = [
        await service.saveRecordExcerpt(
          'a1111111-2222-4333-8444-555555555555',
          inputId,
          quote,
        ),
        await service.saveMetricValue(
          'a2222222-2222-4333-8444-555555555555',
          projectId,
          mt1,
          '2026-12-01',
          3,
        ),
      ];
      final reasons = [
        {'code': 'excerpt-refused', 'cause': 'not-found'},
        {'code': 'metric-refused', 'cause': 'missing'},
      ];
      final files = {...fixtureFiles()};
      for (final (i, r) in saved.indexed) {
        final path = 'Input/${r.requestId}.md';
        files[path] = (await access.readRequest(location, r.requestId))!;
        files['90_system/intake-errors/${digest(path)}.json'] = jsonEncode({
          'schema_version': 1,
          'path': path,
          'file_hash': digest(files[path]!),
          'status': 'error',
          'code': 'x',
          'updated_at': '2026-12-14T10:00:00Z',
          'reason': reasons[i],
        });
      }
      final refused = HubRepository(fixture(files));
      expect(refused.excerptAddRequestsFor(inputId), 0);
      expect(refused.metricValueRequestIdFor(mt1), isNull);
      String detail(int i) =>
          refused.intake.firstWhere((x) => x.id == saved[i].requestId).detail;
      expect(detail(0), contains('選んだ文が、記録の本文に見つかりませんでした'));
      expect(detail(1), contains('選んだ数字がありませんでした'));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('記録の画面で本文から選んで抜き書きにし、プロジェクトの画面で数字を置いて値を記録する', (tester) async {
    tester.view.physicalSize = const Size(1280, 1800);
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

    final record = c.repository!.records.values.firstWhere(
      (r) => r.sourceId == inputId,
    );
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(
      MaterialPageRoute(
        builder: (_) => RecordView(controller: c, record: record),
      ),
    );
    await tester.pumpAndSettle();
    await pressRecordMore(tester, 'excerpt-add');
    // 本文にない文は依頼できない。
    await tester.enterText(find.byKey(const Key('excerpt-quote')), '本文にない文');
    await tester.pumpAndSettle();
    expect(find.textContaining('本文にそのまま含まれる文'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('excerpt-quote')), ' $quote\n');
    await tester.enterText(find.byKey(const Key('excerpt-note')), '確認の証拠');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('excerpt-submit')));
    await tester.pumpAndSettle();
    final excerpt = parseMarkdown(access.requests.values.single);
    expect(
      (
        excerpt.meta['operation'],
        excerpt.meta['action'],
        excerpt.meta['input_id'],
        excerpt.meta['note'],
        excerpt.body,
      ),
      ('record-excerpt', 'add', inputId, '確認の証拠', quote),
    );
    access.requests.clear();
    nav.pop();
    await tester.pumpAndSettle();

    // プロジェクトの画面で数字を置く。
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-metrics')), findsNothing);
    await openProjectMore(tester);
    expect(
      tester
          .widget<HubLine>(find.byKey(const Key('project-metrics-edit')))
          .note,
      'なし',
    );
    await tapShown(tester, find.byKey(const Key('project-metrics-edit')));
    await tester.tap(find.byKey(const Key('metric-add')));
    await tester.pumpAndSettle();
    // 名前が要ることは、足したばかりの行では言わず、単位だけを書いた行で伝える。
    String? problem() => tester
        .widget<TextField>(find.byKey(const Key('metric-name-0')))
        .decoration!
        .errorText;
    expect(problem(), isNull);
    await tester.enterText(find.byKey(const Key('metric-unit-0')), '枚');
    await tester.pumpAndSettle();
    expect(problem(), isNotNull);
    await tester.enterText(find.byKey(const Key('metric-name-0')), '原稿');
    await tester.enterText(find.byKey(const Key('metric-target-0')), '３００');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('metrics-submit')));
    await tester.pumpAndSettle();
    final metrics = parseMarkdown(access.requests.values.single).meta;
    expect(metrics['operation'], 'project-metrics');
    expect(metrics['metrics'], [
      {
        'name': '原稿',
        'unit': '枚',
        'direction': 'up',
        'target': 300,
        'target_on': null,
      },
    ]);
    access.requests.clear();

    // 反映後は値を記録できる。
    final applied = withExcerpt(
      withValue(
        oneMetric(files),
        n: 1,
        on: addScheduleDays(hubToday(), -10),
        value: 100,
      ),
      n: 1,
      project: projectId,
      note: '確認の証拠',
    );
    access.current = fixture(applied);
    await c.reload();
    await tester.pumpAndSettle();
    await tapShown(tester, find.byKey(const Key('pane-close')));
    final metric = find.byKey(Key('project-metric-$mt1'));
    for (final text in ['原稿', '100 / 300枚']) {
      expect(
        find.descendant(
          of: metric,
          matching: find.text(text, findRichText: true),
        ),
        findsOneWidget,
        reason: text,
      );
    }
    expect(find.byKey(const Key('project-excerpts')), findsOneWidget);
    await tester.tap(find.byKey(Key('project-metric-record-$mt1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('metric-value-value')), '120');
    await tester.pumpAndSettle();
    // 日付を書き換えても、書いた値は消さない。
    await tester.tap(find.byKey(const Key('metric-value-on--1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('metric-value-on-0')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('metric-value-value')))
          .controller!
          .text,
      '120',
    );
    await tester.tap(find.byKey(const Key('metric-value-submit')));
    await tester.pumpAndSettle();
    final value = parseMarkdown(access.requests.values.single).meta;
    expect(
      (value['operation'], value['metric'], value['on'], value['value']),
      ('metric-value', mt1, hubToday(), 120),
    );
  });
}
