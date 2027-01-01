part of 'work_items.dart';

const _events = {
  'create': '本人が追加',
  'accept': '採用',
  'edit': '編集',
  'select': '今日に追加',
  'unselect': '今日の選択から外した',
  'link': '関連付け',
  'dismiss': '見送り',
  'restore': '候補に戻した',
  'undo_accept': '採用・関連付けを取り消した',
  'complete': '完了',
  'reopen': '再開',
  'close': '結論なしで終了',
  'hold': '保留',
  'resume': '検討を再開',
  'decide': '結論を記録',
  'reconsider': '再検討',
  'withdraw': '決定を撤回',
};

/// 比較画面から従来の操作を送らないよう、原文は読むだけの画面で開く。
Future<void> showWorkSource(BuildContext context, HubRecord record) =>
    showForm<void>(
      context,
      (ctx) => HubAlertDialog(
        title: Text(record.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        onClose: () => Navigator.pop(ctx),
        content: SizedBox(
          width: 520,
          child: DialogScroll(child: SelectableText(record.body)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );

extension _Sources on _ItemState {
  // 本体の一覧と原文のどちらが先に届いても、古い引用から確定しない。
  ({bool pending, bool old, HubRecord? newer}) correctionFor(WorkRow source) {
    final repo = c.repository;
    final id = source['input_id'], revision = source['revision'];
    final pending = repo?.correctionRequestIdForInput(id) != null;
    final correction = rows('corrections')
        .where((r) => r['input_id'] == id && r['revision'] == revision)
        .firstOrNull;
    final latest = correction?['latest_id'];
    final root = repo?.inputRecord(id);
    final chain = root == null ? null : repo?.correctionChainOf(root.id);
    if (chain != null &&
        chain.last.sourceId != revision &&
        chain.any((entry) => entry.sourceId == revision)) {
      return (pending: pending, old: true, newer: chain.last);
    }
    return (
      pending: pending,
      old: correction != null,
      newer: latest == null ? null : repo?.inputRecord(latest),
    );
  }

  Iterable<Widget> sources() sync* {
    final refs = widget.candidate
        ? [row['source_ref'] as WorkRow]
        : (row['sources'] as List).cast<WorkRow>();
    final repo = c.repository;
    for (final source in refs) {
      final revision = source['revision'];
      final record = repo?.inputRecord(revision);
      yield const Divider();
      yield Text('出典　${record?.title ?? revision}');
      if (record == null) {
        yield entryNote(context, '元の記録はまだこの端末に届いていません。');
      } else {
        yield Text(timeLabel(record.at));
        if (record.kind == 'work-summary') {
          yield entryNote(context, 'AI作業要約・未検証');
        }
        // 本体と同じく、改行をそろえてからUnicodeコードポイントで切り出す。
        final points = record.body
            .replaceAll(RegExp(r'\r\n?'), '\n')
            .runes
            .toList();
        final int start = source['start'], end = source['end'];
        if (end <= points.length) {
          final quote = String.fromCharCodes(points.sublist(start, end));
          if (!widget.candidate || quote == row['quote']) {
            final before = (start - 32).clamp(0, points.length);
            final after = (end + 32).clamp(0, points.length);
            yield Text(
              '${before > 0 ? '…' : ''}${String.fromCharCodes(points.sublist(before, after))}${after < points.length ? '…' : ''}',
            );
          }
        }
        yield TextButton(
          onPressed: () => showWorkSource(context, record),
          child: const Text('元のメモを見る'),
        );
      }
      final (:pending, :old, :newer) = correctionFor(source);
      if (pending) yield entryNote(context, '元の記録の編集を反映中です。');
      if (old) {
        yield entryNote(context, 'この根拠は以前の版です。');
        if (newer != null) {
          yield TextButton(
            onPressed: () => showWorkSource(context, newer),
            child: const Text('編集後の記録を見る'),
          );
        }
      }
    }
    final key = widget.candidate ? 'candidate_id' : 'item_id';
    final history = rows('history').where((event) => event[key] == row[key]);
    if (history.isNotEmpty) {
      yield const Divider();
      yield const Text('これまでの経緯');
      for (final event in history) {
        yield Text(
          '${timeLabel(DateTime.tryParse(event['recorded_at']))}　${_events[event['action']] ?? '変更'}',
        );
      }
    }
  }
}
