import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../undo.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'next_pane.dart';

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
              '${clip(item.shown, 80)}\n\n選んだ人の画面の「次に話すこと」に並びます。相手の名前は、AIに渡す文章には載りません。',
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
    await _sendAgenda(
      scope,
      item,
      null,
      saved:
          '${agendaName(person)}と次に話すことから外しました。項目は残ります。Mac miniで処理されると反映されます。',
    );
  }

  /// 人の画面で「次に話すこと」を開いたときに添える、話し終えたときの操作。ほかの画面では、「ほか」から選ぶ。
  Widget? talkBox(String scope, NowItemRef item) {
    final person = item.agendaPerson;
    if (person == null ||
        widget.page != 'person:$person' ||
        !repo.intakeFeatures.agenda ||
        repo.agendaRequestIdFor(item.key) != null) {
      return null;
    }
    final look = HubLook.of(context);
    return HubNote(
      key: const Key('pane-agenda'),
      children: [
        PhraseText('${agendaName(person)}と、次に話すことです。', style: look.bodyStyle),
        PhraseText('話し終えたら、ここから外せます。項目は残ります。', style: look.noteStyle),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            key: const Key('pane-agenda-done'),
            onPressed: busy
                ? null
                : () => leaveNext(() => agendaDone(scope, item)),
            child: const Text('話した'),
          ),
        ),
      ],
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
      told.show((at) => requestNotice(at, c, result, saved));
    } catch (e) {
      tellFailure(e);
    }
  }
}
