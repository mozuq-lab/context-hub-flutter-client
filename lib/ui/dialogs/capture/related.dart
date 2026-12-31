part of '../capture_dialog.dart';

/// 書いている途中に出す、関係ありそうな過去の記録（端末内の記録だけで探す）。
extension _CaptureRelated on _CaptureDialogState {
  Future<void> _findRelated() async {
    if (!mounted) return;
    final repo = widget.controller.repository;
    if (!_showRelated || locked || widget.answer != null || repo == null) {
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
    final next = relatedRecords(
      repo,
      text.text,
      index: index,
      project: project,
    );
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

  /// 関係ありそうな記録の一覧。開く・文脈かごに入れる・同じプロジェクトで保存するを選べる。
  Widget _relatedBox() {
    final repo = widget.controller.repository,
        scheme = Theme.of(context).colorScheme;
    if (repo == null) return const SizedBox.shrink();
    return Container(
      key: const Key('related-records'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(hubRadiusSmall),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '前に書いた、関係ありそうなメモ',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          fieldNote(
            context,
            '同じことを書いていないか、続きの話ではないかを確かめられます。この端末に読み込んだ記録だけを、文字の重なりで探しています。',
            top: 2,
          ),
          // 行ごとの「…で保存する」が次の行に付いて見えないよう、線で区切る。
          for (final (i, hit) in _related.indexed) ...[
            if (i > 0) const Divider(height: 17),
            _relatedRow(repo, hit),
          ],
        ],
      ),
    );
  }

  Widget _relatedRow(HubRepository repo, RelatedRecord hit) {
    final owner = hit.owner == null ? null : repo.projects[hit.owner];
    final inferred = hit.related.where((id) => id != hit.owner);
    // 本人が指定したプロジェクトは、まだ同期されていなくても、AIの推測とは書かない。
    final where = owner != null
        ? owner.title
        : hit.owner != null
        ? hit.owner!
        : inferred.isNotEmpty
        ? '${repo.projects[inferred.first]?.title ?? inferred.first}（AIの推測）'
        : 'プロジェクト未定';
    final canUseProject =
        owner != null &&
        !owner.merged &&
        project == null &&
        widget.draft == null &&
        widget.about == null &&
        !locked;
    return Padding(
      key: Key('related-${hit.root.id}'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.latest.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w500),
                ),
                Text(
                  '${hit.root.at == null ? timeLabel(null) : hubToday(hit.root.at)} · $where${hit.latest.kind == 'correction' ? ' · 編集済み' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  searchSnippet(hit.latest.body, hit.shared.take(5).toList()),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (canUseProject)
                  TextButton(
                    key: Key('related-project-${hit.root.id}'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () {
                      _update(() {
                        project = owner.id;
                        _formGeneration++;
                      });
                      _schedulePersist();
                    },
                    child: Text('「${owner.title}」で保存する'),
                  ),
              ],
            ),
          ),
          IconButton(
            key: Key('related-open-${hit.root.id}'),
            // 書いている間は開いた画面の「編集」を押せないため、編集の案内は出さない。
            tooltip: '開く（同じ内容なら、この入力を閉じてから記録の画面で編集できます）',
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    RecordView(controller: widget.controller, record: hit.root),
              ),
            ),
          ),
          BasketToggle(controller: widget.controller, record: hit.root),
        ],
      ),
    );
  }
}
