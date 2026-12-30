part of '../guided_view.dart';

/// まとめの確認の段と、メモとしての保存。
extension _GuidedSummary on _GuidedPageState {
  /// 保存の前に、まとめと問答の記録に秘密情報らしい文字列がないかを知らせる。
  Future<void> _save() async {
    final s = g.active, summary = s?.summary;
    if (s == null || summary == null) return;
    final body = guidedBody(summary, s);
    final checked = await checkSecretsBeforeSave(
      context,
      body,
      secrets: g.secretPolicy,
    );
    if (checked == null || !mounted) return;
    await g.save(redact: checked != body);
  }

  List<Widget> _summary(BuildContext context) {
    final s = g.active!, r = g.result;
    if (r?.saved == true) {
      return [
        const NoticeBox(
          'この端末に保存しました。同期後にMac miniが受け取り、AIが読み取ります。「反映待ち」で確かめられます。',
          key: Key('guided-saved'),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              key: const Key('guided-close'),
              onPressed: () => Navigator.pop(context),
              child: const Text('閉じる'),
            ),
            OutlinedButton(
              key: const Key('guided-new'),
              onPressed: g.discard,
              child: const Text('新しく始める'),
            ),
          ],
        ),
      ];
    }
    if (g.busy) return [_working('Claudeがまとめを書いています…')];
    final text = s.summary;
    if (text == null) {
      return [
        if (g.error != null) NoticeBox(g.error!, error: true),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              key: const Key('guided-retry-summary'),
              onPressed: g.summarize,
              child: const Text('もう一度'),
            ),
            OutlinedButton(
              key: const Key('guided-back-questions'),
              onPressed: g.backToQuestions,
              child: const Text('問いに戻る'),
            ),
          ],
        ),
      ];
    }
    final problem = g.bodyProblem, readOnly = g.locked || g.saving;
    return [
      const Text(
        'まとめを確かめて、必要なら直してください。保存するまでVaultには書きません。',
        style: guidedSmall,
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('guided-summary'),
        controller: summary,
        readOnly: readOnly,
        minLines: 6,
        maxLines: 18,
        inputFormatters: [LengthLimitingTextInputFormatter(guidedBodyChars)],
        onChanged: g.editSummary,
        decoration: InputDecoration(
          labelText: 'まとめ（${s.purpose.label}）',
          alignLabelWithHint: true,
        ),
      ),
      ExpansionTile(
        key: const Key('guided-log'),
        tilePadding: EdgeInsets.zero,
        title: const Text(
          '問答の記録（このままメモの最後に付きます）',
          style: TextStyle(fontSize: 13),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SelectableText(guidedLog(s), style: noteStyle(context)),
          ),
        ],
      ),
      _projectField(
        key: ValueKey('guided-summary-project-$readOnly'),
        value: s.project,
        onChanged: readOnly ? null : g.setProject,
      ),
      const SizedBox(height: 8),
      Text(
        '種類: メモ・本文 ${guidedBody(text, s).length} / $guidedBodyChars字',
        style: guidedSmall,
      ),
      if (problem != null) NoticeBox(problem, error: true),
      if (g.error != null) ...[
        const SizedBox(height: 8),
        NoticeBox(g.error!, error: true),
      ],
      if (r != null && !r.saved) ...[
        const SizedBox(height: 8),
        NoticeBox(
          r.missing
              ? uncertainSaveText(r)
              : '保存できたか確かめられていません。同じ内容を送り直さず、「同じ操作を確認」を押してください。',
          key: const Key('guided-uncertain'),
        ),
        if (r.missing)
          DiscardUnsavedButton(onPressed: g.saving ? null : g.discardUnsaved),
      ],
      if (g.locked)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(
            '操作ID: ${s.operationId}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!g.locked)
            FilledButton.icon(
              key: const Key('guided-save'),
              onPressed: g.saving || problem != null ? null : _save,
              icon: const Icon(Icons.save_alt, size: 18),
              label: const Text('メモとして保存'),
            ),
          if (g.locked)
            FilledButton(
              key: const Key('guided-confirm'),
              onPressed: g.saving ? null : g.confirmSame,
              child: const Text('同じ操作を確認'),
            ),
          if (!g.locked)
            OutlinedButton(
              key: const Key('guided-back-questions'),
              onPressed: g.saving
                  ? null
                  : () async {
                      if (await _confirm(
                        '問いに戻りますか？',
                        'このまとめは消えます。問いに答え直してから、もう一度まとめます。',
                        '問いに戻る',
                      )) {
                        g.backToQuestions();
                      }
                    },
              child: const Text('問いに戻る'),
            ),
          // 保存結果が不明なものは、同じ操作を確かめるまで捨てられない（新しい操作で送り直さないため）。
          if (!g.locked || g.confirmedOnce)
            TextButton(
              key: const Key('guided-discard'),
              onPressed: g.saving ? null : _discard,
              child: const Text('破棄する'),
            ),
          if (g.saving)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    ];
  }
}
