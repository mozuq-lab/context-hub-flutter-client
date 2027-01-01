import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/decision_checks.dart'
    show addMonthsClamped;
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/review_service.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart'
    show answer, at, decide, proposal, settleCard, startConfirm, tagOf;
import 'confirm_vault.dart';
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show Seed, dueMark, nextVault, seedKey;
import 'not_doing_wait_replies_test.dart' show replyInput;
import 'policy_views_test.dart' show folded;
import 'resolution_hints_test.dart' show hintFiles;
import 'review_test.dart' show nativeReviewFiles, review, reviewFiles;
import 'today_page_test.dart' show undo;
import 'unassigned_proposals_test.dart' show inboxFiles, leadOf;
import 'work_records_test.dart' show projectId, protocol;

/// 受け取られた答えを、後から取り消す（本体の`answer-undo`）。
///
/// 片付けた項目と、断った候補を戻すのは`candidate_decline_test.dart`・`confirm_answers_test.dart`が確かめる。

const _taken = 'Mac miniが受け取り済み。現状の同期を待っています。';
const _nowItems = '90_system/now-items/$projectId.json';

String _operation(int n) => '${'$n' * 8}-2222-4333-8444-555555555555';

/// 答えの取り消しに対応する前の本体の、受付の対応表。
Map<String, String> _withoutUndos(Map<String, String> files) => {
  ...files,
  intakeFeaturesPath: jsonEncode(
    (jsonDecode(files[intakeFeaturesPath]!) as Map)..remove('answer_undo'),
  ),
};

/// 依頼を固定参照の本体に渡しながら、答えの様子をたどる。
class _Core {
  _Core(this.access, this.files);
  final TempAccess access;
  Map<String, String> files;
  late final service = CaptureService(access, location);
  var _count = 0, _undos = 0;

  /// 実機と同じく、読まない置き場を除いて読む。[extra]は、上から重ねるファイル。
  HubRepository read([Map<String, String> extra = const {}]) =>
      HubRepository(VaultSnapshot(nativeReviewFiles({...files, ...extra})));

  /// いまのVaultを、本体に渡すファイルにする。
  Future<String> _base() async {
    final file = File('${access.directory.path}/base-${++_count}.json');
    await file.writeAsString(jsonEncode(files));
    return file.path;
  }

  /// 依頼を本体が受け付けて、反映した後のVaultにする。
  Future<HubRepository> take(CaptureResult saved) async {
    files = await protocol(
      access,
      saved.requestId,
      await _base(),
      'after-$_count',
    );
    return read();
  }

  /// 候補を外す依頼を、確認待ちの検査[script]で本体に渡す。[output]は、書き出し先の引数。
  Future<HubRepository> reject(
    CaptureResult saved,
    String script,
    List<String> Function(String path) output,
  ) async {
    final base = await _base(), out = '${access.directory.path}/rejected.json';
    // 確認待ちの検査は、fixtureの形（files）で受け取る。
    await File(base).writeAsString(jsonEncode({'files': files}));
    final node = await Process.run('node', [
      'scripts/$script.mjs',
      access.request(location, saved.requestId).path,
      base,
      ...output(out),
    ]);
    expect(node.exitCode, 0, reason: '${node.stdout}\n${node.stderr}');
    files = Map<String, String>.from(
      jsonDecode(await File(out).readAsString()) as Map,
    );
    return read();
  }

  IntakeStatus status(HubRepository repo, CaptureResult saved) =>
      repo.intake.firstWhere((s) => s.id == saved.requestId);

  /// 受け取られた答え[answer]を取り消し、反映した後のVaultにする。[title]は取り消す依頼の見出し、[reflected]は反映した後の説明。
  /// [stale]は、取り消しの記録だけが先に届いたときに、まだ前のままの一覧（書き直されない種類ではnull）。
  Future<HubRepository> undo(
    CaptureResult answer,
    AnswerKind kind, {
    required String title,
    required String reflected,
    String? stale,
  }) async {
    final ready = read().reversalOf(answer.requestId)!;
    expect(ready.state, ReversalState.ready);
    final id = (ready.way! as UndoAnswer).answerId;
    expect(AnswerKind.of(id), kind);
    // 対応前の本体では、戻す入口を出さない。
    expect(
      read({intakeFeaturesPath: _withoutUndos(files)[intakeFeaturesPath]!})
          .reversalOf(answer.requestId),
      isNull,
    );

    final saved = await service.saveAnswerUndo(_operation(6 + _undos++), id),
        raw = (await access.readRequest(location, saved.requestId))!,
        packet = parseMarkdown(raw);
    expect(
      (packet.meta['operation'], packet.meta['answer_id'], packet.body),
      ('answer-undo', id, ''),
    );
    expect(packet.meta['confirmed'], isTrue);
    final waiting = read({'Input/${saved.requestId}.md': raw});
    expect(waiting.warnings, isEmpty);
    expect(status(waiting, saved).title, title);
    expect(waiting.reversalOf(answer.requestId)!.state, ReversalState.sent);

    final before = files, after = await take(saved);
    expect(after.warnings, isEmpty);
    expect(after.answerUndos.keys, contains(id));
    expect(after.reversalOf(answer.requestId)!.state, ReversalState.back);
    expect(after.reversalOf(saved.requestId), isNull);
    expect(
      (status(after, saved).title, status(after, saved).detail),
      (title, reflected),
    );
    expect(status(after, answer).detail, 'この答えは、その後に元に戻しました。');
    if (stale != null) {
      final half = read({stale: before[stale]!});
      expect(half.reversalOf(answer.requestId)!.state, ReversalState.sent);
      expect(status(half, saved).detail, _taken);
    }
    return after;
  }
}

/// 本体の代わりに、答えと、その取り消しを受け取って、記録と一覧を書く。
class _Mini {
  _Mini(this.access);
  final SeedAccess access;
  var _count = 0;

  /// 答えの記録のID → 受領結果と、前の様子に戻す手順。
  final _answers =
      <String, (Map<String, Object?> Function() result, void Function())>{};

  /// 時刻は、見本の一覧（候補の一覧は2026年12月27日）より後。
  String get _at => '2026-12-29T00:00:0$_count.000Z';
  String _id(String prefix) => '$prefix-01M9${'${++_count}'.padLeft(22, '0')}';

  Map<String, dynamic> _read(String path) =>
      jsonDecode(access.files[path]!) as Map<String, dynamic>;
  void _write(String path, Object? json) =>
      access.files = {...access.files, path: jsonEncode(json)};

  /// 依頼[m]の項目の、一覧の1行を書き直す。
  void _row(Map m, void Function(Map row) change) {
    final path = '90_system/now-items/${m['project_id']}.json',
        list = _read(path);
    change(
      (list['items'] as List).cast<Map>().singleWhere(
        (row) => row['key'] == m['item_key'],
      ),
    );
    _write(path, {...list, 'generated_at': _at});
  }

