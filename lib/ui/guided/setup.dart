part of '../guided_view.dart';

/// 始める前の段（何をするか・プロジェクト・資料・前回の問答の再開）と、始める・破棄する操作。
extension _GuidedSetup on _GuidedPageState {
  Future<void> _start() async {
    if (g.resumable != null &&
        !await _confirm(
          '新しく始めますか？',
          '前回の問答は破棄されます。Vaultには何も書いていません。',
          '新しく始める',
        )) {
      return;
    }
    // 確認の間に閉じられたら何もしない。
    if (!mounted) return;
    if (includeContext && !_materialShown(project)) {
      _update(() {});
      notice(context, 'Vaultの資料が更新されました。表示した資料を確かめてから、もう一度「始める」を押してください。');
      return;
    }
    await g.start(
      purpose,
      project: project,
      seed: seed.text,
      context: includeContext
          ? _materialOf(project)
          : const GuidedContext.none(),
    );
  }

  Future<void> _discard() async {
    if (await _confirm(
      '問答を破棄しますか？',
      g.locked
          ? '保存結果がまだ分かりません。保存済みの可能性があるため、同じ内容を保存し直さないでください。保存されたかは「反映待ち」で確かめられます。回答とまとめはこの端末から消えます。'
          : '回答とまとめはこの端末から消えます。Vaultには何も書いていません。',
      '破棄する',
    )) {
      await g.discard();
    }
  }

