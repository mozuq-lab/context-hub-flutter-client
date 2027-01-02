import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart' show ConfirmGroup;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/record_list.dart' show RecordQuery, RecordTab;
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../look/buttons.dart';
import '../look/facts.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../memo_line.dart' show NextSource;
import '../undo.dart';
import '../work_items.dart' show addWorkItem;
import 'columns.dart';
import 'confirm_card.dart';
import 'confirm_groups.dart';
import 'confirm_page.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_more.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_pane.dart';
import 'records_page.dart';
import 'resume_section.dart';
import 'screen_head.dart';
import 'session.dart';

/// 「いつかやる」の画面と、移す・見直す操作（いまやる・まだ休む・このまま置く・もうやらない）。
extension HubSomeday on HubViewState {
  /// 始める操作と、一覧から外す操作の名前（「確認」の「「いつかやる」の見直し」とそろえる）。プロジェクトは、休みと対になる言葉にする。
  ({String start, String drop}) somedayNames(SomedayEntry e) =>
      e.kind == 'project'
      ? (start: 'また始める', drop: '終わりにする')
      : (start: 'いまやる', drop: 'もうやらない');

  /// 項目を「いつかやる」へ移すよう依頼する。移すかは本人が決め、AIは移さない。[scope]は項目の置き場（プロジェクト未定もある）。
  ///
  /// AIが書いた行は、置いておくうちに外れることがあるので、いつも先に確かめる。自分の行は、完了の前に確かめる設定のときだけ。
  Future<void> somedayItem(String scope, NowItemRef item) async {
    if ((!item.action || c.confirmComplete) &&
        (!await confirmAction(
              '「いつかやる」へ移す',
              '${item.shown}\n\nいまは取り組まないこととして、「次の一手」の下の「いつかやる」へ移します。いつでも戻せます。'
                  '${item.action ? '' : '\n\nAIが書いた行は、次のAIの作業の記録で言い回しが変わると「いつかやる」から外れます（Vaultの「HOME.md」に示します）。長く置くなら、先に「やることにする」で引き取ってください。'}',
              '移す',
            ) ||
            !mounted)) {
      return;
    }
    await somedayRequest(
      () => c.requestItemSomeday(scope, item.key, 'move'),
      '「${clip(item.shown, 40)}」を「いつかやる」へ移します。',
    );
  }

