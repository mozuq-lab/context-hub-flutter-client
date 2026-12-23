import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/people.dart';
import '../../core/repository.dart';
import '../dialogs/promise_delegation_dialogs.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_detail_page.dart';

/// 「AIに任せる」の最後に動いた日（任せた日と、作業したAIが作業要約で名指しした日の新しいほう）。本体のdelegationMovedと同じ。
String delegationMoved(NowItemRef item) {
  final since = item.delegationSince!, worked = item.worked?.on;
  return worked != null && worked.compareTo(since) > 0 ? worked : since;
}

/// 項目に付ける「頼まれたこと」（人から頼まれて自分が返すもの）と「AIに任せる」（AIエージェントに頼める作業）の印。
/// 行の操作・表示、ホームの欄、人の画面の欄。相手とひとことは端末と人の画面にだけ示し、NOW.mdには載らない。
extension HubPromiseDelegation on HubViewState {
  /// 頼まれたことの印を付けられる（または付いている）項目か。統合済みのプロジェクト・片付いた項目・「いつかやる」の項目には出さない。
  bool promiseAvailable(NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.promise &&
      !merged &&
      !item.resolved &&
      !item.someday;

  /// AIに任せるの印を付けられる（または付いている）項目か。
  bool delegationAvailable(NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.delegation &&
      !merged &&
      !item.resolved &&
      !item.someday;

  /// 動きのない「AIに任せた」とみなす日数（本体の`item_delegations.stale_days`）。
  int get delegationStaleDays =>
      repo.intakeFeatures.delegationLimits?.staleDays ??
      delegationStaleDaysDefault;

  /// 期日のない頼まれたことを示す日数（本体の`item_promises.undated_days`）。
  int get promiseUndatedDays =>
      repo.intakeFeatures.promiseLimits?.undatedDays ??
      promiseUndatedDaysDefault;

  /// 頼んだ相手の表示名。登録した人は名前、登録から外された人はIDのまま、登録していない相手は書いた名前。
  String promiseFrom(NowItemRef item) => switch (item.promisePerson) {
    final id? => repo.people[id]?.name ?? '登録を外した人（$id）',
    null => item.promiseWho ?? '',
  };

  /// 頼まれたことの行の詳細（相手・頼まれた日と日数・期日切れ・期日なし）。
  String promiseDetail(NowItemRef item, String today) {
    final days = waitingDays(item.promiseSince!, today),
        overdue = item.due != null && item.due!.compareTo(today) < 0;
    return [
      '頼まれたこと: ${promiseFrom(item)}',
      '${item.promiseSince}から$days日',
      if (overdue) '期日切れ（${item.due}）',
      if (item.due == null && days >= promiseUndatedDays) '期日なし',
    ].join('・');
  }

  /// AIに任せた行の詳細（相手・任せた日・最後に動いた日・動きのない日数・ひとこと）。
  String delegationDetail(NowItemRef item, String today) {
    final moved = delegationMoved(item), quiet = waitingDays(moved, today);
    return [
      'AIに任せた ${item.delegationSince}から',
      if (item.delegationTo case final to?) '相手 $to',
      if (moved != item.delegationSince) '最後に動いた日 $moved',
      if (quiet >= delegationStaleDays) '$quiet日動きなし',
      if (item.delegationNote case final note?) 'ひとこと: $note',
    ].join('・');
  }

  /// 「…」の操作に並べる、頼まれたことの操作。依頼が反映待ちの間は出さない。
  List<ItemAction> promiseMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
    String prefix = '',
  }) {
    if (!enabled || repo.promiseRequestIdFor(item.key) != null) {
      return const [];
    }
    return [
      ItemAction(
          ItemOp.promise,
        key: Key('${prefix}promise-$tag'),
        run: () => promiseItem(scope, item),
        label: item.promised ? '頼まれたことを変える' : '頼まれたことにする',
      ),
      if (item.promised)
        ItemAction(
          ItemOp.promiseClear,
          key: Key('${prefix}promise-clear-$tag'),
          run: () => promiseClear(scope, item),
          label: '頼まれたことから外す（断った・渡した）',
        ),
    ];
  }

