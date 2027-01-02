part of '../guided_form.dart';

/// 始める前の段（前回の問答・送り先・目的・一緒に送る資料）と、始める・続ける操作。
extension _GuidedSetup on GuidedForm {
  /// 保存できたか確かめていない問答が残っているか（確かめるまで、新しく始めない）。
  bool get _waiting => g.resumable?.operationId != null || g.otherVaultLocked;

  bool get _canStart =>
      g.ready &&
      g.phase == GuidedPhase.setup &&
      g.hasKey &&
      !g.busy &&
      !_waiting &&
      g.secretPolicy.problem == null &&
      text.text.trim().length <= guidedSeedChars;

  Future<void> _start(BuildContext context) async {
    if (!_canStart) return;
    // 本人が見ている資料。確かめている間に読み直されて、中身が変わることがある。
    final id = _project,
        shown = _include && _materialShown(id) ? _material : null;
    if (g.resumable != null &&
        !await _confirm(
          context,
          '新しく始めますか？',
          '前回の問答は破棄されます。Vaultには何も書いていません。',
          '新しく始める',
        )) {
      return;
    }
    if (_gone || !_canStart) return;
    final material = _include ? _materialOf(id) : const GuidedContext.none();
    if (_include && !identical(material, shown)) {
      _set(() {
        _failure = 'Vaultの資料が更新されました。表示した資料を確かめてから、もう一度「始める」を押してください。';
        _told++;
      });
      return;
    }
    _failure = null;
    _taken = true;
    focus.unfocus();
    await g.start(purpose, project: id, seed: text.text, context: material);
  }

  /// 前回の問答を続ける。書く欄の文は、書きかけのまま残る。
  void _resume() {
    _taken = false;
    focus.unfocus();
    g.resume();
  }

  /// 送る資料。始める前に見せたものをそのまま送る。読み直しても、作った時刻のほかが同じなら、見せたものを使い続ける。
  GuidedContext _materialOf(String? id) {
    final key = id ?? '',
        repo = hub.repository,
        before = _materialFor == key ? _material : null;
    if (before == null || !identical(_materialRepo, repo)) {
      final now = g.buildContext(id);
      _material = before != null && _sameMaterial(before, now) ? before : now;
      _materialFor = key;
      _materialRepo = repo;
    }
    return _material!;
  }

  bool _sameMaterial(GuidedContext a, GuidedContext b) =>
      a.label == b.label && a.reason == b.reason && a.matches(b.text);

  /// 表示した資料が、いまの読み込みの結果から作ったものか。
  bool _materialShown(String? id) =>
      _material != null &&
      _materialFor == (id ?? '') &&
      identical(_materialRepo, hub.repository);