  /// 候補の一覧を書き直す。
  void _candidates(void Function(List<Map<String, dynamic>> items) change) {
    const path = '90_system/review/index.json';
    final index = _read(path),
        items = (index['items'] as List).cast<Map<String, dynamic>>();
    change(items);
    _write(path, {...index, 'generated_at': _at, 'items': items});
  }

  /// 外した候補[id]と同じ中身の候補を、新しいIDで並べ直す。
  String _again(String id) {
    final to = _id(id.split('-').first);
    _candidates((items) {
      final old = items.singleWhere((i) => i['id'] == id),
          path = '${old['path']}'.replaceFirst(id, to),
          raw = access.files[old['path']]!.replaceAll(id, to),
          approval = to.startsWith('P')
              ? '90_system/project-approvals/PAPR-${to.substring(5)}.json'
              : '90_system/approvals/APR-${to.substring(4)}.json';
      access.files = {...access.files, path: raw};
      items.insert(0, {
        for (final MapEntry(:key, :value) in old.entries)
          if (key != 'decisionId') key: value,
        'id': to,
        'path': path,
        'candidateHash': digest(raw),
        'dependencies': {path: digest(raw), approval: null},
        'status': 'pending',
        'reflected': false,
        'undoOf': id,
      });
      old
        ..['undoneAt'] = _at
        ..['undoneAs'] = to;
    });
    return to;
  }

  /// 依頼[id]を受け取って、反映する。答えなら、その記録のIDを返す。
  String take(String id) {
    final m = parseMarkdown(access.requests[id]!).meta,
        item = {'projectId': m['project_id'], 'itemKey': m['item_key']};
    switch (m['operation']) {
      case 'item-hint-dismiss':
        final answer = _id('HDM');
        access.accept(
          id,
          result: {
            ...item,
            'hintInputId': m['input_id'],
            'dismissalId': answer,
          },
        );
        Object? hints;
        _row(m, (row) => hints = row.remove('hints'));
        _answers[answer] = (
          () => item,
          () => _row(m, (row) => row['hints'] = hints),
        );
        return answer;
      case 'item-wait-reply':
        final answer = _id('WREP'), replies = access.files[waitRepliesPath]!;
        access.accept(
          id,
          result: {...item, 'inputId': m['input_id'], 'dismissalId': answer},
        );
        _write(waitRepliesPath, {
          ...jsonDecode(replies) as Map<String, dynamic>,
          'replies': <Object>[],
        });
        _answers[answer] = (
          () => item,
          () => access.files = {...access.files, waitRepliesPath: replies},
        );
        return answer;
      case 'item-occurrence':
        final answer = _id('OCC'),
            was = m['due'] as String,
            next = addScheduleDays(was, 7);
        void due(String on) => _row(
          m,
          (row) => row['schedule'] = {...row['schedule'] as Map, 'due': on},
        );
        access.accept(
          id,
          result: {
            ...item,
            'action': m['action'],
            'nextDue': next,
            'occurrenceId': answer,
          },
        );
        due(next);
        _answers[answer] = (() => {...item, 'due': was}, () => due(was));
        return answer;
      case 'item-decision-check':
        final answer = _id('DCK'),
            asked = _read(
              access.files.keys.lastWhere(
                (p) => p.startsWith('90_system/decision-checks/'),
              ),
            );
        void record(String id, Object? outcome, String event) =>
            _write('90_system/decision-checks/$id.json', {
              ...asked,
              'id': id,
              'outcome': outcome,
              'source_event_id': event,
              'created_at': _at,
            });
        access.accept(
          id,
          result: {
            ...item,
            'resolutionId': m['resolution_id'],
            'outcome': m['outcome'],
            'decisionCheckId': answer,
          },
        );
        record(answer, m['outcome'], id);
        _answers[answer] = (
          () => item,
          () => record(_id('DCK'), null, 'answer-undo:$answer'),
        );
        return answer;
      case 'knowledge-reject' || 'project-reject':
        final candidate = m['candidate_id'] as String,
            answer = candidate.replaceFirst('CAN-', 'APR-');
        _count++;
        access.accept(
          id,
          result: {
            'candidateId': candidate,
            candidate.startsWith('P') ? 'decisionId' : 'approvalId': answer,
          },
        );
        _candidates(
          (items) => items.singleWhere((i) => i['id'] == candidate).addAll({
            'status': 'rejected',
            'reflected': true,
            'decisionId': answer,
          }),
        );
        late final to = _again(candidate);
        _answers[answer] = (
          () => {
            'candidates': [
              {'from': candidate, 'to': to},
            ],
          },
          () => to,
        );
        return answer;
      case 'answer-undo':
        final answer = m['answer_id'] as String;
        final (result, restore) = _answers[answer]!;
        _count++;
        restore();
        final done = result();
        access.accept(
          id,
          result: {
            'answerId': answer,
            'kind': AnswerKind.of(answer).code,
            ...done,
          },
        );
        _write('90_system/answer-undos/$answer.json', {
          'schema_version': 1,
          'answer_id': answer,
          'kind': AnswerKind.of(answer).code,
          'project_id': ?done['projectId'],
          'item_key': ?done['itemKey'],
          'candidates': ?done['candidates'],
          'writes': <Object>[],
          'source': 'test',
          'source_event_id': id,
          'created_at': _at,
        });
        return answer;
      case final other:
        throw StateError('$other は、まだ受け取れません。');
    }
  }
}

/// 固定参照の本体に渡す検査。
void _core(String name, Future<void> Function(_Core core) body) =>
    test(name, () async {
      final access = TempAccess();
      await access.init();
      addTearDown(() => access.directory.delete(recursive: true));
      await body(_Core(access, fixtureFiles()));
    }, timeout: const Timeout(Duration(minutes: 2)));

