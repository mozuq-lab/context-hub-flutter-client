import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart';
import '../../core/reflection.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../../storage/draft_store.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/facts.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../notice.dart';
import '../shell/sync_panel.dart';
import '../undo.dart';
import '../withdraw.dart';
import '../write_end.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'project_pane.dart';
import 'records_page.dart';
import 'screen_head.dart';
import 'session.dart';

/// 送ったものの行と、同じ依頼を取り消した行の、名前を分ける印。
const _gone = ':gone';

/// 「送ったものの一覧」（保存したものが、Mac miniに受け取られて反映されるまでの様子と、取り消し）。
extension HubIntake on HubViewState {
  /// 一覧の画面。手当てが要るもの・待っているもの・取り消したものを先に出し、受け取られたものは新しい順に続ける。
  /// 取り消す・片付ける・元に戻す操作は、行を押した先（[intakeDetail]）に置く。
  Widget intakeScreen(List<Widget> notices) {
    final sent = sentRequests(repo),
        here = {for (final s in repo.intake) s.id},
        trouble = sent.where(_troubled).toList(),
        waiting = [
          for (final s in sent)
            if (s.state == 'waiting') s,
        ],
        taken = [
          for (final s in sent)
            if (_taken(s)) s,
        ],
        // 依頼のファイルが残っているものは、まだ取り消せていないので、待っているもののほうに出す。先に受け取られていたものは、残っていても
        // 出す（左下の「反映待ち」から、確かめに来る）。
        gone = [
          for (final w in c.withdrawnRequests.reversed)
            if (!here.contains(w.requestId) || c.withdrawnTooLate(w)) w,
        ];
    return columns(
      at: 'intake',
      rows: [
        for (final s in [...trouble, ...waiting]) _sentId(s),
        for (final w in gone) _goneId(w, here),
        for (final s in taken) _sentId(s),
      ],
      notices: notices,
      middle: (frame) => [
        pageHead(
          '送ったものの一覧',
          wide: frame.wide,
          place: '反映待ち',
          titleKey: const Key('intake-title'),
        ),
        nextInset(_intakeNow()),
        for (final result in c.pending) _intakeNote(_unsure(result), top: 14),
        if (sent.isEmpty && gone.isEmpty && c.pending.isEmpty)
          _intakeNote(
            PhraseText(
              'まだ何も送っていません。メモを書いたり、やることを片付けたりすると、ここに並びます。',
              key: const Key('intake-empty'),
              style: HubLook.of(context).noteStyle,
            ),
            top: 18,
          ),
        // 手当てが要るものと待っているものは、たまっていても見落とさないよう、多めに出す。
        ?_sentPart('intake-trouble', 'うまくいかなかったもの', trouble, frame, first: 50),
        ?_sentPart('intake-waiting', '反映待ち', waiting, frame, first: 50),
        if (gone.isNotEmpty)
          screenPart('intake-withdrawn', [
            _intakeHead('intake-withdrawn', '取り消した依頼', gone.length),
            ...cutList(
              'intake-withdrawn-list',
              '取り消した依頼',
              gone,
              (w, _) => _goneRow(w, _goneId(w, here), frame),
              // 間に合わなかったものは、畳まない。
              limit: math.max(5, gone.lastIndexWhere(c.withdrawnTooLate) + 1),
              indent: true,
            ),
          ]),
        ?_sentPart('intake-taken', '受け取られたもの', taken, frame, first: 20),
        // 本体が古い依頼を自動でまとめる設定なら、一覧から消えることを先に知らせる。
        if (repo.intakeFeatures.archiveAfterDays case final days?
            when taken.isNotEmpty)
          _intakeNote(
            PhraseText(
              '受け取られてから$days日を過ぎたものは、この一覧から消えます。反映した内容は残ります。',
              key: const Key('intake-archive-note'),
              style: HubLook.of(context).noteStyle,
            ),
            top: 14,
          ),
      ],
      side: ({required roomy}) => sidePane(
        null,
        today: hubToday(),
        roomy: roomy,
        idleLabel: '「送ったものの一覧」の説明',
        idle: _intakeHelp,
      ),
    );
  }

