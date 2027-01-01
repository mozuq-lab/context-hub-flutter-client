import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/main.dart' show loadSample;
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'confirm_vault.dart';
import 'fixtures.dart' show fixtureFiles;
import 'next_access.dart';
import 'next_vault.dart' show seedKey;
import 'policy_test.dart' show scopedFiles;
import 'review_test.dart' show reviewFiles;

/// Vaultを一時的に読めなかった後も、読めるようになれば、読み直しの操作をしなくても、そのまま送れること。

const _unreadable = 'Vaultを読めません。';

String _op() => const Uuid().v4();

Future<(HubController, SeedAccess)> _open(Map<String, String> files) async {
  final access = SeedAccess(files);
  await access.init();
  final c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(c.dispose);
  await c.useSample();
  return (c, access);
}

/// 書いたものを保存し、その直後の読み直しに失敗したところ。
Future<(HubController, SeedAccess)> _failed(
  Map<String, String> files, [
  Future<void> Function(HubController c)? before,
]) async {
  final (c, access) = await _open(files);
  await before?.call(c);
  access.broken = true;
  await c.reload();
  expect(c.error, _unreadable);
  return (c, access);
}

Future<CaptureResult> _memo(HubController c) =>
    c.save(CaptureDraft(operationId: _op(), text: '花屋の場所を調べる'));

NowItemRef _item(HubController c, ConfirmSeed seed) => c
    .repository!
    .projects[confirmProject]!
    .nowItems
    .firstWhere((i) => i.key == seedKey(confirmSeeds(), seed.index));

/// 送る操作。
final _sends = <String, Future<Object?> Function(HubController c)>{
  'メモ': _memo,
  'やること': (c) async {
    final sent = await c.requestActions(confirmProject, ['花を買う', '紙を選ぶ']);
    if (sent.error case final e?) throw e;
    return sent;
  },
  'メモの編集': (c) {
    final memo = c.repository!.recentMemos.firstWhere(
      (m) => !m.shown.pending && m.shown.origin == 'user-note',
    );
    return c.requestCorrection(
      _op(),
      memo.root.id,
      memo.shown.sourceId,
      '${memo.shown.body}（直した）',
    );
  },
  '受け取り待ちのメモの編集': (c) =>
      c.rewritePending(_op(), c.ownRequests.keys.first, '花屋の場所を調べた'),
  '依頼の取り消し': (c) => c.withdrawRequest(c.ownRequests.keys.first),
  '項目の印': (c) => c.requestItemWait(
    confirmProject,
    _item(c, ConfirmSeed.settled).key,
    who: '印刷所',
    since: hubToday(),
    seen: _item(c, ConfirmSeed.settled).waitMark,
  ),
  'プロジェクトの状態': (c) => c.requestProjectStatus(
    confirmProject,
    c.repository!.projects[confirmProject]!.definitionHash!,
    'paused',
  ),
  '新しいプロジェクト': (c) => c.requestProjectCreate(
    NewProjectRequest(
      operationId: _op(),
      projectId: newProjectId(),
      title: '台所の模様替え',
    ),
  ),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final MapEntry(key: name, value: send) in _sends.entries) {
    test('読めるようになれば、$nameを送れる', () async {
      final (c, access) = await _failed(confirmVault(), (c) async {
        if (const ['受け取り待ちのメモの編集', '依頼の取り消し'].contains(name)) await _memo(c);
      });
      // 読めないままなら、送らずに訳を伝える。
      final before = {...access.requests};
      await expectLater(
        send(c),
        throwsA(isA<StateError>().having((e) => e.message, '訳', _unreadable)),
      );
      expect(access.requests, before);
      access.broken = false;
      await send(c);
      expect(c.error, isNull);
      expect(access.requests, isNot(before));
    });
  }

  test('読めるようになれば、AIに渡す文章を作れる', () async {
    final (c, access) = await _failed(fixtureFiles());
    await expectLater(c.context('context-hub'), throwsStateError);
    access.broken = false;
    expect(await c.context('context-hub'), isNotEmpty);
  });

  test('読めるようになれば、候補に答えられる', () async {
    final (c, access) = await _open(reviewFiles());
    final item = c.review!.pending.firstWhere((i) => i.rejectable);
    Future<void> fail() async {
      access.broken = true;
      await c.reload();
      expect(c.error, _unreadable);
    }

    await fail();
    await expectLater(c.prepareReview(item.id), throwsStateError);
    access.broken = false;
    final ticket = await c.prepareReview(item.id);
    await fail();
    await expectLater(c.submitReview(ticket, 'reject'), throwsStateError);
    expect(access.requests, isEmpty);
    access.broken = false;
    expect((await c.submitReview(ticket, 'reject')).saved, isTrue);
    expect(access.requests, hasLength(1));
  });

  test('読めるようになれば、方針の候補にまとめて答えられる', () async {
    final (c, access) = await _failed(await loadSample());
    final items = [
      for (final i in c.review!.pendingRows)
        if (i.kind != 'project') i,
    ];
    expect(items, isNotEmpty);
    await expectLater(c.rejectReviewCandidates(items), throwsStateError);
    access.broken = false;
    expect((await c.rejectReviewCandidates(items)).saved, items.length);
  });

  test('読めるようになれば、いまの方針を「まだ有効」と送れる', () async {
    final (c, access) = await _failed(scopedFiles());
    final item = c.review!.history.firstWhere((i) => i.keepable);
    Future<CaptureResult> keep() => c.requestPolicyKeep(
      item.id,
      item.dependencies[item.targetPath] as String,
    );
    await expectLater(keep(), throwsStateError);
    access.broken = false;
    expect((await keep()).saved, isTrue);
  });

  test('自動の読み込みでも、読めるようになっていれば、読めない知らせを消す', () async {
    final (c, access) = await _failed(confirmVault());
    var told = 0;
    c.addListener(() => told++);
    // 読めないままなら、出している知らせを変えない（読み込み中の様子も見せない）。
    expect(await c.refreshQuietly(), isFalse);
    expect((c.error, told), (_unreadable, 0));
    access.broken = false;
    expect(await c.refreshQuietly(), isTrue);
    expect(c.error, isNull);
    expect(told, isPositive);
  });
}
