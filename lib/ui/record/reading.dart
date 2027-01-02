part of '../record_view.dart';

/// 記録の中身の、AIの読み取り（読めたか、もう一度読んでもらう操作、メモから拾った項目）。
extension _RecordReading on _RecordDetailState {
  /// メモとAIの作業の記録にだけ出す。話ごとに分けたメモは、分けた方を読む。
  Widget? _reading() {
    if (!memoLike || root.pending || hidden) return null;
    final latest = chain?.last ?? root,
        failed = _skip(latest.sourceId) ?? _failure(latest.sourceId),
        // 旧項目の解決は新しい決定を意味しない。切り替え後の項目と判断は本人の一覧で確認する。
        items = c.workSwitching
            ? const <({String scope, NowItemRef item})>[]
            : repo.itemsFromInput(inputId);
    if (failed == null && latest.status != 'waiting' && items.isEmpty) {
      return null;
    }
    return section(
      items.isEmpty ? 'AIの読み取り' : 'このメモから拾ったこと',
      key: const Key('record-reading'),
      [
        if (failed != null)
          Padding(
            padding: EdgeInsets.only(bottom: items.isEmpty ? 0 : 8),
            child: failed,
          )
        else if (latest.status == 'waiting')
          inset(
            say(
              items.isEmpty
                  ? 'まだ読んでいません。次の反映で、AIが読みます。'
                  : '編集した後の文は、まだ読んでいません。次の反映で、AIが読みます。',
              key: const Key('record-unread'),
            ),
          ),
        if (failed == null &&
            latest.status == 'waiting' &&
            _skippable(latest.sourceId))
          inset(
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _skipLink(latest.sourceId),
            ),
          ),
        for (final found in items) _itemRow(found.scope, found.item),
      ],
    );
  }

  bool _skippable(String id, {bool skip = true}) =>
      repo.intakeFeatures.organizeSkip &&
      repo.organizeSkippable(id, skip: skip) &&
      repo.organizeSkipRequestIdFor(id) == null;

  Widget _skipLink(String id, {bool skip = true}) {
    final link = HubLink(
      skip ? '自動読み取りから外す' : '自動読み取りに戻す',
      key: Key(skip ? 'organize-skip' : 'organize-unskip'),
      onPressed: busy ? null : () => _sendSkip(id, skip: skip),
    );
    if (!skip) return link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [link, say('自動読み取りから外しても、「AIに聞く」や「今週の気づき」には引き続き使われます。')],
    );
  }

  /// 「自動読み取りから外す」としたメモ（反映待ちも含む）と、それをやめて反映を待っているメモの案内。どちらでもなければnull。
  Widget? _skip(String id) {
    final latestStatus = (chain?.last ?? root).status,
        skipped = repo.organizeSkipped(id),
        request = repo.organizeSkipRequestIdFor(id);
    if (!skipped && request == null || latestStatus == 'organized') {
      return null;
    }
    return inset(
      HubNote(
        key: const Key('organize-skip-panel'),
        children: [
          if (skipped)
            PhraseText(
              '自動読み取りから外すと、やることの候補などは拾いません。「AIに聞く」や「今週の気づき」には引き続き使われます。',
              style: HubLook.of(context).bodyStyle,
            ),
          if (request != null)
            WaitingLine(
              skipped ? 'まだ反映されていません。' : '自動読み取りに戻すよう頼みました（反映待ち）。',
              key: const Key('organize-skip-requested'),
              controller: c,
              requestId: request,
            )
          else if (_skippable(id, skip: false))
            _skipLink(id, skip: false),
        ],
      ),
    );
  }

  Future<void> _sendSkip(String id, {required bool skip}) => sendRequest(
    context,
    c,
    () => c.requestOrganizeSkip(id, skip: skip),
    skip
        ? '自動読み取りから外すよう頼みました。「AIに聞く」や「今週の気づき」には引き続き使われます。'
        : '自動読み取りに戻すよう頼みました。Mac miniが次に動いたときに読みます。',
  );

  /// AIが読めなかったメモの案内と、もう一度読んでもらう操作。頼んだ1件だけを、次に動いたときに1回だけ読む（メモは変わらない）。
  Widget? _failure(String id) {
    final attempts = repo.failedAttemptsFor(id);
    if (attempts == null) return null;
    final look = HubLook.of(context),
        error = (repo.organizeErrorFor(id) ?? '').replaceAll(
          RegExp(r'\s+'),
          ' ',
        ),
        request = repo.organizeRetryRequestIdFor(id),
        queued = repo.organizeAwaited(id),
        again = repo.organizeAutoRetryAt(id),
        supported = repo.intakeFeatures.organizeRetry;
    return inset(
      HubNote(
        key: const Key('organize-retry-panel'),
        late: request == null && !queued && again == null,
        children: [
          PhraseText(
            'AIが、このメモを読めませんでした（$attempts回試しました）。メモはそのまま残っています。',
            style: look.bodyStyle,
          ),
          if (error.trim().isNotEmpty)
            Text(
              '理由: ${clip(error.trim(), 160)}',
              key: const Key('organize-error'),
              style: look.noteStyle,
            ),
          if (request != null || queued)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: WaitingLine(
                queued
                    ? 'Mac miniが受け取りました。次に動いたときに、もう一度読みます。'
                    : 'もう一度読んでもらうよう頼みました（反映待ち）。',
                key: const Key('organize-retry-requested'),
                controller: c,
                requestId: request,
              ),
            )
          else if (supported && !repo.organizeRetryable(id))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: say(
                '編集した（または編集の反映を待っている）メモは、編集した後の文をAIが読みます。',
                key: const Key('organize-retry-superseded'),
              ),
            )
          else ...[
            if (again != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: say(
                  '${again.isAfter(DateTime.now()) ? '${compactTime(again)}より後' : '次に動いたとき'}に、自動でもう一度読みます。',
                  key: const Key('organize-auto-retry'),
                ),
              ),
            Wrap(
              spacing: 18,
              children: [
                if (supported)
                  HubLink(
                    again == null ? 'もう一度読んでもらう' : '待たずに読んでもらう',
                    key: const Key('organize-retry'),
                    onPressed: busy ? null : () => _retry(id),
                  ),
                if (_skippable(id)) _skipLink(id),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _retry(String id) async {
    final to = NoticeTarget(context);
    try {
      final result = await c.requestOrganizeRetry(id);
      to.show(
        (at) => requestNotice(
          at,
          c,
          result,
          'もう一度読んでもらうよう頼みました。Mac miniが次に動いたときに読みます。',
        ),
      );
    } catch (e) {
      to.failure(e);
    }
  }

  /// このメモから拾った項目の1行。押すと、項目を開く。
  Widget _itemRow(String scope, NowItemRef item, {Key? key}) {
    final look = HubLook.of(context),
        marked = !repo.intakeFeatures.actions || nextMarked(item, const {}),
            // 決めることとして示すか。「未確認」の次の一手は、本人が期日などを付けている間だけ（「次の一手」の一覧と同じ決まり）。
            question =
            repo.settledQuestion(item) ||
            item.section == 'open' && marked && !item.resolved,
            // 自分のものにした項目か。ほかは、AIが拾っただけのもの。
            own =
            item.action || !question && marked,
        kind = switch (item.section) {
          'current' => '現在地',
          _ when question => 'まだ決めていないこと',
          _ when own => '次の一手',
          _ => 'やることの候補',
        },
        state = item.excluded
            ? '外した'
            : !item.resolved
            ? null
            : question
            ? '決まった'
            : '片付けた',
        place = repo.dayPlaceTitle(scope),
        note = [kind, ?state].join('・');
    return HubRow(
      key: key ?? Key('record-item-${item.key.substring(0, 12)}'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(
          child: item.section == 'current'
              ? const AiMark()
              : question
              ? DiamondMark(
                  item.resolved
                      ? DiamondState.sent
                      : own
                      ? DiamondState.own
                      : DiamondState.candidate,
                )
              : RingMark(
                  item.resolved
                      ? RingState.sent
                      : own
                      ? RingState.own
                      : RingState.candidate,
                ),
        ),
      ),
      text: item.shown,
      struck: item.resolved,
      shape: HubRowShape.below,
      note: note,
      project: place,
      semanticLabel: '${item.shown}、$note、$place',
      onTap: widget.onItem == null ? null : () => widget.onItem!(scope, item),
    );
  }
}
