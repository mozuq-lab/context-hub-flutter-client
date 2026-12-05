import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/review_service.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'capture_test.dart' show TempAccess, location, op;

Map<String, dynamic> reviewFixture() =>
    jsonDecode(File('assets/review.json').readAsStringSync())
        as Map<String, dynamic>;
Map<String, String> reviewFiles() =>
    Map<String, String>.from(reviewFixture()['files'] as Map);
Map<String, String> nativeReviewFiles(Map<String, String> files) => {
  for (final entry in files.entries)
    if (!snapshotSkippedPaths.any(
      (path) => entry.key == path || entry.key.startsWith('$path/'),
    ))
      entry.key: entry.value,
};
ReviewRepository review(Map<String, String> files) {
  final s = VaultSnapshot(files);
  return ReviewRepository(s, HubRepository(s).records.values);
}

void main() {
  test('Node生成fixtureの4種類・履歴・古い根拠を同じ件数で読む', () {
    final r = review(reviewFiles()),
        expected = reviewFixture()['expected'] as Map;
    expect(r.pending.length, expected['pending']);
    expect(r.attention.length, expected['attention']);
    expect(r.history.length, expected['history']);
    expect(r.pending.map((i) => i.kind).toSet(), {
      'project',
      'knowledge',
      'decision',
      'preference',
    });
    expect(
      r.history.where((i) => i.status == 'approved').single.reflected,
      isTrue,
    );
  });
  test('端末の読取除外後も同期済みのプロジェクト案を確認待ちに残す', () {
    final r = review(nativeReviewFiles(reviewFiles()));
    final project = r.items.singleWhere((i) => i.kind == 'project');
    expect(project.status, 'pending');
    expect(project.actionable, isTrue);
    expect(r.pending.length, 4);
  });
  test('プロジェクトの確認情報が欠けている場合は操作を止める', () {
    final files = nativeReviewFiles(reviewFiles());
    final project = review(
      reviewFiles(),
    ).pending.singleWhere((i) => i.kind == 'project');
    files.remove('90_system/project-confirmations/${project.id}.json');
    expect(review(files).byId(project.id)!.status, 'unavailable');
  });
  test('依存欠損・変更・新しい訂正を操作可能とせず他の候補を残す', () {
    for (final mode in ['missing', 'changed', 'correction', 'decision']) {
      final files = reviewFiles(),
          before = review(files),
          item = before.pending.firstWhere((i) => i.kind == 'decision');
      if (mode == 'missing') files.remove(item.path);
      if (mode == 'changed') files[item.path] = '${files[item.path]}変更';
      if (mode == 'decision') {
        files['90_system/approvals/APR-${item.id.substring(4)}.json'] = '{}';
      }
      if (mode == 'correction') {
        const id = 'IN-00000000000000000000000001';
        files['00_inbox/2026-11-01_$id.md'] = encodePacket({
          'id': id,
          'corrects_input_id': item.inputIds.last,
        }, '新しい訂正');
      }
      final r = review(files);
      expect(r.byId(item.id)!.actionable, isFalse, reason: mode);
      expect(r.pending.any((i) => i.kind == 'preference'), isTrue);
    }
  });
  test('プロジェクトの定義が1件食い違っても、確認待ち全体を読めない扱いにしない', () {
    final files = reviewFiles(),
        before = review(files),
        p = before.projects.single,
        target = AdoptionTarget.project(p['id'] as String, p['hash'] as String);
    expect(before.warnings, isEmpty);
    expect(before.targetAvailable(target), isTrue);
    // 一覧を作った後に定義が変わった・定義がまだ届いていないプロジェクトは、「使う場所」から外すだけにする。
    for (final change in [
      () => files[p['path'] as String] = '${files[p['path']]}\n追記',
      () => files.remove(p['path']),
    ]) {
      change();
      final r = review(files);
      expect(r.projects, isEmpty);
      expect(r.warnings, [ReviewRepository.projectsStaleWarning]);
      expect(r.pending.length, before.pending.length);
      expect(r.targetAvailable(target), isFalse);
      expect(() => r.validateTarget(target), throwsFormatException);
      expect(r.targetAvailable(AdoptionTarget.global()), isTrue);
    }
    // 形式そのものが不正な一覧は、今までどおり全体を読めない扱いにする。
    final broken = reviewFiles(),
        root = jsonDecode(broken['90_system/review/index.json']!) as Map;
    broken['90_system/review/index.json'] = jsonEncode({
      ...root,
      'projects': [
        {...root['projects'][0] as Map, 'hash': 'x'},
      ],
    });
    expect(review(broken).pending, isEmpty);
    expect(review(broken).warnings.single, contains('読み取れません'));
  });
  test('pageのhash不一致や破損行を他の閲覧へ波及させない', () {
    final files = reviewFiles(),
        root = jsonDecode(files['90_system/review/index.json']!) as Map;
    final raw = jsonEncode({'schema_version': 1, 'items': root['items']});
    files['90_system/review/page-00000.json'] = raw;
    files['90_system/review/index.json'] = jsonEncode({
      ...root,
      'items': [],
      'pages': [
        {'path': '90_system/review/page-00000.json', 'hash': digest(raw)},
      ],
    });
    expect(review(files).pending.length, 4);
    files['90_system/review/page-00000.json'] = '$raw ';
    expect(review(files).pending, isEmpty);
    expect(review(files).warnings, isNotEmpty);
    expect(HubRepository(VaultSnapshot(files)).recent, isNotEmpty);
  });
  test('承認記録があっても反映先が未同期なら反映済みとしない', () {
    final files = reviewFiles(),
        r = review(files),
        approved = r.history.firstWhere((i) => i.status == 'approved');
    files.remove(approved.targetPath);
    expect(review(files).byId(approved.id)!.reflected, isFalse);
  });
  test('二重保存・応答消失・反対判断・別Vaultを先行journalで扱う', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final c = review(
          reviewFiles(),
        ).pending.firstWhere((i) => i.kind == 'knowledge'),
        s = ReviewService(access, location);
    access.loseResponse = true;
    final results = await Future.wait([
      s.submit(op, c, 'approve', target: AdoptionTarget.global()),
      s.submit(op, c, 'approve', target: AdoptionTarget.global()),
    ]);
    expect(results.every((r) => r.saved), isTrue);
    expect(access.writes, 1);
    final raw = (await access.readRequest(location, results.first.requestId))!,
        packet = parseMarkdown(raw);
    expect(packet.body, '');
    expect(packet.meta['operation'], 'knowledge-approve');
    expect(packet.meta['confirmed'], true);
    expect(await access.readState('$op.json'), isNot(contains(c.claim)));
    await expectLater(s.submit(op, c, 'reject'), throwsStateError);
    expect((await CaptureService(access, location).confirm(op)).saved, isTrue);
  });
  for (final kind in ['decision', 'project']) {
    for (final action in ['approve', 'reject']) {
      test('Dartの$kind/$actionを固定上流で受理して再同期する', () async {
        final access = TempAccess();
        await access.init();
        addTearDown(() => access.directory.delete(recursive: true));
        final c = review(
          reviewFiles(),
        ).pending.firstWhere((i) => i.kind == kind);
        final result = await ReviewService(
          access,
          location,
        ).submit(op, c, action, target: AdoptionTarget.global());
        final output = '${access.directory.path}/after.json';
        final node = await Process.run('node', [
          'scripts/check_review_protocol.mjs',
          access.request(location, result.requestId).path,
          'assets/review.json',
          output,
        ]);
        expect(node.exitCode, 0, reason: '${node.stdout}\n${node.stderr}');
        final files = Map<String, String>.from(
          jsonDecode(await File(output).readAsString()) as Map,
        );
        final repo = HubRepository(VaultSnapshot(nativeReviewFiles(files)));
        expect(repo.review.pending.length, 2);
        expect(
          repo.review.byId(c.id)!.status,
          action == 'approve' ? 'approved' : 'rejected',
        );
        expect(repo.review.byId(c.id)!.reflected, isTrue);
        expect(repo.intake.single.state, 'accepted');
        expect(
          repo.intake.single.detail,
          contains(action == 'approve' ? '承認済み' : '却下済み'),
        );
        if (kind == 'project' && action == 'approve') {
          final candidate = repo.review.byId(c.id)!;
          files.remove(
            '90_system/project-approvals/materialized/${candidate.decisionId}.json',
          );
          final incomplete = review(nativeReviewFiles(files)).byId(c.id)!;
          expect(incomplete.status, 'unavailable');
          expect(incomplete.reflected, isFalse);
        }
      });
    }
  }
  test('古くなった候補は採用できないが、却下は本体が受理する', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final c = review(
      reviewFiles(),
    ).attention.firstWhere((i) => i.status == 'stale');
    expect(c.actionable, isFalse);
    expect(c.rejectable, isTrue);
    final s = ReviewService(access, location);
    await expectLater(
      s.submit(op, c, 'approve', target: AdoptionTarget.global()),
      throwsFormatException,
    );
    final result = await s.submit(op, c, 'reject');
    final output = '${access.directory.path}/after.json';
    final node = await Process.run('node', [
      'scripts/check_review_protocol.mjs',
      access.request(location, result.requestId).path,
      'assets/review.json',
      output,
    ]);
    expect(node.exitCode, 0, reason: '${node.stdout}\n${node.stderr}');
    final repo = HubRepository(
      VaultSnapshot(
        nativeReviewFiles(
          Map<String, String>.from(
            jsonDecode(await File(output).readAsString()) as Map,
          ),
        ),
      ),
    );
    expect(repo.review.byId(c.id)!.status, 'rejected');
    expect(repo.review.attention.any((i) => i.id == c.id), isFalse);
    expect(repo.review.pending.length, 4);
    // 確認できない候補は、却下もできない。
    final unavailable = review(
      reviewFiles(),
    ).attention.firstWhere((i) => i.status == 'unavailable');
    expect(unavailable.rejectable, isFalse);
  });
}
