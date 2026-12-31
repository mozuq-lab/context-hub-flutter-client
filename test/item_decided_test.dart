import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/session.dart' show SettleDraft;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/undo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart'
    show at, decide, phone, request, startConfirm, tagOf;
import 'confirm_vault.dart';
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused, twoOptions, withOptions;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show seedInput, seedKey;

import 'package:flutter/services.dart';

import 'work_records_test.dart' show projectId, protocol;

/// 選択肢を並べていない問いにも、決めたことと理由を自分の言葉で書いて残す（本体のitem-resolutionの`decided`）。

const _said = '見積もりは2社から取る', _why = '1社だと高いか分からない';

/// 対応表から、決めたことを書く依頼を外す（対応前の本体）。
Map<String, String> withoutDecided(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map
    ..remove('item_decided');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 本体の検査に渡す、いまのVaultの中身。
Future<String> _write(
  TempAccess access,
  String name,
  Map<String, String> files,
) async {
  final file = File('${access.directory.path}/base-$name.json');
  await file.writeAsString(jsonEncode(files));
  return file.path;
}

/// 欄[key]に書いてある文。欄がなければnull。
String? _field(WidgetTester t, String key) => at(key).evaluate().isEmpty
    ? null
    : t.widget<TextField>(at(key)).controller!.text;

/// 開き直した画面に出した、送れない訳。
String? _problem(WidgetTester t) => t
    .widget<Text>(
      find.descendant(of: at('settle-problem'), matching: find.byType(Text)),
    )
    .data;

/// ほかの端末で、問い[seed]を決まったことにした。[decided]は、書いた決めたこと（なければ、書かずに片付けた）。
Map<String, String> _settled(
  Map<String, String> files,
  ConfirmSeed seed,
  String? decided,
) {
  final id = ulidId('RES', 9), index = seed.index;
  return {
    ...withConfirmItem(files, seed, {
      'resolution': {'id': id, 'at': '2026-12-01T00:00:00Z'},
    }),
    '90_system/item-resolutions/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': confirmProject,
      'item_key': seedKey(confirmSeeds(), index),
      'section': 'open',
      'text': seed.text,
      'input_id': seedInput(index),
      'action': 'resolve',
      'decided': ?(decided == null ? null : {'text': decided}),
      'source': 'test',
      'created_at': '2026-12-01T00:00:00Z',
    }),
  };
}

/// ほかの端末から、問い[seed]を片付ける依頼を送ってある。
Future<Map<String, String>> _sentElsewhere(
  Map<String, String> files,
  ConfirmSeed seed,
) async {
  final access = SeedAccess(files),
      c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await c.useSample();
  await c.requestItemResolution(
    confirmProject,
    seedKey(confirmSeeds(), seed.index),
    'resolve',
  );
  final MapEntry(:key, :value) = access.requests.entries.single;
  return {...files, 'Input/$key.md': value};
}

/// 見本のプロジェクトを、[into]に統合したVault（ほかの端末で統合し、問いの一覧はまだ書き直されていない）。
Map<String, String> _merged(Map<String, String> files, String into) {
  const path = '10_projects/$confirmProject/project.md';
  final doc = parseMarkdown(files[path]!);
  return {
    ...files,
    path: encodePacket({...doc.meta, 'merged_into': into}, doc.body),
  };
}

/// 「今回の答え」に残った言葉。
Finder _answered(String said) =>
    find.byWidgetPredicate((w) => w is PhraseText && w.data == said);

