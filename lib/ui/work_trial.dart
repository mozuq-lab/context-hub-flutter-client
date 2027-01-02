import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/work_sync.dart';
import 'ask_before.dart';
import 'notice.dart';
import 'parts.dart';
import 'work_board.dart';

/// 毎回、本人が一時Vaultを確認する。通常画面の保存先や次回の起動先は変えない。
Future<void> openWorkTrial(BuildContext context, HubController c) async {
  final location = c.location;
  if (!c.workComparison ||
      location == null ||
      location.handle == 'sample' ||
      c.remote != null) {
    return;
  }
  final ok = await askBefore(
    context,
    '比較用の一覧',
    '「${location.name}」がテスト用の一時Vaultか確認してください。\n\nここで確定した項目は従来の一覧に出ません。実際の記録には使わないでください。',
    '一時Vaultで試す',
  );
  if (!context.mounted || !ok || !c.workComparison || location != c.location) {
    return;
  }
  await showForm<void>(context, (_) => Dialog.fullscreen(child: _Trial(c)));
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
      final view = c.work.view;
      final waiting = busy || c.loading || c.saving;
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('比較用の一覧'),
          actions: [
            IconButton(
              tooltip: '表示を更新',
              onPressed: waiting ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
            const CloseButton(),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                key: PageStorageKey(('work-trial', c.location?.identity)),
                padding: const EdgeInsets.all(16),
                children: [
                  if (waiting) const LinearProgressIndicator(),
                  if (!c.workComparison)
                    const Text('本体の切り替え状態が変わりました。閉じてから一覧を確認してください。')
                  else if (problem != null || c.error != null || view.updating)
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
                  if (c.workComparison) ..._contents(context, c),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 切り替え中でも、以前の選択と未反映の入力は同じ場所で確認できるようにする。
List<Widget> workNotices(HubController c) => [
  if (c.workTodayMessage case final message?)
    ExpansionTile(
      key: const PageStorageKey('work-old-picks'),
      title: const Text('以前の今日の選択'),
      subtitle: Text(message),
      children: [
        for (final text in c.oldWorkPicks) ListTile(title: Text(text)),
      ],
    ),
  for (final request in c.work.pending) _Pending(request, c),
];

Widget workCounts(BuildContext context, WorkRow screen) {
  final counts = screen['summary']['counts'];
  return Text(
    "やること ${counts['tasks']}　検討中 ${counts['questions']}　決めたこと ${counts['decisions']}",
    style: Theme.of(context).textTheme.titleMedium,
  );
}

List<Widget> _contents(BuildContext context, HubController c) {
  final screen = c.work.view.screen;
  return [
    if (screen != null) workCounts(context, screen),
    ...workNotices(c),
    if (screen != null) ...[
      const SizedBox(height: 16),
      Text("業務日 ${screen['day']}"),
      WorkBoard(c),
    ],
  ];
}

Future<void> confirmWorkSwitch(BuildContext context, HubController c) async {
  final to = NoticeTarget(context), location = c.location;
  if (location == null || !c.canEnableWork) return;
  final gen = c.work.view.generation, epoch = c.workEpoch;
  final ok = await askBefore(
    context,
    '新しい一覧を通常の画面にしますか？',
    '「${location.name}」のやること、検討中の問い、決めたこと、今日の選択と、反映待ちの内容を確認してください。\n\nこの端末からは新しい一覧で項目を変更します。ほかの端末ではそれぞれ確認が必要です。以前の操作は送り直さないでください。',
    'この端末で使う',
  );
  if (!ok || !context.mounted || location != c.location) return;
  if (gen != c.work.view.generation || epoch != c.workEpoch) {
    to.say('一覧が変わりました。内容を確認してください。');
    return;
  }
  try {
    await c.enableWork();
  } catch (e) {
    to.failure(e);
  }
}

/// 本体が切り替えを始めたら旧一覧と並べず、確認するまで閲覧だけにする。
class WorkSwitchPage extends StatelessWidget {
  const WorkSwitchPage(
    this.c, {
    required this.write,
    required this.open,
    super.key,
  });
  final HubController c;
  final VoidCallback? write;
  final ValueChanged<String> open;

  @override
  Widget build(BuildContext context) {
    final waiting = c.loading || c.saving;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: ListView(
          key: PageStorageKey(('work-switch', c.location?.identity)),
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    '一覧の切り替え',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '表示を更新',
                  onPressed: waiting ? null : c.reload,
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: '設定',
                  onPressed: () => open('settings'),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: write,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('メモを書く'),
                ),
                TextButton(
                  onPressed: () => open('review'),
                  child: const Text('確認'),
                ),
                TextButton(
                  onPressed: () => open('projects'),
                  child: const Text('プロジェクト'),
                ),
                TextButton(
                  onPressed: () => open('recent'),
                  child: const Text('記録を探す'),
                ),
                TextButton(
                  onPressed: () => open('intake'),
                  child: const Text('送ったものの一覧'),
                ),
              ],
            ),
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(c.workStatus),
              ),
            ),
            if (c.canEnableWork)
              FilledButton(
                key: const Key('work-enable'),
                onPressed: waiting ? null : () => confirmWorkSwitch(context, c),
                child: const Text('この端末の利用を確認'),
              ),
            const SizedBox(height: 12),
            ..._contents(context, c),
          ],
        ),
      ),
    );
  }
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
        key: PageStorageKey(('work-pending', request.id)),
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
                key: PageStorageKey(('work-field', key)),
              ),
          SelectableText(
            request.id,
            key: const PageStorageKey('work-request-id'),
          ),
          if (request.status == WorkStatus.refused)
            TextButton(
              onPressed: () async {
                final confirmed = await askBefore(
                  context,
                  'この端末の入力を消しますか？',
                  '拒否された入力だけを片付けます。Vaultの依頼には触れません。',
                  '入力を消す',
                  keep: '残す',
                );
                if (!confirmed || !context.mounted) return;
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