  /// 「…」の操作に並べる、AIに任せるの操作。依頼が反映待ちの間は出さない。
  List<ItemAction> delegationMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
    String prefix = '',
  }) {
    if (!enabled || repo.delegationRequestIdFor(item.key) != null) {
      return const [];
    }
    return [
      ItemAction(
          ItemOp.delegate,
        key: Key('${prefix}delegate-$tag'),
        run: () => delegateItem(scope, item),
        label: item.delegated ? 'AIへの任せ方を変える' : 'AIに任せる',
      ),
      if (item.delegated)
        ItemAction(
          ItemOp.delegateClear,
          key: Key('${prefix}delegate-clear-$tag'),
          run: () => delegateClear(scope, item),
          label: 'AIに任せるのをやめる（自分でやる）',
        ),
    ];
  }

  /// 行の下に添える、頼まれたことの相手と日数（NOWの本文には頼まれた日だけを書くため、ここで示す）。
  /// 登録した人が相手なら、押すとその人の画面を開く。依頼が反映待ちならそのことを示す。
  Widget promiseLine(NowItemRef item) {
    final tag = item.key.substring(0, 12);
    if (repo.promiseRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('promise-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('頼まれたことを依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    if (!item.promised) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall,
        person = item.promisePerson;
    return InkWell(
      key: Key('promise-label-$tag'),
      onTap: person != null && repo.people.containsKey(person)
          ? () => widget.onNavigate('person:$person')
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.assignment_return_outlined, size: 14, color: style?.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(promiseDetail(item, hubToday()), style: style),
            ),
          ],
        ),
      ),
    );
  }

  /// 行の下に添える、AIに任せた相手・最後に動いた日・ひとこと。依頼が反映待ちならそのことを示す。
  Widget delegationLine(NowItemRef item) {
    final tag = item.key.substring(0, 12);
    if (repo.delegationRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('delegation-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('AIに任せるを依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    if (!item.delegated) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall,
        today = hubToday(),
        stale =
            waitingDays(delegationMoved(item), today) >= delegationStaleDays;
    return Padding(
      key: Key('delegation-label-$tag'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.smart_toy_outlined, size: 14, color: style?.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              delegationDetail(item, today),
              style: style?.copyWith(
                color: stale ? Theme.of(context).colorScheme.error : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 頼んだ相手と頼まれた日を選んで依頼する。
  Future<void> promiseItem(String scope, NowItemRef item) async {
    final value = await showDialog<({String since, String? person, String? who})>(
      context: context,
      builder: (_) => PromiseDialog(
        item: item,
        people: repo.orderedPeople,
        whoMaxChars: repo.intakeFeatures.promiseLimits?.whoMaxChars ?? 40,
      ),
    );
    if (value == null || !mounted) return;
    await _sendPromise(
      scope,
      item,
      value,
      saved:
          '頼まれたことの依頼を保存しました。Mac miniで処理されると「頼まれたこと」${value.person == null ? '' : 'と人の画面'}に反映されます。',
    );
  }

  /// 頼まれたことの印を外す（断った・ほかの人に渡したとき）。返したときは完了にする。
  Future<void> promiseClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          '頼まれたことから外す',
          '${item.display}\n\n「頼まれたこと」の印を外すよう依頼します。項目は残ります。返した場合は、外さずに「${item.section == 'next' ? '完了にする' : '解決にする'}」を使うと、人の画面に「返したこと」として残ります。',
          '外す',
        ) ||
        !mounted) {
      return;
    }
    await _sendPromise(
      scope,
      item,
      null,
      saved: '頼まれたことから外す依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> _sendPromise(
    String scope,
    NowItemRef item,
    ({String since, String? person, String? who})? value, {
    required String saved,
  }) async {
    try {
      final result = await c.requestItemPromise(
        scope,
        item.key,
        since: value?.since,
        person: value?.person,
        who: value?.who,
      );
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

  /// 相手のAI・ひとこと・任せた日を入力して依頼する。ひとことは保存の前に秘密情報らしい文字列を確かめる。
  Future<void> delegateItem(String scope, NowItemRef item) async {
    final limits = repo.intakeFeatures.delegationLimits;
    final value = await showDialog<({String since, String? to, String? note})>(
      context: context,
      builder: (_) => DelegationDialog(
        item: item,
        toMaxChars: limits?.toMaxChars ?? delegationToChars,
        noteMaxChars: limits?.noteMaxChars ?? delegationNoteChars,
      ),
    );
    if (value == null || !mounted) return;
    var note = value.note;
    if (note != null) {
      note = await checkSecretsBeforeSave(
        context,
        note,
        secrets: repo.secretPolicy,
      );
      if (note == null || !mounted) return;
      final max = limits?.noteMaxChars ?? delegationNoteChars;
      if (!validDelegationText(note, max)) {
        notice(context, '伏せ字にすると$max文字を超えます。ひとことを短くしてください。');
        return;
      }
    }
    await _sendDelegation(
      scope,
      item,
      (since: value.since, to: value.to, note: note),
      saved: 'AIに任せる依頼を保存しました。Mac miniで処理されると「AIに任せた」にまとまり、AIエージェントが読めるようになります。',
    );
  }

  /// AIに任せるのをやめる（自分でやる）。項目はふつうの次の一手に戻る。
  Future<void> delegateClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          'AIに任せるのをやめる',
          '${item.display}\n\n「AIに任せる」の印を外し、ふつうの${item.section == 'next' ? '次の一手' : '未解決'}に戻すよう依頼します。済んだ場合は、外さずに「${item.section == 'next' ? '完了にする' : '解決にする'}」を使ってください。',
          '印を外す',
        ) ||
        !mounted) {
      return;
    }
    await _sendDelegation(
      scope,
      item,
      null,
      saved: 'AIに任せるのをやめる依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> _sendDelegation(
    String scope,
    NowItemRef item,
    ({String since, String? to, String? note})? value, {
    required String saved,
  }) async {
    try {
      final result = await c.requestItemDelegation(
        scope,
        item.key,
        since: value?.since,
        to: value?.to,
        note: value?.note,
      );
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

  /// 置き場の名前（プロジェクト未定を含む）。
  String _placeOf(String scope) => scope == unassignedScope
      ? 'プロジェクト未定'
      : repo.projects[scope]?.title ?? scope;

  /// 頼まれたことを、本体のHOMEと同じ順（期日切れ→期日の近い順→期日のないものは頼まれた日の古い順）に並べる。
  List<({String scope, NowItemRef item})> sortedPromised(
    List<({String scope, NowItemRef item})> rows,
    String today,
  ) {
    bool overdue(NowItemRef i) => i.due != null && i.due!.compareTo(today) < 0;
    return [...rows]..sort((a, b) {
      final o = (overdue(b.item) ? 1 : 0) - (overdue(a.item) ? 1 : 0);
      if (o != 0) return o;
      final d = (a.item.due ?? '9999').compareTo(b.item.due ?? '9999');
      if (d != 0) return d;
      final s = a.item.promiseSince!.compareTo(b.item.promiseSince!);
      return s != 0 ? s : a.scope.compareTo(b.scope);
    });
  }

  /// ホームに出す欄の行（押すと項目の詳細を開く）。
  Widget _homeRow(String prefix, String scope, NowItemRef item, String sub) =>
      ListTile(
        key: Key('$prefix-${item.key.substring(0, 12)}'),
        dense: true,
        title: Text(item.display, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${_placeOf(scope)}・$sub',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right, size: 20),
        onTap: () => openItemDetail(scope, item),
      );

  /// ホームの「頼まれたこと」（人から頼まれて自分が返すもの。期日を過ぎたものを先頭に）。
  List<Widget> promisedHome() {
    if (!repo.intakeFeatures.promise) return const [];
    final today = hubToday(),
        rows = sortedPromised(repo.promisedItems(), today);
    if (rows.isEmpty) return const [];
    final overdue = rows
        .where((r) => r.item.due != null && r.item.due!.compareTo(today) < 0)
        .length;
    return [
      sectionHeading(
        '頼まれたこと（${rows.length}件）',
        key: const Key('home-promised'),
        note:
            '人から頼まれて、自分が返すものです${overdue > 0 ? '。期日を過ぎたもの$overdue件を先頭に並べています' : ''}。返したら完了にしてください。返すと言った日は「期日を付ける」で付けます。',
      ),
      groupCard([
        for (final r in rows.take(HubViewState.homeUnassigned))
          _homeRow('home-promised', r.scope, r.item, promiseDetail(r.item, today)),
      ]),
      if (rows.length > HubViewState.homeUnassigned)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'ほかに${rows.length - HubViewState.homeUnassigned}件あります（「次の一手」の「頼まれたこと」にすべて並びます）。',
            style: noteStyle(context),
          ),
        ),
      const SizedBox(height: 12),
    ];
  }

  /// ホームの「AIに任せた」（任せた日の古い順）。動きのないものは日数を添える。
  List<Widget> delegatedHome() {
    if (!repo.intakeFeatures.delegation) return const [];
    final today = hubToday(),
        rows = [...repo.delegatedItems]
          ..sort(
            (a, b) =>
                a.item.delegationSince!.compareTo(b.item.delegationSince!) != 0
                ? a.item.delegationSince!.compareTo(b.item.delegationSince!)
                : a.scope.compareTo(b.scope),
          );
    if (rows.isEmpty) return const [];
    return [
      sectionHeading(
        'AIに任せた（${rows.length}件）',
        key: const Key('home-delegated'),
        note:
            'AIエージェントに任せた項目です。エージェントに「任せた項目をやって」と頼むと、MCPのcontexthub_delegatedでこの一覧を読みます。自分でやるときは印を外してください。',
      ),
      groupCard([
        for (final r in rows.take(HubViewState.homeUnassigned))
          _homeRow(
            'home-delegated',
            r.scope,
            r.item,
            delegationDetail(r.item, today),
          ),
      ]),
      if (rows.length > HubViewState.homeUnassigned)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'ほかに${rows.length - HubViewState.homeUnassigned}件あります（「次の一手」の「AIに任せた」にすべて並びます）。',
            style: noteStyle(context),
          ),
        ),
      const SizedBox(height: 12),
    ];
  }

  /// 人の画面の「この人に頼まれていること」。本体のSUMMARY.mdにも同じ欄があるが、ここでは項目を開く・外す操作を添える。
  /// 返したこと（完了・解決にしたもの）は、本体のSUMMARY.mdの欄をそのまま示す。
  List<Widget> promiseSection(HubPerson person) {
    if (!repo.intakeFeatures.promise) return const [];
    final today = hubToday(),
        items = sortedPromised(repo.promisedItems(person.id), today);
    if (items.isEmpty) return const [];
    final busy = c.captureWarning != null || c.loading || c.saving;
    return [
      sectionTitle(
        context,
        'この人に頼まれていること（${items.length}件）',
        key: const Key('person-promised'),
        note: '人から頼まれて、自分が返すものとして項目に付けた印です。返したら完了に、断った・ほかの人に渡したときは「外す」を選んでください。',
      ),
      groupCard([
        for (final (:scope, :item) in items)
          ListTile(
            key: Key('person-promised-${item.key.substring(0, 12)}'),
            title: Text(item.display),
            subtitle: Text('${_placeOf(scope)}・${promiseDetail(item, today)}'),
            onTap: () => openItemDetail(scope, item),
            trailing: TextButton(
              key: Key('person-promised-clear-${item.key.substring(0, 12)}'),
              onPressed:
                  busy ||
                      repo.promiseRequestIdFor(item.key) != null ||
                      repo.itemRequestIdFor(item.key) != null
                  ? null
                  : () => promiseClear(scope, item),
              child: Text(
                repo.promiseRequestIdFor(item.key) != null ? '反映待ち' : '外す',
              ),
            ),
          ),
      ]),
      const SizedBox(height: 16),
    ];
  }
}

/// 本体が作る人の一覧（SUMMARY.md）から「この人に頼まれていること」の欄を除く。アプリでは操作付きの欄を別に出すため。
/// 欄の中の「返したこと」は、見出しを上げて残す（アプリは返したことを記録から組み立てない）。
String withoutPromiseSection(String body) {
  final lines = body.split('\n'), out = <String>[];
  var skipping = false;
  for (final line in lines) {
    if (line.startsWith('## ')) {
      skipping = RegExp(r'^## この人に頼まれていること（\d+件）$').hasMatch(line);
    } else if (skipping && line.startsWith('### 返したこと')) {
      skipping = false;
      out.add(line.substring(1));
      continue;
    }
    if (!skipping) out.add(line);
  }
  return out.join('\n');
}
