import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, text;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'proposal_requests_test.dart' show withIndex;
import 'unassigned_proposals_test.dart' show inboxFiles, leadOf, sample;
import 'widget_test.dart' show MemoryUIAccess;

/// 「確認」の「まとめて見るもの」の、1件ごとの中身と、答えられないときの動きを確かめる。
/// 答えを送った後の動きは`confirm_page_test.dart`、方針の候補は`policy_views_test.dart`が確かめる。
void main() {
  group('プロジェクト案', () {
    testWidgets('根拠のメモが多い案を先に並べ、一緒に決める案の名前を出す', (t) async {
      // 本体の一覧では、メモが1件の案が先に並んでいる。
      final files = withIndex(
            inboxFiles(),
            (items) => items.sort(
              (a, b) => (a['title'] == '家計の見直し' ? 0 : 1).compareTo(
                b['title'] == '家計の見直し' ? 0 : 1,
              ),
            ),
          ),
          c = await sample(t, MemoryUIAccess(), files),
          lead = leadOf(c.review!),
          members = c.review!.groupMembers(lead);
      expect(c.review!.pendingRows.first.title, '家計の見直し');
      expect(
        [
          for (final p in ConfirmGroups(
            c.repository!,
            now: DateTime.now(),
          ).proposals)
            p.title,
        ],
        [lead.title, '家計の見直し'],
      );
      await openPage(t, 'review');
      await tapShown(t, at('confirm-group-proposal'));
      await settleRows(t);
      final row = at('confirm-entry-${lead.id}');
      for (final member in members) {
        expect(
          find.descendant(of: row, matching: find.textContaining(member.title)),
          findsOneWidget,
        );
      }
    });

    testWidgets('名前の同じ案をまとめて答えた後も、「作らない」は選べる', (t) async {
      final access = MemoryUIAccess(),
          files = inboxFiles(),
          c = await sample(t, access, files),
          lead = leadOf(c.review!),
          other = c.review!.groupMembers(lead).last;
      // 名前の同じ案を外して、残りをまとめて「作らない」と答えた。
      final sent = await c.submitReview(
        await c.prepareReview(lead.id, exclude: {other.id}),
        'reject',
      );
      access.current = VaultSnapshot({
        ...files,
        'Input/${sent.requestId}.md': access.requests[sent.requestId]!,
      });
      await c.reload();
      await t.pumpAndSettle();
      expect(c.review!.approveBlocker(c.review!.byId(other.id)!), isNotNull);
      await openPage(t, 'review');
      await tapShown(t, at('confirm-group-proposal'));
      await settleRows(t);
      // プロジェクトにするのは、前の答えが反映されてから。
      expect(at('proposal-make-${other.id}'), findsNothing);
      expect(
        text(t, 'blocked-${other.id}'),
        '名前の同じ「${lead.title}」の答えが反映されるまで、プロジェクトにはできません。',
      );
      await tapShown(t, at('proposal-drop-${other.id}'));
      await settleRows(t);
      expect(access.writes, 2);
      final meta = parseMarkdown(access.requests.values.last).meta;
      expect(
        (meta['operation'], meta['candidate_id']),
        ('project-reject', other.id),
      );
    });

    testWidgets('読み直しを待つ間に案が増えたら、見せていない案まで一緒に決めず、見直してもらう', (t) async {
      final files = inboxFiles();
      String? late;
      // まだ1件少ない案しか届いていない一覧。
      final before = withIndex(files, (items) {
        final lead = items.singleWhere(
          (i) =>
              i['title'] ==
              leadOf(HubRepository(VaultSnapshot(files)).review).title,
        );
        late = (lead['duplicates'] as List).removeLast() as String;
        items.singleWhere((i) => i['id'] == late).remove('duplicateOf');
      });
      final access = SeedAccess(before),
          c = await sample(t, access, before),
          lead = leadOf(c.review!),
          drop = at('proposal-drop-${lead.id}');
      expect(
        c.review!.groupMembers(lead).map((m) => m.id),
        isNot(contains(late)),
      );
      await openPage(t, 'review');
      await tapShown(t, at('confirm-group-proposal'));
      await settleRows(t);
      // 読み直しの途中で答えを押す。
      access
        ..files = files
        ..delay = const Duration(milliseconds: 300);
      final reading = c.reload();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(drop);
      await passTime(t, const Duration(seconds: 3));
      await reading;
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), startsWith('見ている間に、候補か根拠のメモが変わりました。'));
      // 増えた案の名前を見せてからなら、一緒に決められる。
      expect(
        find.descendant(
          of: at('confirm-entry-${lead.id}'),
          matching: find.textContaining(c.review!.byId(late!)!.title),
        ),
        findsOneWidget,
      );
      await tapShown(t, drop);
      await settleRows(t);
      expect(jsonEncode(access.sent.single.meta), contains(late));
    });

    testWidgets('関係のないメモが届いた直後でも、1回目の答えを送る', (t) async {
      final access = MemoryUIAccess(),
          files = inboxFiles(),
          c = await sample(t, access, files),
          lead = leadOf(c.review!);
      await openPage(t, 'review');
      await tapShown(t, at('confirm-group-proposal'));
      await settleRows(t);
      const id = 'IN-01M7SP00000000000000004242';
      access.current = VaultSnapshot({
        ...files,
        '00_inbox/2026-11-01_$id.md':
            '---\nschema_version: 1\nid: $id\nkind: memo\norigin: user-note\noccurred_at: 2026-11-01T00:00:00.000Z\nreceived_at: 2026-11-01T00:00:00.000Z\n---\n関係のないメモ\n',
      });
      await tapShown(t, at('proposal-drop-${lead.id}'));
      await settleRows(t);
      expect(access.writes, 1);
      expect(
        parseMarkdown(access.requests.values.single).meta['candidate_id'],
        lead.id,
      );
    });

    testWidgets('見ている間に案の中身が変わったら、送らずに知らせる', (t) async {
      final access = MemoryUIAccess(),
          files = inboxFiles(),
          c = await sample(t, access, files),
          lead = leadOf(c.review!);
      await openPage(t, 'review');
      await tapShown(t, at('confirm-group-proposal'));
      await settleRows(t);
      // まとめた案の1件が、この端末で読めなくなった。
      access.current = VaultSnapshot(
        {...files}..remove(
          '90_system/project-confirmations/${c.review!.groupMembers(lead).first.id}.json',
        ),
      );
      await tapShown(t, at('proposal-drop-${lead.id}'));
      await settleRows(t);
      expect(access.writes, 0);
      expect(noticeText(t), contains('変わりました'));
    });
  });
}
