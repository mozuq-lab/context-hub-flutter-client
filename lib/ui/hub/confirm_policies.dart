import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/policies.dart';
import '../../core/repository.dart';
import '../../core/review_candidates.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../review_view.dart' show policyNote;
import '../undo.dart';
import 'columns.dart';
import 'confirm_groups.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'session.dart';

/// 「確認」の「方針の候補」。四角で選び、使う場所を決めて、下の帯でまとめて方針にする。残りは、まとめて外せる。
extension HubConfirmPolicies on HubViewState {
  String policyRowId(ReviewCandidate item) => 'policy:${item.id}';

  /// 使う場所に選べるもの（鍵・名前・場所）。メモに書かれていたプロジェクトとAIが推測したプロジェクトを先に、すべてのメモを最後に置く。
  /// 統合したプロジェクトと、一覧と食い違うプロジェクトは選べない。
  List<({String key, String label, AdoptionTarget target})> _places(
    ReviewCandidate item,
  ) {
    final review = repo.review;
    String? source(Object? id) =>
        item.projectSuggestions
                .where((s) => s['projectId'] == id)
                .firstOrNull?['source']
            as String?;
    final places = [
      for (final p in review.projects)
        if (repo.projects[p['id']] case final project? when !project.merged)
          if (AdoptionTarget.project(project.id, p['hash'] as String?)
              case final target when review.targetAvailable(target))
            (
              key: project.id,
              label: switch (source(project.id)) {
                null || 'explicit' => project.title,
                _ => '${project.title}（AIの推測）',
              },
              target: target,
            ),
    ];
    return [
      ...places.where((p) => source(p.key) != null),
      ...places.where((p) => source(p.key) == null),
      (key: '', label: 'すべてのメモ', target: AdoptionTarget.global()),
    ];
  }

  /// 使う場所。選んでいればそれを、なければメモに書かれていた場所を使う。どちらもなければnull。
  AdoptionTarget? _placeOf(
    ReviewCandidate item,
    List<({String key, String label, AdoptionTarget target})> places,
  ) {
    AdoptionTarget? find(String? key) =>
        places.where((p) => p.key == key).firstOrNull?.target;
    if (confirming.places.containsKey(item.id)) {
      return find(confirming.places[item.id]);
    }
    final suggested = item.suggestedTarget;
    return find(suggested?.scope == 'project' ? suggested!.projectId : null) ??
        find(
          item.projectSuggestions
                  .where((s) => s['source'] == 'explicit')
                  .firstOrNull?['projectId']
              as String?,
        );
  }

  List<ReviewCandidate> _ticked(ConfirmGroups groups) => [
    for (final item in groups.policies)
      if (confirming.ticked.contains(item.id)) item,
  ];

  bool get _policySending => nextSending.contains('policy-bar');

  /// [items]を取り入れると何になるか（「方針」「知識」。混ざっているときは「方針・知識」）。
  String _become(Iterable<ReviewCandidate> items) => [
    if (items.any((i) => i.kind != 'knowledge')) '方針',
    if (items.any((i) => i.kind == 'knowledge')) '知識',
  ].join('・');

  List<Widget> policyRows(ConfirmGroups groups, ColumnFrame frame) => [
    for (final (i, item) in groups.policies.indexed)
      _policyRow(item, first: i == 0),
  ];

