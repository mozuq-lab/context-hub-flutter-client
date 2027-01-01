import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'agenda_test.dart' show withPerson;
import 'contexts_test.dart' show withContexts, withVocabulary;
import 'fixtures.dart';
import 'item_options_test.dart' show twoOptions, withOptions;
import 'item_questions_test.dart' show askId, questionOf, withQuestion;
import 'item_references_test.dart' show withReferences;
import 'milestones_revisits_test.dart'
    show ms2, threeMilestones, withRevisit, withoutOperations;
import 'promises_delegations_test.dart' show withDelegation, withPromise;
import 'recurring_ask_preferences_test.dart' show withRepeat;
import 'someday_test.dart' show withSomeday;
import 'waiting_test.dart' show withWaiting;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// 項目の印の依頼の1種類。[call]は、まっさらなサンプルで受け付けられる依頼。
typedef MarkCase = ({
  String name,
  String operation,
  Map<String, String> Function() files,
  Future<CaptureResult> Function(HubController c, String key) call,
  String? unsupported,
  String requested,
  String waiting,
});

const stale = '現状が更新されています。表示を確認してから操作してください。';
const resolution = 'この項目を片付けた報告が反映されるまで待ってから依頼してください。';
const other = 'この項目への別の依頼が反映されるまで待ってから依頼してください。';
const scheduleRequested = 'この項目の日付は依頼済みです。「反映待ち」で確かめてください。';
const missingKey =
    '0000000000000000000000000000000000000000000000000000000000000000';

