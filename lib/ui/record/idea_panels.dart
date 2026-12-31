part of '../record_view.dart';

/// 記録の中身の、アイデア（いつかやる・しまう、束ねたアイデアと似ているアイデア）。
extension _RecordIdeas on _RecordDetailState {
  /// この記録のアイデア。アイデアそのものを開いたときは、その記録。
  HubRecord? _ideaOf() => root.pending
      ? null
      : root.kind == 'idea'
      ? root
      : memoLike
      ? RecordBook.of(repo).entryOf(root.id)?.idea
      : null;

  Widget? _ideaPart(HubRecord? idea) {
    if (idea == null) return null;
    final id = idea.sourceId,
        look = HubLook.of(context),
        closed = repo.closedIdeas[id],
        state = closed != null
            ? '${closed.action == 'start' ? '始めたアイデアとして' : ''}しまっています（${nextWritten(closed.on, hubToday())}）。'
            : repo.somedayIdea(id)
            ? '「いつかやる」に置いています。'
            : null,
        group = repo.ideaGroupOf(id),
        similar = repo.similarIdeas(id),
            // 開いた記録がアイデアなら、要約は本文にある。メモと同じ文なら、繰り返さない。
            summary =
            idea.id == root.id ||
                shown.body
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .contains(idea.title.replaceAll(RegExp(r'\s+'), ' '))
            ? null
            : idea.title;
    if (state == null && summary == null && group == null && similar.isEmpty) {
      return null;
    }
    return section('アイデア', key: const Key('record-idea'), [
      if (summary != null)
        inset(
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const AiMark.dot(),
              const SizedBox(width: 8),
              Expanded(child: PhraseText(summary, style: look.bodyStyle)),
            ],
          ),
        ),
      if (state != null)
        inset(
          say(
            state,
            key: Key(closed != null ? 'idea-closed' : 'idea-someday-listed'),
          ),
        ),
      if (group != null)
        ..._ideas('束ねたアイデア', '自分で同じ話と決めたアイデアです。', [
          for (final other in group.ideas)
            if (other != id)
              (
                id: other,
                note: [
                  if (other == group.representative) '代表（もとのメモが最も新しい）',
                  if (!group.linksDirectly(id, other)) '別のアイデアを通して束ねています',
                ].join('・'),
                apart: group.linksDirectly(id, other) ? '束から外す' : null,
                bundle: false,
              ),
        ], me: id),
      if (similar.isNotEmpty)
        ..._ideas('似ているアイデア', '文字の重なりから見つけた候補です（AIは使っていません）。', [
          for (final s in similar)
            (id: s.other(id), note: '', apart: '別の話', bundle: true),
        ], me: id),
    ]);
  }

  /// 束ねたアイデア・似ているアイデアの並び。
  List<Widget> _ideas(
    String title,
    String note,
    List<({String id, String note, String? apart, bool bundle})> ideas, {
    required String me,
  }) => [
    inset(
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: say('$title ${ideas.length}件。$note'),
      ),
    ),
    for (final other in ideas)
      if (repo.ideaRecord(other.id) case final record?)
        inset(
          Padding(
            key: Key('idea-related-${other.id}'),
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _recordLine(record, name: 'アイデア'),
                if (other.note.isNotEmpty) say(other.note),
                if (repo.ideaLinkRequestIdFor(me, other.id) case final request?)
                  WaitingLine('頼みました（反映待ち）', controller: c, requestId: request)
                else
                  Wrap(
                    spacing: 20,
                    children: [
                      if (other.bundle)
                        HubLink(
                          '同じ話として束ねる',
                          key: Key('idea-link-${other.id}'),
                          size: HubLook.of(context).small,
                          semanticLabel: '同じ話として束ねる: ${record.title}',
                          onPressed: busy
                              ? null
                              : () => sendIdeaLink(
                                  context,
                                  c,
                                  me,
                                  other.id,
                                  'link',
                                ),
                        ),
                      if (other.apart case final apart?)
                        HubLink(
                          apart,
                          key: Key('idea-separate-${other.id}'),
                          size: HubLook.of(context).small,
                          semanticLabel: '$apart: ${record.title}',
                          onPressed: busy
                              ? null
                              : () => sendIdeaLink(
                                  context,
                                  c,
                                  me,
                                  other.id,
                                  'separate',
                                ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
  ];

  /// 「ほか」に並べる、アイデアの操作。本体の一覧がまだないときは、置いてあるか・しまってあるか分からないので出さない。
  List<HubChoice> _ideaChoices(HubRecord? idea) {
    if (idea == null || !repo.intakeFeatures.someday) return const [];
    final id = idea.sourceId,
        closed = repo.closedIdeas[id] != null,
        placed = repo.somedayIdea(id),
        closable = repo.intakeFeatures.ideaClose;
    if (repo.somedayReviewRequestIdFor('idea', id) != null ||
        !closed && !placed && repo.somedayGeneratedAt == null) {
      return const [];
    }
    return [
      if (!closed && !placed)
        (
          key: const Key('idea-someday'),
          label: '「いつかやる」に置く',
          onPressed: busy
              ? null
              : () => sendIdeaSomeday(context, c, id, idea.title),
        ),
      if (closable)
        (
          key: Key(closed ? 'idea-reopen' : 'idea-close'),
          label: closed ? 'アイデアの一覧へ戻す' : 'しまう',
          onPressed: busy
              ? null
              : () => sendIdeaClose(
                  context,
                  c,
                  id,
                  idea.title,
                  closed ? 'reopen' : 'drop',
                ),
        ),
    ];
  }
}

/// アイデアを「いつかやる」に置く依頼。置くかは本人が決め、AIは置かない。
Future<void> sendIdeaSomeday(
  BuildContext context,
  HubController c,
  String ideaId,
  String title,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      title: const Text('「いつかやる」に置く'),
      onClose: () => Navigator.pop(dialog, false),
      content: DialogScroll(
        child: Text(
          '「$title」を、今は取り組まないアイデアとして「いつかやる」に置くよう依頼します。「いつかやる」の画面で、ほかの項目と一緒に見直せます。アイデアと元のメモは変わりません。',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('idea-someday-confirm'),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('置く'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final to = NoticeTarget(context);
  try {
    final result = await c.requestSomedayReview('idea', ideaId, 'add');
    to.show(
      (at) => requestNotice(
        at,
        c,
        result,
        '「いつかやる」に置く依頼を保存しました。Mac miniで処理されると反映されます。',
      ),
    );
  } catch (e) {
    to.failure(e);
  }
}

/// アイデアをしまう（[action]がdrop）・しまったアイデアを一覧へ戻す（reopen）依頼。しまうかは本人が決め、AIはしまわない。
Future<void> sendIdeaClose(
  BuildContext context,
  HubController c,
  String ideaId,
  String title,
  String action,
) async {
  final reopening = action == 'reopen';
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      title: Text(reopening ? 'アイデアの一覧へ戻す' : 'アイデアをしまう'),
      onClose: () => Navigator.pop(dialog, false),
      content: DialogScroll(
        child: Text(
          reopening
              ? '「$title」を、アイデアの一覧へ戻すよう依頼します。「いつかやる」には置きません。'
              : '「$title」をアイデアの一覧から外し、「しまったアイデア」に移すよう依頼します。アイデアと元のメモは変わらず、検索では見つかります。「記録」の「絞り込み」の「しまったアイデア」から、いつでも戻せます。',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('idea-close-confirm'),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(reopening ? '戻す' : 'しまう'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final to = NoticeTarget(context);
  try {
    final result = await c.requestSomedayReview('idea', ideaId, action);
    to.show(
      (at) => requestNotice(
        at,
        c,
        result,
        '${reopening ? '一覧へ戻す' : 'しまう'}依頼を保存しました。Mac miniで処理されると反映されます。',
      ),
    );
  } catch (e) {
    to.failure(e);
  }
}

/// 似ているアイデアの組を束ねる・別の話にする依頼を、確認してから保存する。
Future<void> sendIdeaLink(
  BuildContext context,
  HubController c,
  String me,
  String other,
  String action,
) async {
  final repo = c.repository;
  // 確認の画面に出す時点の内容を覚えておき、確認の間に変わっていれば依頼しない。
  final seenMe = c.ideaSeenHash(me), seenOther = c.ideaSeenHash(other);
  if (seenMe == null || seenOther == null) {
    notice(context, 'アイデアが見つかりません。読み直して確かめてください。');
    return;
  }
  final title = repo?.ideaRecord(other)?.title ?? other;
  final linked = repo?.ideaGroupOf(me)?.linksDirectly(me, other) ?? false;
  final (heading, body, verb) = action == 'link'
      ? ('同じ話として束ねる', '「$title」と同じ話として束ねるよう依頼します。アイデアと元のメモは変わりません。', '束ねる')
      : linked
      ? ('束から外す', '「$title」との束ねを外すよう依頼します。次からは似ているアイデアの候補にも出しません。', '外す')
      : ('別の話にする', '「$title」とは別の話として、次から候補に出さないよう依頼します。', '別の話にする');
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      title: Text(heading),
      onClose: () => Navigator.pop(dialog, false),
      content: DialogScroll(child: Text('$body依頼は保存され、Mac miniで処理されると反映されます。')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('idea-link-confirm'),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(verb),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final to = NoticeTarget(context);
  try {
    final result = await c.requestIdeaLink(
      me,
      other,
      action,
      seenA: seenMe,
      seenB: seenOther,
    );
    to.show(
      (at) => requestNotice(at, c, result, '依頼を保存しました。Mac miniで処理されると反映されます。'),
    );
  } catch (e) {
    to.failure(e);
  }
}
