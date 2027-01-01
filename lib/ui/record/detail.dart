part of '../record_view.dart';

/// 元の記録[root]（編集の列は[chain]）を編集する操作。編集できない種類・話ごとに分けたメモではnull。
/// [now]は、いま押せるか（保存の途中・書く面を開いている間は、少し待てば押せる）。[why]は、編集できない理由。
({void Function(BuildContext context)? go, bool now, String? why})? recordEdit(
  HubController c,
  HubRecord root,
  List<HubRecord>? chain,
) {
  final repo = c.repository!, now = !c.saving && !c.composing;
  if (root.pending) {
    return c.canEditPending(root)
        ? (go: (at) => showCorrection(at, c, root), now: now, why: null)
        : root.metadata.containsKey('attachment')
        ? (go: null, now: now, why: 'ファイルを添えたメモは、Mac miniが受け取ってから編集できます。')
        : null;
  }
  // 話ごとに分けている元のメモと、分けるのをやめたメモは直せない（本体が断る。数えている方のメモを直す）。
  if (chain == null || repo.hiddenBySplit(root.sourceId)) return null;
  final waiting = repo.pendingEditOf(root.id);
  if (repo.correctionRequestIdFor(root.id) == null) {
    return (
      go: (at) => showCorrection(at, c, chain.last, recordId: root.id),
      now: now,
      why: null,
    );
  }
  // 反映待ちの編集は、受け取られる前なら、その文から書き直せる。
  return waiting != null && c.canEditPending(waiting)
      ? (go: (at) => showCorrection(at, c, waiting), now: now, why: null)
      : (go: null, now: now, why: null);
}

/// 記録1件の中身と操作。記録の画面（[RecordView]）と、「記録」の右の欄・下から出る面で、同じものを使う。
///
/// 上から、種類と日時・本文・よく使う操作（編集・続きを書く・ほか）・反映待ち・付いている値（プロジェクト・また読む日・資料）・
/// AIの読み取り・抜き書き・アイデア・つながり・関係ありそうなメモ・くわしい情報を並べる。左右には、行をはみ出させる分（`HubRow.overhang`）の余白を自分で持つ。
class RecordDetail extends StatefulWidget {
  const RecordDetail({
    super.key,
    required this.controller,
    required this.record,
    required this.onOpen,
    this.onItem,
    this.onProject,
    this.onWiden,
    this.lead,
    this.asReference = false,
    this.close,
    this.live = false,
  });
  final HubController controller;

  /// 中身を出す記録。まだ受け取られていないメモ（[HubRecord.pending]）も渡せる。編集したメモは、どの版を渡しても、いまの文を出す。
  final HubRecord record;

  /// ほかの記録を開く。
  final ValueChanged<String> onOpen;

  /// 項目・プロジェクトを開く。nullなら、名前だけを示す。
  final void Function(String scope, NowItemRef item)? onItem;
  final ValueChanged<String>? onProject;

  /// 1画面に広げて読む（右の欄などに出しているときだけ渡す）。
  final VoidCallback? onWiden;

  /// 本文の上に置く、開いている画面だけの操作（文脈かごの並べ替えなど）。
  final Widget? lead;

  /// 資料の名前・操作・反映待ちを、[lead]に出しているか（中身では、くり返さない）。
  final bool asReference;

  /// 右上に置く「閉じる」。
  final Widget? close;

  /// 離れたところを押して替わる欄か（何を開いたかを読み上げる）。
  final bool live;

  @override
  State<RecordDetail> createState() => _RecordDetailState();
}

class _RecordDetailState extends State<RecordDetail> {
  /// 「ほか」を開いているか。
  bool more = false;

  /// 開いている畳む欄の名前。
  final Set<String> opened = {};

  HubController get c => widget.controller;
  HubRepository get repo => c.repository!;
  bool get busy => c.loading || c.saving || c.captureWarning != null;

  /// 元の記録（編集する前の、最初の記録）と、いまの文の記録（反映待ちの編集があれば、その文）、編集の列（編集できない種類ではnull）。
  late HubRecord root, shown;
  List<HubRecord>? chain;

  /// メモか、AIの作業の記録か。
  bool get memoLike => root.kind == 'memo' || root.kind == 'work-summary';
  String get inputId => root.sourceId;

  /// 話ごとに分けたので、件数や一覧では数えていないメモか。
  bool get hidden => !root.pending && repo.hiddenBySplit(inputId);

  void toggle(String name, bool open) =>
      setState(() => open ? opened.add(name) : opened.remove(name));