  /// 送ったものの1つのまとまり（[first]件まで。続きは押して出す）。1件もなければnull。
  Widget? _sentPart(
    String name,
    String title,
    List<IntakeStatus> list,
    ColumnFrame frame, {
    required int first,
  }) => list.isEmpty
      ? null
      : screenPart(name, [
          _intakeHead(name, title, list.length),
          for (final s in list.take(listLimit(name, first))) _sentRow(s, frame),
          ?moreLine(
            name,
            list.length,
            (i) => _sentId(list[i]),
            key: Key('$name-more'),
            title: '$titleの',
            first: first,
          ),
        ]);

  Widget _intakeNote(Widget child, {required double top}) => nextInset(
    Padding(
      padding: EdgeInsets.only(top: top),
      child: child,
    ),
  );

  /// 反映の様子の説明と、最後に反映した時刻。
  Widget _intakeNow() {
    final look = HubLook.of(context), now = c.reflection;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhraseText(
            reflectionWords(c),
            key: const Key('intake-now'),
            style: look.noteStyle.copyWith(color: now.stuck ? look.shu : null),
          ),
          Wrap(
            spacing: 14,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (now.last case final last?)
                Text(
                  '最後の反映は、${compactTime(last)}です。',
                  key: const Key('intake-last'),
                  style: look.noteStyle,
                ),
              HubLink(
                c.loading ? '読み込んでいます…' : 'いま読み直す',
                key: const Key('intake-reload'),
                size: look.small,
                onPressed: c.loading || c.saving
                    ? null
                    : () => guarded(context, c.reload),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _intakeHead(String name, String title, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: nextInset(HubSection(title, key: Key(name), count: count)),
  );

  /// 何も選んでいないときの右の欄。行を押すと何ができるか。
  Widget _intakeHelp() {
    HubFact line(String label, String value) => (
      key: null,
      label: label,
      value: value,
      note: null,
      late: false,
      onTap: null,
    );
    return nextStack([
      paneSay('行を押すと、送った文の全部と、いまできることがここに出ます。', key: const Key('intake-help')),
      nextInset(
        HubFacts([
          line('反映待ち', 'Mac miniが受け取る前です。この端末から送ったものは、取り消せます。'),
          line('受け取られた', '取り消せません。「元に戻す」が出るものは、送る前に戻せます。'),
          line('取り消した', '$withdrawnKeepDays日の間、ここに残ります。先に受け取られていたら、そう示します。'),
        ]),
      ),
    ]);
  }

  /// Mac miniが受け取ったか。
  bool _taken(IntakeStatus s) =>
      s.state == 'accepted' || s.state == 'organized';

  /// うまくいかなかったか（受け付けられない・AIが読めない・同期の競合・様子が分からない）。
  bool _troubled(IntakeStatus s) => s.state != 'waiting' && !_taken(s);

  // ---- 行 ----

  /// 送ったもの1件の、行と右の欄での名前。取り消すと、同じ名前のまま、取り消した依頼の行と中身に替わる。
  String _sentId(IntakeStatus s) => 'intake:${s.id}';

  /// 取り消した依頼の名前。依頼のファイルが残っていて、送ったもの（[here]）の行もある間は、名前を分ける。
  String _goneId(WithdrawnRequest w, Set<String> here) =>
      'intake:${w.requestId}${here.contains(w.requestId) ? _gone : ''}';

  /// 時刻は、広い画面では右の列に、狭い画面では文の下に出す。
  HubRowShape _intakeShape(ColumnFrame frame) =>
      frame.shape == HubRowShape.columns ? frame.shape : HubRowShape.below;

  Widget _intakeMark(Widget child) => SizedBox.fromSize(
    size: HubLook.of(context).ringBox,
    child: Center(child: child),
  );

  Widget _stateMark(IntakeStatus s) {
    final look = HubLook.of(context);
    return _troubled(s)
        ? const AlertMark()
        : _taken(s)
        ? HubIcon(HubIcons.check, size: 18, color: look.mute)
        : HubIcon(HubIcons.up, size: 16, color: look.sub);
  }

  /// 送ったもの1件の行。まとまりの名前だけでは分からない様子は、文の下に添える。
  Widget _sentRow(IntakeStatus s, ColumnFrame frame) {
    final id = _sentId(s), waiting = s.state == 'waiting';
    final (:text, :kind) = intakeParts(s);
    final when = compactTime(s.at),
        note = [
          ?kind,
          if (waiting && _leaving(s))
            '取り消し中'
          else if (waiting && sentUnsure(c, s))
            '保存を確かめていません'
          else if (waiting && !sentHere(c, s))
            'ほかの端末から',
          if (_troubled(s)) intakeStatusLabel(s),
        ].join('・');
    return HubRow(
      key: Key('intake-row-${s.id}'),
      mark: _intakeMark(_stateMark(s)),
      text: text,
      lines: 3,
      note: note.isEmpty ? null : note,
      when: when,
      wideWhen: true,
      shape: _intakeShape(frame),
      selected: frame.wide && nextPicked == id,
      focusNode: nextLine(id),
      semanticLabel: [
        text,
        if (note.isNotEmpty) note,
        if (!_troubled(s)) intakeStatusLabel(s),
        when,
      ].join('、'),
      onTap: () => openPane(id, wide: frame.wide),
    );
  }

  /// 取り消したのに、依頼のファイルがまだ残っているか。
  bool _leaving(IntakeStatus s) =>
      c.withdrawnRequests.any((w) => w.requestId == s.id);

  /// この端末で取り消した依頼の行。
  Widget _goneRow(WithdrawnRequest w, String id, ColumnFrame frame) {
    final late = c.withdrawnTooLate(w),
        note = late ? '取り消しが間に合いませんでした' : null,
        when = compactTime(w.at);
    return HubRow(
      key: Key('withdrawn-${w.requestId}'),
      mark: _intakeMark(_goneMark(late: late)),
      text: w.title,
      lines: 3,
      note: note,
      when: when,
      wideWhen: true,
      shape: _intakeShape(frame),
      selected: frame.wide && nextPicked == id,
      focusNode: nextLine(id),
      semanticLabel: [w.title, note ?? '取り消しました', when].join('、'),
      onTap: () => openPane(id, wide: frame.wide),
    );
  }

  Widget _goneMark({required bool late}) => late
      ? const AlertMark()
      : HubIcon(HubIcons.close, size: 16, color: HubLook.of(context).mute);

  // ---- 選んだものの中身 ----

  /// 送ったもの（[id]は行の名前）の中身と、いまできること。取り消したものは、取り消した依頼として出す。見つからなければnull。
  PaneDetail? intakeDetail(String id, {FocusNode? close}) {
    final late = id.endsWith(_gone),
        request = id.substring(
          id.indexOf(':') + 1,
          late ? id.length - _gone.length : null,
        );
    if (!late) {
      final status = repo.intake.where((s) => s.id == request).firstOrNull;
      if (status != null) return _sentDetail(id, status, close: close);
    }
    final gone = c.withdrawnRequests
        .where((w) => w.requestId == request)
        .lastOrNull;
    return gone == null ? null : _goneDetail(id, gone, close: close);
  }

  PaneDetail _sentDetail(String id, IntakeStatus s, {FocusNode? close}) {
    final look = HubLook.of(context);
    final (:text, :kind) = intakeParts(s);
    final words = repo.sentWords(s),
        whole = words.isNotEmpty && words != text,
            // 書いた文の頭が題になっているときは、同じ文を2度並べないよう、題を何の依頼かに替える。
            headed =
            whole && readableTitle(words) == text,
        when = compactTime(s.at),
        record = repo.inputOfRequest(s.id),
        now = c.reflection,
            // 手当ての入口が「確認」の先頭にあるもの。
            asked =
            now.refused.any((r) => r.id == s.id) ||
            record != null &&
                now.unread.any((m) => m.sourceId == record.sourceId),
        way = repo.reversalOf(s.id)?.state,
        said = [_sentWords(s, record), ?_reversalWords(way)].join('\n');
    return (
      id: id,
      label: '送ったものの中身と操作',
      parts: [
        paneHead(
          mark: _stateMark(s),
          text: headed ? kind ?? 'メモ' : text,
          own: !headed && kind == null && s.operation == 'capture',
          note: headed ? when : '${kind ?? 'メモ'}・$when',
          close: close,
        ),
        // 行には文の初めしか入らないので、書いた文は、ここで全部を読めるようにする。
        if (whole)
          nextInset(
            SelectableText(
              words,
              key: const Key('intake-words'),
              style: look.ownStyle(
                !headed
                    ? look.row
                    : words.length > 160
                    ? look.large
                    : look.title,
              ),
            ),
          ),
        nextInset(
          _troubled(s)
              ? HubNote(
                  key: const Key('intake-state'),
                  late: true,
                  children: [
                    Text(
                      '${intakeStatusLabel(s)}。',
                      style: look.bodyStyle.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    PhraseText(said, style: look.bodyStyle),
                    if (asked)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: HubLink(
                          '「確認」を開く',
                          key: const Key('intake-confirm'),
                          onPressed: () => leaveNext(
                            () => widget.shell.open(
                              'review',
                              const HubPlace(failures: true),
                            ),
                          ),
                        ),
                      ),
                  ],
                )
              : Column(
                  key: const Key('intake-state'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('${intakeStatusLabel(s)}。', style: look.bodyStyle),
                    PhraseText(said, style: look.noteStyle),
                  ],
                ),
        ),
        if (c.canWithdraw(s))
          _button(withdrawVerb(s), Key('withdraw-${s.id}'), () async {
            final done = await withdrawOne(context, c, s);
            // 下から出る面は、用が済んだら閉じる（右の欄は、取り消した依頼の中身に替わる）。
            if (done && closeNextSheet != null && nextPicked == id) {
              closeNextPane();
            }
          })
        else if (way == ReversalState.ready)
          _button(
            '元に戻す',
            Key('reverse-${s.id}'),
            () => reverseAnswer(
              context,
              c,
              [s.id],
              text,
              vault: c.location?.identity,
            ),
          ),
        if (record != null && repo.records.containsKey(record.id))
          nextInset(
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                '届いた記録を開く',
                key: const Key('intake-record'),
                onPressed: () => leaveNext(() => open(record.id)),
              ),
            ),
          ),
        nextInset(_idText(s.id, key: const Key('intake-request'))),
      ],
    );
  }

  /// [s]がいまどうなっていて、次に何が起きるか（何をすればよいか）。[record]は、届いた原文。
  String _sentWords(IntakeStatus s, HubRecord? record) {
    final retrying =
            record != null &&
            !repo.organizeSkipped(record.sourceId) &&
            (repo.organizeAwaited(record.sourceId) ||
                repo.organizeRetryRequestIdFor(record.sourceId) != null ||
                repo.organizeSkipRequestIdFor(record.sourceId) != null),
        skipped = record != null && repo.organizeSkipped(record.sourceId),
        again = record == null
            ? null
            : repo.organizeAutoRetryAt(record.sourceId),
        now = s.detail.isNotEmpty
            ? s.detail
            : switch (s.state) {
                'waiting' when _leaving(s) =>
                  c.canWithdraw(s)
                      ? '取り消したはずの依頼のファイルが、まだ残っています。もう一度「取り消す」を押してください。'
                      : '取り消したはずの依頼のファイルが、まだ残っています。同期が終わるのを待って、読み直してください。',
                'waiting' when sentUnsure(c, s) =>
                  'この端末に保存できたか、まだ確かめていません。一覧の上の「同じ操作を確認」を押してください。',
                'waiting' when c.canWithdraw(s) =>
                  'この端末に保存してあります。Mac miniが次に動いたときに受け取ります。それまでは、取り消せます。',
                'waiting' when !sentHere(c, s) =>
                  'この端末から送ったものではないので、ここからは取り消せません。',
                'waiting' => 'この端末に保存してあります。Mac miniが次に動いたときに受け取ります。',
                'accepted' || 'failed' when skipped => 'AIに読ませないことにしてあります。',
                'accepted' when record != null && record.status == 'waiting' =>
                  'AIの読み取りは、これからです。',
                'accepted' => '次の反映で、一覧に載ります。',
                'organized' => 'AIが読み取って、一覧に載せました。',
                'failed' when retrying => 'もう一度読んでもらうよう、頼んであります。次に動いたときに読みます。',
                'failed' when again != null =>
                  'AIが、まだ読めていません。時間をおいて、自動でもう一度読みます。',
                'rejected' => 'Mac miniが、この依頼を読めませんでした。',
                'conflict' => '受け取った記録と、この端末にある依頼が食い違っています。',
                _ => '',
              },
        next = (retrying || skipped || again != null) && s.state == 'failed'
            ? null
            : intakeNextStep(
                s,
                removable: c.canWithdraw(s),
                reread: repo.intakeFeatures.organizeRetry,
              );
    return [if (now.isNotEmpty) now, ?next].join('\n');
  }

  /// 受け取られた答えを、元に戻せるか。
  String? _reversalWords(ReversalState? state) => switch (state) {
    ReversalState.waiting => '反映されると、ここから元に戻せます。',
    ReversalState.ready => '「元に戻す」で、送る前に戻せます。',
    ReversalState.sent => '元に戻す依頼を送ってあります（反映待ち）。',
    ReversalState.back => 'いまは、もう元に戻っています。',
    _ => null,
  };

  PaneDetail _goneDetail(String id, WithdrawnRequest w, {FocusNode? close}) {
    final look = HubLook.of(context),
        late = c.withdrawnTooLate(w),
        way = late ? repo.reversalOf(w.requestId)?.state : null,
        said = !late
            ? 'Mac miniが先に受け取っていたら、「取り消しが間に合いませんでした」と、ここに示します。'
            : 'Mac miniが、先に受け取っていました。'
                  '${_reversalWords(way) ?? '編集・元に戻す・外すなど、その依頼に合う逆の操作をしてください。'}';
    return (
      id: id,
      label: '取り消した依頼の中身と操作',
      parts: [
        paneHead(
          mark: _goneMark(late: late),
          text: w.title,
          note: '${compactTime(w.at)}に取り消した',
          close: close,
        ),
        nextInset(
          late
              ? HubNote(
                  key: const Key('intake-state'),
                  late: true,
                  children: [
                    Text(
                      '取り消しが間に合いませんでした。',
                      style: look.bodyStyle.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    PhraseText(said, style: look.bodyStyle),
                  ],
                )
              : PhraseText(
                  said,
                  key: const Key('intake-state'),
                  style: look.noteStyle,
                ),
        ),
        if (way == ReversalState.ready)
          _button(
            '元に戻す',
            Key('reverse-${w.requestId}'),
            () => reverseAnswer(
              context,
              c,
              [w.requestId],
              titleParts(w.title).text,
              vault: c.location?.identity,
            ),
          ),
        nextInset(_idText(w.requestId, key: const Key('intake-request'))),
      ],
    );
  }

  Widget _button(String text, Key key, Future<void> Function() run) =>
      nextInset(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: key,
            onPressed: busy ? null : () => unawaited(run()),
            child: Text(text),
          ),
        ),
      );

