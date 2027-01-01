part of '../guided_form.dart';

/// まとめの確認の段と、メモとしての保存。
extension _GuidedSummary on GuidedForm {
  /// 保存の前に、まとめと問答の記録に秘密情報らしい文字列がないかを知らせる。
  Future<void> _save(BuildContext context) async {
    final s = g.active, words = s?.summary;
    if (s == null || words == null || g.bodyProblem != null) return;
    final body = guidedBody(words, s);
    final checked = await checkSecretsBeforeSave(
      context,
      body,
      secrets: g.secretPolicy,
    );
    if (checked == null || _gone) return;
    await g.save(redact: checked != body);
    _saved();
  }

  Future<void> _confirmSame() async {
    await g.confirmSame();
    _saved();
  }

  /// 保存できていれば、面を閉じて知らせる。できていなければ、結果を下に出す。
  void _saved() {
    final result = g.result, s = g.active;
    if (_gone) return;
    if (result?.saved != true || s == null) return _set(() => _told++);
    final c = hub, key = c.draftKey();
    finish(
      WriteEnd(
        saved: result,
        tell: (at) => requestNotice(
          at,
          c,
          result!,
          '保存しました。次の反映で、AIが読みます。',
          undone: () => putBackThinking(c, s, key: key),
        ),
      ),
    );
  }

  List<Widget> _summary(BuildContext context) {
    final look = HubLook.of(context), s = g.active!, result = g.result;
    if (g.busy) return [_working(context, 'Claudeがまとめを書いています…')];
    if (s.summary == null) {
      return [
        if (g.error case final error?) _error(error),
        _links([
          HubLink(
            '問いに戻る',
            key: const Key('guided-back-questions'),
            onPressed: g.backToQuestions,
          ),
        ]),
      ];
    }
    final readOnly = g.locked || g.saving,
        unsure = result != null && !result.saved ? result : null;
    return [
      const WriteNote('AIが書いたまとめです。確かめて、必要なら直してください。保存するまで、Vaultには書きません。'),
      const SizedBox(height: 12),
      WriteField(
        key: const ValueKey('guided-summary-field'),
        name: const Key('guided-summary'),
        label: 'まとめ',
        controller: summary,
        focusNode: _summaryFocus,
        hint: 'まとめ',
        own: false,
        small: true,
        readOnly: readOnly,
        limit: guidedBodyChars,
      ),
      if (g.bodyProblem case final problem?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            problem,
            key: const Key('guided-problem'),
            style: look.noteStyle.copyWith(color: look.shu),
          ),
        ),
      if (g.error case final error?) _error(error),
      if (unsure != null)
        KeepInView(
          turn: _told,
          child: WriteNote.boxed(
            unsure.missing
                ? uncertainSaveText(unsure)
                : '保存できたか確かめられていません。同じ内容を送り直さず、「同じ操作を確認」を押してください。',
            key: const Key('guided-uncertain'),
            late: true,
          ),
        ),
      _links([
        if (unsure != null && unsure.missing)
          HubLink(
            'この操作を破棄する（まとめは残ります）',
            key: const Key('discard-unsaved'),
            onPressed: g.saving ? null : g.discardUnsaved,
          ),
        if (!g.locked)
          HubLink(
            '問いに戻る',
            key: const Key('guided-back-questions'),
            onPressed: g.saving ? null : () => _toQuestions(context),
          ),
        // 保存結果が不明なものは、同じ操作を確かめるまで捨てられない（新しい操作で送り直さないため）。
        if (!g.locked || g.confirmedOnce)
          HubLink(
            '破棄する',
            key: const Key('guided-discard'),
            onPressed: g.saving ? null : () => _discard(context),
          ),
      ]),
      if (g.locked)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(
            '操作ID: ${s.operationId}',
            style: look.noteStyle,
          ),
        ),
    ];
  }

  /// まとめの下に付く、問答の記録。
  Widget? _logFold(BuildContext context) {
    final look = HubLook.of(context), s = g.active;
    if (g.busy || s?.summary == null) return null;
    return HubFold(
      '問答の記録',
      key: const Key('guided-log'),
      tapKey: const Key('guided-log-fold'),
      note: 'このままメモの最後に付きます',
      quiet: true,
      open: _log,
      onChanged: (open) => _set(() => _log = open),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(look.touch ? 48 : 42, 0, 12, 8),
          child: SelectableText(guidedLog(s!), style: look.noteStyle),
        ),
      ],
    );
  }

  Future<void> _toQuestions(BuildContext context) async {
    if (await _confirm(
          context,
          '問いに戻りますか？',
          'このまとめは消えます。問いに答え直してから、もう一度まとめます。',
          '問いに戻る',
        ) &&
        !_gone) {
      g.backToQuestions();
    }
  }
}
