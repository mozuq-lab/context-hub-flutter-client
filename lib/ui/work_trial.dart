import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/work_sync.dart';

/// 毎回、本人が一時Vaultを確認する。通常画面の保存先や次回の起動先は変えない。
Future<void> openWorkTrial(BuildContext context, HubController c) async {
  final location = c.location;
  if (location == null || location.handle == 'sample' || c.remote != null) {
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('比較用の一覧'),
      content: Text(
        '「${location.name}」がテスト用の一時Vaultか確認してください。\n\nここで確定した項目は従来の一覧に出ません。実際の記録には使わないでください。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('一時Vaultで試す'),
        ),
      ],
    ),
  );
  if (!context.mounted || ok != true || location != c.location) return;
  await showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (_) => Dialog.fullscreen(child: _Trial(c)),
  );
}

class _Trial extends StatefulWidget {
  const _Trial(this.controller);
  final HubController controller;
  @override
  State<_Trial> createState() => _TrialState();
}

class _TrialState extends State<_Trial> {
  late final c = widget.controller;
  bool busy = false;
  String? problem;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await c.refreshWork();
    } catch (_) {
      problem = '比較用の表示や端末の確認情報を読み込めません。保存先を確認してください。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final state = c.work, view = state.view, screen = view.screen;
      final counts = screen?['summary']['counts'];
      final waiting = busy || c.loading || c.saving;
      return Scaffold(
        appBar: AppBar(
          title: const Text('比較用の一覧'),
          actions: [
            IconButton(
              tooltip: '表示を更新',
              onPressed: waiting ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (waiting) const LinearProgressIndicator(),
                  if (problem != null || c.error != null || view.updating)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        problem ??
                            c.error ??
                            (!view.supported
                                ? '比較用の操作に未対応です。本体と同期状態を確認してください。'
                                : '更新中です。一式がそろうまで、前回の表示があれば残します。'),
                      ),
                    ),
                  if (counts != null)
                    Text(
                      "やること ${counts['tasks']}　検討中 ${counts['questions']}　決めたこと ${counts['decisions']}",
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  for (final request in state.pending) _Pending(request, c),
                  if (screen != null) ...[
                    const SizedBox(height: 16),
                    Text("業務日 ${screen['day']}"),
                    for (final row in screen['view']['items'])
                      if (row['state'] == 'open')
                        ListTile(
                          title: Text(row['text']),
                          subtitle: Text(
                            row['kind'] == 'task' ? 'やること' : '検討中',
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

const _actions = {
  'create': '追加',
  'accept': '提案の採用',
  'link': '関連付け',
  'dismiss': '見送り',
  'restore': '候補を戻す',
  'undo_accept': '採用・関連付けの取り消し',
  'edit': '編集',
  'select': '今日に追加',
  'unselect': '今日から外す',
  'complete': '作業の完了',
  'reopen': '再開',
  'hold': '保留',
  'resume': '検討を再開',
  'close': '結論なしで閉じる',
  'decide': '結論を記録',
  'record_decision': '決定を記録',
  'reconsider': '再検討',
  'withdraw': '決定を撤回',
};

class _Pending extends StatelessWidget {
  const _Pending(this.request, this.c);
  final HubController c;
  final WorkRequest request;
  @override
  Widget build(BuildContext context) {
    final cmd = request.command;
    final status = switch (request.status) {
      WorkStatus.uncertain => '端末の保存を未確認。「反映待ち」で確認してください。',
      WorkStatus.saved => '端末に保存済み・Miniの受領待ち',
      WorkStatus.accepted => 'Miniが受領済み・画面への反映待ち',
      WorkStatus.refused => '${request.problem} 表示を更新し、内容を確認してください。',
      WorkStatus.reflected => '反映済み',
    };
    return Card(
      child: ExpansionTile(
        title: Text(_actions[cmd['action']] ?? '本人の操作'),
        subtitle: Text(status),
        childrenPadding: const EdgeInsets.all(12),
        children: [
          for (final key in [
            'text',
            'conclusion',
            'reason',
            'alternatives',
            'review_on',
            'options',
            'note',
            'project_id',
            'item_id',
            'decision_id',
            'candidate_id',
          ])
            if (cmd[key] != null)
              SelectableText(
                cmd[key] is List
                    ? (cmd[key] as List).join('・')
                    : cmd[key].toString(),
              ),
          SelectableText(request.id),
          if (request.status == WorkStatus.refused)
            TextButton(
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    scrollable: true,
                    title: const Text('この端末の入力を消しますか？'),
                    content: const Text('拒否された入力だけを片付けます。Vaultの依頼には触れません。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('残す'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('入力を消す'),
                      ),
                    ],
                  ),
                );
                if (confirmed != true || !context.mounted) return;
                try {
                  await c.clearRefusedWork(request.id);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('入力を片付けられませんでした。')),
                    );
                  }
                }
              },
              child: const Text('この端末の入力を片付ける'),
            ),
        ],
      ),
    );
  }
}
