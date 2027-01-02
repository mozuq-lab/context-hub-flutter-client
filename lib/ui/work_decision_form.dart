part of 'work_decisions.dart';

/// 問いを扱う入口。完了済みの行動やAIの提案に結論を付けない。
Future<void> showWorkDecision(
  BuildContext context,
  HubController c,
  WorkRow item,
) async {
  final screen = c.work.view.screen;
  if (screen == null ||
      item['legacy'] == true ||
      item['kind'] != 'question' ||
      !const {'open', 'held', 'closed'}.contains(item['state'])) {
    return;
  }
  final index = WorkHistoryIndex(screen);
  if (index.items[item['item_id']]?['revision'] != item['revision']) {
    notice(context, '問いが変わりました。表示を更新してください。');
    return;
  }
  await _form(context, c, index, 'decide', item: item);
}

Future<void> _form(
  BuildContext context,
  HubController c,
  WorkHistoryIndex index,
  String action, {
  String? projectId,
  WorkRow? item,
  WorkRow? decision,
  _ReportSource? selection,
}) async {
  await showForm<void>(
    context,
    (_) =>
        _DecisionForm(c, index, action, projectId, item, decision, selection),
  );
}

class _DecisionForm extends StatefulWidget {
  const _DecisionForm(
    this.controller,
    this.index,
    this.action,
    this.projectId,
    this.item,
    this.decision,
    this.selection,
  );
  final HubController controller;
  final WorkHistoryIndex index;
  final String action;
  final String? projectId;
  final WorkRow? item, decision;
  final _ReportSource? selection;
  @override
  State<_DecisionForm> createState() => _DecisionFormState();
}

class _DecisionFormState extends State<_DecisionForm> {
  late final c = widget.controller;
  late final String? vault;
  @override
  void initState() {
    super.initState();
    vault = c.location?.identity;
  }

  late WorkHistoryIndex index = widget.index;
  late WorkRow? item = widget.item;
  final conclusion = TextEditingController(),
      reason = TextEditingController(),
      alternatives = TextEditingController(),
      question = TextEditingController();
  bool busy = false, confirmed = false;
  String? reviewOn, error;

  String get action => widget.action;
  WorkRow? get decision => widget.decision;
  WorkRow? get target => decision ?? item;
  bool get writes => action == 'decide' || action == 'record_decision';
  String get label => switch (action) {
    'withdraw' => '決定を撤回',
    'reconsider' => '再検討を始める',
    'record_decision' => '決定を記録',
    _ when item?['state'] == 'closed' => '結論を追記',
    _ when item?['base_decision_id'] != null => '決め直す',
    _ => '結論を記録',
  };

  @override
  void dispose() {
    for (final controller in [conclusion, reason, alternatives, question]) {
      controller.dispose();
    }
    super.dispose();
  }

  WorkRow _command() {
    final series = index.series[target?['series_id']];
    final review = decision == null ? null : index.reviewing(decision!);
    final others = alternatives.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return {
      'action': action,
      if (action == 'record_decision') 'project_id': widget.projectId,
      if (widget.selection case final selected?) ...{
        'source_ref': selected.ref,
        'legacy_resolution_id': selected.resolutionId,
      },
      if (item != null) ...{
        'item_id': item!['item_id'],
        'expected_revision': item!['revision'],
      },
      if (decision != null) 'decision_id': decision!['decision_id'],
      if (series != null) 'expected_series_revision': series['revision'],
      if (action == 'withdraw' && review != null)
        'expected_item_revision': review['revision'],
      if (action == 'reconsider' && question.text.trim().isNotEmpty)
        'text': question.text.trim(),
      if (writes) ...{
        'conclusion': conclusion.text.trim(),
        if (reason.text.trim().isNotEmpty) 'reason': reason.text.trim(),
        if (others.isNotEmpty) 'alternatives': others,
        if (reviewOn != null) 'review_on': reviewOn,
      },
    };
  }

