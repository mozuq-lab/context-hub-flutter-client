import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';

import 'fixtures.dart';
import 'next_access.dart' show SeedAccess;
import 'next_vault.dart';
import 'people_test.dart' show personFiles;

const _core = 'vendor/context-hub/packages/core/src';

/// 本体が依頼を断る理由（`intake/refusals.ts`の`intakeReasonSchema`）を、記号と細かい理由の組で全部読む。
List<Map<String, String>> _coreReasons() {
  final causes = <String, List<String>>{};
  List<String> words(String list) => [
    for (final m in RegExp("'([a-z-]+)'").allMatches(list)) m[1]!,
  ];
  for (final file in Directory(_core).listSync(recursive: true)) {
    if (file is! File || !file.path.endsWith('.ts')) continue;
    for (final m in RegExp(
      r'export const (\w+RefusalCauses)\s*=\s*\[([^\]]*)\]',
    ).allMatches(file.readAsStringSync())) {
      causes[m[1]!] = words(m[2]!);
    }
  }
  final source = File('$_core/intake/refusals.ts').readAsStringSync(),
      from = source.indexOf("discriminatedUnion('code',["),
      schema = source.substring(from, source.indexOf('\n]);', from));
  final reasons = <Map<String, String>>[];
  for (final line in schema.split('\n')) {
    final code = RegExp(
      r"code:z\.(?:literal\('([a-z-]+)'\)|enum\(\[([^\]]*)\]\))",
    ).firstMatch(line);
    if (code == null) continue;
    final detail = RegExp(r'(cause|state):z\.enum\((?:\[([^\]]*)\]|(\w+))\)')
        .firstMatch(line);
    for (final name in code[1] != null ? [code[1]!] : words(code[2]!)) {
      if (detail == null) {
        reasons.add({'code': name});
        continue;
      }
      final list = detail[2] != null ? words(detail[2]!) : causes[detail[3]];
      expect(list, isNotEmpty, reason: '$nameの細かい理由の一覧が見つからない');
      for (final value in list!) {
        reasons.add({'code': name, detail[1]!: value});
      }
    }
  }
  return reasons;
}

/// [reasons]の理由で断られた依頼が並ぶVaultを開き、画面に出す文を順に返す。
List<String> _details(
  List<Map<String, Object?>> reasons, {
  String scope = 'context-hub',
  String code = 'x',
  String status = 'error',
}) {
  final files = {...fixtureFiles(), ...personFiles()},
      ids = [
        for (final (i, _) in reasons.indexed)
          'REQ-${i.toRadixString(16).padLeft(32, '0')}',
      ];
  for (final (i, reason) in reasons.indexed) {
    final path = 'Input/${ids[i]}.md',
        raw = encodePacket({
          'schema_version': 1,
          'request_id': ids[i],
          'source': 'context-hub-client/x',
          'occurred_at': '2026-10-03T10:00:00Z',
          'operation': 'item-resolution',
          'project_id': scope,
          'item_key': 'a' * 64,
          'action': 'resolve',
          'confirmed': true,
        }, '');
    files[path] = raw;
    files['90_system/intake-errors/${digest(path)}.json'] = jsonEncode({
      'schema_version': 1,
      'path': path,
      'file_hash': digest(raw),
      'status': status,
      'code': code,
      'updated_at': '2026-10-03T10:00:00Z',
      if (reason.isNotEmpty) 'reason': reason,
    });
  }
  final repo = HubRepository(fixture(files));
  return [
    for (final id in ids) repo.intake.firstWhere((i) => i.id == id).detail,
  ];
}

