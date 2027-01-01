part of '../review_view.dart';

/// 候補1件の中身。内容の文・付いている値・候補になった理由・もとのメモ・置き換える前の文を並べる。
///
/// 内容の文と理由は、決めると方針・知識に書かれる文そのものなので、書式として読まずに、記号を含めて文字のまま示す。
class ReviewContent extends StatelessWidget {
  const ReviewContent({
    super.key,
    required this.controller,
    required this.item,
    this.notices = const [],
    this.together = false,
  });
  final HubController controller;
  final ReviewCandidate item;

  /// 内容の文のすぐ下に出す知らせ。
  final List<Widget> notices;

  /// ほかの案と一緒に決める案として、小さく出すか（名前は、選ぶ行に出ているので書かない）。
  final bool together;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        project = item.kind == 'project',
        gap = together ? 12.0 : 22.0;
    HubFact fact(String label, String value) => (
      key: null,
      label: label,
      value: value,
      note: null,
      late: false,
      onTap: null,
    );
    final facts = [
      if (project && item.aliases.isNotEmpty)
        fact('呼び名', item.aliases.join('、')),
      if (project && item.keywords.isNotEmpty)
        fact('キーワード', item.keywords.join('、')),
      if (item.adoptedTarget case final target?)
        fact('使う場所', placeName(controller, target)),
      if (item.retired)
        if (DateTime.tryParse(item.retiredAt ?? '') case final at?)
          fact('やめた日', compactTime(at)),
    ];

    /// 見出しと、その中身。
    Widget part(String title, List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (together)
          Text(title, style: look.noteStyle)
        else
          HubSection(title, size: look.row),
        ...children,
      ],
    );
    final parts = [
      ?_claim(look),
      if (notices.isNotEmpty) _stacked(notices),
      if (facts.isNotEmpty) HubFacts(facts),
      if (item.rationale.trim().isNotEmpty)
        part('候補になった理由', [
          SelectableText(
            item.rationale,
            key: const Key('review-rationale'),
            style: look.bodyStyle,
          ),
        ]),
      part('もとのメモ', _memos(context)),
      if (item.supersedes case final old?)
        part('置き換える前の${item.kind == 'knowledge' ? '知識' : '方針'}', [
          _previous(look, old),
        ]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, one) in parts.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: one,
          ),
      ],
    );
  }

  /// 内容の文。プロジェクト案は、名前と、その説明（同じ文なら、くり返さない）。
  Widget? _claim(HubLook look) {
    final project = item.kind == 'project',
        more = item.claim.trim() == item.title.trim() ? '' : item.claim;
    if (together) {
      return more.trim().isEmpty
          ? null
          : SelectableText(more, style: look.bodyStyle);
    }
    final main = project ? item.title : item.claim;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: SelectableText(
            main.trim().isEmpty ? item.title : main,
            key: const Key('review-claim'),
            style: look.rowStyle.copyWith(
              // 短い文は、大きな字で読む。
              fontSize: main.length > 160 ? look.large : look.title,
              height: 1.6,
            ),
          ),
        ),
        if (project && more.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SelectableText(
              more,
              style: look.bodyStyle.copyWith(fontSize: look.row),
            ),
          ),
      ],
    );
  }

  /// もとのメモ。編集したメモは、いちばん新しい文を出し、前の文は畳む。
  List<Widget> _memos(BuildContext context) {
    final repo = controller.repository!,
        look = HubLook.of(context),
        roots = <String>{},
        memos = <Widget>[];
    var missing = 0;
    for (final id in item.inputIds) {
      final record = repo.inputRecord(id);
      if (record == null) {
        missing++;
        continue;
      }
      final chain = repo.correctionChainOf(record.id) ?? [record],
          root = chain.first;
      if (!roots.add(root.id)) continue;
      memos.add(_memo(context, repo, look, root, chain));
    }
    final note = item.inputIds.isEmpty
        ? '自分で作った候補です（もとのメモはありません）。'
        : missing == 0
        ? null
        : memos.isEmpty
        ? 'もとのメモは、まだこの端末に届いていません。'
        : 'もとのメモのうち$missing件は、まだこの端末に届いていません。';
    return [
      for (final (i, memo) in memos.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 4 : 18),
          child: memo,
        ),
      if (note != null)
        Padding(
          padding: EdgeInsets.only(top: memos.isEmpty ? 0 : 10),
          child: PhraseText(
            note,
            key: const Key('review-memo-missing'),
            style: look.noteStyle,
          ),
        ),
    ];
  }

  Widget _memo(
    BuildContext context,
    HubRepository repo,
    HubLook look,
    HubRecord root,
    List<HubRecord> chain,
  ) {
    final own = root.origin == 'user-note',
        at = root.at ?? root.receivedAt,
        when = at == null ? '' : '${nextWritten(hubToday(at), hubToday())}の';
    return ReviewBody(
      key: Key('review-source-body-${root.sourceId}'),
      controller: controller,
      text: chain.last.body,
      sourcePath: chain.last.path,
      own: own,
      linkFrom: repo.recordLinks == null ? null : root.sourceId,
      older: chain.sublist(0, chain.length - 1),
      links: [
        HubLink(
          own ? '$whenメモを開く' : 'AIの作業の記録を開く',
          key: const Key('review-source'),
          size: look.small,
          onPressed: () => _openRecord(context, controller, root),
        ),
      ],
    );
  }

  /// 置き換える前の方針・知識の文。
  Widget _previous(HubLook look, String id) {
    final file = controller.repository!.snapshot.files.entries
        .where((e) => e.key.endsWith('/$id.md'))
        .firstOrNull;
    String? body;
    if (file != null) {
      try {
        body = parseMarkdown(file.value).body;
      } catch (_) {
        // 読めないときは、下で、形式を確かめられないことを示す。
      }
    }
    return body == null
        ? PhraseText(
            file == null ? 'まだこの端末に届いていません。' : '形式を確かめられません。',
            key: const Key('review-previous-missing'),
            style: look.noteStyle,
          )
        : Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ReviewBody(
              key: const Key('review-previous-body'),
              controller: controller,
              text: body,
              sourcePath: file!.key,
            ),
          );
  }
}