void main() {
  final undecided = tagOf(ConfirmSeed.undecided),
      choosing = tagOf(ConfirmSeed.choosing);

  group('依頼', () {
    test('決めたことと理由の上限を読み、対応前の本体では書けない', () async {
      final repo = HubRepository(fixture(fixtureFiles()));
      expect(repo.intakeFeatures.decided, isTrue);
      expect(repo.intakeFeatures.decidedLimits, (
        maxChars: 100,
        reasonMaxChars: 200,
      ));
      final old = withoutDecided(fixtureFiles());
      expect(HubRepository(fixture(old)).intakeFeatures.decided, isFalse);

      final (c, access) = await open(old);
      final item = c.repository!.projects[projectId]!.nowItems[1];
      await refused(
        () => c.requestItemResolution(
          projectId,
          item.key,
          'resolve',
          decided: _said,
        ),
        access,
        'Mac miniの本体が、決めたことを書いて残すことに対応していません。本体を更新してください。',
      );
    });

    test('次の一手・プロジェクト未定・形の合わない文・選択肢と両方の報告は送らない', () async {
      final (c, access) = await open(fixtureFiles());
      final items = c.repository!.projects[projectId]!.nowItems,
          next = items.first,
          question = items[1];
      expect((next.section, question.section), ('next', 'open'));
      for (final (key, decided, reason, chosen, message) in [
        (next.key, _said, null, null, '決めたことを書けるのは、プロジェクトの「まだ決めていないこと」だけです。'),
        (question.key, 'あ' * 101, null, null, '決めたことは100文字までの1行で入力してください。'),
        (question.key, '一\n二', null, null, '決めたことは100文字までの1行で入力してください。'),
        (question.key, _said, 'あ' * 201, null, '理由は200文字までの1行で入力してください。'),
        // 何に決めたかがない理由と、選択肢と自分の言葉の両方。
        (question.key, null, _why, null, '項目と操作を確認してください。'),
        (question.key, _said, null, '直接渡す', '項目と操作を確認してください。'),
      ]) {
        await refused(
          () => c.requestItemResolution(
            projectId,
            key,
            'resolve',
            chosen: chosen,
            decided: decided,
            decisionReason: reason,
          ),
          access,
          message,
        );
      }
      await refused(
        () => c.requestItemResolution(
          projectId,
          question.key,
          'reopen',
          decided: _said,
        ),
        access,
        '項目と操作を確認してください。',
      );
      // 絵文字は1つを1文字と数える（本体と同じ）。
      final saved = await c.requestItemResolution(
        projectId,
        question.key,
        'resolve',
        decided: '🎯' * 100,
      );
      expect(saved.saved, isTrue);
    });

    test('Dartの決めた報告を本体が受け付け、経緯と片付けたことに、理由と見送った案ごと残る', () async {
      final access = TempAccess();
      await access.init();
      try {
        final plain = fixtureFiles(),
            service = CaptureService(access, location);
        for (final (name, n, files, passed) in [
          ('plain', 1, plain, ''),
          // 選択肢を並べた問いを、どの選択肢でもないことに決める。
          ('passed', 2, withOptions(plain, 1), '。見送った案: 直接渡す・郵送する'),
        ]) {
          final item = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems[1];
          var base = files;
          if (item.choosing) {
            // 選択肢は、本体の記録から並べ直す。
            final asked = await service.saveItemOptions(
              'e3333333-2222-4333-8444-55555555555$n',
              projectId,
              HubRepository(fixture(plain)).projects[projectId]!.nowItems[1],
              twoOptions,
            );
            base = await protocol(
              access,
              asked.requestId,
              await _write(access, '$name-options', plain),
              '$name-options',
            );
          }
          final saved = await service.saveItemResolution(
            'e4444444-2222-4333-8444-55555555555$n',
            projectId,
            HubRepository(fixture(base)).projects[projectId]!.nowItems
                .firstWhere((i) => i.key == item.key),
            'resolve',
            decided: _said,
            decisionReason: _why,
          );
          final raw = (await access.readRequest(location, saved.requestId))!;
          expect(
            (
              parseMarkdown(raw).meta['decided'],
              parseMarkdown(raw).meta['chosen'],
            ),
            (_said, null),
          );
          // 反映待ちの間も、何に決めたかが分かる。
          final waiting = HubRepository(
            fixture({...base, 'Input/${saved.requestId}.md': raw}),
          );
          expect(waiting.warnings, isEmpty);
          expect(waiting.itemRequestIdFor(item.key), saved.requestId);
          expect(
            waiting.intake.firstWhere((s) => s.id == saved.requestId).title,
            '「$_said」に決めた報告: ${item.shown}',
          );

          final repo = HubRepository(
            fixture(
              await protocol(
                access,
                saved.requestId,
                await _write(access, name, base),
                name,
              ),
            ),
          );
          expect(repo.warnings, isEmpty);
          final done = repo.projects[projectId]!.nowItems.firstWhere(
            (i) => i.key == item.key,
          );
          expect(done.resolved, isTrue);
          final words = '「$_said」にした（理由: $_why）$passed';
          expect(
            repo.itemTimeline(projectId, done).map((e) => e.label),
            contains('決まった：$words'),
          );
          final kept = repo.doneItems.firstWhere(
            (d) => d.item?.key == item.key,
          );
          expect(kept.searchText, contains(words));
          expect(repo.searchDone('2社').map((d) => d.id), [kept.id]);
        }
      } finally {
        await access.directory.delete(recursive: true);
      }
    });
  });

  group('画面', () {
    testWidgets('決めたことを書くと理由も書け、取り消すと、書いたことが戻る', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      expect(
        find.descendant(
          of: at('decided-$undecided'),
          matching: find.text('決めたことを書く'),
        ),
        findsOneWidget,
      );
      await press(t, at('decided-$undecided'));
      expect(at('resolve-dialog'), findsOneWidget);
      // 理由は、決めたことを書いてから聞く。
      expect(at('decision-reason'), findsNothing);
      await t.enterText(at('decided-text'), ' $_said ');
      await t.pumpAndSettle();
      await t.enterText(at('decision-reason'), _why);
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), {
        'operation': 'item-resolution',
        'project_id': 'context-hub',
        'item_key': '…',
        'action': 'resolve',
        'decided': _said,
        'decision_reason': _why,
      });
      expect(noticeText(t), '「$_said」に決めました。反映されると、経緯に残ります。');
      expect(_answered('「$_said」に決めた'), findsOneWidget);
      expect(at('decided-$undecided'), findsNothing);

      await press(t, at('answer-cancel-${access.requests.keys.single}'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), undoneNotice(wordsKept));
      await press(t, at('decided-$undecided'));
      expect(_field(t, 'decided-text'), _said);
      expect(_field(t, 'decision-reason'), _why);

      // 取り消した返事だけが切れて、消えたか分からないときも、書いたことを失わない。
      await press(t, at('confirm-action'));
      await settleRows(t);
      access.loseReply = true;
      await press(t, at('answer-cancel-${access.requests.keys.single}'));
      await settleRows(t);
      expect(
        noticeText(t),
        '途中で切れました。取り消せたか、まだ確かめられません。$wordsKept'
        '送り直すのは、「反映待ち」から消えたのを見てからにしてください。取り消しが間に合わなかったときは、そこでお知らせします。',
      );
      access
        ..loseReply = false
        ..unsure = false;
      await press(t, at('decided-$undecided'));
      expect(_field(t, 'decided-text'), _said);
      expect(_field(t, 'decision-reason'), _why);
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access)['decided'], _said);
    });

    testWidgets('書かずに決まったことにもでき、理由だけでは送れない', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      await press(t, at('decided-$undecided'));
      FilledButton submit() => t.widget<FilledButton>(at('confirm-action'));
      expect(submit().onPressed, isNotNull);
      // 決めたことを消しても、書いた理由は残し、送れない訳を示す。
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await t.enterText(at('decision-reason'), _why);
      await t.enterText(at('decided-text'), '');
      await t.pumpAndSettle();
      expect(_field(t, 'decision-reason'), _why);
      expect(find.text('理由を残すときは、決めたことも書いてください。'), findsOneWidget);
      expect(submit().onPressed, isNull);
      await t.enterText(at('decided-text'), 'あ' * 101);
      await t.pumpAndSettle();
      expect(find.text('1行・100文字以内で書いてください。'), findsOneWidget);
      expect(submit().onPressed, isNull);
      await t.enterText(at('decided-text'), '');
      await t.enterText(at('decision-reason'), '');
      await t.pumpAndSettle();
      expect(at('decision-reason'), findsNothing);

      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), {
        'operation': 'item-resolution',
        'project_id': 'context-hub',
        'item_key': '…',
        'action': 'resolve',
      });
      expect(noticeText(t), '「紙の種類をどうするか」を、決まったことにしました。');
      expect(_answered('決まったことにした'), findsOneWidget);
    });

    testWidgets('外側を押して閉じると書きかけが残り、「やめる」で捨てる', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      Future<void> openIt() async {
        ScaffoldMessenger.of(t.element(at('confirm-group-title')))
            .clearSnackBars();
        await t.pumpAndSettle();
        await press(t, at('decided-$undecided'));
      }

      await openIt();
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await t.tapAt(const Offset(4, 4));
      await settleRows(t);
      expect(at('resolve-dialog'), findsNothing);
      expect(noticeText(t), keptNotice);
      await openIt();
      expect(_field(t, 'decided-text'), _said);
      await t.tap(find.text('やめる'));
      await settleRows(t);
      expect(noticeText(t), isNull);
      await openIt();
      expect(_field(t, 'decided-text'), '');
      expect(access.requests, isEmpty);
    });

    testWidgets('選択肢を並べた問いも「別のことに決めた」から書け、並べた案は見送った案になる', (t) async {
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-other-$choosing');
      // 見送った案が残るのは、決めたことを書いたときだけ。
      expect(
        find.text(
          '決めたことを書くと、並べた選択肢（300部・500部）も見送った案として、一緒に経緯に残ります。書かなくてもかまいません。',
        ),
        findsOneWidget,
      );
      await t.enterText(at('decided-text'), '来年まで待つ');
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), containsPair('decided', '来年まで待つ'));
      expect(request(access), isNot(contains('chosen')));
      expect(_answered('「来年まで待つ」に決めた'), findsOneWidget);
    });

    testWidgets('秘密情報らしい文は確かめ、戻ると書いたまま、伏せ字にすると伏せて送る', (t) async {
      const secret = 'password: hunter2secret';
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await t.enterText(at('decision-reason'), secret);
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      expect(at('secret-warning'), findsOneWidget);
      await t.tap(find.text('戻って直す'));
      await t.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(_field(t, 'decided-text'), _said);
      expect(_field(t, 'decision-reason'), secret);
      await press(t, at('confirm-action'));
      await press(t, at('secret-redact'));
      await settleRows(t);
      final sent = access.sent.single.meta;
      expect(sent['decided'], _said);
      expect(sent['decision_reason'], isNot(contains('hunter2')));
    });

    testWidgets('保存できなければ、理由を示して書いたまま開き直し、そのまま送り直せる', (t) async {
      final (c, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      access.broken = true;
      await press(t, at('confirm-action'));
      expect(
        find.descendant(
          of: at('settle-problem'),
          matching: find.text('Vaultを読めません。'),
        ),
        findsOneWidget,
      );
      expect(_field(t, 'decided-text'), _said);
      expect(access.requests, isEmpty);
      // 読めるようになったら（自動の読み直し）、開いたままの画面から送れる。
      access.broken = false;
      await c.reload();
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), containsPair('decided', _said));
      expect(_answered('「$_said」に決めた'), findsOneWidget);
    });

    testWidgets('保存できたか確かめられないときは、書いたことを残しておく', (t) async {
      final (c, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      access.full = true;
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), unsavedNotice);
      expect(_answered('「$_said」に決めた'), findsNothing);
      // 送れていないと分かって破棄したら、続きから書ける。
      access.full = false;
      await c.discardPending(c.pending.single.operationId);
      await t.pumpAndSettle();
      await press(t, at('decided-$undecided'));
      expect(_field(t, 'decided-text'), _said);
    });

    testWidgets('続けて次の一手に足すと、書いた決めたことから書き始める', (t) async {
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await press(t, at('resolve-follow-up'));
      await press(t, at('confirm-action'));
      expect(access.requests, hasLength(1));
      expect(at('action-dialog'), findsOneWidget);
      expect(_field(t, 'action-text'), _said);
    });

    testWidgets('保存した後の読み直しの間にVaultが切り替わったら、続けて足す画面を、別のVaultの上に開かない', (
      t,
    ) async {
      final (c, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await press(t, at('resolve-follow-up'));
      access.delay = const Duration(milliseconds: 500);
      await t.tap(at('confirm-action'));
      await switchWhileReading(t, c, access);
      expect(at('action-dialog'), findsNothing);
      expect(access.requests, hasLength(1));
      expect(noticeText(t), startsWith('「$_said」に決めました。'));
    });

    testWidgets('続けて足した次の一手の文は、「今回の答え」から取り消す前に、消えることを確かめる', (t) async {
      final (c, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      Future<void> settle() async {
        await press(t, at('decided-$undecided'));
        await t.enterText(at('decided-text'), _said);
        await t.pumpAndSettle();
        // 取り消した後に開くと、続けて足すことも選んだままになっている。
        if (!t.widget<CheckboxListTile>(at('resolve-follow-up')).value!) {
          await press(t, at('resolve-follow-up'));
        }
        await press(t, at('confirm-action'));
        await t.enterText(at('action-text'), 'A社とB社に見積もりを頼む');
        await t.pumpAndSettle();
        await press(t, at('action-submit'));
        await settleRows(t);
        expect(access.requests, hasLength(2));
      }

      SettleDraft draft() => t
          .widget<HubView>(find.byType(HubView))
          .session
          .settling(
            'sample',
            confirmProject,
            seedKey(confirmSeeds(), ConfirmSeed.undecided.index),
            null,
          );

      await settle();
      final [decision, action] = [...access.requests.keys];
      await press(t, at('answer-cancel-$decision'));
      expect(
        find.textContaining('続けて送った次の文は、取り消すと消えます。\n・A社とB社に見積もりを頼む'),
        findsOne,
      );
      await press(t, find.text('やめる'));
      expect(access.requests, hasLength(2));
      await press(t, at('answer-cancel-$decision'));
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), undoneNotice(wordsKept));

      // 取り消す間に次の一手だけが受け取られていたら、次の一手は残るが、決めたことは書く欄に戻る。
      await settle();
      final [again, kept] = [...access.requests.keys];
      final before = access.files;
      access.accept(kept, input: ulidId('IN', 7));
      await press(t, at('answer-cancel-$again'));
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests.keys, [kept]);
      expect(
        noticeText(t),
        '2件のうち1件だけを取り消しました。書いたことは、もう一度開くと残っています。$takenNotice',
      );
      expect(draft().decided.text, _said);
      access
        ..files = before
        ..requests.clear();
      await c.reload();
      await settleRows(t);

      // 決めた報告だけが先に受け取られていたら、取り消せるのは次の一手だけ。決めたことは、書く欄に戻さない。
      await settle();
      final [taken, left] = [...access.requests.keys];
      expect((taken == decision, left == action), (false, false));
      access.accept(
        taken,
        result: {
          'projectId': confirmProject,
          'itemKey': access.sent.first.meta['item_key'],
          'action': 'resolve',
          'resolutionId': ulidId('RES', 7),
        },
      );
      await c.reload();
      await settleRows(t);
      await press(t, at('answer-cancel-$left'));
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(access.requests.keys, [taken]);
      expect(noticeText(t), '2件のうち1件だけを取り消しました。残りは、Mac miniが既に受け取っています。');
      expect(draft().written, isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('対応前の本体では、書く欄も「別のことに決めた」も出さない', (t) async {
      final (_, access) = await startConfirm(
        t,
        files: withoutDecided(confirmVault()),
      );
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      expect(
        find.descendant(
          of: at('decided-$undecided'),
          matching: find.text('決まった'),
        ),
        findsOneWidget,
      );
      expect(at('option-0-$choosing'), findsOneWidget);
      expect(at('decided-other-$choosing'), findsNothing);
      await press(t, at('decided-$undecided'));
      expect(at('decided-text'), findsNothing);
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), isNot(contains('decided')));
    });

    testWidgets('貼り付けた文に入るタブや改行は、空白にして送る', (t) async {
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), '見積もりは\t2社から\r\n取る\t');
      await t.pumpAndSettle();
      expect(find.text('1行・100文字以内で書いてください。'), findsNothing);
      await t.enterText(at('decision-reason'), '1社だと\t高い');
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), containsPair('decided', '見積もりは 2社から 取る'));
      expect(request(access), containsPair('decision_reason', '1社だと 高い'));
    });

    testWidgets('書いている間にほかの端末で決まっていたら、その答えを示し、書いた文をコピーできる', (t) async {
      final copied = <Object?>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text']);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final (_, access) = await startConfirm(t);
      await decide(t, 'open', 'decided-$undecided');
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await t.enterText(at('decision-reason'), _why);
      await t.pumpAndSettle();
      final before = access.files;
      access.files = _settled(before, ConfirmSeed.undecided, '再生紙にする');
      await press(t, at('confirm-action'));
      expect(_problem(t), 'この問いは、もう「再生紙にする」に決まっています。');
      expect(access.requests, isEmpty);
      // もう送れないので、送るボタンも、答え合わせの日などを選ぶ欄も出さない。書いた文は残す。
      expect(at('confirm-action'), findsNothing);
      expect(at('resolve-follow-up'), findsNothing);
      expect(find.textContaining('書かなくてもかまいません。'), findsNothing);
      expect(_field(t, 'decided-text'), _said);
      expect(_field(t, 'decision-reason'), _why);
      await press(t, at('settle-copy'));
      expect(copied, ['$_said\n$_why']);
      expect(find.text('コピーしました'), findsOneWidget);
      await press(t, at('settle-close'));
      await settleRows(t);
      expect(at('resolve-dialog'), findsNothing);
      expect(noticeText(t), isNull);
      expect(at('decided-$undecided'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('決めたことのない片付け・一覧から消えた問い・先に送ってある依頼・なくなった選択肢も、送れない訳を示す', (
      t,
    ) async {
      final (c, access) = await startConfirm(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      final before = access.files;
      for (final (files, button, submit, problem) in [
        (
          _settled(before, ConfirmSeed.undecided, null),
          'decided-$undecided',
          'confirm-action',
          'この問いは、もう片付いています。',
        ),
        (
          withConfirmItem(before, ConfirmSeed.undecided, {'key': 'f' * 64}),
          'decided-$undecided',
          'confirm-action',
          'この問いは、いまの一覧にありません。片付いたか、ほかのプロジェクトへ移ったか、文が変わっています。',
        ),
        (
          _merged(before, 'garden'),
          'decided-$undecided',
          'confirm-action',
          'このプロジェクトは「庭の手入れ」に統合されました。この問いは、「庭の手入れ」で決めてください。',
        ),
        (
          await _sentElsewhere(before, ConfirmSeed.undecided),
          'decided-$undecided',
          'confirm-action',
          'この問いを片付ける依頼は、もう送ってあります。「反映待ち」で確かめてください。',
        ),
        (
          withConfirmItem(before, ConfirmSeed.choosing, {
            'options': {
              'id': 'OPT-${'2' * 26}',
              'since': '2026-11-10',
              'list': [
                {'label': '400部'},
                {'label': '500部'},
              ],
            },
          }),
          'option-0-$choosing',
          'decision-submit',
          '「300部」は、いまの選択肢にありません。',
        ),
      ]) {
        await press(t, at(button));
        access.files = files;
        await press(t, at(submit));
        expect(_problem(t), problem);
        // 何も書いていなければ、コピーするものはない。
        expect(at('settle-copy'), findsNothing);
        await press(t, at('settle-close'));
        await settleRows(t);
        expect(access.requests, isEmpty, reason: problem);
        access.files = before;
        await c.reload();
        await settleRows(t);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('狭い画面でも、書く欄と「決まったことにする」に届く', (t) async {
      final (_, access) = await startConfirm(t, size: phone);
      await press(t, at('confirm-list-open'));
      await settleRows(t);
      await press(t, at('confirm-group-open'));
      await settleRows(t);
      await press(t, at('decided-$undecided'));
      await t.enterText(at('decided-text'), _said);
      await t.pumpAndSettle();
      await press(t, at('confirm-action'));
      await settleRows(t);
      expect(request(access), containsPair('decided', _said));
    });
  });
}
