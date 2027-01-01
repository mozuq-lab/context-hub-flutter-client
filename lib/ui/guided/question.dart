part of '../guided_form.dart';

/// 問答の段（選択肢・自由記述・AIの理解）。
extension _GuidedQuestion on GuidedForm {
  void _sendOther() {
    final words = other.text.trim();
    if (words.isNotEmpty) g.answer(GuidedAnswer.free(words));
  }

  void _sendPicked() {
    final q = g.active?.current;
    if (q == null || _picked.isEmpty) return;
    g.answer(
      GuidedAnswer.selected([
        for (final o in q.options)
          if (_picked.contains(o.label)) o.label,
      ]),
    );
  }

  /// 「自分の言葉で答える」に書いた文を使わずに、次の操作[go]へ進む。書いてあれば、先に聞く。
  Future<void> _without(
    BuildContext context,
    String title,
    String body,
    String action,
    VoidCallback go,
  ) async {
    if (other.text.trim().isEmpty ||
        await _confirm(context, title, body, action) && !_gone) {
      go();
    }
  }

  List<Widget> _question(BuildContext context) {
    final look = HubLook.of(context), s = g.active!, q = s.current;
    return [
      Text(
        '${s.purpose.label}・${s.steps.length + 1}問目（$guidedMaxQuestions問まで）',
        key: const Key('guided-turn'),
        style: look.noteStyle,
      ),
      if (s.understanding.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: WriteQuote(
            key: const Key('guided-understanding'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('AIの理解（推測を含む）', style: look.noteStyle),
                Text(
                  s.understanding,
                  style: look.bodyStyle.copyWith(color: look.sub),
                ),
              ],
            ),
          ),
        ),
      if (g.busy)
        _working(context, 'Claudeが次の問いを考えています…')
      else if (q == null) ...[
        if (g.error case final error?) _error(error),
        _links([
          if (s.steps.isNotEmpty)
            HubLink(
              'ここでまとめる',
              key: const Key('guided-wrap'),
              onPressed: g.summarize,
            ),
          HubLink(
            'やめて、破棄する',
            key: const Key('guided-discard'),
            onPressed: () => _discard(context),
          ),
        ]),
      ] else
        ..._answering(context, look, s, q),
    ];
  }

  List<Widget> _answering(
    BuildContext context,
    HubLook look,
    GuidedSession s,
    GuidedQuestion q,
  ) => [
    if (g.error case final error?) _error(error),
    const SizedBox(height: 14),
    // 前の問いより下まで送っていても、次の問いの頭から見せる。
    KeepInView(
      turn: s.steps.length,
      child: Semantics(
        header: true,
        liveRegion: true,
        child: Text(
          q.text,
          key: const Key('guided-question'),
          style: look.rowStyle.copyWith(
            fontSize: look.title,
            height: 1.55,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
    if (q.multiSelect) const WriteNote('当てはまるものをすべて選んで「次へ」を押してください。', top: 4),
    if (q.suggestWrapUp && s.steps.isNotEmpty)
      const WriteNote(
        '必要な答えが揃ってきました。「ここでまとめる」で、まとめに進めます。',
        key: Key('guided-suggest'),
        top: 4,
      ),
    const SizedBox(height: 12),
    if (_otherOpen) ...[
      FieldName(
        '自分の言葉の答え',
        controller: other,
        child: TextField(
          key: const Key('guided-other-text'),
          controller: other,
          focusNode: _otherFocus,
          style: look.ownStyle(look.row),
          minLines: 1,
          maxLines: 4,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          inputFormatters: [Utf16LengthLimit(guidedFreeTextChars)],
          decoration: const InputDecoration(hintText: '自分の言葉で、一言'),
          onSubmitted: (_) => _sendOther(),
        ),
      ),
      WriteCount(other, max: guidedFreeTextChars),
    ] else
      for (final (i, o) in q.options.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _GuidedChoice(
            o,
            key: Key('guided-option-$i'),
            picked: q.multiSelect ? _picked.contains(o.label) : null,
            onTap: () => q.multiSelect
                ? _set(() {
                    if (!_picked.remove(o.label)) _picked.add(o.label);
                    _keepAnswer();
                  })
                : g.answer(GuidedAnswer.selected([o.label])),
          ),
        ),
    _links([
      _otherOpen
          ? HubLink(
              '選択肢に戻る',
              key: const Key('guided-choices'),
              onPressed: () => _set(() => _otherOpen = false),
            )
          : HubLink(
              '自分の言葉で答える',
              key: const Key('guided-other'),
              onPressed: () {
                _set(() => _otherOpen = true);
                _otherFocus.requestFocus();
              },
            ),
      HubLink(
        'わからない',
        key: const Key('guided-unknown'),
        onPressed: () => _without(
          context,
          '書きかけの答えを消しますか？',
          '「自分の言葉で答える」に書いた文は、まだ送っていません。「わからない」と答えると消えます。',
          '「わからない」と答える',
          () => g.answer(const GuidedAnswer.unknown()),
        ),
      ),
      if (s.steps.isNotEmpty) ...[
        HubLink(
          '1つ前に戻る',
          key: const Key('guided-back'),
          onPressed: () => _without(
            context,
            '書きかけの答えを消しますか？',
            '「自分の言葉で答える」に書いた文は、まだ送っていません。1つ前に戻ると消えます。',
            '1つ前に戻る',
            () => g.backTo(s.steps.length - 1),
          ),
        ),
        HubLink(
          'ここでまとめる',
          key: const Key('guided-wrap'),
          onPressed: () => _without(
            context,
            'この答えを送らずに、まとめますか？',
            '「自分の言葉で答える」に書いた文は、まだ送っていないので、まとめには入りません。入れるときは「この答えで進む」を押してください。',
            'まとめる',
            g.summarize,
          ),
        ),
      ],
    ]),
  ];

  Widget _links(List<Widget> links) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(spacing: 18, children: links),
  );

  /// これまでの答え。押すと、そこから答え直せる。
  Widget? _steps(BuildContext context) {
    final look = HubLook.of(context), steps = g.active?.steps ?? const [];
    if (steps.isEmpty) return null;
    return HubFold(
      'これまでの答え',
      key: const Key('guided-steps'),
      tapKey: const Key('guided-steps-fold'),
      note: '${steps.length}問',
      quiet: true,
      open: _past,
      onChanged: (open) => _set(() => _past = open),
      children: [
        for (final (i, step) in steps.indexed)
          HubTap(
            key: Key('guided-step-$i'),
            radius: look.r1,
            label:
                '${i + 1}問目から答え直す: ${step.question.text} ${step.answer.display}',
            onTap: g.busy ? null : () => _redo(context, i),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
              child: Padding(
                padding: EdgeInsets.fromLTRB(look.touch ? 48 : 42, 5, 12, 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${i + 1}. ${step.question.text}',
                      style: look.noteStyle,
                    ),
                    Text(
                      step.answer.freeText ??
                          (step.answer.unknown
                              ? 'わからない'
                              : step.answer.selected.join('、')),
                      style: step.answer.freeText == null
                          ? look.bodyStyle
                          : look.ownStyle(),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _redo(BuildContext context, int i) async {
    final step = g.active?.steps.elementAtOrNull(i);
    if (step == null) return;
    if (await _confirm(
          context,
          '${i + 1}問目から答え直しますか？',
          '「${step.question.text}」に答え直します。${i + 1}問目以降の回答は消えます。',
          '答え直す',
        ) &&
        !_gone) {
      _past = false;
      g.backTo(i);
    }
  }
}

/// AIが出した選択肢の1つ。[picked]は、いくつか選ぶ問いで、選んでいるか（1つだけ選ぶ問いではnull）。
class _GuidedChoice extends StatelessWidget {
  const _GuidedChoice(
    this.option, {
    super.key,
    required this.picked,
    required this.onTap,
  });
  final GuidedOption option;
  final bool? picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), on = picked ?? false;
    return Material(
      color: on ? look.sel : look.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r1),
        side: BorderSide(color: on ? look.acc : look.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: HubTap(
        onTap: onTap,
        radius: look.r1,
        checked: picked,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 52 : 42),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Row(
              children: [
                if (picked != null) ...[
                  SquareMark(on),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(option.label, style: look.rowStyle),
                      if (option.hint.isNotEmpty)
                        Text(option.hint, style: look.noteStyle),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
