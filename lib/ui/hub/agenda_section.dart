import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/people.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_detail_page.dart';

/// 項目に付ける「次に話すこと」の印（登録した人と、その人に会ったときに聞く・伝えること）。
/// 行の操作・表示と、人の画面の欄。相手は端末と人の画面にだけ示し、NOW.mdには載らない。
extension HubAgenda on HubViewState {
  /// 印を付けられる（または付いている）項目か。統合済みのプロジェクトと片付いた項目には出さない。
  bool agendaAvailable(NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.agenda && !merged && !item.resolved;

  /// 「…」の操作に並べる、次に話すことの操作。[prefix]はプロジェクト未定の項目の鍵の頭（`unassigned-`）。
  /// 依頼が反映待ちの間は出さない。登録した人がいなければ、付ける操作は出さない（外す操作は出す）。
  List<ItemAction> agendaMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
    String prefix = '',
  }) {
    if (!enabled || repo.agendaRequestIdFor(item.key) != null) return const [];
    final current = item.agendaPerson;
    return [
      if (repo.people.isNotEmpty)
        ItemAction(
          ItemOp.agenda,
          key: Key('${prefix}agenda-$tag'),
          run: () => agendaItem(scope, item),
          label: current == null ? '次に話すことにする' : '話す相手を変える',
        ),
      if (current != null)
        ItemAction(
          ItemOp.agendaDone,
          key: Key('${prefix}agenda-done-$tag'),
          run: () => agendaDone(scope, item),
          label: '話した（次に話すことから外す）',
        ),
    ];
  }

  /// 相手の表示名。登録から外された人はIDのまま示す。
  String agendaName(String personId) =>
      repo.people[personId]?.name ?? '登録を外した人（$personId）';

  /// 行の下に添える、次に話す相手（押すとその人の画面を開く）。依頼が反映待ちならそのことを示す。
  Widget agendaLine(NowItemRef item) {
    final tag = item.key.substring(0, 12), person = item.agendaPerson;
    if (repo.agendaRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('agenda-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('次に話すことを依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    if (person == null) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall;
    return InkWell(
      key: Key('agenda-label-$tag'),
      onTap: repo.people.containsKey(person)
          ? () => widget.onNavigate('person:$person')
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 14, color: style?.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text('次に話すこと: ${agendaName(person)}', style: style),
            ),
          ],
        ),
      ),
    );
  }

  /// 話す相手を選んで依頼する。今の相手は選べない（変えるときは別の人を選ぶ）。
  Future<void> agendaItem(String scope, NowItemRef item) async {
    final people = repo.orderedPeople;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        key: const Key('agenda-dialog'),
        titlePadding: closableTitlePadding,
        title: closableTitle(
          const Text('次に話す相手'),
          () => Navigator.of(dialog).pop(),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              '${clip(item.display, 80)}\n\n選んだ人の画面の先頭に「次に話すこと」としてまとまります。相手はNOW（別のAIへ渡す文脈）には載りません。',
              style: noteStyle(dialog),
            ),
          ),
          for (final p in people)
            SimpleDialogOption(
              key: Key('agenda-person-${p.id}'),
              onPressed: p.id == item.agendaPerson
                  ? null
                  : () => Navigator.pop(dialog, p.id),
              child: Text(
                p.id == item.agendaPerson ? '${p.name}（今の相手）' : p.name,
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await _sendAgenda(
      scope,
      item,
      chosen,
      saved:
          '${agendaName(chosen)}と次に話すことにする依頼を保存しました。Mac miniで処理されると人の画面に反映されます。',
    );
  }

  /// 話し終えた項目の印を外す。項目そのものは残る（片付いたなら、別に完了・解決にする）。
  Future<void> agendaDone(String scope, NowItemRef item) async {
    final person = item.agendaPerson;
    if (person == null) return;
    if (!await confirmAction(
          '次に話すことから外す',
          '${item.display}\n\n${agendaName(person)}と次に話すことから外すよう依頼します。項目は残ります。済んだ場合は、別に「${item.section == 'next' ? '完了にする' : '解決にする'}」も使えます。',
          '外す',
        ) ||
        !mounted) {
      return;
    }
    await _sendAgenda(
      scope,
      item,
      null,
      saved: '次に話すことから外す依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> _sendAgenda(
    String scope,
    NowItemRef item,
    String? person, {
    required String saved,
  }) async {
    try {
      final result = await c.requestItemAgenda(scope, item.key, person);
      if (mounted) {
        notice(
          context,
          result.saved ? saved : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 人の画面の「次に話すこと」の欄。本体のSUMMARY.mdにも同じ欄があるが、ここでは項目を開く・外す操作を添える。
  List<Widget> agendaSection(HubPerson person) {
    final items = repo.agendaFor(person.id);
    if (items.isEmpty) return const [];
    final busy = c.captureWarning != null || c.loading || c.saving;
    return [
      sectionTitle(
        context,
        '次に話すこと（${items.length}件）',
        key: const Key('person-agenda'),
        note: 'この人に会ったときに聞く・伝えることとして、項目に付けた印です。話し終えたら「話した」で外せます。',
      ),
      groupCard([
        for (final (:scope, :item) in items)
          ListTile(
            key: Key('person-agenda-${item.key.substring(0, 12)}'),
            title: Text(item.display),
            subtitle: Text(
              scope == unassignedScope
                  ? 'プロジェクト未定'
                  : repo.projects[scope]?.title ?? scope,
            ),
            onTap: () => openItemDetail(scope, item),
            trailing: TextButton(
              key: Key('person-agenda-done-${item.key.substring(0, 12)}'),
              onPressed:
                  busy ||
                      !repo.intakeFeatures.agenda ||
                      repo.agendaRequestIdFor(item.key) != null ||
                      repo.itemRequestIdFor(item.key) != null
                  ? null
                  : () => agendaDone(scope, item),
              child: Text(
                repo.agendaRequestIdFor(item.key) != null ? '反映待ち' : '話した',
              ),
            ),
          ),
      ]),
      const SizedBox(height: 16),
    ];
  }
}

/// 本体が作る人の一覧（SUMMARY.md）から「次に話すこと」の欄を除く。アプリでは操作付きの欄を別に出すため。
String withoutAgendaSection(String body) {
  final lines = body.split('\n'), out = <String>[];
  var skipping = false;
  for (final line in lines) {
    if (line.startsWith('## ')) {
      skipping = RegExp(r'^## 次に話すこと（\d+件）$').hasMatch(line);
    }
    if (!skipping) out.add(line);
  }
  return out.join('\n');
}
