import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/core/work_change.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Row = Map<String, dynamic>;

void main() {
  late Row screen, view, task, question, candidate, source, decision;
  late Row item, ask, response, head;
  late String day;
  const actions = {
    'create',
    'edit',
    'select',
    'unselect',
    'accept',
    'link',
    'dismiss',
    'restore',
    'undo_accept',
    'hold',
    'resume',
    'close',
    'complete',
    'reopen',
    'decide',
    'record_decision',
    'reconsider',
    'withdraw',
  };

  setUp(() {
    screen = jsonDecode(
      File('vendor/context-hub/packages/core/test/fixtures/work-screen.json')
          .readAsStringSync(),
    );
    day = screen['day'];
    view = screen['view'];
    task = view['items'][0];
    question = view['items'][1];
    candidate = view['candidates'].single;
    source = candidate['source_ref'];
    decision = view['decisions'].single;
    item = {'item_id': task['item_id'], 'expected_revision': task['revision']};
    ask = {
      'item_id': question['item_id'],
      'expected_revision': question['revision'],
    };
    response = {
      'candidate_id': candidate['candidate_id'],
      'revision_id': source['revision'],
      'expected_revision': 0,
    };
    head = {
      'decision_id': decision['decision_id'],
      'expected_series_revision': 1,
    };
  });

  String? error(Row command) => workChangeError(command, screen, actions);

  void accepts(Row command) {
    expect(error(command), isNull, reason: command['action']);
    expect(error({...command, 'extra': true}), isNotNull);
    expect(workChangeError(command, screen, {}), isNotNull);
    for (final key in command.keys.where((k) => k.startsWith('expected_'))) {
      expect(error({...command, key: 99}), isNotNull, reason: key);
    }
  }

  test('本体が受け付ける操作、対象の版、明示した所属先だけを送る', () {
    final before = jsonEncode(screen);
    accepts({
      'action': 'create',
      'kind': 'question',
      'project_id': null,
      'text': 'どこで開く？',
      'today': day,
    });
    accepts({
      'action': 'edit',
      ...item,
      'note': null,
      'marks': ['青'],
      'milestone': '開場',
      'options': ['一階'],
      'waiting_for': null,
      'delegated_to': '受付係',
      'prerequisites': [question['item_id']],
    });
    accepts({
      'action': 'select',
      ...ask,
      'day': day,
      'after': task['item_id'],
      'keep': true,
    });
    accepts({'action': 'unselect', ...item, 'day': day});
    accepts({
      'action': 'accept',
      ...response,
      'project_id': null,
      'kind': 'task',
      'today': day,
    });
    accepts({
      'action': 'link',
      ...response,
      'item_id': question['item_id'],
      'expected_item_revision': 2,
    });
    accepts({'action': 'dismiss', ...response});
    accepts({'action': 'hold', ...ask, 'review_on': day});
    accepts({'action': 'close', ...ask});
    accepts({'action': 'complete', ...item});
    accepts({
      'action': 'decide',
      ...ask,
      'conclusion': '一階にする',
      'reason': '広い',
      'alternatives': ['二階'],
      'review_on': day,
    });
    accepts({
      'action': 'record_decision',
      'project_id': 'gallery',
      'source_ref': source,
      'conclusion': '一階にする',
    });
    accepts({'action': 'reconsider', ...head});
    accepts({'action': 'withdraw', ...head});
    expect(jsonEncode(screen), before);
    question['state'] = 'held';
    accepts({'action': 'resume', ...ask});
    task['state'] = 'completed';
    accepts({'action': 'reopen', ...item});
  });

  test('未対応の形式、所属先の欠落、複数行、空白、長すぎる文は送らない', () {
    final create = <String, dynamic>{
      'action': 'create',
      'kind': 'task',
      'text': '看板を作る',
    };
    expect(error(create), isNotNull);
    create['project_id'] = null;
    accepts({...create, 'text': '🌸' * 1000});
    for (final bad in [
      {'project_id': 'absent'},
      {'action': 'other'},
      {'kind': 'idea'},
      {'text': null},
      {'text': '　'},
      {'text': '🌸' * 1001},
      {'text': '案\n内'},
      {'text': '案\u200B内'},
      {'text': '案\u2028内'},
      {'text': '\u0085案内'},
      {'today': '2026-10-04'},
      {'today': null},
    ]) {
      expect(error({...create, ...bad}), isNotNull);
    }
    expect(workChangeError({'action': 'other'}, screen, {'other'}), isNotNull);
    screen['schema_version'] = 2;
    expect(error(create), isNotNull);
  });

  test('根拠の範囲・版と、訂正後に古くなった引用を区別する', () {
    final create = <String, dynamic>{
      'action': 'create',
      'kind': 'task',
      'project_id': null,
      'text': '看板を作る',
    };
    accepts({...create, 'source_ref': source});
    for (final bad in [
      {'start': -1},
      {'end': 0},
      {'end': 2.5},
      {'revision': 'old'},
      {'input_id': 'old'},
      {'text': '余計な欄'},
    ]) {
      expect(
        error({
          ...create,
          'source_ref': {...source, ...bad},
        }),
        isNotNull,
      );
    }
    final latest = task['sources'].single['revision'];
    view['corrections'] = [
      {
        'input_id': source['input_id'],
        'revision': source['revision'],
        'latest_id': latest,
      },
    ];
    expect(error({...create, 'source_ref': source}), isNotNull);
    accepts({
      ...create,
      'source_ref': {...source, 'revision': latest},
    });
    expect(error({'action': 'dismiss', ...response}), isNotNull);
  });

  test('編集に差分が必要。前提条件の循環と旧項目の変更を防ぐ', () {
    final edit = {'action': 'edit', ...item};
    for (final patch in [
      {'text': '  ${task['text']}'},
      {'due': '2026-02-29'},
      {'note': task['note']},
      {
        'marks': [''],
      },
      {
        'options': [2],
      },
      {
        'prerequisites': [item['item_id']],
      },
      {
        'prerequisites': ['WI-00000000000000000000000099'],
      },
    ]) {
      expect(error({...edit, ...patch}), isNotNull);
    }
    expect(error(edit), isNotNull);
    question['prerequisites'] = [task['item_id']];
    expect(
      error({
        ...edit,
        'prerequisites': [question['item_id']],
      }),
      isNotNull,
    );
    task['legacy'] = true;
    expect(error({...edit, 'text': '変更'}), isNotNull);
    expect(error({'action': 'complete', ...item}), isNotNull);
  });

  test('定例の指定は期日がある行動だけ。今回の期日と次の回を検証する', () {
    const repeat = {
      'unit': 'week',
      'every': 1,
      'weekdays': [1, 3],
    };
    final edit = {'action': 'edit', ...item, 'repeat': repeat};
    accepts(edit);
    for (final bad in [
      {...ask, 'due': day},
      {'due': null},
      {
        'repeat': {...repeat, 'day': 1},
      },
      {
        'repeat': {...repeat, 'weekdays': null},
      },
      {
        'repeat': {
          ...repeat,
          'weekdays': [3, 1],
        },
      },
    ]) {
      expect(error({...edit, ...bad}), isNotNull);
    }
    task['repeat'] = repeat;
    expect(error(edit), isNotNull);
    final complete = {'action': 'complete', ...item};
    accepts({...complete, 'due': day});
    expect(error(complete), isNotNull);
    expect(error({...complete, 'due': '2026-10-06'}), isNotNull);
    task['due'] = '2099-12-31';
    expect(error({...complete, 'due': task['due']}), isNotNull);
  });

  test('今日の並び順は画面にあるものだけ。件数でなく保存量を確かめる', () {
    final select = {'action': 'select', ...ask, 'day': day};
    accepts({...select, 'after': null});
    expect(error({...select, 'after': question['item_id']}), isNotNull);
    expect(error({...select, 'keep': 1}), isNotNull);
    expect(error({...select, 'day': '2026-10-06'}), isNotNull);
    expect(error({...select, 'action': 'unselect'}), isNotNull);
    for (var i = 10; i <= 500; i++) {
      final id = 'WI-${i.toString().padLeft(26, '0')}';
      view['items'].add({...task, 'item_id': id});
      view['picks'].add({'item_id': id, 'day': day, 'keep': false});
      if (i == 60) accepts(select);
    }
    expect(error(select), isNotNull);
    expect(
      error({
        'action': 'accept',
        ...response,
        'project_id': null,
        'today': day,
      }),
      isNotNull,
    );
    accepts({'action': 'accept', ...response, 'project_id': null});
  });

  test('提案・見送り・差分を区別し、提案と関連付け先の版と種類を照合する', () {
    final restore = {'action': 'restore', ...response};
    expect(error(restore), isNotNull);
    expect(
      error({
        'action': 'dismiss',
        ...response,
        'revision_id': task['sources'].single['revision'],
      }),
      isNotNull,
    );
    expect(
      error({
        'action': 'link',
        ...response,
        'item_id': task['item_id'],
        'expected_item_revision': 2,
      }),
      isNotNull,
    );
    candidate['quote'] = '二行の\n候補';
    final accept = {'action': 'accept', ...response, 'project_id': null};
    expect(error(accept), isNotNull);
    accepts({...accept, 'text': '一行で採用'});
    view['candidates'] = [];
    view['changes'] = [candidate];
    accepts(restore);
    expect(error({...accept, 'text': '一行で採用'}), isNotNull);
    view['changes'] = [];
    view['replies'] = [
      {'candidate': candidate, 'revision': 1, 'state': 'dismissed'},
    ];
    accepts({...restore, 'expected_revision': 1});
    expect(error(restore), isNotNull);
  });

  test('採用直後だけ取り消せる。関連付け解除では既存項目の編集を保護する', () {
    final reply = <String, dynamic>{
      'candidate': candidate,
      'state': 'accepted',
      'revision': 1,
      'item_id': question['item_id'],
      'initial_today': day,
    };
    view['candidates'] = [];
    view['replies'] = [reply];
    question.remove('options');
    question.remove('waiting_for');
    question.addAll({
      'candidate_id': candidate['candidate_id'],
      'revision': 1,
      'sources': [source],
    });
    final pick = <String, dynamic>{
      'day': day,
      'item_id': question['item_id'],
      'keep': false,
    };
    view['picks'].add(pick);
    final undo = {
      'action': 'undo_accept',
      ...response,
      'expected_revision': 1,
      'expected_item_revision': 1,
    };
    accepts(undo);
    pick['keep'] = true;
    expect(error(undo), isNotNull);
    pick['keep'] = false;
    task['prerequisites'] = [question['item_id']];
    expect(error(undo), isNotNull);
    task.remove('prerequisites');
    question['note'] = '新しい記録';
    expect(error(undo), isNotNull);
    question['revision'] = 2;
    reply['state'] = 'linked';
    expect(error(undo), isNotNull);
    accepts({...undo, 'expected_item_revision': 2});
  });

  test('同じ引用をすでに採用した場合は、種類が変わっても提案に戻さない', () {
    view['candidates'] = [];
    view['changes'] = [candidate];
    view['replies'] = [
      {
        'candidate': {
          ...candidate,
          'kind': 'task',
          'candidate_id': 'CA-${'0' * 64}',
        },
        'state': 'accepted',
        'item_id': task['item_id'],
        'revision': 1,
      },
    ];
    expect(error({'action': 'restore', ...response}), isNotNull);
  });

  test('終了・保留・決定後の操作を混同しない', () {
    expect(error({'action': 'hold', ...item}), isNotNull);
    expect(error({'action': 'complete', ...ask}), isNotNull);
    expect(error({'action': 'resume', ...ask}), isNotNull);
    expect(
      error({'action': 'close', ...ask, 'expected_series_revision': 1}),
      isNotNull,
    );
    question['state'] = 'held';
    expect(error({'action': 'select', ...ask, 'day': day}), isNotNull);
    accepts({'action': 'close', ...ask});
    question['state'] = 'closed';
    accepts({'action': 'reopen', ...ask});
    accepts({'action': 'decide', ...ask, 'conclusion': '入口にする'});
    expect(error({'action': 'close', ...ask}), isNotNull);
    question['state'] = 'decided';
    expect(error({'action': 'reopen', ...ask}), isNotNull);
  });

  test('再検討中の撤回・決め直し・古い問いの再開には系列と対象の一致が必要', () {
    question.addAll({
      'series_id': decision['series_id'],
      'base_decision_id': decision['decision_id'],
    });
    final withdraw = {'action': 'withdraw', ...head};
    expect(error(withdraw), isNotNull);
    accepts({...withdraw, 'expected_item_revision': 2});
    expect(error({'action': 'reconsider', ...head, 'text': '別の問い'}), isNotNull);
    final decide = {'action': 'decide', ...ask, 'conclusion': '入口にする'};
    expect(error(decide), isNotNull);
    accepts({...decide, 'expected_series_revision': 1});
    question['state'] = 'closed';
    final reopen = {'action': 'reopen', ...ask, 'expected_series_revision': 1};
    accepts(reopen);
    view['items'].add({
      ...question,
      'item_id': 'WI-00000000000000000000000099',
      'state': 'held',
    });
    expect(error(reopen), isNotNull);
    view['items'].removeLast();
    view['series'].single['head_id'] = null;
    decision['state'] = 'withdrawn';
    expect(error(reopen), isNotNull);
    expect(error({'action': 'reconsider', ...head}), isNotNull);
  });
}
