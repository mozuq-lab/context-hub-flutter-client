import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../dialogs/promise_delegation_dialogs.dart';
import '../send_written.dart';
import '../undo.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// 項目に付ける「頼まれたこと」（人から頼まれて自分が返すもの）と「AIに任せる」（AIエージェントに頼める作業）の印。
/// 行の操作・表示と、人の画面の欄。相手とひとことは端末と人の画面にだけ示し、NOW.mdには載らない。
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

  /// 「ほか」に並べる、頼まれたことの操作。依頼が反映待ちの間は出さない。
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

  /// 「ほか」に並べる、AIに任せるの操作。依頼が反映待ちの間は出さない。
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

  /// 頼んだ相手と頼まれた日を選んで依頼する。
  Future<void> promiseItem(String scope, NowItemRef item) async {
    NowItemRef now() => currentItem(scope, item.key) ?? item;
    await sendWritten<PromiseEdit>(
      context,
      c,
      name: 'promise/$scope/${item.key}',
      form: (written) => PromiseDialog(
        item: now(),
        people: repo.orderedPeople,
        initial: written == null ? null : rebasePromise(written, now()),
        whoMaxChars: repo.intakeFeatures.promiseLimits?.whoMaxChars ?? 40,
      ),
      hasWords: (edit) =>
          edit.next.who != null && edit.next.who != edit.seen.promiseMark?.who,
      since: (edit) => rewrittenElsewhere(
        '今の頼んだ人',
        _promisedBy(edit.seen.promiseMark),
        _promisedBy(edit.next),
        _promisedBy(now().promiseMark),
      ),
      send: (edit) => _requestPromise(scope, edit.seen, edit.next),
      saved: (edit) =>
          '頼まれたことの依頼を保存しました。Mac miniで処理されると「頼まれたこと」${edit.next.person == null ? '' : 'と人の画面'}に反映されます。',
    );
  }

  /// 頼んだ人の名前（登録した人が見つからなければ、そのID）。
  String? _promisedBy(PromiseMark? mark) => switch (mark?.person) {
    final id? => repo.people[id]?.name ?? id,
    _ => mark?.who,
  };

  /// 頼まれたことの印を外す（断った・ほかの人に渡したとき）。返したときは完了にする。
  Future<void> promiseClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          '頼まれたことから外す',
          '${item.shown}\n\n「頼まれたこと」の印を外すよう依頼します。項目は残ります。返した場合は、外さずに「${item.section == 'next' ? '完了にする' : '決まったことにする'}」を使うと、人の画面に「返したこと」として残ります。',
          '外す',
        ) ||
        !mounted) {
      return;
    }
    await sendRequest(
      context,
      c,
      () => _requestPromise(scope, item, null),
      '頼まれたことから外す依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<CaptureResult> _requestPromise(
    String scope,
    NowItemRef seen,
    PromiseMark? next,
  ) => c.requestItemPromise(
    scope,
    seen.key,
    since: next?.since,
    person: next?.person,
    who: next?.who,
    seen: seen.promiseMark,
  );

  /// 相手のAI・ひとこと・任せた日を入力して依頼する。ひとことは保存の前に秘密情報らしい文字列を確かめる。
  Future<void> delegateItem(String scope, NowItemRef item) async {
    final limits = repo.intakeFeatures.delegationLimits,
        max = limits?.noteMaxChars ?? delegationNoteChars;
    NowItemRef now() => currentItem(scope, item.key) ?? item;
    await sendWritten<DelegationEdit>(
      context,
      c,
      name: 'delegation/$scope/${item.key}',
      form: (written) => DelegationDialog(
        item: now(),
        initial: written == null ? null : rebaseDelegation(written, now()),
        toMaxChars: limits?.toMaxChars ?? delegationToChars,
        noteMaxChars: max,
      ),
      check: (context, edit) => checkWords(
        context,
        c,
        edit,
        edit.next.note,
        put: (note) => (
          seen: edit.seen,
          next: (since: edit.next.since, to: edit.next.to, note: note),
        ),
        fits: (note) => validDelegationText(note, max),
        over: '伏せ字にすると$max文字を超えます。ひとことを短くしてください。',
      ),
      hasWords: (edit) {
        final next = edit.next, seen = edit.seen.delegationMark;
        return (next.to != null && next.to != seen?.to) ||
            (next.note != null && next.note != seen?.note);
      },
      since: (edit) {
        final seen = edit.seen.delegationMark, mark = now().delegationMark;
        return [
          rewrittenElsewhere('今の相手', seen?.to, edit.next.to, mark?.to),
          rewrittenElsewhere('今のひとこと', seen?.note, edit.next.note, mark?.note),
        ].where((text) => text.isNotEmpty).join('／');
      },
      send: (edit) => _requestDelegation(scope, edit.seen, edit.next),
      saved: (_) =>
          'AIに任せる依頼を保存しました。Mac miniで処理されると「AIに任せた」にまとまり、AIエージェントが読めるようになります。',
    );
  }

  /// AIに任せるのをやめる（自分でやる）。項目はふつうの次の一手に戻る。
  Future<void> delegateClear(String scope, NowItemRef item) async {
    if (!await confirmAction(
          'AIに任せるのをやめる',
          '${item.shown}\n\n「AIに任せる」の印を外し、ふつうの${item.section == 'next' ? '次の一手' : 'まだ決めていないこと'}に戻すよう依頼します。済んだ場合は、外さずに「${item.section == 'next' ? '完了にする' : '決まったことにする'}」を使ってください。',
          '印を外す',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await _requestDelegation(scope, item, null);
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          'AIに任せるのをやめる依頼を保存しました。Mac miniで処理されると反映されます。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  Future<CaptureResult> _requestDelegation(
    String scope,
    NowItemRef seen,
    DelegationMark? next,
  ) => c.requestItemDelegation(
    scope,
    seen.key,
    since: next?.since,
    to: next?.to,
    note: next?.note,
    seen: seen.delegationMark,
  );
}