/// 縦に少しずつ空けて並べる。
Widget _stacked(List<Widget> children, {double gap = 8}) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (final (i, child) in children.indexed)
      Padding(
        padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
        child: child,
      ),
  ],
);

void _openRecord(BuildContext context, HubController c, HubRecord record) =>
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RecordView(controller: c, record: record),
      ),
    );

/// もとのメモ・置き換える前の文。左に線を引いて示す。
///
/// 書式を付けて示し、「原文のまま見る」で文字のままの原文に切り替えられる。書式を付けた表示では、HTMLだけの行・リンクの宛先・
/// 参照の定義が見えなくなるので、決める前に原文を確かめられるようにする。
class ReviewBody extends StatefulWidget {
  const ReviewBody({
    super.key,
    required this.controller,
    required this.text,
    required this.sourcePath,
    this.own = false,
    this.linkFrom,
    this.older = const [],
    this.links = const [],
  });
  final HubController controller;
  final String text, sourcePath;

  /// 自分が書いた文か（自分の書いた文の書体で出す）。
  final bool own;

  /// 本文が最新のメモなら、その元の記録の入力ID（本文の [[ ]] を内部リンクにする）。
  final String? linkFrom;

  /// 編集する前の文（古い順）。
  final List<HubRecord> older;

  /// 「原文のまま見る」の左に並べる操作。
  final List<Widget> links;
  @override
  State<ReviewBody> createState() => _ReviewBodyState();
}

class _ReviewBodyState extends State<ReviewBody> {
  bool raw = false, history = false;

  Widget _text(HubLook look, String text, String path, {String? linkFrom}) {
    final style = widget.own
        ? look.ownStyle(look.row)
        : look.bodyStyle.copyWith(fontSize: look.row, height: 1.75);
    return WriteQuote(
      child: raw
          ? SelectableText(
              text,
              key: const Key('review-body-raw'),
              style: style,
            )
          : SafeMarkdown(
              text: text,
              sourcePath: path,
              controller: widget.controller,
              linkFrom: linkFrom,
              style: style,
              onRecord: (id) {
                if (widget.controller.repository?.records[id]
                    case final linked?) {
                  _openRecord(context, widget.controller, linked);
                }
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _text(look, widget.text, widget.sourcePath, linkFrom: widget.linkFrom),
        Padding(
          padding: EdgeInsets.only(top: look.touch ? 0 : 6),
          child: Wrap(
            spacing: 18,
            children: [
              ...widget.links,
              HubLink(
                raw ? '書式を付けて見る' : '原文のまま見る',
                key: const Key('review-body-toggle'),
                size: look.small,
                color: look.sub,
                onPressed: () => setState(() => raw = !raw),
              ),
              if (widget.older.isNotEmpty)
                HubLink(
                  '編集する前の文（${widget.older.length}件）',
                  key: const Key('review-older'),
                  size: look.small,
                  color: look.sub,
                  expanded: history,
                  onPressed: () => setState(() => history = !history),
                ),
            ],
          ),
        ),
        if (history)
          for (final before in widget.older.reversed)
            Padding(
              key: Key('review-older-${before.sourceId}'),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${compactTime(before.at ?? before.receivedAt)}の文',
                    style: look.numberStyle,
                  ),
                  const SizedBox(height: 2),
                  _text(look, before.body, before.path),
                ],
              ),
            ),
      ],
    );
  }
}
