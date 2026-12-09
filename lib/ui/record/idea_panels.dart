part of '../record_view.dart';

/// 記録の画面の、アイデアの欄（いつかやる・しまう、似ているアイデアと束ねたアイデア）。
extension _RecordIdeaPanels on RecordView {
  /// アイデアを「いつかやる」に置く操作。置いてあれば、そう示す（見直しは「いつかやる」の画面で行う）。
  Widget ideaSomedayPanel(BuildContext context) {
    final repo = controller.repository;
    final id = record.sourceId;
    if (repo == null || !repo.intakeFeatures.someday) {
      return const SizedBox.shrink();
    }
    final busy = controller.saving || controller.loading;
    final canClose = repo.intakeFeatures.ideaClose;
    // しまう。アイデアの一覧から外す（メモと検索は変わらず、戻せる）。
    Widget closeButton() => TextButton.icon(
      key: const Key('idea-close'),
      onPressed: busy
          ? null
          : () => sendIdeaClose(context, controller, id, record.title, 'drop'),
      icon: const Icon(Icons.archive_outlined, size: 18),
      label: const Text('しまう'),
    );
    final Widget child;
    final closed = repo.closedIdeas[id];
    if (repo.somedayReviewRequestIdFor('idea', id) != null) {
      child = Text('このアイデアへの依頼を保存済み（反映待ち）', style: noteStyle(context));
    } else if (closed != null) {
      child = Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${closed.action == 'start' ? '始めたアイデアとして' : ''}しまっています（${closed.on}）。アイデアの一覧には出ません。',
            key: const Key('idea-closed'),
            style: const TextStyle(fontSize: 12),
          ),
          if (canClose)
            OutlinedButton.icon(
              key: const Key('idea-reopen'),
              onPressed: busy
                  ? null
                  : () => sendIdeaClose(
                      context,
                      controller,
                      id,
                      record.title,
                      'reopen',
                    ),
              icon: const Icon(Icons.unarchive_outlined, size: 18),
              label: const Text('一覧へ戻す'),
            ),
        ],
      );
    } else if (repo.somedayIdea(id)) {
      child = Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            '「いつかやる」に置いています。見直しは「いつかやる」の画面で行います。',
            key: Key('idea-someday-listed'),
            style: TextStyle(fontSize: 12),
          ),
          if (canClose) closeButton(),
        ],
      );
    } else if (repo.somedayGeneratedAt == null) {
      // 本体の一覧がまだないときは、置いてあるか・しまってあるか分からないので操作を出さない。
      return const SizedBox.shrink();
    } else {
      child = Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          OutlinedButton.icon(
            key: const Key('idea-someday'),
            onPressed: busy
                ? null
                : () => sendIdeaSomeday(context, controller, id, record.title),
            icon: const Icon(Icons.inventory_2_outlined, size: 18),
            label: const Text('「いつかやる」に置く'),
          ),
          if (canClose) closeButton(),
        ],
      );
    }
    return Padding(padding: const EdgeInsets.only(top: 16), child: child);
  }

  /// 似ているアイデアと束ねたアイデア。束ねる・別の話にする判断を依頼できる。
  Widget ideaPanel(BuildContext context) {
    final repo = controller.repository;
    if (repo == null) return const SizedBox.shrink();
    final me = record.sourceId,
        group = repo.ideaGroupOf(me),
        similar = repo.similarIdeas(me);
    if (group == null && similar.isEmpty) return const SizedBox.shrink();
    final busy = controller.saving || controller.loading;
    Widget pairActions(String other, {required bool candidate}) {
      final requestId = repo.ideaLinkRequestIdFor(me, other);
      if (requestId != null) {
        return Text(
          '依頼済み（$requestId）。Mac miniで処理されると反映されます。',
          style: const TextStyle(fontSize: 12),
        );
      }
      return Wrap(
        spacing: 8,
        children: [
          if (candidate)
            FilledButton.tonal(
              key: Key('idea-link-$other'),
              onPressed: busy
                  ? null
                  : () => sendIdeaLink(context, controller, me, other, 'link'),
              child: const Text('同じ話として束ねる'),
            ),
          TextButton(
            key: Key('idea-separate-$other'),
            onPressed: busy
                ? null
                : () =>
                      sendIdeaLink(context, controller, me, other, 'separate'),
            child: Text(candidate ? '別の話' : '束から外す'),
          ),
        ],
      );
    }

    Widget ideaCard(String id, {String? note, Widget? actions}) {
      final r = repo.ideaRecord(id)!;
      return Card(
        key: Key('idea-related-$id'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(r.title),
                subtitle: note == null ? null : Text(note),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(context, r.id),
              ),
              ?actions,
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (group != null) ...[
            sectionTitle(
              context,
              '束ねたアイデア（${group.ideas.length}件）',
              top: 0,
              note: '本人が同じ話と判断したアイデアです。検索では1件にまとめて表示します（本体の検索）。',
            ),
            for (final id in group.ideas.where((id) => id != me))
              ideaCard(
                id,
                note: [
                  if (id == group.representative) '代表（元のメモが最も新しい）',
                  if (!group.linksDirectly(me, id)) '別のアイデアを通して束ねています',
                ].join(' · ').nullIfEmpty,
                actions: group.linksDirectly(me, id)
                    ? pairActions(id, candidate: false)
                    : null,
              ),
            const SizedBox(height: 16),
          ],
          if (similar.isNotEmpty) ...[
            sectionTitle(
              context,
              '似ているアイデア（${similar.length}件）',
              top: 0,
              note: '文字の重なりから見つけた候補です（AIは使っていません）。同じ話なら束ねると、どこまで考えたかを1か所で追えます。違う話なら「別の話」を選ぶと、次から候補に出しません。',
            ),
            for (final c in similar)
              ideaCard(
                c.other(me),
                note: '似ている度合い ${c.score.toStringAsFixed(2)}',
                actions: pairActions(c.other(me), candidate: true),
              ),
          ],
        ],
      ),
    );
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
      content: Text(
        '「$title」を、今は取り組まないアイデアとして「いつかやる」に置くよう依頼します。「いつかやる」の画面で、ほかの項目と一緒に見直せます。アイデアと元のメモは変わりません。',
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
  try {
    final result = await c.requestSomedayReview('idea', ideaId, 'add');
    if (context.mounted) {
      notice(
        context,
        result.saved
            ? '「いつかやる」に置く依頼を保存しました。Mac miniで処理されると反映されます。'
            : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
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
      content: Text(
        reopening
            ? '「$title」を、アイデアの一覧へ戻すよう依頼します。「いつかやる」には置きません。'
            : '「$title」をアイデアの一覧から外し、「しまったアイデア」に移すよう依頼します。アイデアと元のメモは変わらず、検索では見つかります。アイデアの画面の「しまったアイデア」から、いつでも戻せます。',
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
  try {
    final result = await c.requestSomedayReview('idea', ideaId, action);
    if (context.mounted) {
      notice(
        context,
        result.saved
            ? '${reopening ? '一覧へ戻す' : 'しまう'}依頼を保存しました。Mac miniで処理されると反映されます。'
            : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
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
    notice(context, 'アイデアが見つかりません。再読込してください。');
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
      content: Text('$body依頼は保存され、Mac miniで処理されると反映されます。'),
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
  try {
    final result = await c.requestIdeaLink(
      me,
      other,
      action,
      seenA: seenMe,
      seenB: seenOther,
    );
    if (context.mounted) {
      notice(
        context,
        result.saved
            ? '依頼を保存しました。Mac miniで処理されると反映されます。'
            : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