  Widget _policyRow(ReviewCandidate item, {required bool first}) {
    final look = HubLook.of(context),
        review = repo.review,
        on = confirming.ticked.contains(item.id),
        places = _places(item),
        place = _placeOf(item, places),
        folded = review.policyMembers(item).length,
        source = item.inputIds
            .map((id) => nextSource(id, item: item.claim))
            .nonNulls
            .firstOrNull;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhraseText(item.claim, style: look.rowStyle),
        // 方針の文と同じメモの文は、2回並べない。
        if (source != null && source.text != item.claim)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              source.own ? source.text : 'AIの作業の記録: ${source.text}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: source.own
                  ? look
                        .ownStyle(look.body)
                        .copyWith(color: look.sub, height: 1.6)
                  : look.bodyStyle.copyWith(color: look.sub),
            ),
          ),
        for (final (line, late) in [
          if (item.kind == 'knowledge') ('方針ではなく、AIが参考にする知識になります。', false),
          if (folded > 0) ('ほぼ同じ内容の候補$folded件をまとめています。', false),
          if (review.failedRequestIdFor(item.id) != null)
            ('前の答えは、受け付けられませんでした。もう一度選んでください。', true),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              line,
              style: look.noteStyle.copyWith(color: late ? look.shu : null),
            ),
          ),
      ],
    );
    final key = places
        .where(
          (p) =>
              p.target.scope == place?.scope &&
              p.target.projectId == place?.projectId,
        )
        .firstOrNull
        ?.key;
    final choose = KeyedSubtree(
      // 選んだ場所が使えなくなったら、前の名前を残さず、選び直してもらう。
      key: ValueKey('place-$key-${places.length}'),
      child: DropdownButtonFormField<String>(
        key: Key('policy-place-${item.id}'),
        isExpanded: true,
        isDense: true,
        initialValue: key,
        style: look.bodyStyle,
        hint: Text('選んでください', style: look.bodyStyle.copyWith(color: look.sub)),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 13,
            vertical: look.touch ? 11 : 5,
          ),
          enabledBorder: on && key == null
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(look.r1),
                  borderSide: BorderSide(color: look.shu, width: 1.5),
                )
              : null,
        ),
        items: [
          for (final p in places)
            DropdownMenuItem(
              value: p.key,
              child: Text(p.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _policySending
            ? null
            : (value) => refresh(() {
                if (value != null) confirming.places[item.id] = value;
              }),
      ),
    );
    final picker = Semantics(
      container: true,
      label: '使う場所: ${clip(item.claim, 60)}',
      child: choose,
    );
    final placeName = ExcludeSemantics(
      child: Text('使う場所', style: look.noteStyle),
    );
    // 文字を大きくしているときは、選んだ場所の名前が読めるよう、欄を次の行に全幅で置く。
    final narrow =
        look.touch && MediaQuery.textScalerOf(context).scale(10) / 10 > 1.2;
    final more = HubLink(
      'くわしく',
      key: Key('policy-more-${item.id}'),
      size: look.small,
      color: look.sub,
      semanticLabel: 'くわしく: ${clip(item.claim, 60)}',
      onPressed: () => openReview(item.id),
    );
    return FocusBlock(
      key: ValueKey('entry-${item.id}'),
      child: nextInset(
        Container(
          key: Key('confirm-entry-${item.id}'),
          decoration: first
              ? null
              : BoxDecoration(
                  border: Border(top: BorderSide(color: look.line)),
                ),
          padding: EdgeInsets.fromLTRB(0, first ? 0 : 10, 0, 12),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: _policySending && on ? .45 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HubTap(
                  key: Key('policy-tick-${item.id}'),
                  focusNode: nextLine(policyRowId(item)),
                  radius: 6,
                  checked: on,
                  onTap: _policySending
                      ? null
                      : () => refresh(() {
                          on
                              ? confirming.ticked.remove(item.id)
                              : confirming.ticked.add(item.id);
                          policyDropping = false;
                        }),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: look.touch ? 48 : 34,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 24,
                            height: 26,
                            child: Center(child: SquareMark(on)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: text),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 32, top: 4),
                  child: narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(child: placeName),
                                more,
                              ],
                            ),
                            picker,
                          ],
                        )
                      : Row(
                          children: [
                            placeName,
                            const SizedBox(width: 10),
                            if (look.touch)
                              Expanded(child: picker)
                            else
                              Flexible(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 260,
                                  ),
                                  child: picker,
                                ),
                              ),
                            const SizedBox(width: 14),
                            more,
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 下に付けておく帯。選んだものを方針にするか、残りを候補から外す。
  Widget policyBar(ConfirmGroups groups) {
    // 見せている一覧。押した後に読み直しが終わっても、見せていない候補を一緒に決めない。
    final seen = repo.review;
    final look = HubLook.of(context),
        ticked = _ticked(groups),
        rest = groups.policies.length - ticked.length,
        blocked = _policySending || c.captureWarning != null;
    Widget bar(List<Widget> children) => Wrap(
      spacing: 24,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
    // キーボードで押したら、替わって出るほうに止まる。続けて押した2回目が、確かめを飛ばさないよう、少しの間は受けない。
    final drop = nextLine('policy-drop');
    void sure(bool on) {
      if (!takePress()) return;
      final held = drop.parent?.hasFocus ?? false;
      refresh(() => policyDropping = on);
      if (held) focusNext('policy-drop');
    }

    return NoticeFloor(
      child: PressOnce(
        child: FocusBlock(
          child: Container(
            key: const Key('policy-bar'),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
            padding: EdgeInsets.fromLTRB(0, 14, 0, look.touch ? 12 : 26),
            child: policyDropping && rest > 0
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PhraseText(
                        '反映されたあとは、候補に戻せません。メモは残ります。',
                        key: const Key('policy-drop-note'),
                        style: look.bodyStyle.copyWith(color: look.sub),
                      ),
                      const SizedBox(height: 10),
                      bar([
                        OutlinedButton(
                          key: const Key('policy-drop-sure'),
                          focusNode: drop,
                          onPressed: blocked
                              ? null
                              : () => _dropPolicies(groups, seen),
                          child: Text('$rest件を外す'),
                        ),
                        HubLink(
                          'やめる',
                          key: const Key('policy-drop-cancel'),
                          onPressed: () => sure(false),
                        ),
                      ]),
                    ],
                  )
                : bar([
                    FilledButton(
                      key: const Key('policy-adopt'),
                      onPressed: blocked || ticked.isEmpty
                          ? null
                          : () => _adoptPolicies(seen, ticked),
                      child: Text(
                        ticked.isEmpty
                            ? '方針にするものを選ぶ'
                            : '${ticked.length}件を${_become(ticked)}にする',
                      ),
                    ),
                    if (rest > 0)
                      HubLink(
                        ticked.isEmpty ? '$rest件をぜんぶ外す' : '残り$rest件を外す',
                        key: const Key('policy-drop-rest'),
                        focusNode: drop,
                        onPressed: blocked ? null : () => sure(true),
                      ),
                  ]),
          ),
        ),
      ),
    );
  }

  /// 帯の操作を1回だけ送る。
  Future<void> _send(Future<void> Function(ConfirmSession session) run) async {
    if (nextShifting || !nextSending.add('policy-bar')) return;
    final session = confirming;
    refresh(() {});
    await nextInTurn(() => run(session));
    nextSending.remove('policy-bar');
    if (mounted) refresh(() {});
  }

  /// 選んだ候補を、それぞれの使う場所の方針にする。[seen]は、選んだときに見せていた一覧。
  Future<void> _adoptPolicies(
    ReviewRepository seen,
    List<ReviewCandidate> ticked,
  ) async {
    final chosen = <(ReviewCandidate, AdoptionTarget)>[];
    for (final item in ticked) {
      if (_placeOf(item, _places(item)) case final place?) {
        chosen.add((item, place));
      }
    }
    if (chosen.length < ticked.length) {
      notice(context, '使う場所を選んでいないものが、${ticked.length - chosen.length}件あります。');
      return;
    }
    final what = _become(ticked);
    if (c.confirmComplete &&
        (!await confirmAction(
              '${chosen.length}件を$whatにする',
              [
                chosen.map((e) => '・${clip(e.$1.claim, 80)}').join('\n'),
                [
                  if (what.contains('方針')) '方針にすると、AIがメモを読むときに守ります。',
                  if (what.contains('知識')) '知識にすると、AIが参考にします。',
                  '合わなくなったら、いつでも使うのをやめられます。',
                ].join(),
              ].join('\n\n'),
              '$whatにする',
            ) ||
            !mounted)) {
      return;
    }
    await _send((session) async {
      final folded = {
        for (final (item, _) in chosen)
          item.id: [for (final m in seen.policyMembers(item)) m.id],
      };
      final result = await c.approveReviewCandidates(chosen, seen: seen);
      for (final (item, _) in chosen.reversed) {
        if (!result.sent.containsKey(item.id)) continue;
        session.ticked.remove(item.id);
        session.places.remove(item.id);
        session.answers.insert(
          0,
          ConfirmAnswer('${_become([item])}にした', clip(item.claim, 80), [
            for (final id in [item.id, ...folded[item.id]!])
              ?result.sent[id]?.requestId,
          ]),
        );
      }
      if (mounted) _tell(result, '${result.saved}件を、$whatにしました。');
    });
  }

  /// 選んでいない候補を、まとめて外す。ほぼ同じ内容としてまとめていた候補も、一緒に外す。[seen]は、見せていた一覧。
  Future<void> _dropPolicies(ConfirmGroups groups, ReviewRepository seen) =>
      _send((session) async {
        final rest = [
              for (final item in groups.policies)
                if (!session.ticked.contains(item.id)) item,
            ],
            result = await c.rejectReviewCandidates([
              for (final lead in rest) ...[lead, ...seen.policyMembers(lead)],
            ]);
        policyDropping = false;
        // 「今回の答え」には、送れた候補だけを数える（ほぼ同じ内容としてまとめていた候補は数えない）。
        final dropped = [
          for (final item in rest)
            if (result.sent.containsKey(item.id)) item,
        ];
        if (dropped.isNotEmpty) {
          session.answers.insert(
            0,
            ConfirmAnswer(
              '方針の候補${dropped.length}件を外した',
              dropped.length == 1
                  ? clip(dropped.first.claim, 80)
                  : '「${clip(dropped.first.claim, 40)}」など',
              [for (final r in result.requests) r.requestId],
            ),
          );
        }
        if (mounted) _tell(result, '${rest.length}件を、候補から外しました。メモは残っています。');
      });

  /// まとめて送った結果を案内する。残りがなければ帯は次の描き直しでなくなるので、描き直してから出す（なくなった帯の分だけ、
  /// 案内が浮いたままにならないように）。
  void _tell(BulkReviewResult result, String done) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _say(result, done);
      });

  /// 全部送れたら[done]と「取り消す」、送れなかったものがあれば、その件数と理由。
  void _say(BulkReviewResult result, String done) {
    final problems = [
      if (result.skipped > 0) '見ている間に変わった${result.skipped}件は、送っていません。',
      if (result.failed > 0)
        '${result.failed}件は送れませんでした${result.problem == null ? '' : '（${result.problem}）'}。',
      if (result.unknown) '次の1件は、保存できたか確かめられません。「反映待ち」から確かめてください。',
    ].join();
    if (result.requests.isEmpty) {
      notice(
        context,
        problems.isEmpty ? result.problem ?? '候補が変わったため、送っていません。' : problems,
      );
      return;
    }
    requestNotice(
      context,
      c,
      result.requests.first,
      problems.isEmpty ? done : '${result.requests.length}件を送りました。$problems',
      also: result.requests.sublist(1),
    );
  }

  /// いま有効な方針。押すと、見直す・使うのをやめる画面を開く。
  Widget activePolicyList({double? size}) {
    final look = HubLook.of(context), policies = repo.activePolicies;
    String titleOf(String id) => repo.projects[id]?.title ?? id;
    final ids = [...?policies?.projects.keys]
      ..sort((a, b) => titleOf(a).compareTo(titleOf(b)));
    final all = [
      for (final policy in policies?.global ?? const <ActivePolicy>[])
        (policy: policy, place: 'すべてのメモ'),
      for (final id in ids)
        for (final policy in policies!.of(id))
          (policy: policy, place: titleOf(id)),
    ];
    return FocusBlock(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HubSection(
            'いま有効な方針',
            key: const Key('confirm-policies'),
            size: size,
            count: all.isEmpty ? null : all.length,
          ),
          if (policies == null)
            Text(
              repo.activePoliciesProblem ??
                  ActivePolicies.unreadPoliciesMessage,
              key: const Key('active-policies-unread'),
              style: look.noteStyle,
            )
          else if (all.isEmpty)
            PhraseText(
              'まだありません。方針にすると、ここに並びます。',
              key: const Key('active-policies-empty'),
              style: look.noteStyle,
            )
          else
            for (final (i, (:policy, :place)) in all.indexed)
              _activePolicy(policy, place, first: i == 0),
        ],
      ),
    );
  }

  Widget _activePolicy(
    ActivePolicy policy,
    String place, {
    required bool first,
  }) {
    final look = HubLook.of(context),
        review = repo.review,
        item = review.byId(policy.candidateId),
        note = item == null
            ? ''
            : review.retirementRequestIdFor(item.id) != null
            ? '使うのをやめるよう頼みました（反映待ち）'
            : policyNote(review, item).trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        border: first ? null : Border(top: BorderSide(color: look.line)),
      ),
      child: HubTap(
        key: Key('active-policy-${policy.id}'),
        radius: 6,
        onTap: item == null ? null : () => openReview(item.id),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PhraseText(policy.claim, style: look.bodyStyle),
                Text(
                  [place, if (note.isNotEmpty) note].join('・'),
                  style: look.noteStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