  Widget _projectField({
    required Key key,
    required String? value,
    required ValueChanged<String?>? onChanged,
  }) => DropdownButtonFormField<String>(
    key: key,
    style: fieldTextStyle(context),
    initialValue: value ?? '',
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'プロジェクト（任意）'),
    items: [
      const DropdownMenuItem(value: '', child: Text('指定しない')),
      // 統合済みのプロジェクトは選ばせない（統合先を選ぶ）。
      for (final p in _projects.values.where((p) => !p.merged || p.id == value))
        DropdownMenuItem(
          value: p.id,
          child: Text(p.title, overflow: TextOverflow.ellipsis),
        ),
      if (value != null && !_projects.containsKey(value))
        DropdownMenuItem(value: value, child: Text('見つからないプロジェクト（$value）')),
    ],
    onChanged: onChanged == null
        ? null
        : (v) => onChanged(v == null || v.isEmpty ? null : v),
  );

  List<Widget> _setup(BuildContext context) {
    final theme = Theme.of(context);
    final st = g.state!, usage = g.usage!, previous = g.resumable;
    final material = includeContext ? _materialOf(project) : null;
    final sendsMaterial = material != null && material.text.isNotEmpty;
    final locked = previous?.operationId != null || g.otherVaultLocked;
    final secretProblem = g.secretPolicy.problem;
    return [
      if (secretProblem != null) ...[
        NoticeBox(
          secretProblem,
          error: true,
          key: const Key('guided-secret-problem'),
        ),
        const SizedBox(height: 12),
      ],
      if (!g.hasKey) ...[
        if (g.keyProblem != null)
          NoticeBox(
            g.keyProblem!,
            error: true,
            key: const Key('guided-key-problem'),
          )
        else
          const NoticeBox(
            'Claudeに問いとまとめを作ってもらうには、AnthropicのAPIキーが必要です。「AIの設定」から登録してください。',
            key: Key('guided-no-key'),
          ),
        Wrap(
          spacing: 8,
          children: [
            if (g.keyProblem != null)
              TextButton.icon(
                key: const Key('guided-key-retry'),
                onPressed: g.reloadKey,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('もう一度読み出す'),
              ),
            TextButton.icon(
              key: const Key('guided-open-settings'),
              onPressed: () => showGuidedSettings(context, g),
              icon: const Icon(Icons.key, size: 18),
              label: const Text('AIの設定を開く'),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (previous != null) ...[
        Card(
          key: const Key('guided-resume'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('前回の問答があります', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  '${previous.purpose.label}・${previous.steps.length}問回答・${timeLabel(previous.updatedAt)}',
                  style: guidedSmall,
                ),
                if (previous.seed.isNotEmpty)
                  Text(
                    'きっかけ: ${previous.seed}',
                    style: guidedSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      key: const Key('guided-resume-continue'),
                      onPressed: g.busy ? null : g.resume,
                      child: const Text('続ける'),
                    ),
                    if (!locked)
                      TextButton(
                        key: const Key('guided-resume-drop'),
                        onPressed: () async {
                          if (await _confirm(
                            '前回の問答を破棄しますか？',
                            '回答とまとめはこの端末から消えます。Vaultには何も書いていません。',
                            '破棄する',
                          )) {
                            await g.dropStored();
                          }
                        },
                        child: const Text('破棄する'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
      if (g.otherVaultLocked) ...[
        const NoticeBox(
          '別のVaultで始めた問答に、保存結果を確かめていないものがあります。そのVaultに保存済みの可能性があります。そのVaultを開いてからこの画面を開くと、同じ操作を確かめられます。',
          key: Key('guided-other-locked'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('guided-other-drop'),
            onPressed: () async {
              if (await _confirm(
                '確かめずに破棄しますか？',
                '別のVaultの問答を、この端末から消します。保存されたかは、そのVaultを開くと「反映待ち」で確かめられます。同じ内容を保存し直さないでください。',
                '破棄する',
              )) {
                await g.dropStored();
              }
            },
            child: const Text('確かめずに破棄する'),
          ),
        ),
        const SizedBox(height: 16),
      ] else if (g.otherVault) ...[
        const NoticeBox('別のVaultで始めた問答が残っています。新しく始めると、その問答は破棄されます。'),
        const SizedBox(height: 16),
      ],
      Text('何をしますか', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      SegmentedButton<GuidedPurpose>(
        key: const Key('guided-purpose'),
        segments: [
          for (final p in GuidedPurpose.values)
            ButtonSegment(value: p, label: Text(p.label)),
        ],
        selected: {purpose},
        showSelectedIcon: false,
        onSelectionChanged: (v) => _update(() => purpose = v.first),
      ),
      const SizedBox(height: 6),
      Text(
        '${purpose.description}。AIが1問ずつ選択肢を出すので、選んで答えます。最後にまとめを確かめてから保存します。',
        style: guidedSmall,
      ),
      const SizedBox(height: 16),
      _projectField(
        key: const Key('guided-project'),
        value: project,
        onChanged: (v) => _update(() => project = v),
      ),
      const SizedBox(height: 16),
      TextField(
        key: const Key('guided-seed'),
        controller: seed,
        maxLength: guidedSeedChars,
        minLines: 2,
        maxLines: 4,
        decoration: InputDecoration(
          labelText: 'きっかけ（任意）',
          hintText: switch (purpose) {
            GuidedPurpose.record => '例: 今日の作業でつまずいたこと',
            GuidedPurpose.sparring => '例: 次にどちらを進めるか迷っている',
            GuidedPurpose.idea => '例: 移動中に思いついたこと',
          },
          alignLabelWithHint: true,
        ),
      ),
      SwitchListTile(
        key: const Key('guided-include-context'),
        contentPadding: EdgeInsets.zero,
        value: includeContext,
        onChanged: (v) => _update(() => includeContext = v),
        title: const Text('Vaultの資料もAIへ送る'),
        subtitle: Text(
          project == null
              ? '共通方針・進行中のプロジェクトの名前・最近のメモ5件（最大$guidedContextChars字）。選択肢が具体的になります。'
              : 'このプロジェクトの名前・方針・現在地・次の一手・まだ決めていないこと・やることの候補・関連するメモ（読み取り前・読み取り失敗を含む）（最大$guidedContextChars字）。選択肢が具体的になります。',
          style: guidedSmall,
        ),
      ),
      if (material?.reason != null)
        NoticeBox(
          '資料を作れないため、資料なしで始めます（${material!.reason}）',
          key: const Key('guided-context-problem'),
        ),
      if (material != null && material.text.isNotEmpty)
        ExpansionTile(
          key: const Key('guided-context-preview'),
          // 送る全文は、オンにした時点で開いて見せる（閉じることはできる）。
          initiallyExpanded: true,
          tilePadding: EdgeInsets.zero,
          title: Text(
            '送る資料を見る（${material.text.length}字）',
            style: const TextStyle(fontSize: 13),
          ),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: SingleChildScrollView(
                child: SelectableText(
                  material.text,
                  style: const TextStyle(fontSize: 12.5, height: 1.55),
                ),
              ),
            ),
          ],
        ),
      const SizedBox(height: 12),
      Text(
        sendsMaterial
            ? '送り先はAnthropicのClaude APIです。目的・きっかけ・回答と上の資料を、問いとまとめを作るためだけに送ります（プロジェクトを選んだときは、その名前とIDも送ります）。Vaultへは、最後に「メモとして保存」を押したときだけ書きます。'
            : '送り先はAnthropicのClaude APIです。目的・きっかけ・回答だけを、問いとまとめを作るためだけに送ります。プロジェクトの名前などVaultの内容は送りません。Vaultへは、最後に「メモとして保存」を押したときだけ書きます。',
        key: const Key('guided-send-note'),
        style: guidedSmall,
      ),
      Text(
        '今月の呼び出し: ${usage.calls} / ${st.monthlyLimit}回（1回の問答で、問いの数＋1回ほど）・モデル: ${guidedModelChoice(st.model).label}・Effort: 問い${st.questionEffort}／まとめ${st.summaryEffort}（AIの設定で変えられます）',
        key: const Key('guided-usage'),
        style: guidedSmall,
      ),
      if (g.error != null) ...[
        const SizedBox(height: 12),
        NoticeBox(g.error!, error: true),
      ],
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          key: const Key('guided-start'),
          onPressed: !g.hasKey || g.busy || locked || secretProblem != null
              ? null
              : _start,
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('始める'),
        ),
      ),
    ];
  }
}