  /// 描き直す前に、いまの読み込みから、出す記録を引き直す。
  void _find() {
    final given = widget.record;
    if (given.pending) {
      root = shown = given;
      chain = null;
      return;
    }
    final now = repo.records[given.id] ?? given;
    chain = repo.correctionChainOf(now.id);
    root = chain?.first ?? now;
    shown = chain == null ? now : repo.pendingEditOf(root.id) ?? chain!.last;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      // 保存先を切り替えている間（読み込み前）は、中身を示さない。
      if (c.repository == null) return const SizedBox.shrink();
      _find();
      final look = HubLook.of(context),
          idea = _ideaOf(),
          parts = [
            _top(look),
            ?_waits(idea),
            ?_values(),
            ..._split(),
            ?_reading(),
            ?_quotes(),
            ?_ideaPart(idea),
            ?_ties(),
          ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final part in parts)
            Padding(
              padding: const EdgeInsets.only(bottom: _gap),
              child: part,
            ),
          if (memoLike && !hidden)
            _RelatedMemos(
              key: ValueKey('related:${shown.id}'),
              controller: c,
              root: root,
              shown: shown,
              tied: _tied,
              gap: _gap,
              build: (records) =>
                  section('関係ありそうなメモ', key: const Key('record-related'), [
                    for (final r in records)
                      inset(
                        _recordLine(
                          r,
                          name: '関係ありそうなメモ',
                          key: Key('record-related-${r.sourceId}'),
                        ),
                      ),
                  ]),
            ),
          _info(),
        ],
      );
    },
  );

  /// 節の間の空き。
  static const _gap = 22.0;

  /// 行でないものを、本文の端にそろえる。
  Widget inset(Widget child) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: HubRow.overhang(HubLook.of(context)),
    ),
    child: child,
  );

  /// 1つの節。見出しと、その中身。
  Widget section(String title, List<Widget> children, {Key? key, int? count}) =>
      FocusBlock(
        child: Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            inset(
              HubSection(title, size: HubLook.of(context).row, count: count),
            ),
            ...children,
          ],
        ),
      );

  /// 小さく添える説明。
  Widget say(String text, {Key? key}) =>
      PhraseText(text, key: key, style: HubLook.of(context).noteStyle);

  // ---- 種類と日時・本文 ----

  /// 記録の種類と、だれが書いたか。
  String get _kind => switch (root.kind) {
    'memo' => ['自分のメモ', if (repo.isReference(root)) '資料'].join('・'),
    'work-summary' => switch (root.metadata['tool']) {
      final String tool when tool.trim().isNotEmpty =>
        '${agentLabel(tool)}の作業の記録',
      _ => 'AIの作業の記録',
    },
    'action' when root.isQuestion => '自分で足した、決めたいこと',
    'action' when root.metadata['done'] == true => '「もう済んでいる」を選んだ候補',
    'action' => '自分で足したやること',
    'idea' => 'アイデア（AIの要約）',
    'knowledge' => '知識',
    _ => originLabel(root.origin),
  };

  bool get _own => root.origin == 'user-note';

  /// 本文が最新のメモ・AIの作業の記録なら、その元の記録の入力ID（本文の [[ ]] を内部リンクにするため）。
  String? get _linkFrom =>
      memoLike &&
          !root.pending &&
          shown == chain?.last &&
          repo.recordLinks != null
      ? inputId
      : null;

  Widget _top(HubLook look) {
    final kind = _kind,
        when = compactWhen(root),
        // 編集の反映を待っている間は、いまのVaultにある文のタグを並べる。
        tags = root.pending
            ? const <String>[]
            : repo.tagsOf(root),
        // 短いメモは、大きな字で読む。
        body = _own
            ? look
                  .ownStyle(shown.body.length > 160 ? look.large : look.title)
                  .copyWith(height: 1.9)
            : look.bodyStyle.copyWith(fontSize: look.row, height: 1.85);
    return inset(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: look.iconBox),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Semantics(
                      header: true,
                      liveRegion: widget.live,
                      label: [
                        kind,
                        if (when.isNotEmpty) when,
                        if (widget.live)
                          clip(shown.body.replaceAll(RegExp(r'\s+'), ' '), 60),
                      ].join('、'),
                      child: ExcludeSemantics(
                        child: Wrap(
                          key: const Key('record-kind'),
                          spacing: 12,
                          children: [
                            Text(kind, style: look.noteStyle),
                            if (when.isNotEmpty)
                              Text(when, style: look.numberStyle),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.close case final close?) ...[
                const SizedBox(width: 8),
                close,
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (widget.lead case final lead?)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 14),
              child: lead,
            ),
          for (final warning in root.warnings)
            if (warning != aiRecordWarning &&
                warning != HubProject.summaryWarning)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: HubNote(
                  late: true,
                  children: [PhraseText(warning, style: look.bodyStyle)],
                ),
              ),
          if (root.beforeEdit)
            Padding(
              key: const Key('record-before-edit'),
              padding: const EdgeInsets.only(bottom: 10),
              child: HubNote(
                children: [
                  PhraseText(
                    'もとのメモを、後から編集しています。ここの文は、編集する前のメモから作ったものです。',
                    style: look.bodyStyle,
                  ),
                ],
              ),
            ),
          SafeMarkdown(
            key: const Key('record-body'),
            text: shown.body,
            sourcePath: shown.path,
            controller: c,
            onRecord: widget.onOpen,
            linkFrom: _linkFrom,
            links: !root.pending,
            style: body,
          ),
          ?_file(look),
          if (root.warnings.contains(aiRecordWarning))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: say(
                'AIがまとめた文です。もとの記録を開いて確かめてください。',
                key: const Key('record-ai'),
              ),
            ),
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                key: const Key('record-tags'),
                spacing: 14,
                children: [
                  for (final tag in tags)
                    HubLink(
                      '#$tag',
                      key: Key('record-tag-${tagKey(tag)}'),
                      semanticLabel: '#$tag の記録を探す',
                      // 書いている途中（書く画面から開いた記録）は、書く画面を閉じずに移れないので押せなくする。
                      onPressed: c.composing
                          ? null
                          : () => c.searchByTag(tagKey(tag)),
                    ),
                ],
              ),
            ),
          ..._operations(look),
        ],
      ),
    );
  }

  /// 添えたファイル（写真は、その場に出す）。
  Widget? _file(HubLook look) {
    final file = root.attachment;
    if (file == null) return null;
    final image = HubImageSource.file(c, file);
    return Padding(
      key: const Key('record-attachment'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (image != null) ...[
            HubImage(controller: c, source: image),
            const SizedBox(height: 6),
          ],
          if (c.access.attachmentsSupported && !root.pending)
            HubLink(
              file.label,
              key: const Key('record-attachment-open'),
              semanticLabel: '${file.label}を開く',
              onPressed: () => openHubFile(context, c, file),
            )
          else
            Text(file.label, style: look.noteStyle),
        ],
      ),
    );
  }

  // ---- 操作 ----

  /// 編集・続きを書く・広げて読む・ほか。
  List<Widget> _operations(HubLook look) {
    final edit = recordEdit(c, root, chain),
        groups = [
          for (final g in _groups())
            if (g.choices.isNotEmpty) g,
        ],
        links = [
          if (edit != null)
            HubLink(
              '編集',
              key: const Key('write-correction'),
              onPressed: edit.go == null || !edit.now
                  ? null
                  : () => edit.go!(context),
            ),
          if (memoLike &&
              !root.pending &&
              !hidden &&
              repo.intakeFeatures.continues)
            HubLink(
              '続きを書く',
              key: const Key('write-continuation'),
              onPressed: c.saving || c.composing
                  ? null
                  : () => showCapture(context, c, continues: root),
            ),
          if (widget.onWiden case final widen?)
            HubLink('広げて読む', key: const Key('record-widen'), onPressed: widen),
          if (groups.isNotEmpty)
            HubLink(
              'ほか',
              key: const Key('record-more'),
              semanticLabel: 'ほかの操作',
              expanded: more,
              onPressed: () => setState(() => more = !more),
            ),
        ];
    return [
      if (links.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: look.touch ? 8 : 14),
          child: Wrap(
            spacing: 20,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: links,
          ),
        ),
      if (edit?.why case final why?)
        Padding(padding: const EdgeInsets.only(top: 4), child: say(why)),
      if (more && groups.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: KeepInView(
            child: HubChoices(key: const Key('record-more-choices'), groups),
          ),
        ),
    ];
  }

  /// 「ほか」の操作（やることの「ほか」と同じ形）。
  List<HubChoiceGroup> _groups() => [
    (label: 'あとで読む', choices: _revisitChoices()),
    (label: '資料', choices: _referenceChoices()),
    (
      label: '抜き出す',
      choices: [
        if (memoLike && !root.pending && repo.intakeFeatures.excerpts)
          (
            key: const Key('excerpt-add'),
            label: '抜き書きにする',
            onPressed: busy ? null : () => pickRecordExcerpt(context, c, root),
          ),
        if (!root.pending && repo.splittableMemo(root.id) != null)
          (
            key: const Key('record-split'),
            label: '話ごとに分ける',
            onPressed: busy || c.composing
                ? null
                : () => splitMemo(context, c, root.id),
          ),
      ],
    ),
    (label: 'アイデア', choices: _ideaChoices(_ideaOf())),
    (
      label: 'AIに渡す',
      choices: [
        if (!root.pending && HubRepository.bundleKinds.contains(root.kind))
          (
            key: const Key('record-basket'),
            label: c.inBasket(root.id) ? '文脈かごから外す' : '文脈かごに入れる',
            onPressed: () => toggleBasket(context, c, root),
          ),
      ],
    ),
  ];

  // ---- 反映待ち ----

  /// 反映を待っている依頼。
  Widget? _waits(HubRecord? idea) {
    Widget wait(String name, String id, {Key? key}) => WaitingLine(
      repo.requestReceived(id)
          ? '$nameは、Mac miniが受け取りました。次の反映で変わります。'
          : '$nameは、まだ反映されていません。',
      key: key,
      controller: c,
      requestId: id,
    );
    final lines = [
      if (root.pending)
        WaitingLine(
          root.status == 'accepted'
              ? 'Mac miniが受け取りました。次の反映で、記録になります。'
              : 'まだ反映されていません。',
          key: const Key('record-pending'),
          controller: c,
          requestId: root.sourceId,
        )
      else ...[
        if (chain != null)
          if (repo.correctionRequestIdFor(root.id) case final id?)
            wait('編集', id, key: const Key('correction-requested')),
        if (memoLike) ...[
          if (repo.revisitRequestIdFor(inputId) case final id?)
            wait('また読む日の変更', id, key: const Key('revisit-requested')),
          if (!widget.asReference)
            if (repo.referenceRequestIdFor(inputId) case final id?)
              wait('資料の変更', id, key: const Key('reference-requested')),
          if (repo.excerptAddRequestsFor(inputId) case final n when n > 0)
            WaitingLine(
              '抜き書き$n件は、まだ反映されていません。',
              key: const Key('excerpt-requested'),
              controller: c,
            ),
        ],
        if (idea != null)
          if (repo.somedayReviewRequestIdFor('idea', idea.sourceId)
              case final id?)
            wait('アイデアの変更', id, key: const Key('idea-requested')),
      ],
    ];
    return lines.isEmpty
        ? null
        : inset(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, line) in lines.indexed)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
                    child: line,
                  ),
              ],
            ),
          );
  }

  // ---- くわしい情報 ----

  /// 元の文・元の記録・日時など。ふだんは畳む。
  Widget _info() {
    final look = HubLook.of(context),
        older = [
          for (final r in chain ?? const <HubRecord>[])
            if (r.id != shown.id) r,
        ].reversed.toList();
    return FocusBlock(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (older.isNotEmpty)
            HubFold(
              '編集する前の文',
              tapKey: const Key('record-history'),
              note: '${older.length}件',
              open: opened.contains('history'),
              onChanged: (open) => toggle('history', open),
              children: [
                for (final (i, r) in older.indexed)
                  inset(
                    Padding(
                      key: Key('record-older-${r.sourceId}'),
                      padding: EdgeInsets.only(top: i == 0 ? 4 : 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${compactTime(r.at ?? r.receivedAt)}の文',
                            style: look.numberStyle,
                          ),
                          SelectableText(
                            r.body.trim(),
                            style:
                                (_own
                                        ? look.ownStyle(look.body)
                                        : look.bodyStyle)
                                    .copyWith(color: look.sub),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          HubFold(
            'くわしい情報',
            tapKey: const Key('record-info'),
            open: opened.contains('info'),
            onChanged: (open) => toggle('info', open),
            children: [
              inset(
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SelectableText(
                    [
                      shown.sourceId,
                      if (shown.id != root.id) 'もとの記録: ${root.sourceId}',
                      shown.path,
                      '${originLabel(root.origin)}・${root.pending ? pendingMemoLabel(root) : recordStateLabel(shown)}',
                      '入力元: ${root.source}',
                      recordTimeLines(root),
                      if (!root.pending) ...[
                        if (shown.receivedAt != null)
                          'Mac miniが受け取った時刻: ${timeLabel(shown.receivedAt)}',
                        if (shown.generatedAt != null)
                          'Mac miniが作った時刻: ${timeLabel(shown.generatedAt)}',
                      ],
                    ].join('\n'),
                    key: const Key('record-source'),
                    style: look.noteStyle.copyWith(height: 1.8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 記録を、文脈かごに入れる（入っていれば外す）。
Future<void> toggleBasket(
  BuildContext context,
  HubController c,
  HubRecord record,
) => guarded(context, () async {
  final to = NoticeTarget(context), added = await c.toggleBasket(record.id);
  to.say(added ? '文脈かごに入れました（${c.basket.ids.length}件）。' : '文脈かごから外しました。');
});
