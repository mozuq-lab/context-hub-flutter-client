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

  Widget _researchNote(BuildContext context) => ListenableBuilder(
    listenable: text,
    builder: (context, _) {
      final body = text.text;
      if (memoResearchMarker(body) == null) return const SizedBox.shrink();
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
      final question = memoResearchQuestion(body);
      if (!memoResearchHasSubject(question)) {
        return fieldNote(
          context,
          '「調べて」の印の後に調べることが書かれていないため、「調べてまとめる」には頼みません。',
          key: const Key('memo-research-empty'),
        );
      }
      return CheckboxListTile(
        key: const Key('memo-research'),
        contentPadding: EdgeInsets.zero,
        visualDensity: formTileDensity,
        horizontalTitleGap: formTileGap,
        controlAffinity: ListTileControlAffinity.leading,
        value: !_researchOff,
        onChanged: locked
            ? null
            : (v) {
                _update(() => _researchOff = !(v ?? true));
                _schedulePersist();
              },
        title: Text('「調べてまとめる」にも頼む', style: formTileTitle(context)),
        subtitle: Text(
          _researchOff
              ? 'メモとしてだけ保存します。'
              : '最初の「調べて」の印で、「${clip(question.replaceAll(RegExp(r'\s+'), ' '), 60)}」をAIがWebで調べ、下書きにします。'
                    '保存してから15分ほどは調べないので、その間なら「調べてまとめる」から取り消せます。',
        ),
      );
    },
  );
}
