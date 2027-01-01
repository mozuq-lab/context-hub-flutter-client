import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip, plainText;
import '../../core/record_list.dart' show RecordEntry;
import '../../core/reflection.dart';
import '../../core/repository.dart';
import '../../core/today.dart';
import '../../core/today_view.dart';
import '../dialogs/day_close_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../look/text_width.dart';
import '../notice.dart';
import '../preference_sync_view.dart';
import '../undo.dart';
import '../withdraw.dart';
import 'action_add.dart' show canAddAction;
import 'columns.dart';
import 'confirm_card.dart';
import 'confirm_page.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'insights_section.dart';
import 'next_add.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'record_pane.dart';
import 'screen_head.dart';
import 'session.dart';
import 'today_pick_page.dart';

/// 「今日」の画面。昨日の自分のひとことを読み、今日やる3つを選んで片付ける。その下に、期日が近いもの・確認を1つだけ・
/// 書き続けているところを並べる。
///
/// 何を並べるかは[TodayView]が決める。今日の3つは端末に残し、好みを端末間でそろえているときだけ、ほかの端末と同じにする。
extension HubToday on HubViewState {
  Widget todayScreen(List<Widget> notices) {
    final view = TodayView(repo, now: hubNow(), focus: c.today);
    if (picking) return todayPickScreen(view, notices);
    final entries = [
      ...view.carry,
      for (final p in view.focus.picks) todayEntry(repo, p),
    ];
    return columns(
      at: 'home',
      rows: [
        for (final e in entries)
          if (e.item case final item?) nextItemId(_scope(e), item.key),
        for (final r in _offers(view)) r.id,
        for (final r in view.near) r.id,
        for (final r in view.doing) r.id,
      ],
      notices: notices,
      middle: (frame) => _todayPage(view, frame),
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: view.today,
        roomy: roomy,
        idleLabel: '今週の気づきと最近のメモ',
        idle: _todayAside,
      ),
    );
  }

  static String _scope(TodayEntry e) =>
      e.unassigned ? unassignedScope : e.pick.projectId;

  List<Widget> _todayPage(TodayView view, ColumnFrame frame) {
    final rows = listView(view.list, frame), blank = _blank(view);
    return [
      if (_late() case final late?) ...[
        nextInset(late),
        SizedBox(height: frame.wide ? 28 : 24),
      ],
      if (!frame.wide) dayHead(),
      nextInset(_dayTitle(view, frame)),
      if (blank) _start(),
      if (view.closed case final closed?)
        _closedPart(view, closed, rows)
      else
        _threePart(view, rows, blank: blank),
      if (view.near.isNotEmpty) _nearPart(view, rows),
      ?_confirmPart(frame),
      if (!blank && (view.doing.isNotEmpty || view.continues.isNotEmpty))
        _continuePart(view, rows, frame),
      if (!frame.wide)
        if (insightPane() case final insights?)
          screenPart('insights', [insights]),
    ];
  }

  /// まだ何も書いていないか（初めて開いたとき）。
  bool _blank(TodayView view) =>
      view.list.rows.isEmpty &&
      view.focus.isEmpty &&
      repo.recentMemos.isEmpty &&
      repo.actionableProjects.isEmpty;

  // ---- 上から順に ----

  /// Mac miniから長いあいだ反映がない（または、反映が途中で止まっている）ときの知らせ。いちばん上に出す。
  Widget? _late() {
    final now = c.reflection;
    if (!now.stuck) return null;
    final look = HubLook.of(context);
    return HubNote(
      key: const Key('today-late'),
      late: true,
      children: [
        Row(
          children: [
            Expanded(
              child: PhraseText(
                now.halt != null
                    ? 'Mac miniで、反映が途中で止まっています。書いたものは、この端末に残っています。'
                    : 'Mac miniから、${Reflection.span(now.since!)}返事がありません。書いたものは、この端末に残っています。',
                style: look.bodyStyle,
              ),
            ),
            const SizedBox(width: 16),
            Builder(
              builder: (context) => HubLink(
                'くわしく',
                key: const Key('today-late-open'),
                onPressed: () => widget.shell.sync(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 日付と、昨日の自分のひとこと。ひとことがないときは、日付を見出しにする。狭い画面では、日付は上の帯にある。
  Widget _dayTitle(TodayView view, ColumnFrame frame) {
    final look = HubLook.of(context),
        note = view.note,
        date = monthDay(view.today),
        weekday = weekdayName(view.today);
    final day = !frame.wide
        ? null
        : note == null
        ? screenHead(date, count: weekday)
        : Row(
            children: [
              Semantics(
                header: true,
                child: Text(date, style: look.sectionStyle(look.row)),
              ),
              const SizedBox(width: 8),
              Text(weekday, style: look.rowStyle.copyWith(color: look.sub)),
              const SizedBox(width: 2),
              guideMark,
            ],
          );
    if (note == null) return day ?? const SizedBox(height: 0);
    final text = note.note!,
        long = text.contains('\n') || text.length > 26,
        from = note.on == addScheduleDays(view.today, -1)
            ? '昨日の自分から'
            : '前回の自分から（${nextDate(note.on, view.today, weekday: false)}）';
    return Column(
      key: const Key('day-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ?day,
        SizedBox(
          height: frame.wide
              ? long
                    ? 12
                    : 16
              : 24,
        ),
        SelectableText(
          text,
          key: const Key('day-note-text'),
          style: look
              .ownStyle(
                long
                    ? 20
                    : look.touch
                    ? 24
                    : 28,
              )
              .copyWith(height: long ? 1.7 : 1.5),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Flexible(child: Text(from, style: look.noteStyle)),
            if (repo.intakeFeatures.dayClose &&
                repo.dayCloseRequestId == null) ...[
              const SizedBox(width: 16),
              HubLink(
                '消す',
                key: const Key('day-note-dismiss'),
                size: look.small,
                color: look.sub,
                semanticLabel: '消す（ひとことを表示から外す）',
                onPressed: busy ? null : () => dismissDayNote(note),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// 初めて開いたときの案内。
  Widget _start() {
    final look = HubLook.of(context);
    return screenPart('start', [
      nextInset(
        Column(
          key: const Key('today-start'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhraseText('思いついたことを、そのまま書いてください。', style: look.sectionStyle()),
            const SizedBox(height: 4),
            PhraseText(
              'やることや予定は、AIがあとで拾って、「確認」に候補として出します。',
              style: look.bodyStyle.copyWith(color: look.sub),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('today-write'),
              onPressed: widget.shell.write,
              icon: const HubIcon(HubIcons.pen, size: 17),
              label: const Text('書く'),
            ),
          ],
        ),
      ),
    ]);
  }

  // ---- 今日の3つ ----

  /// 前の日の残り[e]が、昨日選んだものか（何日か開かなかった後は、もっと前のもの）。
  bool _fromYesterday(TodayView view, TodayEntry e) =>
      e.pick.carried == 1 && view.focus.from == addScheduleDays(view.today, -1);

  /// 今日やることの候補。まだ選んでいないときと、候補から選んでいる途中に、3つ埋まる分だけ出す。
  List<NextRow> _offers(TodayView view) {
    final chosen = view.focus.picks.length;
    return view.closed != null ||
            view.carry.isNotEmpty ||
            chosen > 0 && !offering
        ? const []
        : view.offers.take(todayMax - chosen).toList();
  }

  Widget _threePart(TodayView view, NextView rows, {required bool blank}) {
    final look = HubLook.of(context),
        focus = view.focus,
        picks = [for (final p in focus.picks) todayEntry(repo, p)],
        carry = view.carry,
        offers = _offers(view),
        asking = carry.where(view.asks).length,
        late = carry.every((e) => _fromYesterday(view, e)) ? '昨日' : '前の日',
        done =
            picks.isNotEmpty &&
            !focus.picks.any((p) => todayOpen(repo, p, since: focus.sinceOf(p)));
    Widget say(String text, {Key? key}) => nextInset(
      Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 4),
        child: PhraseText(
          text,
          key: key,
          style: look.bodyStyle.copyWith(color: look.sub),
        ),
      ),
    );
    return screenPart('today', [
      nextInset(
        HubSection(
          '今日の3つ',
          key: const Key('today'),
          note: picks.isEmpty ? null : '${picks.length} / $todayMax',
          trailing: !repo.intakeFeatures.dayClose || blank
              ? null
              : HubLink(
                  '今日を締める',
                  key: const Key('today-close'),
                  onPressed: () {
                    final held = _closeHeld;
                    held == null ? closeDay() : notice(context, held);
                  },
                ),
        ),
      ),
      if (carry.isNotEmpty) ...[
        say(
          asking == 0
              ? '$lateの残りです。'
              : view.full
              ? '$lateの残りです。3つ選んであるので、続けるときは、先にどれかを外してください。'
              : '$lateの残りです。今日もやりますか？',
          key: const Key('today-carry'),
        ),
        for (final e in carry) _carryRow(view, e, rows),
        if (asking > 1)
          nextInset(
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: HubLink(
                '残りをすべて外す',
                key: const Key('today-carry-clear'),
                size: look.small,
                onPressed: () {
                  if (!takePress()) return;
                  guarded(context, c.clearCarried);
                },
              ),
            ),
          ),
        if (picks.isNotEmpty) const SizedBox(height: 14),
      ],
      for (final e in picks) _threeRow(view, e, rows),
      if (done) say('今日の3つは、ぜんぶ終わりました。', key: const Key('today-all-done')),
      if (picks.isEmpty && carry.isEmpty)
        offers.isEmpty && view.list.count == 0
            ? say(
                'やることを書くと、ここに並びます。1日に$todayMaxつまで選べます。',
                key: const Key('today-blank'),
              )
            : say('まだ選んでいません。', key: const Key('today-none')),
      for (final r in offers) _offerRow(r, rows),
      ?_chooseMore(view),
      if (picks.isNotEmpty && c.offersTodaySync) ...[
        const SizedBox(height: 12),
        nextInset(_syncOffer()),
      ],
    ]);
  }

  /// 今日の3つを、ほかの端末とそろえられることの知らせ（1回だけ。端末に覚える）。
  Widget _syncOffer() {
    final look = HubLook.of(context);
    return HubNote(
      key: const Key('today-sync'),
      children: [
        PhraseText(
          '選んだ3つを、MacとAndroidで同じにできます。ピン留めやひな形などの好みも、一緒にそろいます。',
          style: look.noteStyle.copyWith(color: look.ink),
        ),
        Wrap(
          spacing: 18,
          children: [
            HubLink(
              '端末間でそろえる',
              key: const Key('today-sync-open'),
              size: look.small,
              onPressed: () => showPreferenceSync(context, c),
            ),
            HubLink(
              '閉じる',
              key: const Key('today-sync-close'),
              size: look.small,
              onPressed: () => c.closeNote(HubController.todaySyncIntro),
            ),
          ],
        ),
      ],
    );
  }

  /// 今日の3つに、足す・選ぶところ。3つとも残っている間は出さない（書きかけの1行があれば、欄は残す）。
  Widget? _chooseMore(TodayView view) {
    final link =
        !view.full && (view.list.count > 0 || view.list.candidates.isNotEmpty)
        ? _pickLink()
        : null;
    if (canAddAction(c) && (!view.full || nextAddText.text.trim().isNotEmpty)) {
      return quickAddField(
        hint: '今日やることを足す',
        added: _addedToday,
        link: link,
        bare: link == null,
      );
    }
    return link == null
        ? null
        : nextInset(
            Align(alignment: AlignmentDirectional.centerEnd, child: link),
          );
  }

  Widget _pickLink() => HubLink(
    '次の一手から選ぶ',
    key: const Key('today-pick'),
    focusNode: nextLine(HubTodayPick.pickOpener),
    onPressed: openTodayPick,
  );

  /// 「今日」で足したものを、今日の3つに入れる。入れられなければ、その理由を返す（足したこと自体は済んでいる）。
  Future<String?> _addedToday(String request, String text) async {
    if (c.todayFull) return '今日の3つは埋まっているので、「次の一手」に入れました。';
    try {
      await c.addToday(request, text);
      return null;
    } catch (e) {
      return HubController.message(e);
    }
  }

  /// 今日の3つの1行。片付いたものも、締めるか次を選ぶまで、線を引いて残す。
  Widget _threeRow(TodayView view, TodayEntry e, NextView rows) {
    final item = e.item, tag = e.pick.itemKey.substring(0, 12);
    if (item == null) {
      final added = view.addingRow(e);
      return added != null
          ? nextRow(added, rows, today3: true)
          : _lostRow(e, tag, end: _removeLink(e, tag), large: true);
    }
    final row = nextRowOf(repo, _scope(e), item), carried = e.pick.carried;
    final closed = !todaySettled(repo, e, since: view.focus.sinceOf(e.pick))
        ? null
        : e.done
        ? item.excluded
              ? '外しました'
              : '片付きました'
        : e.someday
        ? '「いつかやる」へ移しました'
        : [
            '今回の分は片付きました',
            if (item.due case final due?)
              '（次は${nextDate(due, view.today, weekday: true)}）',
          ].join();
    return KeyedSubtree(
      key: Key('today-row-$tag'),
      child: nextRow(
        row,
        rows,
        today3: true,
        closed: closed != null,
        lead: [
          ?closed,
          if (closed == null && carried > 0)
            _fromYesterday(view, e)
                ? '昨日から'
                : carried == 1
                ? '前の日から'
                : '$carried日続けて残っています',
        ],
      ),
    );
  }

  Widget _removeLink(TodayEntry e, String tag) => HubLink(
    '外す',
    key: Key('today-remove-$tag'),
    semanticLabel: '外す: ${clip(e.text, 40)}（今日の3つから）',
    onPressed: () {
      if (!takePress()) return;
      setToday(e.pick.projectId, e.pick.itemKey, false);
    },
  );

  /// 選んだ項目が一覧に見当たらないときの行。
  Widget _lostRow(
    TodayEntry e,
    String tag, {
    required Widget end,
    bool large = false,
  }) {
    final look = HubLook.of(context),
        sent = e.adding
            ? repo.intake.where((s) => s.id == e.pick.request).firstOrNull
            : null,
        note = switch (sent?.state) {
          null => '見つかりません。言い換えられたか、片付いた可能性があります。',
          'accepted' || 'organized' => 'Mac miniが受け取りました。次の反映で、一覧に載ります。',
          'rejected' => '受け付けられませんでした。「確認」で、理由を読めます。',
          _ => '反映されたか、確かめられていません。「送ったものの一覧」で確かめてください。',
        };
    return HubRow(
      key: Key('today-lost-$tag'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: const Center(child: RingMark(RingState.resting)),
      ),
      text: e.text,
      large: large,
      note: note,
      onTap: null,
      semanticLabel: '${e.text}、$note',
      end: end,
    );
  }

  /// 前の日から残っている1行と、今日もやるかの答え。片付ける依頼を送ったものには聞かない（[TodayView.asks]）。
  Widget _carryRow(TodayView view, TodayEntry e, NextView rows) {
    final item = e.item, key = e.pick.itemKey, tag = key.substring(0, 12);
    // 足したばかりで日付が変わったものは、反映待ちの行のまま聞く。
    final row = item == null
        ? view.addingRow(e)
        : nextRowOf(repo, _scope(e), item);
    if (row == null) return _lostRow(e, tag, end: _dropLink(e, tag));
    final ask = view.asks(e),
        wide = rows.shape == HubRowShape.columns,
        again = OutlinedButton(
          key: Key('today-keep-$tag'),
          onPressed: () =>
              c.todayFull ? todayFull() : _pickHere(_scope(e), key, row.id),
          child: Text('今日もやる', semanticsLabel: '今日もやる: ${clip(e.text, 40)}'),
        ),
        answers = Row(
          mainAxisSize: MainAxisSize.min,
          children: [again, const SizedBox(width: 14), _dropLink(e, tag)],
        );
    return KeyedSubtree(
      key: Key('today-carried-$tag'),
      child: nextRow(
        row,
        rows,
        lead: [
          if (ask && e.pick.carried >= todayCarryNudge)
            '${e.pick.carried}日続けて残っています。小さく分けると進めやすいかもしれません'
          else if (ask && e.pick.carried > 1)
            '${e.pick.carried}日続けて残っています',
        ],
        end: ask && wide ? answers : null,
        below: !ask || wide
            ? null
            : Padding(
                padding: EdgeInsets.only(
                  left: HubLook.of(context).touch ? 0 : 4,
                  bottom: 8,
                ),
                child: answers,
              ),
      ),
    );
  }

  Widget _dropLink(TodayEntry e, String tag) => HubLink(
    '外す',
    key: Key('today-drop-$tag'),
    semanticLabel: '外す: ${clip(e.text, 40)}（今日の3つには入れない）',
    onPressed: () async {
      if (!takePress()) return;
      if (await dropCarried(e.pick.itemKey) && !e.missing) {
        told.say('「${clip(e.text, 40)}」を外しました。次の一手に残っています。');
      }
    },
  );

  /// 並んでいる行（[id]）を、その場で今日の3つに選ぶ。ずれて出てくる別の行のボタンに、続けて押した2回目が当たらないよう、
  /// 少しの間は受けない。キーボードで押したときは、選んで移った先の行に止まる。
  Future<void> _pickHere(String scope, String key, String id) async {
    if (!takePress()) return;
    final keyboard = nextMiddle.currentState?.hasFocus ?? false;
    if (await setToday(scope, key, true) && mounted && keyboard) focusNext(id);
  }

  /// まだ選んでいないときに出す、今日やることの候補の1行。
  Widget _offerRow(NextRow row, NextView view) => nextRow(
    row,
    view,
    // 行ごとに並ぶので、上下のボタンがくっつかないように間を空ける。
    end: Padding(
      padding: EdgeInsets.symmetric(
        vertical: HubLook.of(context).touch ? 4 : 3,
      ),
      child: OutlinedButton(
        key: Key('today-offer-${nextTag(row)}'),
        style: HubLook.of(context).touch
            ? null
            : const ButtonStyle(
                minimumSize: WidgetStatePropertyAll(Size(0, 32)),
              ),
        onPressed: () {
          offering = true;
          _pickHere(row.scope, row.item!.key, row.id);
        },
        child: Text('今日やる', semanticsLabel: '今日やる: ${clip(row.shown, 40)}'),
      ),
    ),
  );

  /// 今日の3つに入れる・外す。変えられたらtrue。
  Future<bool> setToday(String projectId, String key, bool on) =>
      _changeToday(() => c.setToday(projectId, key, on));

  Future<bool> dropCarried(String key) =>
      _changeToday(() => c.dropCarried(key));

  Future<bool> _changeToday(Future<void> Function() change) async {
    try {
      await change();
      return true;
    } catch (e) {
      tellFailure(e);
      return false;
    }
  }

  // ---- 締めた後 ----

  Widget _closedPart(TodayView view, DayClose closed, NextView rows) {
    final look = HubLook.of(context),
        status = repo.dayCloseRequestId == null
            ? null
            : repo.intake
                  .where((s) => s.id == repo.dayCloseRequestId)
                  .firstOrNull,
        at = closed.at.toLocal();
    return screenPart('today', [
      nextInset(
        HubSection(
          '今日は締めました',
          key: const Key('today-closed'),
          note:
              '${at.hour}:${at.minute.toString().padLeft(2, '0')}${status == null ? '' : '・反映待ち'}',
        ),
      ),
      nextInset(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (closed.note case final note?) ...[
              const SizedBox(height: 4),
              SelectableText(
                note,
                key: const Key('today-closed-note'),
                style: look.ownStyle(look.large),
              ),
              Text('明日の朝、いちばん上に出ます。', style: look.noteStyle),
            ] else
              Text(
                'おつかれさまでした。',
                style: look.bodyStyle.copyWith(color: look.sub),
              ),
            // 反映を待っている間は書き直せないので、取り消してから締め直す。
            if (status == null)
              HubLink(
                '書き直す',
                key: const Key('today-close-again'),
                onPressed: closeDay,
              )
            else if (c.canWithdraw(status))
              HubLink(
                '取り消す',
                key: const Key('today-close-cancel'),
                semanticLabel: '取り消す（今日の締めを取り消して、書き直せるようにする）',
                onPressed: busy ? null : () => _reopenDay(status, closed),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      for (final p in view.focus.picks)
        _threeRow(view, todayEntry(repo, p), rows),
      // 締めた後に続けるときと、1日の区切りを過ぎてから締めた日の朝にも、選べる。
      ?_chooseMore(view),
    ]);
  }

  /// 反映を待っている締めを取り消し、書いたひとことを書きかけに、今日の3つを締める前に戻す。
  Future<void> _reopenDay(IntakeStatus status, DayClose closed) async {
    final controller = c,
        vault = c.location?.identity,
        draft = widget.session.closing(vault);
    // Mac miniが先に受け取っていて取り消せなかったときは、締めたまま（今日の3つも戻さない）。
    await withdrawOne(
      context,
      c,
      status,
      undone: () async {
        draft.restore(closed.on, closed.note);
        final picks = controller.location?.identity == vault
            ? await _returnPicks(controller, draft)
            : null;
        return closed.note == null
            ? picks
            : '$_noteKept${picks ?? ''}';
      },
    );
  }

  static const _noteKept = '書いたひとことは、「今日を締める」に戻しました。';

  /// 締めを取り消したので、今日の3つを、締める前（[draft]の`before`。分からなければnull）に戻す。外れたもの・戻せなかった理由があれば
  /// 返す。
  static Future<String?> _returnPicks(
    HubController c,
    DayCloseDraft draft,
  ) async {
    try {
      final left = await c.reopenToday(draft.before);
      // 消えたか確かめられず、もう一度取り消したときに、その間に選び直した3つを、また替えない。
      draft.before = null;
      return left.isEmpty
          ? null
          : '締める前の3つに戻したので、${left.map((t) => '「$t」').join()}は今日の3つから外れました。次の一手には残っています。';
    } catch (e) {
      return '今日の3つを戻せませんでした: ${HubController.message(e)}';
    }
  }

  /// 今日、片付けた項目（外したものは除く）。置き場の名前と項目。
  List<(String, NowItemRef)> doneToday(String today) => [
    for (final p in repo.orderedProjects)
      if (!p.merged)
        for (final i in p.nowItems)
          if (_doneOn(i, today)) (p.title, i),
    for (final i in repo.unassignedItems)
      if (_doneOn(i, today)) ('プロジェクト未定', i),
  ];

  /// [today]に片付けたか（完了を送って、反映を待っているものを含む）。
  bool _doneOn(NowItemRef i, String today) => i.resolved
      ? !i.excluded && i.resolvedAt != null && hubToday(i.resolvedAt) == today
      : repo.itemSettling(i);

  /// 「今日を締める」を、いまは始められない理由。始められるならnull。
  String? get _closeHeld => widget.session.closing(c.location?.identity).saving
      ? '締めを保存しています。終わってから、もう一度押してください。'
      : repo.dayCloseRequestId == null
      ? null
      : '${repo.pendingDayClose == null ? 'ひとことを消す依頼' : '前の締め'}の反映を待っています。反映されると、締められます。';

  /// 今日を締める。今日できたことと今日の3つの残りを確かめ、明日の自分へのひとことを残す。
  ///
  /// 保存を待つ間に設定を開くと、この画面はなくなる。書いた文は画面の外（[HubView.session]）にあるので、続きを最後まで行い、
  /// 結果はアプリの土台の文脈で知らせる。
  Future<void> closeDay() async {
    if (repo.intakeFeatures.dayCloseLimits == null) return;
    final today = hubToday(),
        root = Navigator.of(context, rootNavigator: true).context,
        controller = c,
        vault = c.location?.identity,
        draft = widget.session.closing(vault)
          ..start(today, saved: repo.dayCloseOn(today)?.note);
    final before = c.today,
        // 前の日の残りに答えないまま締めるときも、ここで「明日も」か「外す」に分ける。
        remaining = [
          for (final p in [...before.picks, ...before.carry])
            if (todayOpen(repo, p, since: today)) todayEntry(repo, p),
        ];
    final close = await showDialog<bool>(
      context: context,
      builder: (_) => DayCloseDialog(
        day: today,
        done: doneToday(today),
        memos: repo.recentMemos.where((m) {
          final at = m.root.at ?? m.root.receivedAt;
          return m.root.origin == 'user-note' &&
              m.root.kind != 'action' &&
              at != null &&
              hubToday(at) == today;
        }).length,
        remaining: remaining,
        draft: draft,
      ),
    );
    if (close == false) {
      draft.clear();
      return;
    }
    if (!root.mounted) return;
    // 「締める」「やめる」のほかの閉じ方（×・外側を押した・Escなど）では、書いたものを残す。
    if (close == null) {
      if (draft.written) {
        notice(root, '書いたひとことは、残してあります。「今日を締める」から続けて書けます。');
      }
      return;
    }
    final note = normalizeDayNote(draft.note.text), drop = {...draft.drop};
    draft.saving = true;
    try {
      await controller.whenIdle();
      if (!root.mounted) return;
      if (controller.location?.identity != vault) {
        notice(
          root,
          'Vaultが切り替わったため、まだ締めていません。書いたひとことは、元のVaultの「今日を締める」に残っています。',
        );
        return;
      }
      final saved = await controller.requestDayClose(today, note);
      if (!saved.saved) {
        if (root.mounted) notice(root, unsavedNotice);
        return;
      }
      draft
        ..clear()
        ..before = before;
      // 今日の3つを変えるのは、締めを保存できた後（断られたときは選んだままにする）。
      // 変えられなくても締めは保存済みなので、締めたことと、変えられなかったことの両方を伝える。
      Object? failure;
      try {
        // 締めを保存した後の読み直しの間に、別のVaultへ切り替わっていたら、そちらの3つには触らない。
        if (controller.location?.identity != vault) {
          throw StateError('Vaultが切り替わりました。');
        }
        await controller.closeToday(
          today,
          keep: [
            for (final e in remaining)
              if (!drop.contains(e.pick.itemKey)) e.pick,
          ],
          drop: [
            for (final e in remaining)
              if (drop.contains(e.pick.itemKey)) e.pick,
          ],
        );
      } catch (e) {
        failure = e;
      }
      if (!root.mounted) return;
      requestNotice(
        root,
        controller,
        saved,
        '今日を締めました。${note == null ? '' : 'ひとことは、明日の朝、いちばん上に出ます。'}${failure == null ? '' : '\n今日の3つを変えられませんでした: ${HubController.message(failure)}'}',
        undone: () async {
          draft.restore(today, note, drop);
          final picks = controller.location?.identity == vault
              ? await _returnPicks(controller, draft)
              : null;
          return '${note == null ? '' : _noteKept}${picks ?? ''}';
        },
      );
    } catch (e) {
      if (root.mounted) {
        notice(
          root,
          '${HubController.message(e)}${note == null ? '' : ' 書いたひとことは残っています。'}',
        );
      }
    } finally {
      draft.saving = false;
    }
  }

  /// 出しているひとことを消す（締めの記録は残る）。
  Future<void> dismissDayNote(DayClose note) async {
    try {
      final result = await c.requestDayDismiss(note.id);
      told.show((at) => requestNotice(at, c, result, 'ひとことを消しました。'));
    } catch (e) {
      tellFailure(e);
    }
  }

  // ---- 期日・確認・続き ----

  /// 「期日が近いもの」のまとまりの名前。期日の通知からは、ここを残りまで開いて見せる。
  static const nearPart = 'today-near';

  Widget _nearPart(TodayView view, NextView rows) {
    const title = '期日が近いもの';
    final (:shown, :hidden) = splitRows(nearPart, view.near, limit: 5);
    return KeepInView(
      key: const ValueKey('part-near'),
      active: nextReveal == nearPart,
      child: screenPart('near', [
        nextInset(const HubSection(title, key: Key(nearPart))),
        for (final row in shown) nextRow(row, rows),
        if (hidden.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(
              left: HubRow.textInset(HubLook.of(context)),
            ),
            child: moreRows(nearPart, title, hidden),
          ),
      ]),
    );
  }

  /// 確認することを、1日に1件だけ出す。残りは「確認」で答える。
  Widget? _confirmPart(ColumnFrame frame) {
    final look = HubLook.of(context),
        all = confirmAll(),
        queue = confirmQueue(all),
        waiting = queue.length,
        asked = confirming.asked(hubToday(), {
          for (final w in c.withdrawnRequests) w.requestId,
        });
    // 左の並びの件数と合わせる（「あとで」に回したものも数える）。
    final others = all.length - 1;
    // 答えた直後のカードは、「答えた」と見えるまで出しておく。
    if (waiting > 0 && (!asked || confirmHeld != null)) {
      return screenPart('confirm', [
        nextInset(
          HubSection(
            'ひとつだけ確認',
            key: const Key('today-confirm'),
            trailing: others < 1
                ? null
                : HubLink(
                    'ほかに$others件',
                    key: const Key('today-confirm-more'),
                    semanticLabel: 'ほかに$others件（確認を開く）',
                    onPressed: () => widget.onNavigate('review'),
                  ),
          ),
        ),
        SizedBox(height: look.touch ? 4 : 6),
        nextInset(confirmCard(queue.first, today: true)),
      ]);
    }
    final groups = ConfirmGroups(repo, now: hubNow(), picked: c.today.keys);
    final most = [for (final g in groups.present) (g, groups.count(g))]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    if (all.isEmpty && most.isEmpty && !asked) return null;
    return screenPart('confirm', [
      nextInset(const HubSection('確認', key: Key('today-confirm'))),
      HubLine(
        waiting > 0
            ? confirming.askedLater
                  ? 'あとに回しました。答えるものは、ぜんぶで${all.length}件あります。'
                  : '今日のぶんは答えました。ほかに${all.length}件あります。'
            : all.isNotEmpty
            ? 'あとで答えるものが${all.length}件あります。'
            : asked
            ? '先に答えるものは、答え終わりました。'
            : '先に答えるものは、ありません。',
        key: const Key('today-confirm-open'),
        // キーボードでカードに答えた後は、替わって出るこの行に止まる。
        focusNode: confirmFocus,
        below: most.isEmpty
            ? null
            : most.take(2).map((g) => '${g.$1.title} ${g.$2}件').join('、'),
        semanticLabel: '確認を開く',
        onPressed: () => widget.onNavigate('review'),
      ),
    ]);
  }

  /// 取りかかり中のものと、書き続けているプロジェクト。
  Widget _continuePart(TodayView view, NextView rows, ColumnFrame frame) {
    final look = HubLook.of(context),
        wide = frame.shape == HubRowShape.columns,
        offered = {for (final r in _offers(view)) r.id},
        doing = [
          for (final r in view.doing)
            if (!offered.contains(r.id)) r,
        ];
    final (:shown, :hidden) = splitRows(
      _doingPart,
      doing,
      limit: todayContinues,
    );
    return screenPart('continue', [
      nextInset(const HubSection('続きから', key: Key('today-continue'))),
      for (final row in shown) nextRow(row, rows),
      if (hidden.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(left: HubRow.textInset(look)),
          child: moreRows(_doingPart, '取りかかり中', hidden),
        ),
      if (shown.isNotEmpty && view.continues.isNotEmpty)
        const SizedBox(height: 6),
      for (final (i, row) in view.continues.indexed)
        _continueRow(row, view.today, look, wide: wide, first: i == 0),
    ]);
  }

  static const _doingPart = 'today-doing';

  /// 書き続けているプロジェクトの1行。押すとプロジェクトを開く。
  Widget _continueRow(
    ContinueRow row,
    String today,
    HubLook look, {
    required bool wide,
    required bool first,
  }) {
    final own = row.kind == ContinueKind.own || row.kind == ContinueKind.memo,
        by = switch (row.kind) {
          ContinueKind.summary => 'AIのまとめ',
          ContinueKind.record => 'AIの作業の記録',
          _ => null,
        },
        day = row.day,
        when = day == null
            ? ''
            : waitingDays(day, today) >= 2
            ? '${waitingDays(day, today)}日前'
            : nextWritten(day, today),
        said = row.kind == ContinueKind.none ? 'まだ何も書いていません' : row.text;
    final text = Text.rich(
      TextSpan(
        children: [
          if (by != null) TextSpan(text: '$by\u2002', style: look.noteStyle),
          TextSpan(
            text: said,
            style: own
                ? look.ownStyle(look.row)
                : look.rowStyle.copyWith(
                    color: row.kind == ContinueKind.none ? look.mute : null,
                  ),
          ),
        ],
      ),
      maxLines: wide ? 1 : 2,
      overflow: TextOverflow.ellipsis,
    );
    final name = Text(
          row.project.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: look.rowStyle,
        ),
        date = Text(when, style: look.numberStyle),
        over = HubRow.overhang(look);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: wide || first
            ? null
            : Border(top: BorderSide(color: look.line)),
      ),
      child: HubTap(
        key: Key('today-continue-${row.project.id}'),
        radius: look.r1,
        label: [
          row.project.title,
          ?by,
          said,
          if (when.isNotEmpty) when,
        ].join('、'),
        onTap: () => widget.onNavigate('project:${row.project.id}'),
        child: Padding(
          padding: wide
              ? EdgeInsets.fromLTRB(over, 6, over, 6)
              : EdgeInsets.fromLTRB(over, 10, over, 10),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    SizedBox(
                      width:
                          128 * MediaQuery.textScalerOf(context).scale(10) / 10,
                      child: name,
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: text),
                    const SizedBox(width: 16),
                    date,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: name),
                        const SizedBox(width: 12),
                        date,
                      ],
                    ),
                    text,
                  ],
                ),
        ),
      ),
    );
  }

  // ---- 右の欄 ----

  /// 「今日」で何も選んでいないときの右の欄（今週の気づきと、最近のメモ）。
  Widget _todayAside() {
    final size = HubLook.of(context).row, insights = insightPane(size: size);
    return nextStack([?insights, _recentPane(size)], gap: 28);
  }

  Widget _recentPane(double size) {
    final memos = repo.recentMemos
        .where((m) => m.shown.kind != 'action')
        .take(3)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        nextInset(
          HubSection(
            '最近のメモ',
            key: const Key('today-memos'),
            size: size,
            trailing: memos.isEmpty
                ? null
                : HubLink(
                    'すべて見る',
                    key: const Key('today-memos-all'),
                    onPressed: () => widget.onNavigate('recent'),
                  ),
          ),
        ),
        const SizedBox(height: 2),
        if (memos.isEmpty)
          paneSay('書いたものは、ここに並びます。', key: const Key('today-memos-empty')),
        for (final m in memos) recentMemoLine(m),
      ],
    );
  }

  /// 最近のメモの1件。自分の文は明朝で、最初のほうだけを出す。押すと、中身と操作を出す。
  Widget recentMemoLine(RecentMemo m) {
    final look = HubLook.of(context),
        own = m.shown.origin == 'user-note',
        at = m.root.at ?? m.root.receivedAt,
        flat = plainText(m.shown.body).replaceAll(RegExp(r'\s+'), ' '),
        text = own && flat.isNotEmpty ? clip(flat, 72) : m.shown.title,
        when = [
          if (at != null) nextWritten(hubToday(at), hubToday()),
          if (m.shown.pending) '反映待ち',
        ].join('・');
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: HubRow.overhang(look) - 6),
      child: HubTap(
        key: ValueKey('memo-line-${m.shown.id}'),
        radius: 6,
        label: '${own ? '' : 'AIの作業の記録: '}$text、$when',
        focusNode: nextLine(RecordEntry.idOf(m.root)),
        onTap: () => openMemo(m.root),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: LayoutBuilder(
              builder: (context, box) {
                final words = TextSpan(
                      children: [
                        if (!own)
                          TextSpan(
                            text: 'AIの作業の記録\u3000',
                            style: look.noteStyle,
                          ),
                        TextSpan(
                          text: text,
                          style: own
                              ? look.ownStyle(look.row)
                              : look.bodyStyle.copyWith(color: look.sub),
                        ),
                      ],
                    ),
                    // 「昨日」が2行に割れないように、文字の間をつないでおく。
                    date = TextSpan(
                      text: when.split('').join('\u2060'),
                      style: look.numberStyle,
                    ),
                    line = TextSpan(
                      children: [
                        words,
                        const TextSpan(text: '\u3000'),
                        date,
                      ],
                    );
                if (textFits(context, line, box.maxWidth, lines: 3)) {
                  return Text.rich(line);
                }
                // 長い文は途中で切り、日付と「反映待ち」は、下の行に必ず出す。
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      words,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text.rich(date),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
