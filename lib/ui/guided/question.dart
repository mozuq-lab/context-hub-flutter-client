part of '../guided_view.dart';

/// 問答の段（選択肢・自由記述・AIの理解）。
extension _GuidedQuestion on _GuidedPageState {
  void _sendOther() {
    final text = other.text.trim();
    if (text.isNotEmpty) g.answer(GuidedAnswer.free(text));
  }

  Widget _working(String text) => Row(
    children: [
      const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 12),
      Expanded(child: Text(text, key: const Key('guided-working'))),
      TextButton(
        key: const Key('guided-cancel'),
        onPressed: g.cancel,
        child: const Text('中止'),
      ),
    ],
  );

  List<Widget> _question(BuildContext context) {
    final theme = Theme.of(context);
    final s = g.active!, q = s.current;
    return [
      Text(
        '${s.purpose.label}・${s.steps.length + 1}問目（最大$guidedMaxQuestions問）',
        style: guidedSmall,
      ),
      const SizedBox(height: 6),
      LinearProgressIndicator(value: s.steps.length / guidedMaxQuestions),
      if (s.steps.isNotEmpty) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, step) in s.steps.indexed)
              Tooltip(
                message: '${step.question.text}\n→ ${step.answer.display}',
                child: ActionChip(
                  key: Key('guided-step-$i'),
                  label: Text(
                    '${i + 1}. ${clip(step.answer.display, 24)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: g.busy
                      ? null
                      : () async {
                          if (await _confirm(
                            '${i + 1}問目から答え直しますか？',
                            '「${step.question.text}」に答え直します。${i + 1}問目以降の回答は消えます。',
                            '答え直す',
                          )) {
                            g.backTo(i);
                          }
                        },
                ),
              ),
          ],
        ),
      ],
      if (s.understanding.isNotEmpty) ...[
        const SizedBox(height: 12),
        Card(
          key: const Key('guided-understanding'),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('AIの理解（推測を含む）', style: theme.textTheme.labelSmall),
                const SizedBox(height: 4),
                Text(s.understanding, style: guidedSmall),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 20),
      if (g.busy)
        _working('Claudeが次の問いを考えています…')
      else if (q == null) ...[
        if (g.error != null) NoticeBox(g.error!, error: true),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const Key('guided-retry'),
              onPressed: g.ask,
              child: const Text('もう一度'),
            ),
            if (s.steps.isNotEmpty)
              OutlinedButton(
                key: const Key('guided-wrap'),
                onPressed: g.summarize,
                child: const Text('ここでまとめる'),
              ),
            TextButton(
              key: const Key('guided-discard'),
              onPressed: _discard,
              child: const Text('やめる'),
            ),
          ],
        ),
      ] else ...[
        if (g.error != null) ...[
          NoticeBox(g.error!, error: true),
          const SizedBox(height: 12),
        ],
        Text(
          q.text,
          key: const Key('guided-question'),
          style: theme.textTheme.titleLarge,
        ),
        if (q.multiSelect)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('当てはまるものをすべて選んで「次へ」を押してください。', style: guidedSmall),
          ),
        if (q.suggestWrapUp && s.steps.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: NoticeBox(
              '必要な答えが揃ってきました。「ここでまとめる」でまとめに進めます。',
              key: Key('guided-suggest'),
            ),
          ),
        const SizedBox(height: 12),
        for (final (i, o) in q.options.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              shape: RoundedRectangleBorder(
                side: BorderSide(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: q.multiSelect
                  ? CheckboxListTile(
                      key: Key('guided-option-$i'),
                      visualDensity: formTileDensity,
                      horizontalTitleGap: formTileGap,
                      value: picked.contains(o.label),
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (v) => _update(
                        () => v == true
                            ? picked.add(o.label)
                            : picked.remove(o.label),
                      ),
                      title: Text(o.label),
                      subtitle: o.hint.isEmpty
                          ? null
                          : Text(o.hint, style: guidedSmall),
                    )
                  : ListTile(
                      key: Key('guided-option-$i'),
                      title: Text(o.label),
                      subtitle: o.hint.isEmpty
                          ? null
                          : Text(o.hint, style: guidedSmall),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => g.answer(GuidedAnswer.selected([o.label])),
                    ),
            ),
          ),
        if (q.multiSelect)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              key: const Key('guided-next'),
              onPressed: picked.isEmpty
                  ? null
                  : () => g.answer(
                      GuidedAnswer.selected([
                        for (final o in q.options)
                          if (picked.contains(o.label)) o.label,
                      ]),
                    ),
              child: const Text('次へ'),
            ),
          ),
        const SizedBox(height: 12),
        if (otherOpen) ...[
          TextField(
            key: const Key('guided-other-text'),
            controller: other,
            autofocus: true,
            maxLength: guidedFreeTextChars,
            decoration: const InputDecoration(labelText: '自分の言葉で（一言）'),
            onSubmitted: (_) => _sendOther(),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: const Key('guided-other-send'),
                onPressed: _sendOther,
                child: const Text('この答えで進む'),
              ),
              TextButton(
                onPressed: () => _update(() => otherOpen = false),
                child: const Text('選択肢に戻る'),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!otherOpen)
              OutlinedButton.icon(
                key: const Key('guided-other'),
                onPressed: () => _update(() => otherOpen = true),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('その他（一言）'),
              ),
            OutlinedButton(
              key: const Key('guided-unknown'),
              onPressed: () => g.answer(const GuidedAnswer.unknown()),
              child: const Text('わからない'),
            ),
            OutlinedButton(
              key: const Key('guided-back'),
              onPressed: s.steps.isEmpty
                  ? null
                  : () => g.backTo(s.steps.length - 1),
              child: const Text('戻る'),
            ),
            OutlinedButton(
              key: const Key('guided-wrap'),
              onPressed: s.steps.isEmpty ? null : g.summarize,
              child: const Text('ここでまとめる'),
            ),
          ],
        ),
      ],
    ];
  }
}
