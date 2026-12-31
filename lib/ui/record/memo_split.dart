part of '../record_view.dart';

/// 記録の中身の、話ごとに分けたメモ・分けてできたメモ・話が混ざっているかもしれないメモの案内と操作。
extension _RecordMemoSplit on _RecordDetailState {
  List<Widget> _split() {
    if (root.kind != 'memo' || root.pending) return const [];
    final id = inputId,
        look = HubLook.of(context),
        split = repo.memoSplits.splits[id],
        request = repo.memoSplitRequestFor(id),
        from = root.metadata['split_from'],
        original = from is Map ? from['input_id'] : null,
        mixed = repo.mixedMemos.memos.any((m) => m.inputId == id),
        blocked = busy || c.composing;
    if (split == null && request == null && original == null && !mixed) {
      return const [];
    }
    Widget link(String inputId, String? place) {
      final target = repo.inputRecord(inputId);
      return Padding(
        key: Key('memo-split-link-$inputId'),
        padding: const EdgeInsets.only(top: 2),
        child: target == null
            ? say('（まだ届いていません: $inputId）')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _recordLine(target, name: 'メモ'),
                  if (place != null) say(place),
                ],
              ),
      );
    }

    return [
      inset(
        Column(
          key: const Key('memo-split'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (split != null) ...[
              PhraseText(
                'このメモは、${split.parts.length}つに分けています。項目や件数は、分けたメモの方で数えます。直すときは、分けたメモの方を直してください。',
                style: look.bodyStyle,
              ),
              for (final p in split.parts)
                link(
                  p.inputId,
                  p.project == null
                      ? 'プロジェクト未定'
                      : repo.dayPlaceTitle(p.project!),
                ),
              if (request == null)
                HubLink(
                  '分けるのをやめる',
                  key: const Key('memo-split-undo'),
                  onPressed: blocked
                      ? null
                      : () => undoMemoSplit(context, c, id),
                ),
            ],
            if (original is String) ...[
              say(
                hidden
                    ? '別のメモを分けてできたメモです。いまは分けるのをやめているので、件数や一覧では数えません。もとのメモ:'
                    : '別のメモを、話ごとに分けてできたメモです。もとのメモ:',
              ),
              link(original, null),
            ],
            if (mixed && request == null)
              HubNote(
                children: [
                  PhraseText(
                    '複数の話が混ざっているかもしれません（2つ以上のプロジェクトに結び付いています）。',
                    style: look.bodyStyle,
                  ),
                  Wrap(
                    spacing: 20,
                    children: [
                      HubLink(
                        '話ごとに分ける',
                        key: const Key('memo-mixed-split'),
                        onPressed:
                            blocked || repo.splittableMemo(root.id) == null
                            ? null
                            : () => splitMemo(context, c, root.id),
                      ),
                      HubLink(
                        'このままでいい',
                        key: const Key('memo-mixed-keep'),
                        onPressed: blocked
                            ? null
                            : () => keepMixedMemo(context, c, id),
                      ),
                    ],
                  ),
                ],
              ),
            if (request != null)
              WaitingLine(
                switch (request.action) {
                  'split' => '話ごとに分けるよう頼みました（反映待ち）。',
                  'undo' => '分けるのをやめるよう頼みました（反映待ち）。',
                  _ => '「このままでいい」を送りました（反映待ち）。',
                },
                key: const Key('memo-split-waiting'),
                controller: c,
                requestId: request.id,
              ),
          ],
        ),
      ),
    ];
  }
}
