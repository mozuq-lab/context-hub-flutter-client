part of '../repository.dart';

/// 1つのメモを話ごとに分けた記録（`90_system/memo-splits/`）と、本体が選んだ「混ざっているかも」の一覧の読み取り。
/// 分けている元のメモと、分けるのをやめたメモは、本体と同じく件数・一覧・関連する記録では数えない。
extension HubRepositoryMemoSplits on HubRepository {
  /// 分け方の記録を読む。原文をまとめる（`_corrections`）前に読む。記録は対応前の本体では作られない。
  void _readMemoSplits() {
    final records = <MemoSplitRecord>[];
    for (final path in _files.keys) {
      final id = memoSplitFilePattern.firstMatch(path)?[1];
      if (id == null) continue;
      try {
        final record = JsonRecord.decode(_files[path]!);
        if (newerSchema(record.raw)) {
          _noteNewer(path);
        } else {
          records.add(readMemoSplitRecord(record, id));
        }
      } catch (error) {
        _problem(path, error);
      }
    }
    memoSplits = MemoSplitState(records);
  }

  /// 分けた記録があるのに、分けたメモの原文がない（まだ届いていない・競合した）ことを示す。元のメモは数えないので、
  /// 示さないとその話がどこにも出ない（本体の`splitsMissingInputs`と同じ）。
  void _checkSplitInputs() {
    for (final split in memoSplits.splits.values) {
      final missing = split.parts
          .where((p) => !_inputs.containsKey(p.inputId))
          .length;
      if (missing == 0) continue;
      final original = _inputs[split.inputId];
      warnings.add(
        '話ごとに分けたメモのうち$missing件の原文がまだ届いていません。その話はどの一覧にも出ません。同期の後に読み直してください。'
        '${original == null ? '' : '（もとのメモ: ${original.path}）'}',
      );
    }
  }

  void _readMixedMemos() {
    if (!intakeFeatures.memoSplits) return;
    final raw = _files[mixedMemosPath];
    if (raw == null) return;
    try {
      final record = JsonRecord.decode(raw);
      if (newerSchema(record.raw)) {
        _noteNewer(mixedMemosPath);
        return;
      }
      _mixed = readMixedMemos(record);
    } catch (error) {
      _problem(mixedMemosPath, error);
    }
  }

  /// 件数・一覧で数えない原文か（分けている元のメモ・分けるのをやめたメモ。その訂正も含む）。
  bool hiddenBySplit(String sourceId) => _splitHidden.contains(sourceId);

  bool _hiddenIdea(HubRecord r) =>
      r.kind == 'idea' &&
      r.sourceId.startsWith('IDEA-') &&
      hiddenBySplit('IN-${r.sourceId.substring(5)}');

  /// 「混ざっているかも」に今出すメモ（分けた・「このままでいい」と答えた・依頼を反映待ちのものを除く。新しい順）と件数。
  ({int total, List<MixedMemo> memos}) get mixedMemos {
    final list = [
      for (final m in _mixed.memos)
        if (_inputs.containsKey(m.inputId) &&
            !hiddenBySplit(m.inputId) &&
            !memoSplits.kept.contains(m.inputId) &&
            memoSplitRequestFor(m.inputId) == null)
          m,
    ];
    return (
      total: _mixed.total - (_mixed.memos.length - list.length),
      memos: list,
    );
  }

  /// 記録[recordId]のメモを話ごとに分けられるか（分けられるなら、分ける最新の本文の記録）。
  /// 本体も同じ理由で断る。まとまりが1つしかないメモには出さない。
  HubRecord? splittableMemo(String recordId) {
    final chain = correctionChainOf(recordId), root = chain?.first;
    if (!intakeFeatures.memoSplits || chain == null || root == null) {
      return null;
    }
    final meta = root.metadata['meta'];
    if (root.kind != 'memo' ||
        (meta is Map && meta['capture_mode'] == 'insight-answer') ||
        root.metadata['split_from'] != null ||
        root.metadata['attachment'] != null ||
        hiddenBySplit(root.sourceId) ||
        isReference(root) ||
        memoSplitRequestFor(root.sourceId) != null ||
        correctionRequestIdFor(root.id) != null ||
        memoBlocks(chain.last.body).length < 2) {
      return null;
    }
    return chain.last;
  }

  /// 反映を待っている、元のメモへの分ける・やめる・「このままでいい」の依頼。
  ({String id, String action})? memoSplitRequestFor(String inputId) =>
      _outstandingMemoSplits[inputId];

  /// 元のメモの項目に付いた印のうち、分けたメモに引き継げそうにないもの（項目の文が、分ける範囲のどこにも出てこない。
  /// 本体の`splitMarkNotices`と同じ）。
  List<({String text, List<String> marks})> splitMarkNotices(
    String inputId,
    Iterable<String> texts,
  ) {
    String compact(String t) =>
        unicode.nfkc(t).replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final bodies = texts.map(compact).toList();
    return [
      for (final item in [
        ...unassignedItems,
        for (final p in projects.values) ...p.nowItems,
      ])
        if (item.inputId == inputId &&
            !bodies.any((b) => b.contains(compact(item.text))))
          if (_markNames(item) case final marks when marks.isNotEmpty)
            (text: item.text, marks: marks),
    ];
  }

  List<String> _markNames(NowItemRef i) => [
    if (i.resolutionId != null) '完了・もうやらない',
    if (i.scheduleId != null) '期日・見直す日',
    if (i.effort != null) '手間の目安',
    if (i.contexts.isNotEmpty) '場所・道具の札',
    if (i.references.isNotEmpty) '添えた資料',
    if (i.waitingId != null) '返事待ち',
    if (i.agendaId != null) '次に話すこと',
    if (i.promiseId != null) '頼まれたこと',
    if (i.delegationId != null) 'AIに任せる',
    if (i.question != null) 'AIからの質問',
    if (i.options.isNotEmpty) '選択肢',
    if (i.milestoneMarkId != null) '節目',
    if (i.somedayId != null) 'いつかやる',
    if (i.steps != null) '手順',
    if (i.after != null) '先に済ませること',
    if (i.progressId != null) '取りかかり中',
    if (i.notes != null) '項目についてのメモ',
  ];

  /// 依頼の反映状況。分け方の記録が同期されていれば反映済みとする。
  void _memoSplitRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final action = m['action'] as String;
    if (item.state == 'waiting' ||
        (item.state == 'accepted' && !memoSplits.ids.contains(recordId))) {
      // 依頼は訂正の記録を指すこともあるので、元のメモで覚える。
      final target =
          _unitBySource[m['input_id']]?.root.sourceId ??
          m['input_id'] as String;
      _outstandingMemoSplits[target] = (id: item.id, action: action);
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。分けた記録の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = switch (action) {
        'split' => 'メモを話ごとに分けました。分けたメモは、Mac miniが次に動いたときにAIが読み取ります。',
        'undo' => '分けるのをやめ、もとのメモに戻しました。',
        _ => '「このままでいい」をMac miniが記録しました。',
      };
    }
  }
}
