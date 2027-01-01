part of '../capture_dialog.dart';

/// メモの最初に「調べて:」などの印を付けたときの案内と、「調べてまとめる」に頼むかの切り替え（本体がメモを依頼にもする）。
extension _CaptureResearchNote on _CaptureDialogState {
  /// 印を付けたメモを、本体が依頼にもするメモか。資料・調べた結果から作るメモ・作業の記録の下書きは、本体が印を見ない。
  bool get _canMemoResearch =>
      (widget.controller.repository?.intakeFeatures.memoResearch ?? false) &&
      kind == 'memo' &&
      !reference &&
      widget.draft == null &&
      widget.research == null;

  /// 保存するメモ[body]に添える`research`。印を付けたメモで本人が「調べない」を選んだときだけfalseを送る（ほかは本体が印で見分ける）。
  bool? _researchFieldFor(String body) =>
      _canMemoResearch && _researchOff && memoResearchMarker(body) != null
      ? false
      : null;

  bool _asksResearch(String part) =>
      memoResearchMarker(part) != null &&
      memoResearchHasSubject(memoResearchQuestion(_redacted(part)));

  /// 「前のまとまりと一緒にする」で印と本文がつながることがある。保存する話が変わるたびに、依頼の件数を数え直す。
  Widget _splitResearchNote(List<String> texts) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      if (!_canMemoResearch) return const SizedBox.shrink();
      final count = texts.where(_asksResearch).length;
      if (count == 0) return const SizedBox.shrink();
      return StatefulBuilder(
        builder: (context, refresh) => _researchToggle(
          context,
          'この分け方では、最初に「調べて」の印がある話のうち$count件をAIがWebで調べて下書きにします。',
          refresh: refresh,
        ),
      );
    },
  );

  /// 話ごとに分けて送れるときの、分けた話の最初の印の数（本体は分けた話ごとに印を見る）。
  int _markedBlocks(String body) => !_canSplit
      ? 0
      : memoBlocks(body)
            .where((b) => _asksResearch(body.substring(b.start, b.end)))
            .length;

  /// 本体は伏せ字にした本文から問いを作るので、案内も伏せ字にした文で示す。
  String _redacted(String body) =>
      widget.controller.repository?.secretPolicy.redact(body) ??
      SecretPolicy.builtin.redact(body);

  Widget _researchNote(BuildContext context) => ListenableBuilder(
    // 本体の機能一覧が読み直しで変わったときも、案内を出し直す。
    listenable: Listenable.merge([text, widget.controller]),
    builder: (context, _) {
      final body = text.text;
      final blocks = _markedBlocks(body);
      if (memoResearchMarker(body) == null) {
        // メモの途中の話に印があるときは、分けて送ると、その話が依頼になる。
        if (blocks == 0 || !_canMemoResearch) return const SizedBox.shrink();
        return _researchToggle(
          context,
          '「話ごとに分けて送る」と、最初に「調べて」の印がある話（$blocks件）は、AIがWebで調べて下書きにします。',
        );
      }
      // 資料として保存するメモは、本体が印があっても依頼にしない。
      if (kind == 'memo' &&
          reference &&
          (widget.controller.repository?.intakeFeatures.memoResearch ??
              false)) {
        return fieldNote(
          context,
          '資料として保存するメモは、「調べて」の印があっても「調べてまとめる」には頼みません。',
          key: const Key('memo-research-reference'),
        );
      }
      if (!_canMemoResearch) return const SizedBox.shrink();
      final question = memoResearchQuestion(_redacted(body));
      if (!memoResearchHasSubject(question)) {
        return fieldNote(
          context,
          '「調べて」の印の後に調べることが書かれていないため、「調べてまとめる」には頼みません。',
          key: const Key('memo-research-empty'),
        );
      }
      return _researchToggle(
        context,
        '最初の「調べて」の印で、「${clip(question.replaceAll(RegExp(r'\s+'), ' '), 60)}」をAIがWebで調べ、下書きにします。'
        '${blocks > 1 ? '「話ごとに分けて送る」ときは、最初に印がある話（$blocks件）ごとに頼みます。' : ''}',
      );
    },
  );

  /// 「調べてまとめる」にも頼むかの切り替え。「調べない」は、分けて送るときも印があるすべての話に当てる。
  Widget _researchToggle(
    BuildContext context,
    String plan, {
    StateSetter? refresh,
  }) {
    return CheckboxListTile(
      key: Key(refresh == null ? 'memo-research' : 'split-research'),
      contentPadding: EdgeInsets.zero,
      visualDensity: formTileDensity,
      horizontalTitleGap: formTileGap,
      controlAffinity: ListTileControlAffinity.leading,
      value: !_researchOff,
      onChanged: locked
          ? null
          : (v) {
              _update(() => _researchOff = !(v ?? true));
              refresh?.call(() {});
              _schedulePersist();
            },
      title: Text('「調べてまとめる」にも頼む', style: formTileTitle(context)),
      subtitle: Text(
        _researchOff
            ? 'メモとしてだけ保存します。'
            : '${plan}Mac miniが受け取ってから15分ほどは調べないので、その間なら「調べてまとめる」から取り消せます。',
      ),
    );
  }
}