  /// 始める前に、書く欄の上で知らせること。
  List<Widget> _setupNotes(BuildContext context) {
    final look = HubLook.of(context), previous = g.resumable;
    return [
      for (final note in [
        if (g.secretPolicy.problem case final problem?)
          WriteNote.boxed(
            problem,
            key: const Key('guided-secret-problem'),
            late: true,
            top: 0,
          ),
        if (!g.hasKey)
          if (g.keyProblem case final problem?)
            WriteNote.boxed(
              problem,
              key: const Key('guided-key-problem'),
              late: true,
              top: 0,
              action: (
                key: const Key('guided-key-retry'),
                label: 'もう一度読み出す',
                onPressed: g.reloadKey,
              ),
            )
          else
            WriteNote.boxed(
              'Claudeに問いとまとめを作ってもらうには、AnthropicのAPIキーが必要です。',
              key: const Key('guided-no-key'),
              top: 0,
              action: (
                key: const Key('guided-open-settings'),
                label: 'APIキーを登録する',
                onPressed: () => showGuidedSettings(context, g),
              ),
            ),
        if (previous != null)
          HubNote(
            key: const Key('guided-resume'),
            children: [
              Text('前回の問答があります。', style: look.bodyStyle),
              Text(
                [
                  previous.purpose.label,
                  if (previous.summary != null)
                    'まとめを確かめるところ'
                  else if (previous.steps.isNotEmpty)
                    '${previous.steps.length}問まで答えたところ',
                  compactTime(previous.updatedAt),
                ].join('・'),
                style: look.noteStyle,
              ),
              if (previous.seed.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    previous.seed,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: look.ownStyle(),
                  ),
                ),
              Wrap(
                spacing: 18,
                children: [
                  HubLink(
                    '続ける',
                    key: const Key('guided-resume-continue'),
                    onPressed: g.busy ? null : _resume,
                  ),
                  if (!_waiting)
                    HubLink(
                      '破棄する',
                      key: const Key('guided-resume-drop'),
                      onPressed: () async {
                        if (await _confirm(
                          context,
                          '前回の問答を破棄しますか？',
                          '回答とまとめはこの端末から消えます。Vaultには何も書いていません。',
                          '破棄する',
                        )) {
                          await g.dropStored();
                        }
                      },
                    ),
                ],
              ),
            ],
          ),
        if (g.otherVaultLocked)
          WriteNote.boxed(
            '別のVaultで始めた問答に、保存結果を確かめていないものがあります。そのVaultに保存済みの可能性があります。そのVaultを開いてからこの画面を開くと、同じ操作を確かめられます。',
            key: const Key('guided-other-locked'),
            top: 0,
            action: (
              key: const Key('guided-other-drop'),
              label: '確かめずに破棄する',
              onPressed: () async {
                if (await _confirm(
                  context,
                  '確かめずに破棄しますか？',
                  '別のVaultの問答を、この端末から消します。保存されたかは、そのVaultを開くと「反映待ち」で確かめられます。同じ内容を保存し直さないでください。',
                  '破棄する',
                )) {
                  await g.dropStored();
                }
              },
            ),
          )
        else if (g.otherVault)
          const WriteNote.boxed(
            '別のVaultで始めた問答が残っています。新しく始めると、その問答は破棄されます。',
            key: Key('guided-other-vault'),
            top: 0,
          ),
      ])
        Padding(padding: const EdgeInsets.only(bottom: 14), child: note),
    ];
  }

  /// 書く欄の下。何をどこへ送るかを、いつも欄のすぐ下で言う。
  List<Widget> _setup(BuildContext context) {
    final st = g.state!,
        usage = g.usage!,
        id = _project,
        material = _include ? _materialOf(id) : null,
        sends = material != null && material.text.isNotEmpty;
    return [
      WriteNote(
        sends
            ? '始めると、書いたことと答え、下の資料${id == null ? '' : '、プロジェクトの名前とID'}を、AnthropicのClaude APIへ送ります。使うのは、問いとまとめを作るためだけです。'
            : '始めると、書いたことと答えだけを、AnthropicのClaude APIへ送ります。プロジェクトの名前などVaultの内容は送りません。',
        key: const Key('guided-send-note'),
        top: 10,
      ),
      if (_failure ?? g.error case final failure?) _error(failure),
      const SizedBox(height: 16),
      HubGroups([
        (
          label: '目的',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HubChips([
                for (final p in GuidedPurpose.values)
                  ChoiceChip(
                    key: Key('guided-purpose-${p.key}'),
                    label: Text(p.label),
                    selected: purpose == p,
                    onSelected: (_) => _set(() => purpose = p),
                  ),
              ]),
              WriteNote(
                '${purpose.description}。AIが1問ずつ選択肢を出すので、選んで答えます。最後にまとめを確かめてから、メモとして保存します。何も書かずに始めてもかまいません。',
                top: 4,
              ),
            ],
          ),
        ),
        (
          label: '資料',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HubCheck(
                'Vaultの資料もAIへ送る',
                key: const Key('guided-include-context'),
                value: _include,
                onChanged: (on) => _set(() {
                  _include = on;
                  // 送る全文は、オンにした時点で開いて見せる（閉じることはできる）。
                  _preview = true;
                  _failure = null;
                }),
                note: hub.workSwitching
                    ? (id == null
                          ? '共通方針・進行中のプロジェクトの名前（最大$guidedContextChars字）。'
                          : '方針・本人が書いた「現在地」と「どうなったら終わりか」・本人の一覧から渡せる項目（最大$guidedContextChars字）。')
                    : id == null
                    ? '共通方針・進行中のプロジェクトの名前・最近のメモ5件（最大$guidedContextChars字）。選択肢が具体的になります。'
                    : 'このプロジェクトの名前・方針・現在地・次の一手・まだ決めていないこと・やることの候補・関連するメモ（読み取り前・読み取り失敗を含む）（最大$guidedContextChars字）。選択肢が具体的になります。',
              ),
              if (material?.reason case final reason?)
                WriteNote.boxed(
                  '資料を作れないため、資料なしで始めます（$reason）',
                  key: const Key('guided-context-problem'),
                  top: 4,
                ),
              if (sends) _materialText(context, material.text),
            ],
          ),
        ),
        (
          label: '回数',
          child: WriteNote(
            '今月の呼び出し: ${usage.calls} / ${st.monthlyLimit}回（1回の問答で、問いの数＋1回ほど）・モデル: ${guidedModelChoice(st.model).label}・考える深さ: 問い${st.questionEffort}／まとめ${st.summaryEffort}（AIの設定で変えられます）',
            key: const Key('guided-usage'),
            top: HubLook.of(context).touch ? 12 : 5,
          ),
        ),
      ]),
    ];
  }

  /// 送る資料の全文。
  Widget _materialText(BuildContext context, String words) {
    final look = HubLook.of(context);
    return HubFold(
      '送る資料を見る',
      key: const Key('guided-context-preview'),
      note: '${words.length}字',
      quiet: true,
      open: _preview,
      onChanged: (open) => _set(() => _preview = open),
      children: [
        Container(
          constraints: const BoxConstraints(maxHeight: 280),
          decoration: BoxDecoration(
            color: look.hover,
            borderRadius: BorderRadius.circular(look.r1),
          ),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: SelectableText(
              words,
              style: look.noteStyle.copyWith(color: look.ink, height: 1.6),
            ),
          ),
        ),
      ],
    );
  }
}
