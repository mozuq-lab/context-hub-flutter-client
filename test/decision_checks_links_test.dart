import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/decision_checks.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/json_record.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/record_links.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused;
import 'work_records_test.dart' show protocol, projectId;

const _input = 'IN-01JABCDEFGHJKMNPQRSTVWXYZ9';

void main() {
  test('答え合わせの上限を本体の対応表から読み、日の候補と経過の表示は本体と同じ規則で作る', () {
    final repo = HubRepository(fixture(fixtureFiles()));
    expect(repo.intakeFeatures.decisionChecks, isTrue);
    final limits = repo.intakeFeatures.decisionCheckLimits!;
    expect(
      (limits.noteMaxChars, limits.maxDays, limits.homeLimit, limits.recent),
      (200, 731, 5, 3),
    );
    expect(limits.presetMonths, [1, 3]);
    expect(addMonthsClamped('2026-01-31', 1), '2026-02-28');
    expect(addMonthsClamped('2026-11-30', 3), '2027-02-28');
    expect(elapsedLabel('2026-09-21', '2026-12-21'), '3か月');
    expect(elapsedLabel('2026-12-01', '2026-12-21'), '20日');
    expect(decisionCheckDateAllowed('2026-12-21', '2026-12-21', 731), isFalse);
    expect(decisionCheckDateAllowed('2026-12-22', '2026-12-21', 731), isTrue);
    expect(validDecisionCheckNote('早く試せた', 200), isTrue);
    for (final bad in ['', ' 前に空白', '改行\nあり', 'あ' * 201]) {
      expect(validDecisionCheckNote(bad, 200), isFalse, reason: bad);
    }
    expect(decidedText('直接渡す', '配布方法'), '「直接渡す」にした');
    expect(decidedText(null, '配布方法'), '「配布方法」を解決にした');
  });

  test('解決に答え合わせの日を付け、答える依頼を本体が受理し、ホーム・詳細の経緯・前の答え合わせに出る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          repo = HubRepository(fixture(files)),
          item = repo.projects[projectId]!.nowItems[1],
          next = repo.projects[projectId]!.nowItems[0];
      expect(item.section, 'open');
      final service = CaptureService(access, location);
      final today = hubToday(), checkOn = addMonthsClamped(today, 1);
      // 次の一手の完了・戻す報告・プロジェクト未定には付けない。
      for (final (target, action) in [(next, 'resolve'), (item, 'reopen')]) {
        await expectLater(
          service.saveItemResolution(
            'f1111111-2222-4333-8444-555555555555',
            projectId,
            target,
            action,
            checkOn: checkOn,
          ),
          throwsFormatException,
        );
      }
      final saved = await service.saveItemResolution(
        'f1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        'resolve',
        checkOn: checkOn,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['check_on'], checkOn);
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      final resolved = await protocol(
        access,
        saved.requestId,
        await _write(access, 'resolved', files),
        'resolved',
      );
      final synced = HubRepository(fixture(resolved));
      expect(synced.warnings, isEmpty);
      expect(synced.decisionChecks, hasLength(1));
      // 答え合わせの日の前日は出さず、当日から出す。
      expect(synced.dueDecisionChecks(addScheduleDays(checkOn, -1)), isEmpty);
      final due = synced.dueDecisionChecks(checkOn).single;
      expect(
        (due.scope, due.itemKey, due.record.checkOn, due.resolvedOn),
        (projectId, item.key, checkOn, today),
      );
      expect(due.decided(), '「${item.text}」を解決にした');
      final done = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(synced.pendingDecisionCheckFor(projectId, item.key), isNotNull);
      expect(
        synced.itemTimeline(projectId, done).map((e) => e.label),
        contains('答え合わせの日を付けた：$checkOn'),
      );

      // 「まだ分からない」には日が要り、ほかの答えには付けない。
      for (final (outcome, on) in [('unsure', null), ('good', checkOn)]) {
        await expectLater(
          service.saveDecisionCheck(
            'f2222222-2222-4333-8444-555555555555',
            projectId,
            item.key,
            due.record.resolution,
            outcome,
            checkOn: on,
          ),
          throwsFormatException,
        );
      }
      final answer = await service.saveDecisionCheck(
        'f2222222-2222-4333-8444-555555555555',
        projectId,
        item.key,
        due.record.resolution,
        'good',
        note: '早く試せた',
      );
      final answerRaw = (await access.readRequest(location, answer.requestId))!;
      final waiting = HubRepository(
        fixture({...resolved, 'Input/${answer.requestId}.md': answerRaw}),
      );
      expect(waiting.warnings, isEmpty);
      expect(
        waiting.decisionCheckRequestIdFor(due.record.resolution),
        answer.requestId,
      );
      final answered = HubRepository(
        fixture(
          await protocol(
            access,
            answer.requestId,
            await _write(access, 'answered', resolved),
            'answered',
          ),
        ),
      );
      expect(answered.warnings, isEmpty);
      expect(answered.dueDecisionChecks('9999-12-31'), isEmpty);
      expect(answered.decisionCheckRequestIdFor(due.record.resolution), isNull);
      final past = answered.pastDecisionChecks(projectId).single;
      expect(decisionCheckAnswerText(past), '→ 0日後: よかった（早く試せた）');
      final after = answered.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(
        answered.itemTimeline(projectId, after).map((e) => e.label),
        contains('答え合わせ：よかった「早く試せた」'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応前の本体・遠すぎる日には答え合わせの日を付けない', () async {
    final files = fixtureFiles();
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
    features.remove('item_decision_checks');
    final (old, oldAccess) = await open({
      ...files,
      intakeFeaturesPath: jsonEncode(features),
    });
    final oldItem = old.repository!.projects[projectId]!.nowItems[1];
    await refused(
      () => old.requestItemResolution(
        projectId,
        oldItem.key,
        'resolve',
        checkOn: addMonthsClamped(hubToday(), 1),
      ),
      oldAccess,
      'Mac miniの本体が答え合わせに対応していません。本体を更新してください。',
    );
    final (c, access) = await open(files);
    final item = c.repository!.projects[projectId]!.nowItems[1];
    await refused(
      () => c.requestItemResolution(
        projectId,
        item.key,
        'resolve',
        checkOn: addScheduleDays(hubToday(), 800),
      ),
      access,
      '答え合わせの日は、明日から731日以内の日にしてください。',
    );
    await refused(
      () => c.requestDecisionCheck(
        'RES-${'0' * 26}',
        'good',
      ),
      access,
      '現状が更新されています。表示を確認してから操作してください。',
    );
  });

  test('[[ ]] リンクの拾い方・名前の比べ方・本文の内部リンクへの置き換えは本体と同じ規則', () {
    expect(parseLinks('[[ 集約ツール #節 | 別名 ]] ![[画像.png]] `[[コード]]`'), [
      (target: '集約ツール', heading: '節', alias: '別名'),
    ]);
    expect(linkKey('  ＡＢＣ　ツール '), 'abc ツール');
    expect(linkIdOf('00_inbox/2026-10-30_$_input.md'), (
      kind: 'input',
      id: _input,
    ));
    final text =
        '前の[[$_input|メモ]]と[[ハブ]]の話。[[未登録]]は残る。\n```\n[[ハブ]]\n```\n`[[ハブ]]` https://x.y/[[ハブ]]';
    final linked = linkedMarkdown(
      text,
      (t) => switch (t) {
        _input => const RecordLink(
          from: 'IN-01JABCDEFGHJKMNPQRSTVWXYZA',
          kind: 'input',
          id: _input,
          text: _input,
        ),
        'ハブ' => const RecordLink(
          from: 'IN-01JABCDEFGHJKMNPQRSTVWXYZA',
          kind: 'project',
          id: 'hub',
          text: 'ハブ',
        ),
        _ => null,
      },
    );
    expect(
      linked,
      '前の[メモ](ctx-link:input/$_input)と[ハブ](ctx-link:project/hub)の話。[[未登録]]は残る。\n```\n[[ハブ]]\n```\n`[[ハブ]]` https://x.y/[[ハブ]]',
    );
    expect(parseLinkHref('ctx-link:project/hub'), (kind: 'project', id: 'hub'));
    expect(parseLinkHref('ctx-link:other/x'), isNull);
    expect(parseLinkHref('https://example.com'), isNull);
  });

  test('本体のリンクの一覧を読み、記録・プロジェクトの逆リンクを引く。壊れた一覧は注意に出す', () {
    final files = fixtureFiles();
    final memo = HubRepository(fixture(files)).records.values.firstWhere(
      (r) => r.kind == 'memo' && inputIdPattern.hasMatch(r.sourceId),
    );
    final list = {
      'schema_version': 1,
      'links': [
        {
          'from': memo.sourceId,
          'kind': 'project',
          'id': projectId,
          'text': 'プロジェクト',
        },
        {
          'from': memo.sourceId,
          'kind': 'input',
          'id': memo.sourceId,
          'text': memo.sourceId,
        },
      ],
      'links_total': 2,
      'unresolved': [
        {'from': memo.sourceId, 'text': '未登録', 'reason': 'missing'},
      ],
      'unresolved_total': 1,
    };
    final repo = HubRepository(
      fixture({...files, recordLinksPath: jsonEncode(list)}),
    );
    expect(repo.warnings, isEmpty);
    expect(repo.recordLinks!.unresolvedTotal, 1);
    expect(repo.projectBacklinks(projectId).map((r) => r.sourceId), [
      memo.sourceId,
    ]);
    expect(repo.recordBacklinks(memo.sourceId), hasLength(1));
    expect(repo.personBacklinks('nobody'), isEmpty);
    expect(
      repo.recordLinks!.resolved(memo.sourceId, 'ﾌﾟﾛｼﾞｪｸﾄ')?.id,
      projectId,
    );

    final broken = HubRepository(
      fixture({
        ...files,
        recordLinksPath: jsonEncode({...list, 'links_total': 1}),
      }),
    );
    expect(broken.recordLinks, isNull);
    expect(broken.warnings.join('\n'), contains('links_total'));
    expect(
      () => RecordLinks.read(JsonRecord({'schema_version': 1})),
      throwsA(isA<RecordFormatException>()),
    );
  });
}

Future<String> _write(
  TempAccess access,
  String name,
  Map<String, String> files,
) async {
  final file = File('${access.directory.path}/base-dc-$name.json');
  await file.writeAsString(jsonEncode(files));
  return file.path;
}
