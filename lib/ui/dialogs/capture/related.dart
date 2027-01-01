part of '../capture_dialog.dart';

/// 書いている途中に出す、関係ありそうな前のメモ（端末内の記録だけで探す）。
extension _CaptureRelated on _CaptureDialogState {
  Future<void> _findRelated() async {
    if (!mounted) return;
    final repo = widget.controller.repository;
    if (!_showRelated ||
        locked ||
        way != WriteWay.memo ||
        widget.answer != null ||
        repo == null) {
      if (_related.isNotEmpty) _update(() => _related = const []);
      return;
    }
    // 記録の特徴は読み込みごとに1回だけ作る（記録が多ければ別のisolateで作り、入力を止めない）。
    final RelatedIndex index;
    try {
      index = await relatedIndex(repo);
    } catch (_) {
      return; // 探せなくても入力は続ける。
    }
    // 待つ間に閉じた・読み直した・設定を止めたときは、古い結果を出さない。
    if (!mounted || widget.controller.repository != repo || !_showRelated) {
      return;
    }
    final next = [
      for (final hit in relatedRecords(
        repo,
        text.text,
        index: index,
        project: project,
      ))
        // 続きを書いているときの、前のメモは上に出ている。
        if (hit.root.id != widget.continues?.id) hit,
    ];
    // 読み直しで点や本文が変わることがあるので、毎回置き換える。
    if (next.isNotEmpty || _related.isNotEmpty) {
      _update(() => _related = next);
    }
  }

  Future<void> _setShowRelated(bool value) async {
    _update(() {
      _showRelated = value;
      if (!value) _related = const [];
    });
    if (value) _findRelated();
    try {
      await _drafts.setRelatedEnabled(value);
    } catch (_) {
      // 設定を残せなくても入力は続ける。
    }
  }

  /// 関係ありそうなメモ。押すと一覧を開く。行を押すと、記録を上に重ねて開く。
  Widget? _relatedFold(BuildContext context) {
    final repo = widget.controller.repository;
    if (_related.isEmpty ||
        !_showRelated ||
        locked ||
        way != WriteWay.memo ||
        repo == null) {
      return null;
    }
    return HubFold(
      '関係ありそうなメモ',
      key: const Key('related-records'),
      tapKey: const Key('related-fold'),
      quiet: true,
      note: '${_related.length}件',
      open: _relatedOpen,
      onChanged: (open) => _update(() => _relatedOpen = open),
      children: [for (final hit in _related) _relatedRow(context, repo, hit)],
    );
  }

  Widget _relatedRow(
    BuildContext context,
    HubRepository repo,
    RelatedRecord hit,
  ) {
    final look = HubLook.of(context),
        owner = hit.owner == null ? null : repo.projects[hit.owner],
        inferred = hit.related.where((id) => id != hit.owner),
        // 本人が指定したプロジェクトは、まだ同期されていなくても、AIの推測とは書かない。
        where = owner != null
            ? owner.title
            : hit.owner != null
            ? hit.owner!
            : inferred.isNotEmpty
            ? '${repo.projects[inferred.first]?.title ?? inferred.first}（AIの推測）'
            : 'プロジェクト未定',
        canUseProject =
            owner != null &&
            !owner.merged &&
            project == null &&
            widget.draft == null &&
            widget.about == null,
        at = hit.root.at ?? hit.root.receivedAt,
        title = hit.latest.title,
        part = searchSnippet(hit.latest.body, hit.shared.take(5).toList()),
        note = [
          if (at != null) nextWritten(hubToday(at), hubToday()),
          where,
          if (hit.latest.kind == 'correction') '編集済み',
        ].join('・'),
        // 頭の印の幅だけ下げて、見出しの文の下にそろえる。
        inset = look.touch
            ? 48.0
            : 42.0;
    // 題と同じことしか書いていない抜き出しは、繰り返さない。
    String bare(String text) => text.replaceAll(RegExp(r'[\s…]+'), '');
    final more = !bare(title).contains(bare(part));
    return Column(
      key: Key('related-${hit.root.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HubTap(
          key: Key('related-open-${hit.root.id}'),
          radius: look.r1,
          label: '前のメモを開く: $title、${more ? '$part、' : ''}$note',
          onTap: busy || _finished ? null : () => _openRelated(hit.root),
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 6, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: hit.root.origin == 'user-note'
                      ? look.ownStyle(look.touch ? 16 : 15)
                      : look.bodyStyle,
                ),
                if (more)
                  Text(
                    part,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: look.noteStyle,
                  ),
                Text(note, style: look.numberStyle),
              ],
            ),
          ),
        ),
        if (canUseProject)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, 14, 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                '「${owner.title}」で保存する',
                key: Key('related-project-${hit.root.id}'),
                size: look.small,
                onPressed: () => _setProject(owner.id),
              ),
            ),
          ),
      ],
    );
  }

  void _openRelated(HubRecord record) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => RecordView(controller: widget.controller, record: record),
    ),
  );
}
