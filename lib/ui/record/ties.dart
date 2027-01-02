part of '../record_view.dart';

/// 記録の中身の、つながり（この件の項目・前のメモと続き・もとの記録・[[ ]] で指しているメモ）。
extension _RecordTies on _RecordDetailState {
  Widget? _ties() {
    final groups = [?_about(), ..._chainTies(), ?_origins(), ?_backlinks()];
    return groups.isEmpty
        ? null
        : section('つながり', key: const Key('record-ties'), [
            for (final (i, group) in groups.indexed)
              inset(
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 2 : 8),
                  child: group,
                ),
              ),
          ]);
  }

  /// 左に小さな見出し、右に中身を並べる（付いている値の一覧と、列をそろえる）。
  Widget _tie(String label, List<Widget> children, {Key? key}) {
    final look = HubLook.of(context);
    return Row(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: hubLabelWidth(context),
          child: Padding(
            padding: EdgeInsets.only(top: look.touch ? 13 : 4),
            child: Text(label, style: look.noteStyle),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }

  /// ほかの記録の1行。押すと、その記録を開く。
  Widget _recordLine(HubRecord record, {required String name, Key? key}) {
    final latest = repo.correctionChainOf(record.id)?.last ?? record,
        at = record.at ?? record.receivedAt;
    return MemoLine(
      memoSource(repo, record) ??
          (
            text: latest.title,
            own: record.origin == 'user-note',
            when: at == null ? '' : nextWritten(hubToday(at), hubToday()),
            recordId: record.id,
          ),
      key: key,
      name: name,
      other: switch (record.kind) {
        'idea' => 'アイデア',
        'knowledge' => '知識',
        _ => 'AIの作業の記録',
      },
      onTap: () => widget.onOpen(record.id),
    );
  }

  /// 項目についてのメモで選んだ項目。いまの項目に結び付いていれば、押すとその項目を開く。
  Widget? _about() {
    final about = root.metadata['about_item'];
    if (about is! Map) return null;
    // 切り替え後は旧項目に移動せず、メモを残したときの文だけを示す。
    final found = root.pending || c.workSwitching
            ? null
            : repo.itemOfNote(inputId),
        text = found?.item.text ?? about['text'],
        kind = found?.item.section ?? about['section'];
    if (text is! String) return null;
    final name = c.workSwitching
            ? '記録したときの項目'
            : kind == 'open'
            ? 'まだ決めていないこと'
            : '次の一手',
        label = '$name「${clip(text.replaceAll(RegExp(r'\s+'), ' '), 80)}」',
        go = widget.onItem;
    return _tie('この件', key: const Key('record-about-item'), [
      if (found != null && go != null)
        HubLink(
          label,
          key: const Key('record-about-item-open'),
          onPressed: () => go(found.scope, found.item),
        )
      else ...[
        Text(label, style: HubLook.of(context).bodyStyle),
        if (found == null && !root.pending && !c.workSwitching)
          say('今の項目の一覧では見つかりませんでした。'),
      ],
    ]);
  }

  /// 前のメモと、このメモの続き。
  List<Widget> _chainTies() {
    if (!memoLike) return const [];
    if (root.pending) {
      final before = root.metadata['continues'];
      final record = before is String ? repo.inputRecord(before) : null;
      return [
        if (record != null)
          _tie('前のメモ', [
            _recordLine(
              record,
              name: '前のメモ',
              key: Key('continuation-${record.sourceId}'),
            ),
          ]),
      ];
    }
    final before = repo.previousOf(root),
        missing = root.metadata['continues_input_id'],
        later = repo.continuationsOf(inputId);
    return [
      if (before != null)
        _tie('前のメモ', [
          _recordLine(
            before,
            name: '前のメモ',
            key: Key('continuation-${before.sourceId}'),
          ),
        ])
      else if (missing is String)
        _tie('前のメモ', [say('前のメモ（$missing）は、まだ届いていません。')]),
      if (later.isNotEmpty)
        _tie('続き', [
          for (final r in later)
            _recordLine(r, name: '続き', key: Key('continuation-${r.sourceId}')),
        ]),
    ];
  }

  /// アイデア・知識などの、もとの記録。このメモ自身の編集の前後は、もとの記録ではないので出さない。
  Widget? _origins() {
    final records = [
      for (final r in repo.sourcesOf(root.references))
        if (r.id != root.id) r,
    ];
    return records.isEmpty
        ? null
        : _tie('もとのメモ', key: const Key('record-origins'), [
            for (final r in records)
              _recordLine(
                r,
                name: 'もとのメモ',
                key: Key('record-origin-${r.sourceId}'),
              ),
          ]);
  }

  /// この記録（アイデア）を [[ ]] で指しているメモ。自分で書いたつながりで、AIの推測ではない。
  List<HubRecord> get _pointing {
    if (repo.recordLinks == null || root.pending) return const [];
    if (root.kind == 'idea') {
      // アイデアのIDはファイル名（20_ideas/IDEA-….md）。
      final name = root.path.split('/').last;
      return repo.ideaBacklinks(
        name.endsWith('.md') ? name.substring(0, name.length - 3) : name,
      );
    }
    return memoLike ? repo.recordBacklinks(inputId) : const [];
  }

  Widget? _backlinks() {
    final sources = _pointing;
    return sources.isEmpty
        ? null
        : _tie('[[ ]]で指しているメモ', key: const Key('record-backlinks'), [
            for (final s in sources)
              _recordLine(
                s,
                name: 'メモ',
                key: Key('record-backlink-${s.sourceId}'),
              ),
            if (repo.recordLinks!.truncated)
              say('Mac miniの一覧が上限で切れているので、一部だけを並べています。'),
          ]);
  }

  /// 上の「つながり」に出した記録（「関係ありそうなメモ」に、重ねて出さない）。
  Set<String> get _tied => {
    ?repo.previousOf(root)?.id,
    for (final r in repo.continuationsOf(inputId)) r.id,
    for (final r in _pointing) r.id,
  };
}

/// 関係ありそうなメモ。この端末に読み込んだ記録だけを、文字の重なりで探す（AIは使わない）。なければ、何も出さない。
class _RelatedMemos extends StatefulWidget {
  const _RelatedMemos({
    super.key,
    required this.controller,
    required this.root,
    required this.shown,
    required this.tied,
    required this.gap,
    required this.build,
  });
  final HubController controller;
  final HubRecord root, shown;

  /// すでに「つながり」に出している記録。
  final Set<String> tied;

  /// 出すときに、下に空ける余白。
  final double gap;
  final Widget Function(List<HubRecord> records) build;

  @override
  State<_RelatedMemos> createState() => _RelatedMemosState();
}

class _RelatedMemosState extends State<_RelatedMemos> {
  /// 探した読み込みと、見つかった記録。
  HubRepository? _of;
  List<HubRecord> _found = const [];

  Future<void> _find(HubRepository repo) async {
    final RelatedIndex index;
    try {
      index = await relatedIndex(repo);
    } catch (_) {
      return; // 探せなくても、記録は読める。
    }
    if (!mounted || widget.controller.repository != repo) return;
    final found = [
      for (final r in relatedRecords(
        repo,
        widget.shown.body,
        index: index,
        project: repo.placesOf(widget.root).firstOrNull,
        // 自分と、つながりに出したものを除いても、3件そろうように。
        limit: 4 + widget.tied.length,
      ))
        if (r.root.id != widget.root.id && !widget.tied.contains(r.root.id))
          r.root,
    ].take(3).toList();
    if (found.isNotEmpty || _found.isNotEmpty) setState(() => _found = found);
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.controller.repository;
    if (repo != null && repo != _of) {
      _of = repo;
      unawaited(_find(repo));
    }
    return _found.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(bottom: widget.gap),
            child: widget.build(_found),
          );
  }
}