void main() {
  final unfinished = _details([{}]).single,
      refused = _details([
        {'code': 'something-new'},
      ]).single;

  /// [reasons]のどれにも、前の呼び名も記号も使わない文があり、細かい理由が違えば文も違うことを確かめる。
  void expectSaid(List<Map<String, String>> reasons) {
    final details = _details(reasons), said = <String, String>{};
    for (final (i, reason) in reasons.indexed) {
      final text = details[i], name = reason.values.join(' / ');
      expect(text, isNot(anyOf(unfinished, refused)), reason: '$nameの文がない');
      expect(text, endsWith('。'), reason: '$name: $text');
      for (final word in const [
        '再読込',
        '未解決',
        '連絡待ち',
        '定例',
        '停滞',
        '確定',
        '整理',
        '取り下げ',
        '生成版',
        '作業要約',
        '訂正',
        '行動',
        '本人',
        '競合',
        'NOW',
        'HOME',
        'Vault',
        'ID',
        '`',
        'null',
      ]) {
        expect(text, isNot(contains(word)), reason: name);
      }
      // 細かい理由が違えば、文も違う（まとめた文に落ちていない）。案の中身が変わったときの2つの記号だけは、同じことを言う。
      final key = '${reason['code']}: $text';
      if (name != 'proposal-refused / changed') {
        expect(said[key], isNull, reason: '$nameが${said[key]}と同じ文: $text');
      }
      said[key] = name;
    }
  }

  test('本体が断る理由のどれにも、前の呼び名も記号も使わない文がある', () {
    final reasons = _coreReasons();
    // 読み取り方が変わって、数件しか確かめない、ということにならないように。
    expect(reasons.length, greaterThan(100));
    expectSaid(reasons);
  });

  test('固定した本体より後に増えた理由にも、同じように文がある', () {
    expectSaid([
      for (final (code, causes) in const [
        (
          'research-refused',
          ['disabled', 'project-missing', 'missing', 'started'],
        ),
        (
          'organize-skip-refused',
          ['missing', 'action', 'superseded', 'organized'],
        ),
        ('options-refused', ['not-resolve', 'decided-target']),
        (
          'candidate-decline-refused',
          [
            'missing',
            'closed',
            'not-candidate',
            'in-use',
            'not-declined',
            'event-conflict',
          ],
        ),
        (
          'answer-undo-refused',
          [
            'missing',
            'adopted',
            'stale',
            'changed',
            'closed',
            'unreadable',
            'event-conflict',
          ],
        ),
        (
          'knowledge-refused',
          ['decided', 'stale', 'changed', 'target-changed', 'scope-mismatch'],
        ),
      ])
        for (final cause in causes) {'code': code, 'cause': cause},
    ]);
  });

  test('新しい本体が細かい理由を増やしたときは、当てはまらない文ではなく、本体が書いた文をそのまま出す', () {
    const said = '本体が書いた、新しい理由の文です。';
    expect(
      _details([
        for (final code in [
          'research-refused',
          'organize-skip-refused',
          'options-refused',
          'question-refused',
          'candidate-decline-refused',
          'answer-undo-refused',
          'knowledge-refused',
        ])
          {'code': code, 'cause': 'brand-new'},
      ], code: said),
      everyElement(said),
    );
  });

  test('新しい本体が細かい理由を増やしたときは、当てはまらない文ではなく、本体が書いた文をそのまま出す', () {
    const said = '本体が書いた、新しい理由の文です。';
    expect(
      _details([
        for (final code in [
          'candidate-decline-refused',
          'answer-undo-refused',
          'options-refused',
          'question-refused',
        ])
          {'code': code, 'cause': 'brand-new'},
      ], code: said),
      everyElement(said),
    );
  });

  test('プロジェクトと人は、IDではなく名前で示す。この端末に届いていなければIDで示す', () {
    final [overlap, merged, unseen, person, stranger] = _details([
      {'code': 'project-overlap', 'project_id': 'context-hub'},
      {'code': 'project-merged', 'project_id': 'context-hub'},
      {'code': 'project-merged', 'project_id': 'garden'},
      {'code': 'person-overlap', 'person_id': 'tanaka'},
      {'code': 'person-overlap', 'person_id': 'suzuki'},
    ]);
    expect(overlap, contains('プロジェクト「AI Context Hub」と重なる'));
    expect(merged, contains('「AI Context Hub」に統合してある'));
    expect(unseen, contains('「garden」に統合してある'));
    expect(person, contains('登録してある人「田中さん」と重なる'));
    expect(stranger, contains('登録してある人「suzuki」と重なる'));
  });

  test('片付けた・外した項目は、置き場ごとに、元に戻せるところを案内する', () {
    final reasons = [
      {'code': 'item-closed', 'state': 'resolved'},
      {'code': 'item-closed', 'state': 'excluded'},
    ];
    final [done, dropped] = _details(reasons);
    expect(done, contains('プロジェクトの画面の「片付けたこと」から元に戻し'));
    expect(dropped, contains('プロジェクトの画面の「外したこと」から元に戻し'));
    for (final text in _details(reasons, scope: unassignedScope)) {
      expect(text, contains('「次の一手」のいちばん下の「プロジェクト未定の、片付けた行」'));
    }
  });

  test('行を移す依頼が断られたときは、移す先ではなく、元の行のあったところを案内する', () async {
    const seeds = [
      Seed('棚を直す', project: unassignedScope),
      Seed('案内の文を直す', project: 'garden', day: 2),
    ];
    final access = SeedAccess(
          nextVault(
            seeds,
            projects: {
              'garden': (title: '庭の手入れ', moved: '2026-11-20T09:00:00+09:00'),
            },
          ),
        ),
        c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(c.dispose);
    await c.useSample();
    for (final (i, from, to, where) in [
      (0, unassignedScope, 'context-hub', '「次の一手」のいちばん下の「プロジェクト未定の、片付けた行」'),
      (1, 'garden', unassignedScope, 'プロジェクトの画面の「片付けたこと」'),
    ]) {
      final saved = await c.requestMoveAction(from, seedKey(seeds, i), to);
      access.refuse(saved.requestId);
      access.files = {
        for (final MapEntry(:key, :value) in access.files.entries)
          key: value.replaceAll(
            '"code":"item-missing"',
            '"code":"item-closed","state":"resolved"',
          ),
      };
      await c.reload();
      final item = c.repository!.intake.firstWhere(
        (s) => s.id == saved.requestId,
      );
      expect(item.state, 'rejected');
      expect(item.detail, contains(where), reason: from);
    }
  });

  test('知らない理由では本体の文を、途中で止まった依頼ではもう一度試すことを、読めない依頼では送り直すことを示す', () {
    const known = '新しい本体が書いた、断った理由の文です。';
    expect(
      _details([
        {'code': 'something-new'},
      ], code: known).single,
      known,
    );
    // 記号だけの文と、Mac miniで確かめる人に向けた文は、そのまま出さない。
    expect(unfinished, contains('最後まで処理できませんでした'));
    expect(
      _details([{}], code: '受付操作が未完了です。`ctx doctor`で確認してください。').single,
      unfinished,
    );
    expect(refused, 'Mac miniが、この依頼を受け付けませんでした。');
    // 形を読めなかった依頼は、Mac miniが何度試しても変わらない。
    expect(
      _details([{}], code: '受付形式・容量・UTF-8・パスを確認してください').single,
      allOf(contains('読めませんでした'), contains('もう一度操作してください')),
    );
    // 同じIDの依頼が別の内容で届いたときは、断られたのではなく、ぶつかったと示す。
    expect(_details([{}], status: 'conflict').single, '同じ依頼が、別の内容で先に届いていました。');
  });

  test('理由に添えた日付や上限は、読める値のときだけ文に入れる', () {
    final [changed, unknown, large, size, before] = _details([
      {'code': 'occurrence-changed', 'due': '2026-12-04'},
      {'code': 'occurrence-changed', 'due': null},
      {
        'code': 'attachment-refused',
        'cause': 'too-large',
        'max_bytes': 20 * 1024 * 1024,
      },
      {'code': 'attachment-refused', 'cause': 'too-large', 'max_bytes': 'x'},
      {'code': 'happened-on-invalid', 'cause': 'too-old', 'max_days': 60},
    ]);
    expect(changed, contains('今の期日は 2026-12-04 です'));
    expect(unknown, isNot(contains('今の期日')));
    expect(large, contains('（上限20MB）'));
    expect(size, startsWith('ファイルが大きすぎます。'));
    expect(before, contains('60日より前'));
  });
}