/// 本体が受け付ける依頼の種類ごとの、先に断る文言。
final markCases = <MarkCase>[
  (
    name: '期日',
    operation: 'item-schedule',
    files: fixtureFiles,
    call: (c, k) => c.requestItemSchedule(projectId, k, '2026-12-20', null),
    unsupported: null,
    requested: scheduleRequested,
    waiting: resolution,
  ),
  (
    name: '手間の目安',
    operation: 'item-effort',
    files: fixtureFiles,
    call: (c, k) => c.requestItemEffort(projectId, k, 'quick'),
    unsupported: 'Mac miniの本体が手間の目安に対応していません。本体を更新してください。',
    requested: 'この項目の手間の目安は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '手順',
    operation: 'item-steps',
    files: fixtureFiles,
    call: (c, k) => c.requestItemSteps(
      projectId,
      k,
      const ItemSteps(['目次を作る', '下書きする'], 0),
      seen: null,
    ),
    unsupported: 'Mac miniの本体が手順に対応していません。本体を更新してください。',
    requested: 'この項目の手順は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '先に済ませること',
    operation: 'item-blocks',
    files: fixtureFiles,
    call: (c, k) => c.requestItemBlocks(projectId, k, [
      (
        scope: projectId,
        key: c.repository!.projects[projectId]!.nowItems
            .firstWhere((i) => i.key != k)
            .key,
      ),
    ], seen: null),
    unsupported: 'Mac miniの本体が先に済ませることに対応していません。本体を更新してください。',
    requested: 'この項目の先に済ませることは依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '場所・道具の札',
    operation: 'item-contexts',
    files: fixtureFiles,
    call: (c, k) => c.requestItemContexts(projectId, k, ['自宅'], seen: const []),
    unsupported: 'Mac miniの本体が場所・道具の札に対応していません。本体を更新してください。',
    requested: 'この項目の札は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '資料',
    operation: 'item-references',
    files: fixtureFiles,
    call: (c, k) => c.requestItemReferences(projectId, k, [
      ItemReference.url('https://example.com/guide', title: '手引き'),
    ], seen: const []),
    unsupported: 'Mac miniの本体が次の一手に資料を添えることに対応していません。本体を更新してください。',
    requested: 'この項目の資料は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: 'いつかやる',
    operation: 'item-someday',
    files: fixtureFiles,
    call: (c, k) => c.requestItemSomeday(projectId, k, 'move'),
    unsupported: 'Mac miniの本体が「いつかやる」に対応していません。本体を更新してください。',
    requested: 'この項目の「いつかやる」は依頼済みです。「反映待ち」で確かめてください。',
    waiting: other,
  ),
  (
    name: '連絡待ち',
    operation: 'item-wait',
    files: fixtureFiles,
    call: (c, k) => c.requestItemWait(
      projectId,
      k,
      who: '山田さん',
      since: '2026-11-10',
      seen: null,
    ),
    unsupported: 'Mac miniの本体が返事待ちに対応していません。本体を更新してください。',
    requested: 'この項目の返事待ちは依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '次に話すこと',
    operation: 'item-agenda',
    files: () => withPerson(),
    call: (c, k) => c.requestItemAgenda(projectId, k, 'tanaka'),
    unsupported: 'Mac miniの本体が「次に話すこと」に対応していません。本体を更新してください。',
    requested: 'この項目の「次に話すこと」は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '取りかかり中',
    operation: 'item-progress',
    files: fixtureFiles,
    call: (c, k) => c.requestItemProgress(
      projectId,
      k,
      progress: (since: '2026-11-10', note: '下書きまで'),
      expected: null,
    ),
    unsupported: 'Mac miniの本体が取りかかり中に対応していません。本体を更新してください。',
    requested: 'この項目の取りかかり中は依頼済みです。「反映待ち」で確かめてください。',
    waiting: other,
  ),
  (
    name: '定例の回',
    operation: 'item-occurrence',
    files: () => withRepeat(fixtureFiles(), 0),
    call: (c, k) => c.requestItemOccurrence(
      projectId,
      k,
      'done',
      seenDue: c.repository!.projects[projectId]!.nowItems
          .where((i) => i.key == k)
          .firstOrNull
          ?.due,
    ),
    unsupported: 'Mac miniの本体が繰り返しの回の完了に対応していません。本体を更新してください。',
    requested: scheduleRequested,
    waiting: resolution,
  ),
  (
    name: '定例の「そのまま」',
    operation: 'item-round-keep',
    files: () => withRepeat(fixtureFiles(), 0),
    call: (c, k) => c.requestItemRoundKeep(projectId, k),
    unsupported: 'Mac miniの本体が繰り返しの「そのまま」に対応していません。本体を更新してください。',
    requested: 'この繰り返しの「そのまま」は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '節目への振り分け',
    operation: 'item-milestone',
    files: () => threeMilestones(),
    call: (c, k) => c.requestItemMilestone(projectId, k, ms2),
    unsupported: 'Mac miniの本体が節目に対応していません。本体を更新してください。',
    requested: 'この項目の節目は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: '頼まれたこと',
    operation: 'item-promise',
    files: () => withPerson(),
    call: (c, k) => c.requestItemPromise(
      projectId,
      k,
      since: '2026-11-10',
      person: 'tanaka',
      seen: null,
    ),
    unsupported: 'Mac miniの本体が「頼まれたこと」に対応していません。本体を更新してください。',
    requested: 'この項目の「頼まれたこと」は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: 'AIに任せる',
    operation: 'item-delegation',
    files: fixtureFiles,
    call: (c, k) => c.requestItemDelegation(
      projectId,
      k,
      since: '2026-11-10',
      to: 'Claude Code',
      note: 'READMEの手順を確かめる',
      seen: null,
    ),
    unsupported: 'Mac miniの本体が「AIに任せる」に対応していません。本体を更新してください。',
    requested: 'この項目の「AIに任せる」は依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
  (
    name: 'AIからの質問への答え',
    operation: 'item-answer',
    files: () => withQuestion(fixtureFiles(), 0),
    call: (c, k) =>
        c.requestItemAnswer(projectId, k, askId, '税込みで', seen: null),
    unsupported: 'Mac miniの本体がAIからの質問に対応していません。本体を更新してください。',
    requested: 'この質問への答えは依頼済みです。「反映待ち」で確かめてください。',
    waiting: resolution,
  ),
];

/// 見ていた内容が、読み直した内容と違うときに断る依頼。[files]は別の端末などで変わった後の記録で、
/// [call]は、それより前の内容を見て書いた依頼。
final changedCases =
    <
      ({
        String name,
        Map<String, String> Function() files,
        int item,
        Future<CaptureResult> Function(HubController c, String key) call,
        String message,
      })
    >[
      (
        name: '札',
        files: () => withContexts(fixtureFiles(), 0, ['電話']),
        item: 0,
        call: (c, k) =>
            c.requestItemContexts(projectId, k, ['自宅'], seen: const []),
        message: 'この項目の札は、別の端末などで変わっています。今の札を確かめてから、もう一度選んでください。',
      ),
      (
        name: '見る資料',
        files: () => withReferences(fixtureFiles(), 0, [
          {'kind': 'url', 'url': 'https://example.com/price'},
        ]),
        item: 0,
        call: (c, k) => c.requestItemReferences(projectId, k, [
          ItemReference.url('https://example.com/guide'),
        ], seen: const []),
        message: 'この項目に添えた資料は、別の端末などで変わっています。今の資料を確かめてから操作してください。',
      ),
      (
        name: '返事待ちの日',
        files: () => withWaiting(fixtureFiles(), 0, who: '山田さん'),
        item: 0,
        call: (c, k) => c.requestItemWait(
          projectId,
          k,
          who: '山田さん（営業）',
          since: '2026-10-10',
          seen: (since: '2026-10-10', who: '山田さん'),
        ),
        message: 'この項目の返事待ちは、別の端末などで変わっています。今の相手と頼んだ日を確かめてから操作してください。',
      ),
      (
        name: '頼まれた人',
        files: () => withPromise(withPerson(), 0),
        item: 0,
        call: (c, k) => c.requestItemPromise(
          projectId,
          k,
          since: '2026-11-12',
          who: '町内会',
          seen: null,
        ),
        message: 'この項目の「頼まれたこと」は、別の端末などで変わっています。今の頼んだ人と日を確かめてから操作してください。',
      ),
      (
        name: 'AIへの任せ方',
        files: () => withDelegation(fixtureFiles(), 0),
        item: 0,
        call: (c, k) => c.requestItemDelegation(
          projectId,
          k,
          since: '2026-11-10',
          to: 'Codex',
          note: null,
          seen: (since: '2026-11-10', to: 'Claude Code', note: null),
        ),
        message: 'この項目のAIへの任せ方は、別の端末などで変わっています。今の内容を確かめてから操作してください。',
      ),
      (
        name: '選択肢',
        files: () => withOptions(fixtureFiles(), 1),
        item: 1,
        call: (c, k) => c.requestItemOptions(
          projectId,
          k,
          [...twoOptions, const ItemOption('持ってきてもらう')],
          seen: const [ItemOption('直接渡す'), ItemOption('郵送する')],
        ),
        message: 'この項目の選択肢は、別の端末などで変わっています。今の選択肢を確かめてから操作してください。',
      ),
      (
        name: 'AIからの質問',
        files: () => withQuestion(
          fixtureFiles(),
          0,
          question: questionOf(state: 'answered', answer: '税込みで'),
        ),
        item: 0,
        call: (c, k) => c.requestItemAnswer(
          projectId,
          k,
          askId,
          '税抜きで、税額を別に書く',
          seen: null,
        ),
        message: 'この質問には、別の端末などで答えています。今の答えを確かめてから操作してください。',
      ),
      (
        name: 'また読む日',
        files: () => withRevisit(
          fixtureFiles(),
          n: 1,
          input: inputId,
          on: '2027-02-01',
          decidedAt: '2026-12-01T00:00:00.000Z',
        ),
        item: 0,
        call: (c, k) => c.requestRecordRevisit(
          inputId,
          on: '2027-03-01',
          note: null,
          seen: null,
        ),
        message: 'この記録の「また読む日」は、別の端末などで変わっています。今の日とひとことを確かめてから操作してください。',
      ),
      (
        name: '札の一覧',
        files: () => withVocabulary(fixtureFiles(), ['自宅', '電話']),
        item: 0,
        call: (c, k) =>
            c.requestContextVocabulary(['自宅', '職場'], seen: const ['自宅']),
        message: '札の一覧は、別の端末などで変わっています。今の一覧を確かめてから操作してください。',
      ),
    ];

/// サンプルを読み込んだ操作の窓口。
Future<(HubController, MemoryUIAccess)> open(Map<String, String> files) async {
  final access = MemoryUIAccess()..current = fixture(files);
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await c.useSample();
  return (c, access);
}

/// 保存した依頼をVaultに置いて読み直す（同期してMac miniが受け付ける前の状態）。
Future<void> synced(
  HubController c,
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  access.current = fixture({
    ...files,
    for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
  });
  await c.reload();
}

/// 依頼が[message]で断られ、何も保存しないこと。
Future<void> refused(
  Future<CaptureResult> Function() call,
  MemoryUIAccess access,
  String message,
) async {
  final before = access.requests.length;
  await expectLater(
    call(),
    throwsA(isA<StateError>().having((e) => e.message, 'message', message)),
  );
  expect(access.requests.length, before);
}

void main() {
  for (final m in markCases) {
    group(m.name, () {
      test('対応していない本体には送らない', () async {
        if (m.unsupported == null) return;
        final (c, access) = await open(
          withoutOperations(m.files(), [m.operation]),
        );
        final key = c.repository!.projects[projectId]!.nowItems.first.key;
        await refused(() => m.call(c, key), access, m.unsupported!);
      });

      test('見つからない項目には送らない', () async {
        final (c, access) = await open(m.files());
        await refused(() => m.call(c, missingKey), access, stale);
      });

      test('同じ項目に依頼済みなら、重ねて送らない', () async {
        final files = m.files();
        final (c, access) = await open(files);
        final key = c.repository!.projects[projectId]!.nowItems.first.key;
        expect((await m.call(c, key)).saved, isTrue);
        expect(access.requests.length, 1);
        await synced(c, access, files);
        await refused(() => m.call(c, key), access, m.requested);
      });

      test('片付けた報告の反映を待つ', () async {
        final files = m.files();
        final (c, access) = await open(files);
        final key = c.repository!.projects[projectId]!.nowItems.first.key;
        expect(
          (await c.requestItemResolution(projectId, key, 'resolve')).saved,
          isTrue,
        );
        await synced(c, access, files);
        await refused(() => m.call(c, key), access, m.waiting);
      });
    });
  }

  for (final m in changedCases) {
    test('${m.name}は、見ていた内容と違えば送らない', () async {
      final (c, access) = await open(m.files());
      final key = c.repository!.projects[projectId]!.nowItems[m.item].key;
      await refused(() => m.call(c, key), access, m.message);
    });
  }

  // 確かめる順: 今の状態で付けられない理由（変わるまで待っても付けられない）を、依頼済み・反映待ちより先に示す。
  test('「いつかやる」になった項目への連絡待ちは、依頼済みより先に「いつかやる」だと断る', () async {
    final files = fixtureFiles();
    final (c, access) = await open(files);
    final key = c.repository!.projects[projectId]!.nowItems.first.key;
    expect((await markCases[7].call(c, key)).saved, isTrue);
    await synced(c, access, withSomeday(files, 0));
    await refused(
      () => markCases[7].call(c, key),
      access,
      '「いつかやる」の項目には返事待ちの印を付けられません。先に元の欄へ戻してください。',
    );
  });

  test('連絡待ちになった項目を取りかかり中にする依頼は、依頼済み・反映待ちより先に連絡待ちだと断る', () async {
    final files = fixtureFiles();
    final (c, access) = await open(files);
    final key = c.repository!.projects[projectId]!.nowItems.first.key;
    expect((await markCases[9].call(c, key)).saved, isTrue);
    await synced(c, access, withWaiting(files, 0));
    const waiting = '返事待ちの項目は取りかかり中にできません。返事が来たら返事待ちを外してください。';
    await refused(() => markCases[9].call(c, key), access, waiting);
    // 完了の報告の反映待ちがあっても、連絡待ちだと示す。
    final (d, second) = await open(withWaiting(files, 0));
    expect(
      (await d.requestItemResolution(projectId, key, 'resolve')).saved,
      isTrue,
    );
    await synced(d, second, withWaiting(files, 0));
    await refused(() => markCases[9].call(d, key), second, waiting);
  });
}
