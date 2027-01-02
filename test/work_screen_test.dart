import 'dart:convert';

import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/work_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'work_fixture.dart';

const _root = '90_system/work';
const _current = '$_root/current.json', _head = '$_root/head.json';
const _slot = '$_root/views/a';

void _replace(Map<String, String> files, String path, void Function(Map) edit) {
  final data = jsonDecode(files[path]!) as Map;
  edit(data);
  files[path] = jsonEncode(data);
}

void main() {
  final noon = DateTime.parse('2026-10-05T03:00:00Z');
  test('T17 本体の本人画面と公開用の見本で世代・項目・決定・今日の順序が一致する', () {
    final result = readWorkView(workFixture(original: true), now: noon);
    expect(result.updating, isFalse);
    expect(result.can('accept'), isTrue);
    expect(result.screen, workExample('screen'));
    final view = result.screen!['view'], summary = result.screen!['summary'];
    final other = workExample('public');
    expect(result.generation, other['generation']);
    expect(summary['counts'], {'tasks': 1, 'questions': 1, 'decisions': 1});
    expect(summary['counts'], other['counts']);
    expect(summary['item_ids'], [for (final i in other['items']) i['item_id']]);
    expect(summary['decision_ids'], [
      for (final d in other['decisions']) d['decision_id'],
    ]);
    expect(summary['today'], other['today']);
    expect(summary['today'].single['reasons'], ['selected', 'due']);
    expect(view['candidates'].single['kind'], 'question');
    expect(view['candidates'].single['project_id'], isNull);
    expect(
      view['history'].first['decision_id'],
      summary['decision_ids'].single,
    );
    expect(other, isNot(contains('candidates')));
    expect(
      jsonEncode(other),
      isNot(contains(view['decisions'].single['conclusion'])),
    );
  });

  test('T15 宣言がない旧版、不正な機能一覧、未対応の操作は送信不可', () {
    final old = readWorkView({});
    expect(old.supported, isFalse);
    expect(old.updating, isTrue);
    expect(old.screen, isNull);
    for (final edit in <void Function(Map)>[
      (f) => f.remove('operations'),
      (f) => f['operations'] = ['capture'],
      (f) => f['work']['version'] = 2,
      (f) => f['work']['comparison'] = false,
      (f) => f['work']['current'] = '$_root/previous.json',
      (f) => f['work']['actions'] = [1],
    ]) {
      final files = workFixture();
      _replace(files, intakeFeaturesPath, edit);
      expect(readWorkView(files).actions, isEmpty);
    }
    final files = workFixture();
    _replace(
      files,
      intakeFeaturesPath,
      (f) => f['work']['actions'] = ['create'],
    );
    final ready = readWorkView(files);
    expect(ready.can('create'), isTrue);
    expect(ready.can('decide'), isFalse);
    final missing = readWorkView(
      files..remove(intakeFeaturesPath),
      previous: ready,
    );
    expect(missing.screen, ready.screen);
    expect(missing.can('create'), isFalse);
  });

  test('T13 参照切替の先着、破損、別の保存先や世代を混ぜた一式は前回分のまま', () {
    final previous = readWorkView(workFixture(slot: 'b'));
    for (final change in <void Function(Map<String, String>)>[
      (f) => f.remove('$_slot/NOW/gallery.md'),
      (f) => f['$_slot/screen.json'] = '傷んだ一覧',
      (f) => f['$_slot/HOME.md'] = '${f['$_slot/HOME.md']} ',
      (f) => _replace(f, _current, (m) => m['now'].remove('gallery')),
      (f) => _replace(f, _current, (m) => m['head'] = digest('先行')),
      (f) => _replace(f, _current, (m) => m['generation'] = digest('別の世代')),
      (f) => _replace(
        f,
        _current,
        (m) => m['screen']['path'] = '$_slot/../b/screen.json',
      ),
      (f) => _replace(f, _current, (m) {
        f['$_slot/HOME.md'] = '世代 ${digest('別の世代')}\n';
        m['home']['sha256'] = digest(f['$_slot/HOME.md']!);
      }),
      (f) => _replace(f, _current, (m) {
        _replace(
          f,
          '$_slot/screen.json',
          (s) => s['view']['items'][0]['text'] = '別の文',
        );
        m['screen']['sha256'] = digest(f['$_slot/screen.json']!);
      }),
    ]) {
      final files = workFixture();
      change(files);
      final result = readWorkView(files, previous: previous);
      expect(result.updating, isTrue);
      expect(result.can('create'), isFalse);
      expect(result.screen, same(previous.screen));
      expect(readWorkView(files).screen, isNull);
    }
  });

  test('初回も前世代だけが揃えば更新中として表示し、壊れた前世代は使わない', () {
    final files = workFixture(slot: 'b');
    files['$_root/previous.json'] = files.remove(_current)!;
    final old = readWorkView(files);
    expect(old.screen, isNotNull);
    expect(old.updating, isTrue);
    expect(
      readWorkView(files..remove('$_root/views/b/HOME.md')).screen,
      isNull,
    );
  });

  test('参照切れ・件数の不一致・同じ行の重複を採用しない', () {
    for (final edit in <void Function(Map)>[
      (s) => s['summary']['decision_ids'] = [],
      (s) => s['summary']['counts']['tasks'] = 2,
      (s) => s['summary']['today'].add(s['summary']['today'][0]),
      (s) => s['summary']['candidate_ids'] = ['未着の候補'],
      (s) => s['view']['series'][0]['head_id'] = null,
      (s) => s['view']['items'][0]['prerequisites'] = ['未着の前提'],
      (s) => s['view']['history'][0]['item_id'] = '未着の問い',
      (s) => s['view']['history'][0].remove('decision_id'),
      (s) => s['view']['judgments'].add({
        'input_id': 'IN-${'0' * 26}',
        'project_id': null,
        'question': '展示場所は？',
        'state': 'legacy',
        'decided_on': s['day'],
      }),
      (s) => s['view']['candidates'][0]['source_ref']['start'] = -1,
      (s) => s['view']['items'][0]['revision'] = 0,
      (s) => s['view']['items'].add(s['view']['items'][0]),
    ]) {
      expect(readWorkView(workFixture(edit: edit)).screen, isNull);
    }
  });

  test('T13 正本の末尾の先着・未着時と業務日の境界では更新中。重複の受付は履歴に増えない', () {
    final files = workFixture(original: true);
    final start = DateTime.parse('2026-10-06T04:00:00+09:00');
    expect(
      readWorkView(
        files,
        now: start.subtract(const Duration(seconds: 1)),
      ).updating,
      isFalse,
    );
    expect(readWorkView(files, now: start).updating, isTrue);
    _replace(files, _head, (h) => h['sequence'] = 7);
    expect(readWorkView(files, now: noon).updating, isFalse);
    _replace(files, _head, (h) => h['head'] = digest('先着'));
    expect(readWorkView(files, now: noon).updating, isTrue);
    expect(readWorkView(files..remove(_head), now: noon).updating, isTrue);
  });

  test('T19 旧い履歴が後着しても、確認済みの操作へ巻き戻らない', () {
    final previous = readWorkView(workFixture());
    final old = workFixture(
      edit: (s) {
        s['view']['head'] = digest('過去の控え');
        s['view']['history'].removeAt(0);
      },
    );
    final arriving = readWorkView(old, previous: previous);
    expect(arriving.updating, isTrue);
    expect(arriving.screen, same(previous.screen));
  });

  test('端末に残した検査済み画面は送信不可で復帰し、改変や公開用の見本は使わない', () {
    final raw = workExample('screen');
    final cached = restoreWorkView(raw)!;
    expect(cached.screen, raw);
    expect(cached.updating, isTrue);
    expect(cached.actions, isEmpty);
    expect(
      readWorkView(
        workFixture(original: true),
        previous: cached,
        now: noon,
      ).can('edit'),
      isTrue,
    );
    raw['view']['decisions'][0]['reason'] = '別の理由';
    expect(restoreWorkView(raw), isNull);
    expect(restoreWorkView(workExample('public')), isNull);
  });

  test('本人操作がまだないときは正本の控えがなくても初回表示できる', () {
    final first = workFixture(
      edit: (s) {
        final v = s['view'], summary = s['summary'];
        v['head'] = null;
        for (final key in [
          'history',
          'items',
          'series',
          'decisions',
          'active_decision_ids',
          'picks',
        ]) {
          v[key] = [];
        }
        for (final key in [
          'item_ids',
          'decision_ids',
          'due',
          'today',
          'waiting',
        ]) {
          summary[key] = [];
        }
        summary['counts'] = {'tasks': 0, 'questions': 0, 'decisions': 0};
      },
    );
    expect(readWorkView(first).can('create'), isTrue);
    expect(
      readWorkView(first, previous: readWorkView(workFixture())).updating,
      isTrue,
    );
  });
}