void main() {
  group('本体に渡す', () {
    NowItemRef itemOf(HubRepository repo, String key) =>
        repo.itemsOf(projectId)!.firstWhere((i) => i.key == key);

    /// 「日付から振り返る」の今日に並ぶ、片付けた回の次の期日。
    List<String?> rounds(HubRepository repo) => [
      for (final r in repo.dayView(hubToday()).routines) r.due,
    ];

    _core('「片付いたかも」に「まだ」と答えたのを取り消すと、また「片付いたかも」が出る', (core) async {
      core.files = await hintFiles();
      final item = core.read().projects[projectId]!.nowItems.firstWhere(
            (i) => i.hints.isNotEmpty,
          ),
          answer = await core.service.saveHintDismiss(
            _operation(1),
            projectId,
            item,
            item.hints.single.inputId,
          ),
          answered = await core.take(answer);
      expect(itemOf(answered, item.key).hints, isEmpty);
      final after = await core.undo(
        answer,
        AnswerKind.hint,
        title: '「片付いたかも」の答えを元に戻す: ${item.shown}',
        reflected: '「片付いたかも」を、また出すようにしました。',
        stale: _nowItems,
      );
      final hint = itemOf(after, item.key).hints.single;
      expect(hint.inputId, item.hints.single.inputId);
      // 前の答えの依頼は、もう反映を待っていないので、もう一度答えられる。
      expect(after.hintDismissRequestIdFor(item.key, hint.inputId), isNull);
    });

    _core('「関係ない」と答えた項目を、やることにした後や、片付けて戻した後でも、元に戻せる', (core) async {
      final repo = core.read(),
          item = repo.projects[projectId]!.nowItems.first,
          memo = repo.projects[projectId]!.nowItems
              .firstWhere((i) => i.inputId != item.inputId)
              .inputId,
          listed = (jsonDecode(core.files[_nowItems]!) as Map)['items'] as List,
          raw = listed.cast<Map>().firstWhere((i) => i['key'] == item.key);
      // AIの読み取りが残すつながりの記録。一覧には、本体が載せる。
      core.files = {
        ...core.files,
        '90_system/item-relations.json': jsonEncode({
          'schema_version': 1,
          'relations': [
            {
              'memo_id': memo,
              'read_id': memo,
              'project_id': projectId,
              'item_key': item.key,
              'section': raw['section'],
              'input_id': item.inputId,
              'text': raw['text'],
              'quote': '手がかりになる文',
              'created_at': '2026-10-20T00:00:00Z',
            },
          ],
        }),
      };
      final taken = await core.take(
            await core.service.saveAction(
              _operation(1),
              projectId,
              '見積もりを頼む',
              from: ActionSource(
                inputId: item.inputId,
                text: item.text,
                key: item.key,
              ),
            ),
          ),
          own = taken.itemsOf(projectId)!.singleWhere((i) => i.action);
      expect(own.related.single.inputId, memo);
      final answer = await core.service.saveHintDismiss(
            _operation(2),
            projectId,
            own,
            memo,
          ),
          answered = await core.take(answer);
      expect(itemOf(answered, own.key).related, isEmpty);
      // つながりの記録のキーは、やることにする前の行のものなので、見送りの記録のIDで見分ける。
      expect(own.key, isNot(item.key));
      expect(
        core.status(answered, answer).title,
        '「関係ありそうなメモ」に「関係ない」: 見積もりを頼む',
      );
      final done = await core.service.saveItemResolution(
        _operation(3),
        projectId,
        itemOf(answered, own.key),
        'resolve',
      );
      final closed = itemOf(await core.take(done), own.key);
      await core.take(
        await core.service.saveItemResolution(
          _operation(4),
          projectId,
          closed,
          'reopen',
        ),
      );
      final after = await core.undo(
        answer,
        AnswerKind.hint,
        title: '「関係ありそうなメモ」の答えを元に戻す: 見積もりを頼む',
        reflected: '「関係ありそうなメモ」に、また出すようにしました。',
        stale: _nowItems,
      );
      expect(itemOf(after, own.key).related.single.inputId, memo);
    });

    _core('「返事が来たかも」に「返事ではない」と答えたのを取り消せる', (core) async {
      // 一覧にだけ印を書くと、本体が一覧を記録から作り直したときに消えるので、返事待ちも依頼して記録を残す。
      final key = core.read().projects[projectId]!.nowItems[0].key;
      await core.take(
        await core.service.saveItemWait(
          _operation(1),
          projectId,
          itemOf(core.read(), key),
          (who: '山田さん', since: '2026-10-20'),
        ),
      );
      final item = itemOf(core.read(), key),
          answer = await core.service.saveWaitReplyDismiss(
            _operation(2),
            projectId,
            item,
            replyInput,
          );
      await core.take(answer);
      await core.undo(
        answer,
        AnswerKind.waitReply,
        title: '「返事が来たかも」の答えを元に戻す: ${item.shown}',
        reflected: '「返事が来たかも」を、また出すようにしました。',
      );
    });

    _core('繰り返しの回を片付けたのを取り消すと、期日と手順が戻り、片付けた回にも数えない', (core) async {
      final key = core.read().projects[projectId]!.nowItems[0].key,
          steps = ItemSteps(const ['紙を選ぶ', '刷る', '配る'], 2);
      await core.take(
        await core.service.saveItemSchedule(
          _operation(1),
          projectId,
          itemOf(core.read(), key),
          '2099-12-04',
          null,
          withRepeat: true,
          repeat: RepeatRule.parse({'unit': 'week', 'every': 1}),
        ),
      );
      await core.take(
        await core.service.saveItemSteps(
          _operation(2),
          projectId,
          itemOf(core.read(), key),
          steps,
        ),
      );
      Future<(CaptureResult, HubRepository)> finish(int n) async {
        final saved = await core.service.saveItemOccurrence(
          _operation(n),
          projectId,
          itemOf(core.read(), key),
          'done',
        );
        return (saved, await core.take(saved));
      }

      List<String> labels(HubRepository repo) => [
        for (final e in repo.itemTimeline(projectId, itemOf(repo, key)))
          e.label,
      ];
      final (first, once) = await finish(3);
      expect(itemOf(once, key).due, '2099-12-11');
      expect(itemOf(once, key).steps!.done, 0);
      final (second, twice) = await finish(4);
      expect(itemOf(twice, key).due, '2099-12-18');
      expect(rounds(twice), ['2099-12-11', '2099-12-18']);
      // 後の回を片付けた後は、前の回からは戻せない（新しいほうから順に戻す）。
      expect(twice.reversalOf(first.requestId)!.state, ReversalState.changed);
      expect(
        [
          for (final e in twice.itemTimeline(projectId, itemOf(twice, key)))
            if (e.answerId case final id?)
              (e.label, twice.answerReversal(id)?.state),
        ],
        unorderedEquals([
          ('繰り返しの次の回へ進んだ（期日 2099-12-18）', ReversalState.ready),
          ('繰り返しの次の回へ進んだ（期日 2099-12-11）', ReversalState.changed),
        ]),
      );

      final title = '片付けた繰り返しの回を元に戻す: ${itemOf(twice, key).shown}';
      final back = await core.undo(
        second,
        AnswerKind.round,
        title: title,
        reflected: '繰り返しの回を、片付ける前に戻しました。期日は 2099-12-11 です。',
        stale: _nowItems,
      );
      expect(itemOf(back, key).due, '2099-12-11');
      expect(rounds(back), ['2099-12-11']);
      expect(
        labels(back),
        contains('繰り返しの回を片付けたのを取り消し、前の期日に戻した（期日 2099-12-11）'),
      );

      // 残った1回目も、続けて戻せる。
      final start = await core.undo(
        first,
        AnswerKind.round,
        title: title,
        reflected: '繰り返しの回を、片付ける前に戻しました。期日は 2099-12-04 です。',
        stale: _nowItems,
      );
      expect(itemOf(start, key).due, '2099-12-04');
      expect(itemOf(start, key).steps, steps);
      expect(rounds(start), isEmpty);
      expect(labels(start), contains('繰り返しの回を片付けたのを取り消し、手順を戻した（2/3）'));
      expect(itemOf(start, key).repeating, isTrue);

      // 戻してから、もう一度片付けると、同じ期日へ進んだ行が2つ並ぶ。戻せるのは、後の回だけ。
      final (_, again) = await finish(5);
      expect([
        for (final e in again.itemTimeline(projectId, itemOf(again, key)))
          if (e.label == '繰り返しの次の回へ進んだ（期日 2099-12-11）')
            again.answerReversal(e.answerId!)!.state,
      ], unorderedEquals([ReversalState.ready, ReversalState.back]));
    });

    /// [item]を毎週の[due]からの繰り返しにして、1回片付ける。片付けた答えを返す（操作1と2を使う）。
    Future<CaptureResult> finishOnce(_Core core, NowItemRef item) async {
      await core.take(
        await core.service.saveItemSchedule(
          _operation(1),
          projectId,
          item,
          '2099-12-04',
          null,
          withRepeat: true,
          repeat: RepeatRule.parse({'unit': 'week', 'every': 1}),
        ),
      );
      final done = await core.service.saveItemOccurrence(
        _operation(2),
        projectId,
        itemOf(core.read(), item.key),
        'done',
      );
      final after = await core.take(done);
      expect(after.reversalOf(done.requestId)!.state, ReversalState.ready);
      return done;
    }

    _core('回を片付けてから、やることにしてほかの置き場へ2回移しても戻せて、反映済みになる', (core) async {
      final item = core.read().projects[projectId]!.nowItems[0],
          done = await finishOnce(core, item);
      final moved = await core.take(
        await core.service.saveAction(
          _operation(3),
          unassignedScope,
          '紙を選んで頼む',
          from: ActionSource(
            inputId: item.inputId,
            text: item.text,
            key: item.key,
          ),
        ),
      );
      final first = moved.unassignedOwnActions.single;
      expect(first.due, '2099-12-11');
      expect(rounds(moved), ['2099-12-11']);
      final again = await core.take(
        await core.service.saveAction(
          _operation(4),
          projectId,
          first.text,
          from: ActionSource(
            inputId: first.inputId,
            text: first.text,
            key: first.key,
          ),
        ),
      );
      NowItemRef own(HubRepository repo) =>
          repo.itemsOf(projectId)!.singleWhere((i) => i.action);
      expect(own(again).due, '2099-12-11');
      expect(rounds(again), ['2099-12-11']);
      // 移した後に文を直しても、片付けた回をたどれる。
      final edited = await core.take(
        await core.service.saveCorrection(
          _operation(5),
          own(again).inputId,
          '${first.text}（控えも）',
        ),
      );
      expect(own(edited).key, isNot(own(again).key));
      expect(rounds(edited), ['2099-12-11']);
      final back = await core.undo(
        done,
        AnswerKind.round,
        title: '片付けた繰り返しの回を元に戻す: 紙を選んで頼む（控えも）',
        reflected: '繰り返しの回を、片付ける前に戻しました。期日は 2099-12-04 です。',
        stale: _nowItems,
      );
      expect(own(back).due, '2099-12-04');
      // 移す前に片付けた回も、「日付から振り返る」に残らない。
      expect(rounds(back), isEmpty);
    });

    _core('自分で足したやることの文を直しても、前に片付けた回は戻せる', (core) async {
      final added = await core.take(
        await core.service.saveAction(_operation(3), projectId, '封筒を買う'),
      );
      final item = added.projects[projectId]!.nowItems.singleWhere(
            (i) => i.action,
          ),
          done = await finishOnce(core, item);
      final edited = await core.take(
        await core.service.saveCorrection(
          _operation(4),
          item.inputId,
          '封筒と切手を買う',
        ),
      );
      final now = edited.projects[projectId]!.nowItems.singleWhere(
        (i) => i.action,
      );
      expect((now.key == item.key, now.due), (false, '2099-12-11'));
      final back = await core.undo(
        done,
        AnswerKind.round,
        title: '片付けた繰り返しの回を元に戻す: 封筒と切手を買う',
        reflected: '繰り返しの回を、片付ける前に戻しました。期日は 2099-12-04 です。',
        stale: _nowItems,
      );
      expect(itemOf(back, now.key).due, '2099-12-04');
    });

    _core('片付けた後に「必ず」を付けた回は、期日が同じでも戻せない', (core) async {
      final item = core.read().projects[projectId]!.nowItems[0],
          done = await finishOnce(core, item),
          firm = await core.take(
            await core.service.saveItemSchedule(
              _operation(3),
              projectId,
              itemOf(core.read(), item.key),
              '2099-12-11',
              null,
              withFirmness: true,
              firmness: 'firm',
            ),
          );
      expect(itemOf(firm, item.key).due, '2099-12-11');
      expect(firm.reversalOf(done.requestId)!.state, ReversalState.changed);
    });

    _core('「片付いたかも」に答えてから、やることにした項目には、もう一度は出せない', (core) async {
      core.files = await hintFiles();
      final item = core.read().projects[projectId]!.nowItems.firstWhere(
            (i) => i.hints.isNotEmpty,
          ),
          answer = await core.service.saveHintDismiss(
            _operation(1),
            projectId,
            item,
            item.hints.single.inputId,
          );
      await core.take(answer);
      final taken = await core.take(
        await core.service.saveAction(
          _operation(2),
          projectId,
          '見積もりを頼む',
          from: ActionSource(
            inputId: item.inputId,
            text: item.text,
            key: item.key,
          ),
        ),
      );
      expect(taken.reversalOf(answer.requestId)!.state, ReversalState.changed);
    });

    _core('「片付いたかも」に答えてから、片付けて元の欄に戻した項目にも、もう一度は出せない', (core) async {
      core.files = await hintFiles();
      final item = core.read().projects[projectId]!.nowItems.firstWhere(
            (i) => i.hints.isNotEmpty,
          ),
          answer = await core.service.saveHintDismiss(
            _operation(1),
            projectId,
            item,
            item.hints.single.inputId,
          ),
          way = (await core.take(answer)).reversalOf(answer.requestId)!.way!;
      await core.take(
        await core.service.saveItemResolution(
          _operation(2),
          projectId,
          item,
          'resolve',
        ),
      );
      final back = await core.take(
        await core.service.saveItemResolution(
          _operation(3),
          projectId,
          itemOf(core.read(), item.key),
          'reopen',
        ),
      );
      expect(itemOf(back, item.key).resolved, isFalse);
      expect(back.reversalOf(answer.requestId)!.state, ReversalState.changed);
      // 本体は、答えを取り消しても、元の欄へ戻したより前に読み取ったメモからは出さない。
      final undone = await core.take(
        await core.service.saveAnswerUndo(
          _operation(4),
          (way as UndoAnswer).answerId,
        ),
      );
      expect(undone.answerUndos.keys, [way.answerId]);
      expect(itemOf(undone, item.key).hints, isEmpty);
    });

    _core('答え合わせの答えは、最後のものだけを取り消せて、答える前に戻る', (core) async {
      final item = core.read().projects[projectId]!.nowItems[1],
          checkOn = addMonthsClamped(hubToday(), 1),
          later = addMonthsClamped(hubToday(), 3);
      await core.take(
        await core.service.saveItemResolution(
          _operation(1),
          projectId,
          item,
          'resolve',
          checkOn: checkOn,
        ),
      );
      final resolution = core
          .read()
          .pendingDecisionCheckFor(projectId, item.key)!
          .record
          .resolution;
      Future<CaptureResult> answer(int n, String outcome, [String? on]) async {
        final saved = await core.service.saveDecisionCheck(
          _operation(n),
          projectId,
          item.key,
          resolution,
          outcome,
          checkOn: on,
        );
        await core.take(saved);
        return saved;
      }

      final unsure = await answer(2, 'unsure', later),
          good = await answer(3, 'good');
      expect(core.read().pendingDecisionCheckFor(projectId, item.key), isNull);
      expect(
        core.read().reversalOf(unsure.requestId)!.state,
        ReversalState.changed,
      );
      final title = '答え合わせの答えを元に戻す: ${itemOf(core.read(), item.key).shown}';
      final back = await core.undo(
            good,
            AnswerKind.check,
            title: title,
            reflected: '答え合わせを、答える前に戻しました。',
          ),
          pending = back.pendingDecisionCheckFor(projectId, item.key)!.record;
      expect((pending.checkOn, pending.outcome), (later, null));
      expect(back.pastDecisionChecks(projectId), isEmpty);
      expect([
        for (final e in back.itemTimeline(projectId, itemOf(back, item.key)))
          e.label,
      ], containsAll(['答え合わせ：よかった', '答え合わせの答えを取り消した（答え合わせの日 $later）']));
      // その前の「まだ分からない」も、続けて取り消せる。
      final start = await core.undo(
        unsure,
        AnswerKind.check,
        title: title,
        reflected: '答え合わせを、答える前に戻しました。',
      );
      expect(
        start.pendingDecisionCheckFor(projectId, item.key)!.record.checkOn,
        checkOn,
      );

      // 「まずかった」と答えてから問いを戻すと、もう答え合わせには並ばないので、答えだけは戻せない。
      final bad = await answer(4, 'bad');
      expect(core.read().reversalOf(bad.requestId)!.state, ReversalState.ready);
      final reopened = await core.take(
        await core.service.saveItemResolution(
          _operation(5),
          projectId,
          itemOf(core.read(), item.key),
          'reopen',
        ),
      );
      expect(reopened.reversalOf(bad.requestId)!.state, ReversalState.changed);
    });

    _core('外した方針の候補を元に戻すと、同じ中身の候補が並び直す', (core) async {
      core.files = reviewFiles();
      final candidate = review(core.files).pending
              .firstWhere((i) => i.kind == 'decision'),
          answer = await ReviewService(
            core.access,
            location,
          ).submit(_operation(1), candidate, 'reject'),
          rejected = await core.reject(
            answer,
            'check_review_protocol',
            (path) => ['', path],
          );
      expect(rejected.review.byId(candidate.id)!.status, 'rejected');
      final after = await core.undo(
            answer,
            AnswerKind.policy,
            title: '外した方針の候補を元に戻す: ${candidate.title}',
            reflected: '候補を、もう一度「確認」に並べました。',
            stale: '90_system/review/index.json',
          ),
          dropped = after.review.byId(candidate.id)!,
          again = after.review.byId(dropped.undoneAs!)!;
      expect((dropped.status, dropped.undone), ('rejected', true));
      expect(
        (again.status, again.broughtBack, again.actionable),
        ('pending', true, true),
      );
      expect((again.title, again.claim), (candidate.title, candidate.claim));
      expect(after.review.pending, contains(again));
    });

    _core('まとめて外したプロジェクト案を元に戻すと、まとめた案も一緒に並び直す', (core) async {
      core.files = inboxFiles();
      final before = core.read().review,
          lead = leadOf(before),
          covers = before.groupMembers(lead),
          answer = await ReviewService(
            core.access,
            location,
          ).submit(_operation(1), lead, 'reject', covers: covers);
      await core.reject(
        answer,
        'check_grouped_review_protocol',
        (path) => [path],
      );
      final after = await core.undo(
            answer,
            AnswerKind.project,
            title: '作らないことにしたプロジェクト案を元に戻す: ${lead.title}',
            reflected: '候補を、もう一度「確認」に並べました。',
            stale: '90_system/review/index.json',
          ),
          again = leadOf(after.review);
      expect(again.id, isNot(lead.id));
      expect(again.broughtBack, isTrue);
      expect(after.review.groupMembers(again), hasLength(covers.length));
      expect(after.review.pendingRows, hasLength(before.pendingRows.length));
    });
  });

  group('読み取り', () {
    final id = ulidId('DCK', 1), path = '90_system/answer-undos/$id.json';
    Map<String, Object?> record([Map<String, Object?> change = const {}]) => {
      'schema_version': 1,
      'answer_id': id,
      'kind': 'decision-check',
      'project_id': projectId,
      'item_key': 'a' * 64,
      'writes': <Object>[],
      'source': 'cli',
      'created_at': '2026-12-01T00:00:00.000Z',
      ...change,
    };

    test('取り消した記録を読み、読めない記録は注意に出して、取り消していないものとする', () {
      HubRepository read(Object? value, [String? at]) => HubRepository(
        fixture({
          ...fixtureFiles(),
          at ?? path: value is String ? value : jsonEncode(value),
        }),
      );
      final repo = read(record());
      expect(repo.warnings, isEmpty);
      expect(repo.answerUndos[id]!.at, DateTime.utc(2026, 12));
      expect(repo.answerReversal(id)!.state, ReversalState.back);
      for (final value in [
        record({'kind': 'policy'}),
        record({'answer_id': ulidId('DCK', 2)}),
        record({'created_at': 'きのう'}),
        record({
          'candidates': [
            {'from': 'CAN-1', 'to': 'CAN-2'},
          ],
        }),
        '{',
      ]) {
        final broken = read(value);
        expect(broken.warnings.single, contains(path), reason: '$value');
        expect(broken.answerUndos, isEmpty);
      }
      // 上位の版は、アプリの更新を促す。
      final newer = read(record({'schema_version': 2}));
      expect(newer.warnings.single, contains('アプリを更新してください'));
      expect(newer.answerUndos, isEmpty);
      // 答えの記録でない名前のファイルは読まない。
      expect(
        read(
          record(),
          '90_system/answer-undos/${ulidId('SCH', 1)}.json',
        ).warnings,
        isEmpty,
      );
    });

    test('答えの記録のIDから、種類と候補を引く', () {
      expect([
        for (final prefix in ['APR', 'PAPR', 'HDM', 'WREP', 'OCC', 'DCK'])
          AnswerKind.of(ulidId(prefix, 1)).code,
      ], AnswerKind.values.map((k) => k.code));
      expect(answeredCandidateId(ulidId('APR', 1)), ulidId('CAN', 1));
      expect(answeredCandidateId(ulidId('PAPR', 1)), ulidId('PCAN', 1));
      final kinds = HubRepository(fixture()).intakeFeatures.answerUndoKinds;
      expect(kinds, AnswerKind.values.map((k) => k.code).toSet());
    });
  });

  test('繰り返しの回を取り消している間は日付の操作を止め、断られたら次にすることを示して、もう一度戻せる', () async {
    final seeds = [
          Seed(
            'ごみを出す',
            project: unassignedScope,
            marks: dueMark('2026-12-04', repeat: {'unit': 'week', 'every': 1}),
          ),
        ],
        key = seedKey(seeds, 0);
    Future<(HubController, SeedAccess, _Mini)> start(
      Map<String, String> files,
    ) async {
      final access = SeedAccess(files),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await c.useSample();
      return (c, access, _Mini(access));
    }

    Future<String> finish(HubController c) async =>
        (await c.requestItemOccurrence(
          unassignedScope,
          key,
          'done',
          seenDue: '2026-12-04',
        )).requestId;
    Matcher says(String message) =>
        throwsA(isA<StateError>().having((e) => e.message, 'message', message));

    final (c, access, mini) = await start(nextVault(seeds));
    ReversalState? state(HubController c, String id) =>
        c.repository!.reversalOf(id)?.state;
    final done = await finish(c);
    // 受け取られる前は、依頼を取り消せる（元に戻す方法は、まだない）。
    expect(state(c, done), ReversalState.waiting);
    final way = UndoAnswer(mini.take(done));
    await c.reload();
    expect(state(c, done), ReversalState.ready);

    // 日付を変える依頼か、次の回を片付ける依頼を送ってあれば、その間は戻さない。取り消せば、また戻せる。
    for (final send in <Future<CaptureResult> Function()>[
      () => c.requestItemSchedule(unassignedScope, key, '2026-12-20', null),
      () => c.requestItemOccurrence(
        unassignedScope,
        key,
        'done',
        seenDue: '2026-12-11',
      ),
    ]) {
      final later = await send();
      expect(state(c, done), ReversalState.changed);
      await c.withdrawRequest(later.requestId);
      expect(state(c, done), ReversalState.ready);
    }

    final first = (await c.requestReversals([way])).requests.single.requestId;
    expect(state(c, done), ReversalState.sent);
    expect(c.repository!.scheduleRequestIdFor(key), first);
    await expectLater(
      c.requestReversals([way]),
      says('この答えを元に戻す依頼は、もう送ってあります。「反映待ち」で確かめてください。'),
    );
    access.refuse(first);
    access.files = {
      for (final MapEntry(:key, :value) in access.files.entries)
        key: value.replaceAll(
          '"code":"item-missing"',
          '"code":"answer-undo-refused","cause":"closed"',
        ),
    };
    await c.reload();
    final refused = c.repository!.intake.firstWhere((s) => s.id == first);
    expect(refused.state, 'rejected');
    expect(refused.title, '片付けた繰り返しの回を元に戻す: ごみを出す');
    expect(refused.detail, contains('「次の一手」のいちばん下の「プロジェクト未定の、片付けた行」'));
    // 答えの依頼も受領記録も届いていない端末では、置き場が分からないので、両方を案内する。
    final elsewhere = {...access.files}..remove('90_system/intake/$done.json');
    expect(
      HubRepository(
        VaultSnapshot({
          ...elsewhere,
          'Input/$first.md': access.requests[first]!,
        }),
      ).intake.singleWhere((s) => s.id == first).detail,
      allOf(
        contains('プロジェクトの画面の「片付けたこと」'),
        contains('プロジェクト未定の項目は、「次の一手」のいちばん下'),
      ),
    );
    expect(c.repository!.scheduleRequestIdFor(key), isNull);
    expect(state(c, done), ReversalState.ready);

    // 取り消しが間に合わなかった依頼（依頼のファイルはもうない）からも、受領記録で戻せる。
    final finished = access.requests.remove(done)!;
    await c.reload();
    expect(c.repository!.intake.where((s) => s.id == done), isEmpty);
    expect(state(c, done), ReversalState.ready);
    final second = (await c.requestReversals([
      c.repository!.reversalOf(done)!.way!,
    ])).requests.single.requestId;
    expect(
      c.repository!.intake.firstWhere((s) => s.id == second).title,
      '片付けた繰り返しの回を元に戻す: ごみを出す',
    );
    access.requests[done] = finished;
    mini.take(second);
    await c.reload();
    expect(state(c, done), ReversalState.back);
    expect(c.repository!.unassignedItems.single.due, '2026-12-04');
    await expectLater(c.requestReversals([way]), says('この答えは、もう元に戻っています。'));

    // その後に日付を変えた回と、対応する前の本体では、送らずに理由を示す。
    for (final (files, message) in [
      (nextVault(seeds), 'この答えの後に変わったため、ここからは戻せません。今の様子を確かめてください。'),
      (
        _withoutUndos(nextVault(seeds)),
        'Mac miniの本体が、この答えを元に戻すことに対応していません。本体を更新してください。',
      ),
    ]) {
      final (c, access, mini) = await start(files);
      final done = await finish(c), answer = mini.take(done);
      access.files = {
        for (final MapEntry(:key, :value) in access.files.entries)
          key: key.startsWith('90_system/now-items/')
              ? value.replaceAll('"2026-12-11"', '"2026-12-20"')
              : value,
      };
      await c.reload();
      // 対応前の本体では、戻す方法がない。
      expect(
        state(c, done),
        c.repository!.intakeFeatures.undoes(AnswerKind.round.code)
            ? ReversalState.changed
            : null,
      );
      await expectLater(
        c.requestReversals([UndoAnswer(answer)]),
        says(message),
      );
      expect(access.requests, hasLength(1));
    }
  });

  test('取り消しが間に合わなかった回は、受け取りの知らせが一覧より先に届いても、すぐに戻せる', () async {
    final seeds = [
          Seed(
            'ごみを出す',
            project: unassignedScope,
            marks: dueMark('2026-12-04', repeat: {'unit': 'week', 'every': 1}),
          ),
        ],
        access = SeedAccess(nextVault(seeds)),
        c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(c.dispose);
    await c.useSample();
    final list = '90_system/now-items/$unassignedScope.json',
        old = access.files[list]!,
        done = (await c.requestItemOccurrence(
          unassignedScope,
          seedKey(seeds, 0),
          'done',
          seenDue: '2026-12-04',
        )).requestId,
        answer = _Mini(access).take(done),
        updated = access.files[list]!;
    access.requests.remove(done);
    // 本体は、受け取った答えを、一覧の同期を待たずに取り消せる。
    for (final now in [old, updated]) {
      access.files = {...access.files, list: now};
      await c.reload();
      final ready = c.repository!.reversalOf(done)!;
      expect(ready.state, ReversalState.ready);
      expect((ready.way! as UndoAnswer).answerId, answer);
    }
    // 一覧が届いた後で日付が変わっていれば、もう戻せない。
    access.files = {
      ...access.files,
      list: updated.replaceAll('"2026-12-11"', '"2026-12-20"'),
    };
    await c.reload();
    expect(c.repository!.reversalOf(done)!.state, ReversalState.changed);
  });

  group('画面', () {
    /// 送った依頼を受け取って、読み直す。
    Future<void> take(WidgetTester t, HubController c, _Mini mini) async {
      for (final id in [...mini.access.requests.keys]) {
        if (mini.access.files['90_system/intake/$id.json'] == null) {
          mini.take(id);
        }
      }
      await c.reload();
      await settleCard(t);
    }

    final settled = tagOf(ConfirmSeed.settled);
    for (final (name, say, notice)
        in <(String, Future<void> Function(WidgetTester), String)>[
          (
            '「片付いたかも」に「まだ」',
            (t) => decide(t, 'done', 'not-yet-$settled'),
            '「会場の見積もりを頼む」の「片付いたかも」を、もう一度出すよう依頼しました。反映されると戻ります。',
          ),
          (
            '「返事が来たかも」に「返事ではない」',
            (t) async {
              await openCard(t, '返事が来たかも');
              await answer(t, 'not-reply');
            },
            '「校正の返事を待つ」の「返事が来たかも」を、もう一度出すよう依頼しました。反映されると戻ります。',
          ),
          (
            '答え合わせ',
            (t) => decide(t, 'check', 'check-good-$confirmDecision'),
            '「配る場所をどうするか」の答え合わせを、答える前に戻すよう依頼しました。反映されると戻ります。',
          ),
          (
            'プロジェクト案を作らない',
            (t) => decide(t, 'proposal', 'proposal-drop-$proposal'),
            '「ノート管理の改善」を、もう一度「確認」に並べるよう依頼しました。反映されると戻ります。',
          ),
        ]) {
      testWidgets('$nameは、受け取られた後も「今回の答え」から戻せて、もう一度答えられる', (t) async {
        final (c, access) = await startConfirm(t);
        final mini = _Mini(access);
        await say(t);
        final id = access.requests.keys.single;
        await take(t, c, mini);
        expect(c.repository!.warnings, isEmpty);
        expect(c.repository!.reversalOf(id)!.state, ReversalState.ready);
        expect(at('answer-cancel-$id'), findsNothing);

        await tapShown(t, at('answer-back-$id'));
        await settleCard(t);
        expect(find.byType(AlertDialog), findsNothing);
        expect(access.sent.last.meta['operation'], 'answer-undo');
        expect(noticeText(t), notice);
        expect(find.text('元に戻しています'), findsOne);

        await take(t, c, mini);
        expect(c.repository!.warnings, isEmpty);
        expect(find.text('元に戻した'), findsOne);
        // 前と同じ答えを、もう一度送れる。
        await openPage(t, 'home');
        await openPage(t, 'review');
        await settleRows(t);
        if (name == 'プロジェクト案を作らない') {
          final again = c.review!.pending.singleWhere((i) => i.broughtBack);
          await decide(t, 'proposal', 'proposal-drop-${again.id}');
        } else {
          await say(t);
        }
        expect(access.requests, hasLength(3));
        expect(t.takeException(), isNull);
      });
    }

    final policies = [
      for (final i in review(confirmVault()).undecidedPolicies) i.id,
    ];

    testWidgets('まとめて外した方針の候補は、1回で全部を並べ直せて、戻す依頼もまとめて取り消せる', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'policy', 'policy-drop-rest');
      expect(
        find.descendant(
          of: at('policy-bar'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is PhraseText &&
                w.data == '反映されたあとも、「候補の一覧」から元に戻せます。メモは残ります。',
          ),
        ),
        findsOne,
      );
      await press(t, at('policy-drop-sure'));
      await settleRows(t);
      expect(access.requests, hasLength(policies.length));
      final ids = [...access.requests.keys];
      // 1件でも受け取られていなければ、先に取り消せる分だけを取り消す。
      mini.take(ids.first);
      await c.reload();
      await settleRows(t);
      expect(at('answer-back-${ids.first}'), findsNothing);
      expect(at('answer-cancel-${ids[1]}'), findsOne);

      await take(t, c, mini);
      await press(t, at('answer-back-${ids.first}'));
      await settleRows(t);
      expect(
        [
          for (final d in access.sent.skip(policies.length))
            d.meta['answer_id'],
        ],
        [for (final id in policies) id.replaceFirst('CAN-', 'APR-')],
      );
      expect(noticeText(t), '外した候補を、もう一度「確認」に並べるよう依頼しました。反映されると戻ります。');
      await undo(t);
      await settleRows(t);
      expect(access.requests.keys, ids);
      await press(t, at('answer-back-${ids.first}'));
      await take(t, c, mini);
      expect(
        c.review!.undecidedPolicies.map((i) => i.data['undoOf']),
        unorderedEquals(policies),
      );
      expect(c.repository!.warnings, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('「取り消す」を押したときに、もう受け取られていたら、代わりに元に戻すかを聞く', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'proposal', 'proposal-drop-$proposal');
      mini.take(access.requests.keys.single);
      await undo(t);
      await settleRows(t);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining(
            'Mac miniが既に受け取っているため、依頼は取り消せません。代わりに、「ノート管理の改善」を、もう一度「確認」に並べるよう依頼しますか。',
          ),
        ),
        findsOne,
      );
      await press(t, find.text('やめる'));
      expect(access.requests, hasLength(1));
      // やめても、「今回の答え」から戻せる。
      expect(at('answer-back-${access.requests.keys.single}'), findsOne);
      await press(t, at('answer-back-${access.requests.keys.single}'));
      await settleRows(t);
      expect(access.sent.last.meta['operation'], 'answer-undo');
      await take(t, c, mini);
      expect(t.takeException(), isNull);
    });

    testWidgets('戻す方法のない依頼と一緒に送った答えは、一部だけを元に戻さない', (t) async {
      const taken = 'Mac miniが既に受け取っているため、取り消せません。反映されてから、もう一度操作して直してください。';
      // 似た候補をまとめて「方針にする」と、ほかの候補を外す依頼も送る。
      final (files, lead, member) = folded();
      final (_, access) = await startConfirm(t, files: files);
      final mini = _Mini(access);
      await decide(t, 'policy', 'policy-tick-$lead');
      await press(t, at('policy-place-$lead'));
      await press(t, find.text('すべてのメモ').last);
      await press(t, at('policy-adopt'));
      await settleRows(t);
      final [adopt, reject] = [...access.requests.keys];
      expect(
        [for (final d in access.sent) d.meta['candidate_id']],
        [lead, member],
      );
      access.accept(
        adopt,
        result: {
          'candidateId': lead,
          'approvalId': lead.replaceFirst('CAN-', 'APR-'),
        },
      );
      mini.take(reject);
      await undo(t);
      await settleRows(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(noticeText(t), taken);
      expect(access.requests, hasLength(2));
      expect(t.takeException(), isNull);
    });

    testWidgets('休みにした答えも、一緒に片付けたやることだけを元に戻さない', (t) async {
      final (c, access) = await startConfirm(t);
      await decide(t, 'stall', 'stall-rest-garden');
      final tag = tagOf(ConfirmSeed.stalled);
      await press(t, at('project-status-choice-$tag'));
      await t.tap(find.text('完了にする').last);
      await settleRows(t);
      await press(t, at('project-status-submit'));
      await settleRows(t);
      final [item, status] = [...access.requests.keys];
      access
        ..accept(
          item,
          result: {
            'projectId': 'garden',
            'itemKey': access.sent.first.meta['item_key'],
            'action': 'resolve',
            'resolutionId': ulidId('RES', 7),
          },
        )
        ..accept(
          status,
          result: {
            'projectId': 'garden',
            'status': 'paused',
            'changeId': ulidId('PST', 7),
          },
        );
      await undo(t);
      await settleRows(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(noticeText(t), startsWith('Mac miniが既に受け取っているため、取り消せません。'));
      expect(c.hasReversalOffer, isFalse);
      expect(access.requests, hasLength(2));
      expect(t.takeException(), isNull);
    });

    testWidgets('まとめて外したプロジェクト案は、一緒に戻る案の数を示してから戻す', (t) async {
      final (c, access) = await startConfirm(t, files: inboxFiles());
      final mini = _Mini(access), lead = leadOf(c.review!);
      await decide(t, 'proposal', 'proposal-drop-${lead.id}');
      await take(t, c, mini);
      await press(t, at('answer-back-${access.requests.keys.single}'));
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(
            'まとめて決めた案${lead.duplicates.length}件も、一緒に戻ります。',
          ),
        ),
        findsOne,
      );
      await press(t, at('undo-reopen'));
      await settleRows(t);
      expect(access.sent.last.meta['answer_id'], startsWith('PAPR-'));
      expect(t.takeException(), isNull);
    });

    testWidgets('外した候補の詳細から戻せて、並び直した候補を開ける', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'proposal', 'proposal-drop-$proposal');
      await take(t, c, mini);
      await openDirect(t, 'candidates');
      final row = at('review-$proposal');
      Finder said(String text) =>
          find.descendant(of: row, matching: find.textContaining(text));
      await showInNext(t, row);
      expect(said('作らないことにしました'), findsOne);
      await tapShown(t, row);
      await tapShown(t, at('review-undo'));
      expect(access.sent.last.meta['answer_id'], startsWith('PAPR-'));
      expect(at('review-undo'), findsNothing);
      expect(at('review-undo-sent'), findsOne);
      await take(t, c, mini);
      expect(at('review-undo-sent'), findsNothing);
      expect(at('review-undone'), findsOne);
      await tapShown(t, at('review-undone-open'));
      // 並び直した候補は、もう一度決められる。
      expect(find.textContaining('元に戻しました・まだ決めていません'), findsOne);
      expect(at('review-approve').hitTestable(), findsOne);
      expect(t.takeException(), isNull);
    });

    testWidgets('答え合わせの答えは、決めたことの詳細の「これまでの動き」からも戻せる', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'check', 'check-good-$confirmDecision');
      await take(t, c, mini);
      final key = seedKey(confirmSeeds(), ConfirmSeed.decided.index),
          item = c.repository!
              .itemsOf(confirmProject)!
              .firstWhere((i) => i.key == key);
      await openItemPane(t, confirmProject, item);
      await openHistory(t);
      final answered = c.repository!.decisionChecks.last.id,
          back = at('detail-undo-$answered');
      await tapShown(t, back);
      expect(access.sent.last.meta['answer_id'], answered);
      expect(noticeText(t), '「配る場所をどうするか」の答え合わせを、答える前に戻すよう依頼しました。反映されると戻ります。');
      expect(back, findsNothing);
      expect(
        find.descendant(
          of: at('detail-event-$answered'),
          matching: find.text('元に戻しています'),
        ),
        findsOne,
      );
      await take(t, c, mini);
      expect(find.textContaining('答え合わせの答えを取り消した'), findsOne);
      expect(back, findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('外した候補の判断の記録だけが遅れて届いても、その後に変わったとは言わずに、戻せる', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'proposal', 'proposal-drop-$proposal');
      final id = access.requests.keys.single;
      await take(t, c, mini);
      // 一覧は、判断の記録（まだ届いていない）のある候補として書いてある。
      const index = '90_system/review/index.json';
      final list = jsonDecode(access.files[index]!) as Map<String, dynamic>,
          row = (list['items'] as List).cast<Map>().singleWhere(
            (i) => i['id'] == proposal,
          ),
          record =
              '90_system/project-approvals/${proposal.replaceFirst('CAN-', 'APR-')}.json';
      (row['dependencies'] as Map)[record] = digest('{}');
      access.files = {...access.files, index: jsonEncode(list)};
      await c.reload();
      await settleCard(t);
      expect(c.review!.byId(proposal)!.unsynced, isTrue);
      await tapShown(t, at('answer-back-$id'));
      await settleCard(t);
      expect(access.sent.last.meta['operation'], 'answer-undo');
      expect(noticeText(t), contains('もう一度「確認」に並べるよう依頼しました。'));
      expect(t.takeException(), isNull);
    });

    testWidgets('取り消しが間に合わなかった答え合わせも、「取り消した依頼」から戻せる', (t) async {
      final (c, access) = await startConfirm(t);
      final mini = _Mini(access);
      await decide(t, 'check', 'check-good-$confirmDecision');
      final id = access.requests.keys.single, before = access.files;
      final answered = mini.take(id), after = access.files;
      // Mac miniが受け取った記録が届く前に、取り消した。
      access.files = before;
      await c.withdrawRequest(id);
      access.files = after;
      await c.reload();
      await settleCard(t);
      expect(c.repository!.reversalOf(id)!.state, ReversalState.ready);

      await openIntake(t);
      await openSent(t, id, withdrawn: true);
      expect(sentState(t), endsWith('「元に戻す」で、送る前に戻せます。'));
      await press(t, at('reverse-$id'));
      await settleRows(t);
      expect(access.sent.single.meta['answer_id'], answered);
      expect(t.takeException(), isNull);
    });

    testWidgets('対応する前の本体では、反映された答えを戻す入口を出さず、方針の候補は戻せないと示す', (t) async {
      final (c, access) = await startConfirm(
        t,
        files: _withoutUndos(confirmVault()),
      );
      final mini = _Mini(access);
      await decide(t, 'policy', 'policy-drop-rest');
      expect(find.textContaining('反映されたあとは、候補に戻せません。'), findsOne);
      await press(t, at('policy-drop-sure'));
      await settleRows(t);
      // 受け取られた後に「取り消す」を押しても、「元に戻す」を出すとは言わない。
      [...access.requests.keys].forEach(mini.take);
      await undo(t);
      await settleRows(t);
      expect(noticeText(t), startsWith('Mac miniが既に受け取っているため、取り消せません。'));
      expect(c.hasReversalOffer, isFalse);
      await take(t, c, mini);
      expect(
        find.byWidgetPredicate((w) => '${w.key}'.contains('answer-back-')),
        findsNothing,
      );
      expect(
        find.text('反映済み').evaluate().length +
            find.text('受け取り済み').evaluate().length,
        1,
      );
      await openDirect(t, 'candidates');
      await showInNext(t, at('review-${policies.first}'));
      await tapShown(t, at('review-${policies.first}'));
      expect(find.text('元に戻す'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });
}