  Future<void> _save() async {
    if (busy || vault == null || c.location?.identity != vault) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await c.sendWork(_command(), index.generation);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = HubController.message(e);
        });
      }
    }
  }

  // 入力はそのまま。既に変わった決定に、前の版で確認した撤回や再検討を送り直さない。
  Future<void> _refresh() async {
    setState(() => busy = true);
    try {
      await c.refreshWork();
      if (!mounted) return;
      final view = c.work.view;
      if (vault == null || c.location?.identity != vault || view.updating) {
        throw StateError('更新中です。同期を確認してください。');
      }
      final fresh = WorkHistoryIndex(view.screen!);
      if ((decision != null || widget.selection != null) &&
          fresh.generation != index.generation) {
        throw StateError('一覧が変わりました。決定を開き直してください。');
      }
      if (item != null) {
        final latest = fresh.items[item!['item_id']];
        if (latest == null || latest['revision'] != item!['revision']) {
          throw StateError('問いが変更されました。下書きはこの画面に残しています。');
        }
        item = latest;
      }
      index = fresh;
      error = null;
    } catch (e) {
      error = HubController.message(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _date() async {
    final value = await pickDay(context, help: '見直す日', day: reviewOn);
    if (mounted && value != null) setState(() => reviewOn = value);
  }

  @override
  Widget build(BuildContext context) {
    final active = target == null ? null : index.current(target!);
    final other = target == null ? null : index.reviewing(target!);
    final stale = item != null && index.stale(item!);
    final options = List<String>.from(item?['options'] ?? []);
    final pending =
        c.work.blocked(_command()) ||
        (active != null && c.work.blocked(active)) ||
        (other != null && c.work.blocked(other));
    final ready =
        !busy &&
        !stale &&
        !pending &&
        (widget.selection == null || confirmed) &&
        c.work.view.can(action) &&
        (!writes || conclusion.text.trim().isNotEmpty);
    return HubAlertDialog(
      title: Text(label),
      step: error,
      onClose: busy ? null : () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error != null || !c.work.view.can(action)) ...[
                Semantics(
                  liveRegion: true,
                  child: entryNote(
                    context,
                    error ?? '更新中か、操作に未対応です。',
                    problem: true,
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : _refresh,
                  child: const Text('表示を更新'),
                ),
              ],
              if (pending) const Text('同じ対象への操作が反映待ちです。'),
              if (widget.selection case final selected?) ...[
                Text('旧版の項目　${selected.question}'),
                const Text('出典の原文'),
                SelectableText(selected.text),
                CheckboxListTile(
                  key: const Key('work-report-question'),
                  title: const Text('原文を読み、自分が判断する問いだと確認しました'),
                  subtitle: const Text('旧版の報告は残し、出典付きで決定を新しく記録します。'),
                  value: confirmed,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => confirmed = value == true),
                ),
              ],
              if (item != null) Text(item!['text']),
              if (active != null) Text('現在の決定　${active['conclusion']}'),
              if (stale) ...[
                const Text('この問いの後に別の再検討が始まったか、決定が変わりました。この問いには追記できません。'),
                if (other != null)
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            item = other;
                            error = null;
                          }),
                    child: Text('入力を残して今の問いへ　${other['text']}'),
                  ),
              ],
              if (action == 'withdraw') ...[
                const Text('一覧から外し、撤回したことを履歴に残します。以前の結論には戻りません。'),
                if (other != null) Text('「${other['text']}」は独立した問いとして残ります。'),
              ],
              if (action == 'reconsider') ...[
                const Text('新しい結論を記録するまでは、今の決定を有効なまま残します。'),
                TextField(
                  controller: question,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: '見直す問い（任意）'),
                ),
              ],
              if (writes) ...[
                if (action == 'record_decision')
                  Text(
                    '所属　${c.repository?.projects[widget.projectId]?.title ?? widget.projectId ?? '未所属'}',
                  ),
                if (options.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final option in options)
                        ActionChip(
                          label: Text(option),
                          onPressed: busy
                              ? null
                              : () => setState(() => conclusion.text = option),
                        ),
                    ],
                  ),
                TextField(
                  key: const Key('work-conclusion'),
                  controller: conclusion,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: '結論（必須）'),
                  onChanged: (_) => setState(() {}),
                ),
                TextField(
                  key: const Key('work-reason'),
                  controller: reason,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: '理由（任意）'),
                  onChanged: (_) => setState(() {}),
                ),
                TextField(
                  key: const Key('work-alternatives'),
                  controller: alternatives,
                  enabled: !busy,
                  minLines: 1,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: '見送った案（任意・1行に1案）',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: busy ? null : _date,
                      child: Text('見直す日　${reviewOn ?? '指定なし'}'),
                    ),
                    if (reviewOn != null)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => reviewOn = null),
                        child: const Text('日付を外す'),
                      ),
                  ],
                ),
                if (item?['base_decision_id'] != null)
                  const Text('記録すると、今の決定を履歴に残し、新しい結論に替えます。'),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('work-decision-send'),
          onPressed: ready ? _save : null,
          child: Text(label),
        ),
      ],
    );
  }
}
