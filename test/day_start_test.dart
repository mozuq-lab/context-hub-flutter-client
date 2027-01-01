import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/preferences.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/labels.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

DateTime jst(String value) => DateTime.parse('$value:00+09:00');

Map<String, String> withDayStart(Map<String, String> files, int? hour) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map
    ..remove('day_start');
  if (hour != null) features['day_start'] = {'hour': hour, 'max_hour': 6};
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

Map<String, String> withShared(
  Map<String, String> files,
  int hour, {
  String at = '2026-11-22T01:00:00.000Z',
  String id = 'REQ-other',
}) => {
  ...files,
  clientPreferencesPath: jsonEncode({
    'schema_version': 1,
    'groups': {
      'day': {
        'updated_at': at,
        'device': 'mac',
        'request_id': id,
        'value': {'starts_at': hour},
      },
    },
  }),
};

/// 設定の画面を開く。
Future<(HubController, MemoryUIAccess)> openSettings(
  WidgetTester tester,
  Map<String, String> files,
) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  final access = MemoryUIAccess();
  await access.init();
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
  await openPage(tester, 'settings');
  return (c, access);
}

void main() {
  setUp(() => hubDayStart = 0);
  tearDown(() => hubDayStart = 0);

  test('区切りの時刻までは前の日に数え、時刻と並べる日付は暦のままにする', () {
    expect(dayOf(jst('2026-12-30T03:59'), 4), '2026-12-29');
    expect(dayOf(jst('2026-12-30T04:00'), 4), '2026-12-30');
    expect(dayOf(jst('2027-01-01T00:30'), 4), '2026-12-31');
    expect(dayOf(jst('2026-12-30T00:00'), 0), '2026-12-30');
    hubDayStart = 4;
    expect(hubToday(jst('2026-12-30T00:30')), '2026-12-29');
    expect(calendarDay(jst('2026-12-30T00:30')), '2026-12-30');
    expect(
      compactTime(jst('2026-12-30T00:30'), calendarDay(jst('2026-12-30T01:00'))),
      '今日 00:30',
    );
  });

  test('区切りは、Vaultの好み・本体の値の順に使い、対応前の本体では0時にする', () {
    HubRepository read(Map<String, String> files) =>
        HubRepository(fixture(files));
    final files = fixtureFiles();
    final core = read(withDayStart(files, 4));
    expect(core.dayStartSupported, isTrue);
    expect(core.dayStartHour, 4);
    expect(hubDayStart, 4);
    expect(read(withShared(withDayStart(files, 4), 2)).dayStartHour, 2);
    expect(hubDayStart, 2);
    final old = read(withShared(withDayStart(files, null), 2));
    expect(old.dayStartSupported, isFalse);
    expect(old.dayStartHour, 0);
    expect(hubDayStart, 0);
    // 範囲の外の値は使わない。
    expect(read(withDayStart(files, 7)).dayStartSupported, isFalse);
    expect(dayStartValue({'starts_at': 7}), isNull);
    expect(dayStartValue({'starts_at': 6}), 6);
  });

  test('本体の対応の一覧を読めない間は、前の区切りのまま数える', () {
    HubRepository read(Map<String, String> files) =>
        HubRepository(fixture(files));
    final files = withDayStart(fixtureFiles(), 4);
    read(files);
    expect(read({...files}..remove(intakeFeaturesPath)).dayStartHour, 4);
    expect(read({...files, intakeFeaturesPath: '{'}).dayStartHour, 4);
    expect(hubDayStart, 4);
    // 対応前の本体のVaultへ替えたら、0時に戻す。
    read(withDayStart(fixtureFiles(), null));
    expect(hubDayStart, 0);
  });

  test('ほかの好みを読めなくても、区切りは使う', () {
    final files = withShared(withDayStart(fixtureFiles(), 4), 2),
        stored = jsonDecode(files[clientPreferencesPath]!) as Map;
    (stored['groups'] as Map)['areas'] = {'broken': true};
    final repo = HubRepository(
      fixture({...files, clientPreferencesPath: jsonEncode(stored)}),
    );
    expect(repo.dayStartHour, 2);
    expect(repo.warnings, isNotEmpty);
  });

  test('反映待ちの変更は使い、ほかの端末のより新しい変更に負けたら使わない', () {
    final files = withDayStart(fixtureFiles(), 4),
        body = encodePreferencesPayload('mac', {
          'day': (at: jst('2026-11-22T12:00'), value: {'starts_at': 1}),
        });
    final id = 'REQ-${'d' * 32}',
        request =
            '---\nschema_version: 1\noperation: client-preferences\nrequest_id: $id\nsource: flutter\noccurred_at: "2026-11-22T03:00:00.000Z"\nconfirmed: true\n---\n$body';
    HubRepository read(Map<String, String> base) =>
        HubRepository(fixture({...base, 'Input/$id.md': request}));
    final waiting = read(files);
    expect(waiting.warnings, isEmpty);
    expect(waiting.dayStartPending, isTrue);
    expect(waiting.dayStartHour, 1);
    final lost = read(withShared(files, 3, at: '2026-11-22T04:00:00.000Z'));
    expect(lost.dayStartPending, isFalse);
    expect(lost.dayStartHour, 3);
    final applied = read(
      withShared(files, 1, at: '2026-11-22T03:00:00.000Z', id: id),
    );
    expect(applied.dayStartPending, isFalse);
    expect(applied.dayStartHour, 1);
  });

  test('区切りの変更を本体が受理し、好みと対応の一覧に書く', () async {
    final access = TempAccess();
    await access.init();
    try {
      final saved = await CaptureService(access, location).savePreferences(
        'd1111111-2222-4333-8444-555555555555',
        encodePreferencesPayload('mac', {
          'day': (at: jst('2026-11-22T12:00'), value: {'starts_at': 2}),
        }),
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            'assets/sample.json',
            'day-start',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.sharedPreferences.keys, ['day']);
      expect(synced.dayStartHour, 2);
      expect(synced.dayStartPending, isFalse);
      expect(synced.intake.single.detail, 'Mac miniが記録しました（1日の区切り）。');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('決めた日時のない前の版の「今日やること」は、区切りの時刻から始まる日に決めたものと見る', () {
    for (final hour in [0, 4, 6]) {
      hubDayStart = hour;
      final focus = TodayFocus(
        date: '2026-12-30',
        picks: [TodayPick('p', 'a' * 64, '選んだもの')],
      );
      expect(focus.chosenAt, jst('2026-12-30T0$hour:00'));
      expect(hubToday(focus.chosenAt), '2026-12-30');
      expect(
        hubToday(focus.rollOver('2026-12-31', (_) => true).chosenAt),
        '2026-12-30',
      );
    }
  });

  test('0時すぎに暦の日付で選んだものは、片付けたかを、いまの数え方の日から見る', () {
    hubDayStart = 4;
    final pick = TodayPick(projectId, 'a' * 64, '書く');
    String? since(String at) => TodayFocus(
      date: '2026-12-31',
      picks: [pick],
      at: jst(at),
    ).sinceOf(pick);
    expect(since('2026-12-31T00:30'), '2026-12-30');
    expect(since('2026-12-31T09:00'), '2026-12-31');
    expect(since('2026-12-30T09:00'), '2026-12-31');
  });

  test('0時すぎに「明日も」で締めたものは、区切りの後は、新しい日に選んだものとして見る', () {
    hubDayStart = 4;
    final pick = TodayPick(projectId, 'a' * 64, '書く'),
        closed = TodayFocus(date: '2026-12-30', picks: [pick])
            .close('2026-12-30', keep: {pick.itemKey})
            .decided(jst('2026-12-31T00:30'));
    expect(closed.sinceOf(closed.picks.single), '2026-12-30');
    final next = closed.rollOver('2026-12-31', (_) => true);
    expect(next.carry, isEmpty);
    expect(next.sinceOf(next.picks.single), '2026-12-31');
  });

  test('本体の一覧も好みも読めない間は、区切りが分からないことにする', () {
    HubRepository read(Map<String, String> files) =>
        HubRepository(fixture(files));
    final files = withDayStart(fixtureFiles(), 4);
    expect(read(files).dayStartKnown, isTrue);
    expect(read(withDayStart(fixtureFiles(), null)).dayStartKnown, isTrue);
    final missing = {...files}..remove(intakeFeaturesPath);
    expect(read(missing).dayStartKnown, isFalse);
    expect(read(withShared(missing, 2)).dayStartKnown, isTrue);
  });

  // 0時から6時の間に動かしたときだけ、今日が1日先に見える。
  test('起動してすぐに本体の一覧を読めなくても、選んでいた今日やることを残りにしない', () async {
    hubDayStart = 0;
    final access = MemoryUIAccess();
    await access.init();
    final files = withDayStart(fixtureFiles(), 4)..remove(intakeFeaturesPath),
        date = dayOf(DateTime.now(), dayStartMax);
    access.current = fixture(files);
    access.states['settings.json'] = jsonEncode({
      'today': {
        'sample': {
          'date': date,
          'picks': [
            {'p': projectId, 'k': 'a' * 64, 't': '書く'},
          ],
        },
      },
    });
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    expect(c.today.date, date);
    expect(c.today.picks, hasLength(1));
    expect(c.today.carry, isEmpty);
  });

  test('0時から区切りまでは、選択肢にどの日かを添える', () {
    hubDayStart = 4;
    expect(
      dayChoiceLabel('明日', '2026-12-30', jst('2026-12-30T00:30')),
      '明日（12月30日）',
    );
    expect(dayChoiceLabel('明日', '2026-12-31', jst('2026-12-30T04:00')), '明日');
  });

  test('0時すぎに区切りを遅くしても、選んだばかりの今日やることを残りにしない', () {
    final focus = TodayFocus(
      date: '2026-12-30',
      picks: [TodayPick(projectId, 'a' * 64, '書く')],
    );
    hubDayStart = 4;
    expect(identical(focus.rollOver('2026-12-29', (_) => true), focus), isTrue);
    expect(focus.rollOver('2026-12-31', (_) => true).carry, hasLength(1));
  });

  testWidgets('設定で区切りを選ぶと、Vaultの好みとして依頼し、この端末ではすぐに変わる', (tester) async {
    final files = withShared(withDayStart(fixtureFiles(), 4), 4);
    final (c, access) = await openSettings(tester, files);
    expect(find.text('午前4時までは、前の日の続きとして数えます'), findsOneWidget);
    await tester.tap(find.byKey(const Key('day-start-settings')));
    await tester.pumpAndSettle();
    // 変わっていない間は送れない。
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('day-start-submit')))
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(find.byKey(const Key('day-start-0')));
    await tester.tap(find.byKey(const Key('day-start-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('day-start-submit')));
    await tester.pumpAndSettle();
    final sent = parseMarkdown(access.requests.values.single);
    expect(sent.meta['operation'], 'client-preferences');
    final day = ((jsonDecode(sent.body) as Map)['groups'] as Map)['day'] as Map;
    expect(day['value'], {'starts_at': 0});
    expect(timestamp(day['updated_at'])!.isAfter(jst('2026-11-22T10:00')), isTrue);

    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(c.repository!.warnings, isEmpty);
    expect(c.repository!.dayStartHour, 0);
    expect(c.repository!.dayStartPending, isTrue);
    expect(hubDayStart, 0);
    expect(find.text('0時（暦のとおり）・Mac miniの反映待ち'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('区切りに対応していない本体では、設定を出さない', (tester) async {
    await openSettings(tester, withDayStart(fixtureFiles(), null));
    expect(find.byKey(const Key('day-start-settings')), findsNothing);
  });
}