  /// 「いつかやる」の依頼を送り、結果を知らせる。
  /// 保存できたかを返す。
  Future<bool> somedayRequest(
    Future<CaptureResult> Function() send,
    String done, {
    String? reported,
  }) async {
    try {
      final result = await send();
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '${done}Mac miniで処理されると反映されます。',
          reported: reported,
        ),
      );
      return result.saved;
    } catch (e) {
      tellFailure(e);
      return false;
    }
  }

  // ---- 画面 ----

  /// 「いつかやる」の画面。本人が移した項目・休んでいるプロジェクト・置いたアイデアを、種類ごとに、見直していない順に並べる。
  /// 始める・このまま置く・やめる操作は、行を押した先（[somedayActions]）に置く。どれを移すか・始めるかは本人が決め、AIは決めない。
  Widget somedayScreen(List<Widget> notices) {
    final today = hubToday(),
        days = repo.intakeFeatures.somedayReviewDays,
        all = repo.somedayEntries
            .where((e) => !c.workSwitching || e.kind != 'item')
            .toList(),
        stale = all
            .where((e) => e.stale(today, days) && !repo.somedayAsked(e))
            .length;
    // 以前の項目の中身を開いたまま切り替わった場合も、一覧から消えた行を操作させない。
    if (c.workSwitching &&
        nextPicked != null &&
        !all.any((e) => somedayId(e) == nextPicked)) {
      nextPicked = null;
      nextPaneOpen = null;
      if (closeNextSheet case final close?) {
        WidgetsBinding.instance.addPostFrameCallback((_) => close());
      }
    }
    final groups = [
      for (final (kind, name, title) in const [
        ('item', 'someday-items', 'やること・決めること'),
        ('project', 'someday-projects', '休んでいるプロジェクト'),
        ('idea', 'someday-ideas', 'アイデア'),
      ])
        (
          name: name,
          title: title,
          list: [
            for (final e in all)
              if (e.kind == kind) e,
          ],
        ),
    ];
    return columns(
      at: 'someday',
      rows: [
        for (final g in groups)
          for (final e in g.list) somedayId(e),
      ],
      notices: notices,
      middle: (frame) {
        final look = HubLook.of(context),
            view = c.workSwitching
                ? null
                : listView(
                    nextListOf(repo, now: hubNow(), picked: c.today.keys),
                    frame,
                  );
        final (text, key) = !repo.intakeFeatures.someday && all.isEmpty
            ? (
                'Mac miniの本体が「いつかやる」に対応していません。本体を更新すると使えます。',
                'someday-unsupported',
              )
            : repo.somedayGeneratedAt == null
            ? ('まだ一覧がありません。Mac miniの次の反映の後に並びます。', 'someday-missing')
            : all.isEmpty
            ? (
                c.workSwitching
                    ? 'いまは空です。メモの「ほか」から置いたアイデアと、休みにしたプロジェクトが並びます。'
                    : 'いまは空です。やることを押して「ほか」の「「いつかやる」へ移す」を選ぶと、ここに並びます。'
                          'メモの「ほか」から置いたアイデアと、休みにしたプロジェクトも並びます。',
                'someday-empty',
              )
            : ('いまは取り組まないことを、置いておくところです。長く見直していないものから並べます。', 'someday-about');
        return [
          pageHead(
            'いつかやる',
            wide: frame.wide,
            place: '次の一手',
            titleKey: const Key('someday-title'),
            note: all.isEmpty ? null : '${all.length}件',
            noteKey: const Key('someday-count'),
          ),
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: PhraseText(text, key: Key(key), style: look.noteStyle),
            ),
          ),
          if (stale > 0)
            screenPart('someday-stale', [
              HubLine(
                '$days日以上見直していないもの',
                key: const Key('someday-stale'),
                note: '$stale件',
                semanticLabel: '$days日以上見直していないもの、$stale件。「確認」でまとめて見直す',
                onPressed: () => openConfirm(ConfirmGroup.someday),
              ),
            ], gap: 14),
          for (final g in groups)
            if (g.list.isNotEmpty)
              screenPart(g.name, [
                nextInset(
                  HubSection(g.title, key: Key(g.name), count: g.list.length),
                ),
                const SizedBox(height: 4),
                ...cutList(
                  '${g.name}-list',
                  g.title,
                  g.list,
                  (e, _) => _somedayRow(e, view, frame),
                  // 中身を出している行が畳んだ中にあるときは、その行まで出す。
                  limit: math.max(
                    20,
                    g.list.indexWhere((e) => somedayId(e) == nextPicked) + 1,
                  ),
                  indent: true,
                ),
              ]),
          if (repo.closedIdeas.isNotEmpty)
            screenPart('someday-closed', [
              HubLine(
                RecordTab.shelved.label,
                key: const Key('someday-closed'),
                note: '${repo.closedIdeas.length}件',
                onPressed: () => widget.shell.open(
                  'recent',
                  const HubPlace(
                    find: RecordQuery(tab: RecordTab.shelved),
                    direct: true,
                  ),
                ),
              ),
            ], gap: 14),
        ];
      },
      side: ({required roomy}) => sidePane(
        c.workSwitching ? null : nextPickedRow(),
        today: today,
        roomy: roomy,
        idleLabel: '「いつかやる」の説明',
        idle: _somedayHelp,
      ),
    );
  }

  /// 何も選んでいないときの右の欄。行を押すと何ができるか。
  Widget _somedayHelp() {
    final look = HubLook.of(context);
    HubFact line(String label, String value) => (
      key: null,
      label: label,
      value: value,
      note: null,
      late: false,
      onTap: null,
    );
    return nextStack([
      paneSay('行を押すと、もとのメモと、次の操作がここに出ます。', key: const Key('someday-help')),
      nextInset(
        HubFacts([
          line(
            'いまやる',
            c.workSwitching
                ? 'アイデアを始めたと記録します。'
                : '次の一手に戻します。アイデアは、続けて最初の次の一手を足せます。',
          ),
          line('このまま置く', '見直した日だけを、今日にします。'),
          line('もうやらない', '一覧から外します。もとのメモは残り、元に戻せます。'),
        ]),
      ),
      nextInset(
        PhraseText(
          '休んでいるプロジェクトは、「また始める」「まだ休む」「終わりにする」から選びます。',
          style: look.noteStyle,
        ),
      ),
    ]);
  }

  /// 「いつかやる」の[e]の中身を、右の欄に出すときの名前。項目は「次の一手」の行と同じ名前にして、同じ中身を出す。
  String somedayId(SomedayEntry e) =>
      e.kind == 'item' ? nextItemId(e.scope!, e.id) : 'someday:${e.ref}';

  /// 「いつかやる」の1行。左に種類の印、右に、置いて（見直して）からの長さを出す。長く見直していないものは朱で示す。
  Widget _somedayRow(SomedayEntry e, NextView? view, ColumnFrame frame) {
    final id = somedayId(e),
        key = Key('someday-${digest(e.ref).substring(0, 12)}');
    if (e.kind == 'item' && view != null) {
      if (nextRowById(repo, id) case final row?) {
        return KeyedSubtree(key: key, child: nextRow(row, view));
      }
    }
    final look = HubLook.of(context),
        today = view?.today ?? hubToday(),
        when = somedayWhen(e, today),
        source = _ideaSource(e),
        // 休みにしたときに自分で残した、また始めるときの手がかりか、アイデアのもとのメモ（要約がメモの文のままなら、くり返さない）。
        memo = e.kind == 'project'
            ? repo.statusNoteFor(e.id)?.note.replaceAll('\n', ' / ')
            : source?.text == e.shown
            ? null
            : source?.text,
        found = canOpenSomeday(e),
        note = found ? null : 'いまの一覧に見つかりません。Mac miniの次の反映を待ってください。',
        asked = repo.somedayAsked(e);
    return HubRow(
      key: key,
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: _somedayMark(e)),
      ),
      text: e.shown,
      lines: 4,
      note: note,
      memo: memo,
      memoOwn: e.kind == 'project' || (source?.own ?? true),
      when: when.text,
      wideWhen: true,
      late: when.late,
      sent: asked,
      shape: frame.shape,
      selected: frame.wide && nextPicked == id,
      focusNode: nextLine(id),
      semanticLabel: [
        e.shown,
        when.text,
        ?note,
        if (memo != null) '${e.kind == 'project' ? '手がかり' : 'もとのメモ'}: $memo',
        if (asked) '反映待ち',
      ].join('、'),
      onTap: found ? () => openPane(id, wide: frame.wide) : null,
    );
  }

  /// 種類の印。プロジェクトはその印、AIがまとめたアイデアは藍の点、項目は休んでいる丸。
  Widget _somedayMark(SomedayEntry e) => switch (e.kind) {
    'project' => HubIcon(
      HubIcons.project,
      size: 18,
      color: HubLook.of(context).mute,
    ),
    'idea' => const AiMark(),
    _ => const RingMark(RingState.resting),
  };

  /// アイデア[e]の、もとのメモ。
  NextSource? _ideaSource(SomedayEntry e) {
    final idea = e.kind == 'idea' ? repo.ideaRecord(e.id) : null;
    return idea == null
        ? null
        : nextSource(book.entryOf(idea.id)?.memo?.root.sourceId);
  }

  /// [e]を置いて（最後に見直して）からの長さの、短い言い方。また始めるかを考える日を決めていれば、その日。
  ({String text, bool late}) somedayWhen(SomedayEntry e, String today) {
    if (e.resumeOn case final on?) {
      return e.resumeDue(today)
          ? (text: '見直す日が来ました', late: true)
          : (text: '${nextDate(on, today)}に見直す', late: false);
    }
    final age = e.days(today);
    final (done, since) = e.reviewed != e.since
        ? ('見直した', '見直してから')
        : e.kind == 'project'
        ? ('休みにした', '休んでから')
        : ('置いた', '置いてから');
    return (
      text: age == null
          ? '見直していません'
          : age == 0
          ? '今日$done'
          : '$since$age日',
      late: e.stale(today, repo.intakeFeatures.somedayReviewDays),
    );
  }

  /// 項目[item]の、「いつかやる」の一覧の1件。
  SomedayEntry somedayEntryOf(String scope, NowItemRef item) => SomedayEntry(
    kind: 'item',
    id: item.key,
    title: item.text,
    since: item.somedaySince,
    reviewed: item.somedayReviewed ?? item.somedaySince,
    scope: scope,
    section: item.section,
    label: item.label,
    place: scopeTitle(scope),
  );

  // ---- 選んだものの中身 ----

  /// 休んでいるプロジェクトか、置いたアイデア（[id]は[somedayId]）の、中身と見直す操作。見つからなければnull。
  /// 項目は、「次の一手」の行と同じ中身（[HubNextPane.rowDetail]）の中に、[somedayActions]を出す。
  PaneDetail? somedayDetail(String id, {FocusNode? close}) {
    final entry = repo.somedayEntries
        .where((e) => e.kind != 'item' && somedayId(e) == id)
        .firstOrNull;
    if (entry == null || !canOpenSomeday(entry)) return null;
    final today = hubToday(),
        project = entry.kind == 'project' ? repo.projects[entry.id] : null,
        idea = project == null ? repo.ideaRecord(entry.id) : null,
        source = _ideaSource(entry),
        asked =
            repo.somedayReviewRequestIdFor(entry.kind, entry.id) ??
            (project == null
                ? null
                : repo.projectStatusRequestIdFor(project.id));
    HubFact fact(String label, String day, {bool late = false}) => (
      key: null,
      label: label,
      value: nextDate(day, today),
      note: day.compareTo(today) > 0
          ? null
          : switch (waitingDays(day, today)) {
              0 => '今日',
              final n => '$n日前',
            },
      late: late,
      onTap: null,
    );
    final facts = [
      if (entry.since case final day?)
        fact(project == null ? '置いた日' : '休みにした日', day),
      if (entry.reviewed case final day? when day != entry.since)
        fact('最後に見直した日', day),
      if (entry.resumeOn case final day?)
        fact('また始めるかを考える日', day, late: entry.resumeDue(today)),
    ];
    return (
      id: id,
      label: project == null ? '選んだアイデアの中身と操作' : '休んでいるプロジェクトの様子と操作',
      parts: [
        paneHead(
          mark: _somedayMark(entry),
          text: entry.shown,
          note: project == null ? 'アイデア（AIの要約）' : '休んでいるプロジェクト',
          close: close,
          sources: [
            if (source != null)
              sourceView(source, key: const Key('source-record')),
          ],
        ),
        if (project != null)
          if (closingNote(project, today) case final said?) nextInset(said),
        nextInset(
          asked != null
              ? waitingLine(
                  repo.requestReceived(asked)
                      ? '見直しは、Mac miniが受け取りました。次の反映で変わります。'
                      : '見直しは、まだ反映されていません。',
                  key: const Key('someday-asked'),
                  requestId: asked,
                )
              : somedayActions(entry),
        ),
        if (facts.isNotEmpty) nextInset(HubFacts(facts)),
        nextInset(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              project == null ? 'アイデアを開く' : 'プロジェクトを開く',
              key: const Key('someday-go'),
              onPressed: () => leaveNext(
                () => project == null
                    ? open(idea!.id)
                    : widget.onNavigate('project:${project.id}'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// [e]について決める操作。始める・このまま置く（プロジェクトは、次に見直す日を選べる）・やめる。
  Widget somedayActions(SomedayEntry e) {
    final look = HubLook.of(context),
        today = hubToday(),
        names = somedayNames(e),
        about = clip(e.shown, 60),
        project = e.kind == 'project' ? repo.projects[e.id] : null,
        item = e.kind == 'item' ? currentItem(e.scope!, e.id) : null,
        rests = project != null && repo.intakeFeatures.projectResume,
        seen = !rests && e.reviewed == today,
        free = somedayOpen(e) && c.captureWarning == null;
    // 送ると、ここの操作は消える（下から出る面は、続けて次の行を選べるように閉じる）。送っている間の2回目と、一覧がずれた直後に
    // 押した分は受けない（[decideGroup]）。
    VoidCallback? answer(String said, Future<Object?> Function() send) => !free
        ? null
        : () {
            closeNextSheet == null ? letGoOfPane() : closeNextPane();
            unawaited(decideGroup('someday:${e.ref}', said, about, send));
          };
    return Column(
      key: const Key('someday-actions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    key: const Key('pane-someday-start'),
                    onPressed: answer(
                      project == null ? 'いまやることにした' : names.start,
                      () => startSomeday(e, item, project),
                    ),
                    child: Text(names.start),
                  ),
                  rests
                      ? OutlinedButton(
                          key: const Key('pane-someday-rest'),
                          onPressed: answer('まだ休む', () => restProject(e)),
                          child: const Text('まだ休む'),
                        )
                      : OutlinedButton(
                          key: const Key('pane-someday-keep'),
                          onPressed: seen
                              ? null
                              : answer('このまま置く', () => keepSomeday(e)),
                          child: Text(seen ? '今日見直しました' : 'このまま置く'),
                        ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
              child: Align(
                widthFactor: 1,
                heightFactor: 1,
                child: HubLink(
                  names.drop,
                  key: const Key('pane-someday-drop'),
                  onPressed: answer(names.drop, () => dropSomeday(e, project)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        PhraseText(
          !somedayOpen(e)
              ? 'いまは決められません。Mac miniの次の反映の後に、もう一度開いてください。'
              : rests
              ? '「まだ休む」では、次に見直す日を選べます。'
              : '「このまま置く」は、見直した日だけを今日にします。',
          style: look.noteStyle,
        ),
      ],
    );
  }

  /// 操作に使う今の状態を読めているか（項目一覧やプロジェクトの定義が古い・欠けている間は、決められない）。
  bool somedayOpen(SomedayEntry e) {
    if (!repo.intakeFeatures.someday) return false;
    if (e.kind == 'item') {
      return currentItem(e.scope!, e.id)?.someday ?? false;
    }
    final project = repo.projects[e.id];
    return e.kind == 'project'
        ? project != null &&
              !project.merged &&
              project.lifecycle == 'paused' &&
              project.definitionHash != null
        : repo.ideaRecord(e.id) != null;
  }

  /// 中身を開けるか（見つからないものは開けない）。
  bool canOpenSomeday(SomedayEntry e) => switch (e.kind) {
    'item' => currentItem(e.scope!, e.id) != null,
    'project' => repo.projects[e.id] != null,
    _ => repo.ideaRecord(e.id) != null,
  };

  // ---- 見直す操作 ----

  /// 「いつかやる」の[e]を開く（[canOpenSomeday]のものだけ）。項目は右の欄に、プロジェクトはその画面に、アイデアは記録として出す。
  void openSomeday(SomedayEntry e) => switch (e.kind) {
    'item' => openItem(e.scope!, currentItem(e.scope!, e.id)!),
    'project' => widget.onNavigate('project:${e.id}'),
    _ => open(repo.ideaRecord(e.id)!.id),
  };

  /// 始めた・やめたアイデアが「しまったアイデア」へ移ることの添え書き（対応する本体だけ）。
  String get closedIdeaNote => repo.intakeFeatures.ideaClose
      ? 'アイデアの一覧からも外れ、「記録」の「しまったアイデア」に移ります（戻せます）。'
      : '';

  /// いまやる・また始める。項目は元の欄へ戻し、プロジェクトは進行中にし、アイデアは始めた記録を残して次の一手の追加を開く。
  Future<void> startSomeday(
    SomedayEntry e,
    NowItemRef? item,
    HubProject? project,
  ) async {
    // アイデアを始める記録と、その後に本人が追加するやることは別の依頼。
    final useWork = c.workSwitching;
    bool canAdd() => useWork
        ? c.workActive && c.work.view.can('create')
        : !c.workSwitching && repo.intakeFeatures.actions;
    final (body, ok) = switch (e.kind) {
      'item' => (
        'この項目を元の欄（${e.section == 'open' ? 'まだ決めていないこと' : '次の一手'}）へ戻すよう依頼します。',
        '戻す',
      ),
      'project' => ('このプロジェクトを進行中に戻すよう依頼します。', '進行中にする'),
      _ => (
        'このアイデアを始めたと記録し、「いつかやる」から外すよう依頼します。'
            '${canAdd() ? '続けて最初の次の一手を足せます（足さなくても構いません）。' : ''}$closedIdeaNote',
        'いまやる',
      ),
    };
    if (c.confirmComplete &&
        (!await confirmAction(
              somedayNames(e).start,
              '${e.shown}\n\n$body',
              ok,
            ) ||
            !mounted)) {
      return;
    }
    switch (e.kind) {
      case 'item':
        await somedayRequest(
          () => c.requestItemSomeday(e.scope!, e.id, 'back'),
          '「${clip(e.shown, 40)}」を元の欄へ戻します。',
        );
      case 'project':
        await somedayRequest(
          () =>
              c.requestProjectStatus(e.id, project!.definitionHash!, 'active'),
          '「${clip(e.shown, 40)}」を進行中に戻します。',
        );
      default:
        final saved = await somedayRequest(
          () => c.requestSomedayReview('idea', e.id, 'start'),
          '「${clip(e.shown, 40)}」を始めました。',
        );
        if (!saved || !mounted || !canAdd()) return;
        if (useWork) {
          await addWorkItem(context, c, null, 'task');
        } else {
          await addAction();
        }
    }
  }

  /// このまま置く（見直した日だけを今日にする）。
  Future<void> keepSomeday(SomedayEntry e) => somedayRequest(
    () => e.kind == 'item'
        ? c.requestItemSomeday(e.scope!, e.id, 'keep')
        : c.requestSomedayReview(e.kind, e.id, 'keep'),
    '見直した日を依頼しました。',
  );

  /// もうやらない・終わりにする。項目は「もうやらない」にして外し、アイデアは一覧から外す。プロジェクトは、残っているものの行き先と
  /// 締めのひとことを聞いてから、終わりにする（ほかの画面から終わりにするときと同じ）。
  /// 「確認」の「今回の答え」に残す言葉があれば返す。
  Future<Object?> dropSomeday(SomedayEntry e, HubProject? project) async {
    if (e.kind == 'project') return restOrFinish(project!, 'done');
    final item = e.kind == 'item',
        body = item
            ? 'この項目を「もうやらない」にして外します。もとのメモは残り、外した項目は元に戻せます。'
            : 'このアイデアをやめたと記録し、「いつかやる」から外すよう依頼します。アイデアの記録は残ります。$closedIdeaNote';
    if (c.confirmComplete &&
        (!await confirmAction(
              somedayNames(e).drop,
              '${e.shown}\n\n$body',
              '外す',
            ) ||
            !mounted)) {
      return null;
    }
    return somedayRequest(
      () => item
          ? c.requestItemResolution(
              e.scope!,
              e.id,
              'exclude',
              reason: 'outdated',
            )
          : c.requestSomedayReview('idea', e.id, 'drop'),
      '「${clip(e.shown, 40)}」を外しました。',
      reported: item ? e.shown : null,
    );
  }
}
