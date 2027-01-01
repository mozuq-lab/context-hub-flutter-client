part of '../capture_dialog.dart';

/// メモの最初に「調べて:」などの印を付けたときの案内と、「調べてまとめる」にも頼むかの印（印のあるメモは、本体が依頼にもする）。
extension _CaptureResearchNote on _CaptureDialogState {
  /// 印を付けたメモを、本体が依頼にもするか。資料・調べた結果から作るメモ・作業の記録の下書きでは、本体は印を見ない。
  bool get _canMemoResearch =>
      (widget.controller.repository?.intakeFeatures.memoResearch ?? false) &&
      kind == 'memo' &&
      !reference &&
      widget.draft == null &&
      widget.research == null;

  /// 保存するメモ[body]に添える`research`。印を付けたメモで、本人が頼まないことにしたときだけfalseを送る（ほかは本体が印で見分ける）。
  bool? _researchFieldFor(String body) =>
      _canMemoResearch && _researchOff && memoResearchMarker(body) != null
      ? false
      : null;

  /// メモ[body]から、調べてもらうこと。印がないか、印の後に調べることが書かれていなければnull。
  /// 本体は伏せ字にした文から作るので、ここでも伏せ字にした文から作る。
  String? _researchQuestion(String body) {
    if (memoResearchMarker(body) == null) return null;
    final question = memoResearchQuestion(
      (widget.controller.repository?.secretPolicy ?? SecretPolicy.builtin)
          .redact(body),
    );
    return memoResearchHasSubject(question) ? question : null;
  }

  /// 話ごとに分けて送れるときの、調べてもらう話の数（本体は、分けた話ごとに印を見る）。
  int _researchBlocks(String body) => !_canSplit
      ? 0
      : memoBlocks(body)
            .where(
              (b) => _researchQuestion(body.substring(b.start, b.end)) != null,
            )
            .length;

  /// 分けて送る画面での、いまの分け方[texts]で頼む話の数と、頼むかの印。まとめ方で印と本文がつながることがあるので、分け方が変わるたびに
  /// 数え直す。
  Widget _splitResearchNote(List<String> texts) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final count = !_canMemoResearch
          ? 0
          : texts.where((part) => _researchQuestion(part) != null).length;
      return count == 0
          ? const SizedBox.shrink()
          : StatefulBuilder(
              builder: (context, refresh) => _researchCheck(
                'この分け方では、最初に「調べて」の印がある話（$count件）を、AIがWebで調べて、下書きを書きます。',
                refresh: refresh,
              ),
            );
    },
  );

  /// 保存したメモ[sent]を、本体が「調べてまとめる」の依頼にもするか。
  bool _asksResearch(WritingDraft sent) =>
      _canMemoResearch &&
      !sent.noResearch &&
      _researchQuestion(sent.text) != null;

  /// 書いた文に合わせて替わる案内。本体の機能一覧が読み直しで変わったときも、出し直す。
  Widget _researchNote() => ListenableBuilder(
    listenable: Listenable.merge([text, widget.controller]),
    builder: (context, _) {
      final body = text.text;
      if (memoResearchMarker(body) == null) {
        // メモの途中の話に印があるときは、分けて送ると、その話を調べてもらえる（頼むかは、分ける画面で選ぶ）。
        final blocks = _canMemoResearch ? _researchBlocks(body) : 0;
        return blocks == 0
            ? const SizedBox.shrink()
            : WriteNote(
                '「調べて」の印が最初にないので、このまま保存すると、調べません。「ほか」の「話ごとに分けて送る」から送ると、印がある話（$blocks件）を調べてもらえます。',
                key: const Key('memo-research-split'),
                top: 10,
              );
      }
      if (!_canMemoResearch) {
        // 資料として保存するメモでは、本体は印があっても依頼にしない。
        return reference &&
                (widget.controller.repository?.intakeFeatures.memoResearch ??
                    false)
            ? const WriteNote(
                '資料として保存するメモは、「調べて」の印があっても、「調べてまとめる」には頼みません。',
                key: Key('memo-research-reference'),
                top: 10,
              )
            : const SizedBox.shrink();
      }
      final question = _researchQuestion(body), blocks = _researchBlocks(body);
      if (question == null) {
        return const WriteNote(
          '「調べて」の印の後に、調べてほしいことを書くと、「調べてまとめる」にも頼めます。',
          key: Key('memo-research-empty'),
          top: 10,
        );
      }
      return _researchCheck(
        '「${clip(question.replaceAll(RegExp(r'\s+'), ' '), 60)}」を、AIがWebで調べて、下書きを書きます。'
        '${blocks > 1 ? '「話ごとに分けて送る」ときは、印がある話（$blocks件）を、それぞれ調べます。' : ''}',
      );
    },
  );

  /// 「調べてまとめる」にも頼むかの印。外すと、分けて送るときも、どの話も頼まない。[refresh]は、分けて送る画面に出したときの描き直し。
  Widget _researchCheck(String plan, {StateSetter? refresh}) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: HubCheck(
      '「調べてまとめる」にも頼む',
      key: Key(refresh == null ? 'memo-research' : 'split-research'),
      value: !_researchOff,
      onChanged: locked || busy
          ? null
          : (on) {
              _choose(() => _researchOff = !on);
              refresh?.call(() {});
            },
      note: _researchOff
          ? 'メモとしてだけ保存します。'
          : '$plan印の後の文は、Web検索にも使われます。Mac miniに届いてから15分ほどは調べないので、その間なら、「記録」の「AIに聞いたこと」から取り消せます。',
    ),
  );
}
