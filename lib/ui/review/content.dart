part of '../review_view.dart';

class ReviewContent extends StatelessWidget {
  const ReviewContent({
    super.key,
    required this.controller,
    required this.item,
    this.links = true,
  });
  final HubController controller;
  final ReviewCandidate item;
  final bool links;
  @override
  Widget build(BuildContext context) {
    final repo = controller.repository!;
    Widget source(String id) {
      final record = repo.records.values
          .where((r) => r.sourceId == id)
          .firstOrNull;
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (links && record != null)
              TextButton(
                key: const Key('review-source'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        RecordView(controller: controller, record: record),
                  ),
                ),
                child: Text('元のメモを開く: $id'),
              )
            else
              SelectableText(id, style: const TextStyle(fontSize: 12)),
            if (record == null)
              const Text('元のメモが未同期です。', style: TextStyle(height: 1.7))
            else
              // メモの本文は、記録の画面と同じ書式で1枚の面に載せ、候補の説明と分ける。
              ReviewBody(
                key: Key('review-source-body-$id'),
                controller: controller,
                text: record.body,
                sourcePath: record.path,
                links: links,
              ),
          ],
        ),
      );
    }

    final projectDetails = item.kind == 'project'
        ? '別名: ${item.aliases.join('、')}\n検索語: ${item.keywords.join('、')}'
        : null;
    final previous = item.supersedes == null
        ? null
        : repo.snapshot.files.entries
              .where((e) => e.key.endsWith('/${item.supersedes}.md'))
              .firstOrNull;
    String? previousBody;
    if (previous != null) {
      try {
        previousBody = parseMarkdown(previous.value).body;
      } catch (_) {
        // 読めないときは、下で形式を確認できない旨を示す。
      }
    }
    final target = item.adoptedTarget,
        targetId = target == null ? null : targetIdNote(controller, target);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (target != null) Text('使う場所: ${targetLabel(controller, target)}'),
        if (item.retired) Text('使うのをやめた日: ${item.retiredAt ?? "記録あり"}（本文と記録は残っています）'),
        // 使う場所の行が、すぐ下の見出しにくっついて見えないようにする。
        if (target != null || item.retired) const SizedBox(height: 12),
        Text(
          '主張・内容',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        SelectableText(
          item.claim,
          style: const TextStyle(fontSize: 16, height: 1.7),
        ),
        if (projectDetails != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SelectableText(projectDetails),
          ),
        const SizedBox(height: 20),
        const Text('候補になった理由', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SelectableText(
          item.rationale.isEmpty ? '理由の記載はありません。' : item.rationale,
        ),
        const SizedBox(height: 20),
        SelectableText(
          '候補: ${item.id}\n生成: ${item.generatedAt ?? '未取得'}${item.decisionId == null ? '' : '\n判断: ${item.decisionId}'}${targetId == null ? '' : '\n使う場所のID: $targetId'}',
          style: const TextStyle(fontSize: 12, height: 1.8),
        ),
        const SizedBox(height: 20),
        Text(
          '元のメモ・訂正履歴',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (item.inputIds.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('自分で作った候補です（元のメモはありません）。'),
          ),
        for (final id in item.inputIds) source(id),
        if (item.supersedes != null) ...[
          const SizedBox(height: 20),
          const Text('置き換え元', style: TextStyle(fontWeight: FontWeight.bold)),
          SelectableText(item.supersedes!),
          if (previous == null)
            const Text('未同期です。')
          else if (previousBody == null)
            const Text('置き換え元の形式を確認できません。')
          else
            ReviewBody(
              key: const Key('review-previous-body'),
              controller: controller,
              text: previousBody,
              sourcePath: previous.key,
              links: links,
            ),
        ],
      ],
    );
  }
}

/// 元のメモ・置き換え元の本文を、1枚の面に載せて示す。
///
/// 書式を付けて示し、「原文のまま見る」で文字のままの原文に切り替えられる。Markdownの表示では
/// HTMLだけの行・リンクの宛先・参照の定義が見えなくなるため、判断の前に原文を確かめられるようにする
/// （方針などにする文そのものは、[ReviewContent]が初めから文字のまま示す）。
class ReviewBody extends StatefulWidget {
  const ReviewBody({
    super.key,
    required this.controller,
    required this.text,
    required this.sourcePath,
    this.links = true,
  });
  final HubController controller;
  final String text, sourcePath;

  /// falseなら、本文の中のリンクを押しても開かない（確認のダイアログの中）。
  final bool links;
  @override
  State<ReviewBody> createState() => _ReviewBodyState();
}

class _ReviewBodyState extends State<ReviewBody> {
  bool raw = false;
  @override
  Widget build(BuildContext context) => Column(
    // 短い本文でも面の幅がそろうよう、横いっぱいに広げる。
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Card(
        margin: const EdgeInsets.only(top: 4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: raw
              ? SelectableText(
                  widget.text,
                  key: const Key('review-body-raw'),
                  style: const TextStyle(height: 1.7),
                )
              : SafeMarkdown(
                  text: widget.text,
                  sourcePath: widget.sourcePath,
                  controller: widget.controller,
                  links: widget.links,
                  onRecord: (id) {
                    final linked = widget.controller.repository?.records[id];
                    if (linked == null) return;
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => RecordView(
                          controller: widget.controller,
                          record: linked,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('review-body-toggle'),
          onPressed: () => setState(() => raw = !raw),
          icon: Icon(raw ? Icons.notes : Icons.code, size: 18),
          label: Text(raw ? '書式を付けて見る' : '原文のまま見る'),
        ),
      ),
    ],
  );
}