  /// 依頼のID（うまくいかないときに、Mac miniの記録と突き合わせるため）。
  Widget _idText(String id, {Key? key}) {
    final look = HubLook.of(context);
    return SelectableText(
      id,
      key: key,
      style: look.numberStyle.copyWith(color: look.mute),
    );
  }

  // ---- 保存を確かめていない操作 ----

  /// 保存を確かめていない操作。確かめ直すか、依頼のファイルがないと確かめられていれば、破棄できる。
  Widget _unsure(CaptureResult result) {
    final look = HubLook.of(context), missing = result.missing;
    return HubNote(
      key: Key('pending-${result.requestId}'),
      late: true,
      children: [
        Text(
          missing ? '保存できていない操作' : '保存を確かめていない操作',
          style: look.bodyStyle.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        PhraseText(
          '${unsureName(result)}です。${missing ? '${unsavedReason(result)}${_discarding(result)}' : '「同じ操作を確認」を押すと、この端末に保存できたかを確かめます。送り直しはしません。'}',
          key: missing ? Key('pending-missing-${result.requestId}') : null,
          style: look.bodyStyle,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 18,
          runSpacing: 4,
          children: [
            HubLink(
              '同じ操作を確認',
              key: Key('pending-confirm-${result.requestId}'),
              onPressed: c.saving ? null : () => _confirmSaved(result),
            ),
            // 依頼のファイルがないと確かめられた操作は、確認を繰り返しても進まないので、破棄できるようにする。
            if (missing)
              HubLink(
                'この操作を破棄する',
                key: Key('pending-discard-${result.requestId}'),
                onPressed: c.saving ? null : () => discardPending(result),
              ),
          ],
        ),
        const SizedBox(height: 6),
        _idText(result.requestId),
      ],
    );
  }

  Future<void> _confirmSaved(CaptureResult result) async {
    try {
      final r = await c.confirm(result.operationId);
      told.say(
        r.saved
            ? 'この端末に保存されています。'
            : r.missing
            ? 'Inputに依頼のファイルがありません。この操作を破棄すると、送り直せます。'
            : 'まだ保存を確かめられません。少し待ってから、もう一度「同じ操作を確認」を押してください。',
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 保存を確かめていない操作の名前。依頼のファイルを読めていれば何の依頼か、なければ操作した日時。
  String unsureName(CaptureResult result) {
    final status = repo.intake
            .where((s) => s.id == result.requestId)
            .firstOrNull,
        at = result.occurredAt;
    return [
      if (at != null) '${compactTime(at)}の操作' else '前の操作',
      if (status != null) '（${status.title}）',
    ].join();
  }

  /// 保存できていない操作を破棄すると、どうなるか。
  String _discarding(CaptureResult result) => !c.preferenceRequest(result)
      ? '破棄すると、ほかの操作をまた保存できるようになり、同じ内容を送り直せます。'
      : '好みや今日の3つをほかの端末とそろえる依頼です。残っていても、ほかの操作は保存できます。'
            '${c.preferenceSyncEnabled ? '破棄すると、アプリがあとで送り直します。' : 'そろえるのはやめているので、破棄しても送り直しません。'}';

  /// 保存できていない操作（Inputに依頼のファイルがないと確かめられたもの）を破棄する。
  Future<void> discardPending(CaptureResult result) async {
    final preference = c.preferenceRequest(result),
        resent = preference && c.preferenceSyncEnabled,
        draft = await c.drafts.ofOperation(result.operationId),
        left = switch (draft) {
          null when !c.keepsWritten(result.operationId) => '',
          // 話ごとに分けて送る途中で、確かめずに先へ進んだ話。
          null when c.keepsWritten<WritingDraft>(result.operationId) =>
            '書いた文は、「書く」に戻します。',
          (text: false, kind: _) => '書いた文は、この端末に残っていません。',
          (text: true, kind: 'memo' || 'lines') => '書いた文は、「書く」に残っています。',
          (text: true, kind: 'refused') => '書き直した文は、「確認」の「書き直す」に残っています。',
          _ => '書いた文は残っています。同じところをもう一度開くと、続きから書けます。',
        };
    if (!mounted ||
        !await confirmAction(
          '保存できていない操作を破棄する',
          '${unsureName(result)}です。${unsavedReason(result)}\n\n'
              '${resent
                  ? '好みや今日の3つをほかの端末とそろえる依頼なので、破棄すると、アプリがあとで送り直します。'
                  : preference
                  ? '好みや今日の3つをほかの端末とそろえる依頼です。そろえるのはやめているので、破棄しても送り直しません。'
                  : '破棄すると、ほかの操作をまた保存できるようになります。'}破棄で変わるのはこの端末の記録だけで、Vaultのファイルは消しません。'
              '${preference ? '' : '同じ内容は、もう一度操作して送り直してください。$left'}',
          '破棄する',
        ) ||
        !mounted) {
      return;
    }
    final vault = c.location?.identity;
    try {
      await c.discardPending(result.operationId);
      final part = c.takeWrittenOf<WritingDraft>(result.operationId);
      told.say(
        part != null
            ? '操作を破棄しました。${await putBackWriting(c, vault: vault, key: c.draftKey(), draft: part, place: '書く')}'
            : resent
            ? '操作を破棄しました。アプリがあとで送り直します。'
            : preference
            ? '操作を破棄しました。'
            : '操作を破棄しました。必要なら、もう一度操作してください。',
      );
    } catch (e) {
      tellFailure(e);
    }
  }
}
