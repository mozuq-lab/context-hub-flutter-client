import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/repository.dart';
import '../core/work_history.dart';
import '../core/work_sync.dart';
import 'dialogs/project_current_dialog.dart';
import 'hub/project_current.dart' show projectCurrentDisplay;
import 'notice.dart';
import 'work_items.dart';
import 'work_decisions.dart';
import 'work_support.dart';

/// 本人の一覧とプロジェクトの詳細で、同じ項目・決定・履歴と操作を使う。
class WorkBoard extends StatefulWidget {
  const WorkBoard(this.controller, {this.projectId, super.key});
  final HubController controller;

  /// 詳細では表示先を固定する。一覧でだけ今日・各プロジェクト・未所属を切り替える。
  final String? projectId;
  @override
  State<WorkBoard> createState() => _BoardState();
}

class _BoardState extends State<WorkBoard> {
  HubController get c => widget.controller;
  WorkRow get screen => c.work.view.screen!;
  WorkRow get view => screen['view'];
  WorkRow get summary => screen['summary'];
  List<WorkRow> rows(String key) => (view[key] as List).cast<WorkRow>();
  late String? selected = (view['project_ids'] as List).firstOrNull;
  String? get project => widget.projectId ?? selected;
  bool today = false;
  String pastQuery = '';
  final expanded = <String>{};

  void choose(String? id, {bool day = false}) => setState(() {
    selected = id;
    today = day;
    expanded.clear();
    pastQuery = '';
  });

  Widget section(
    String name,
    List<WorkRow> entries,
    Widget Function(WorkRow) tile, {
    String? add,
    VoidCallback? action,
    bool folded = false,
  }) {
    final all = expanded.contains(name);
    final content = [
      for (final row in all ? entries : entries.take(4)) tile(row),
      if (entries.length > 4)
        TextButton(
          onPressed: () => setState(() {
            if (all) {
              expanded.remove(name);
            } else {
              expanded.add(name);
            }
          }),
          child: Text(all ? '先頭の4件だけを見る' : '全件を見る（${entries.length}）'),
        ),
    ];
    if (folded) {
      return ExpansionTile(
        key: ValueKey((name, project)),
        title: Text('$name ${entries.length}件'),
        children: content,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(
                header: true,
                child: Text(
                  '$name（${entries.length}）',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (add != null) TextButton(onPressed: action, child: Text(add)),
            ],
          ),
          ...content,
        ],
      ),
    );
  }

  Future<void> open(WorkRow item) => showWorkItem(
    context,
    c,
    item,
    candidate: false,
    decide: item['kind'] == 'question' && item['legacy'] != true
        ? () => showWorkDecision(context, c, item)
        : null,
  );

  Widget item(WorkRow row, {String? reasons}) {
    final id = row['item_id'];
    final labels = [
      if (row['legacy'] == true) '従来の項目・閲覧のみ',
      if (c.work.blocked(row)) '反映待ち',
      if (reasons != null)
        reasons
      else if (row['state'] == 'held')
        row['review_on'] == null ? '保留中' : "見直す日 ${row['review_on']}"
      else if ((c.shareWorkToday
          ? rows('picks').any((p) => p['item_id'] == id && p['carry'] != true)
          : c.work.local.contains(id)))
        '今日の選択',
      if (reasons == null && row['due'] != null) "期日 ${row['due']}",
      if ((summary['waiting'] as List).contains(id)) '返事待ち',
      if ((summary['delegated'] as List).contains(id)) '任せたもの',
      if ((summary['blocked'] as List).contains(id)) '先に必要な作業あり',
      if ((summary['someday'] as List).contains(id)) 'いつかやる',
      if (row['options'] is List) "比較中の案 ${row['options'].length}件",
    ];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(
        row['kind'] == 'task'
            ? Icons.radio_button_unchecked
            : Icons.help_outline,
      ),
      title: Text(row['text']),
      subtitle: labels.isEmpty ? null : Text(labels.join('・')),
      onTap: () => open(row),
    );
  }

  Widget proposal(WorkRow row) {
    final WorkRow r = row['candidate'] ?? row;
    final title = (r['title'] as String?)?.trim();
    return ListTile(
      title: Text(title == null || title.isEmpty ? r['quote'] : title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r['kind'] == 'task' ? '行動の候補・未検証' : '問いの候補・未検証'),
          if (title != null && title.isNotEmpty && title != r['quote'])
            Text(r['quote']),
        ],
      ),
      onTap: () => showWorkItem(context, c, row, candidate: true),
    );
  }

  bool get editingCurrentBlocked =>
      (c.workSwitching && !c.workActive) ||
      c.work.view.updating ||
      c.loading ||
      c.saving ||
      c.composing ||
      c.captureWarning != null;

  Widget current(HubProject p) {
    final own = p.ownCurrent, current = projectCurrentDisplay(c, p);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text('現在地', style: Theme.of(context).textTheme.titleMedium),
                if (current.waiting != null)
                  const Text('反映待ち')
                else if (own != null)
                  Text('本人が記入・${hubToday(own.writtenAt)}'),
                if (!p.merged && c.repository!.intakeFeatures.projectCurrent)
                  TextButton(
                    onPressed: current.waiting != null || editingCurrentBlocked
                        ? null
                        : () => editProjectCurrent(context, c, p),
                    child: const Text('編集'),
                  ),
              ],
            ),
            if (current.lines.isEmpty)
              const Text('まだ記入していません')
            else
              SelectableText(current.lines.join('\n')),
            ?current.waiting,
          ],
        ),
      ),
    );
  }

  void leave(String page) {
    if (c.workComparison) Navigator.pop(context);
    c.openPage(page);
  }

  Widget tracked(WorkRow row) {
    final record = c.repository?.inputRecord(row['input_id']);
    final labels = [
      if (row['due'] != null) "期日 ${row['due']}",
      if (row['review_on'] != null) "見直す日 ${row['review_on']}",
      for (final mark in row['marks'])
        switch (mark) {
          'wait' => '返事待ち',
          'delegation' => '任せたもの',
          'progress' => '取りかかり中',
          'options' => '選択肢あり',
          'notes' => '補足あり',
          'blocks' => '先に必要な作業あり',
          'someday' => 'いつかやる',
          'schedule' => '日程あり',
          _ => '印あり',
        },
    ];
    return ListTile(
      title: Text(record?.title ?? '原文は未着です'),
      subtitle: Text(labels.toSet().join('・')),
      onTap: record == null ? null : () => showWorkSource(context, record),
    );
  }

  Widget pastReadings(List<WorkRow> past) {
    final shown = past.where(
      (r) =>
          "${r['title'] ?? ''} ${r['quote']}".toLowerCase().contains(pastQuery),
    );
    return ExpansionTile(
      key: ValueKey(('past', project)),
      title: const Text('過去の読み取り'),
      subtitle: Text('未確認の候補 ${past.length}件・返答は不要です'),
      children: [
        TextField(
          key: const Key('work-past-search'),
          decoration: const InputDecoration(labelText: '過去の候補を検索'),
          onChanged: (s) => setState(() => pastQuery = s.trim().toLowerCase()),
        ),
        for (final (kind, title) in [
          ('question', '以前の問いの候補'),
          ('task', '以前の行動の候補'),
        ])
          section(
            title,
            shown.where((r) => r['kind'] == kind).toList(),
            proposal,
            folded: true,
          ),
      ],
    );
  }

  Widget side(HubProject? p) {
    final gen = screen['generation'] as String;
    bool belongs(WorkRow r) => r['project_id'] == project;
    final pastIds = Set<String>.from(view['past_candidate_ids'] ?? const []);
    final candidates = rows('candidates').where(belongs);
    bool prior(WorkRow row) => pastIds.contains(row['candidate_id']);
    final past = candidates.where(prior).toList();
    final watching = rows('tracked').where(belongs).toList();
    final draft = p?.currentDraft;
    final replies = rows('replies').where((r) => belongs(r['candidate']));
    final changes = rows('changes').where(belongs).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (p != null &&
            draft != null &&
            c.repository!.pendingCurrentOf(p.id) == null)
          ExpansionTile(
            title: Text('AIの下書きと根拠 ${draft.lines.length}件'),
            children: [
              for (final line in draft.lines) ...[
                Text(line.text),
                for (final id in line.inputIds)
                  if (c.repository!.inputRecord(id) case final record?)
                    TextButton(
                      onPressed: () => showWorkSource(context, record),
                      child: Text(record.title),
                    )
                  else
                    const Text('原文は未着です'),
              ],
              if (!p.merged && c.repository!.intakeFeatures.projectCurrent)
                TextButton(
                  onPressed: editingCurrentBlocked
                      ? null
                      : () => editProjectCurrent(
                          context,
                          c,
                          p,
                          instead: draft.texts,
                        ),
                  child: const Text('下書きを確認して編集'),
                ),
            ],
          ),
        section(
          'AIからの提案',
          candidates.where((row) => !prior(row)).toList(),
          proposal,
          folded: true,
        ),
        if (watching.isNotEmpty)
          section('以前から追っている項目', watching, tracked, folded: true),
        if (past.isNotEmpty) pastReadings(past),
        if (changes.isNotEmpty)
          section('読み取りの変更', changes, proposal, folded: true),
        for (final (name, states) in [
          ('見送った候補', {'dismissed'}),
          ('採用・関連付けた候補', {'accepted', 'linked'}),
        ])
          if (replies.any((r) => states.contains(r['state'])))
            section(
              name,
              replies.where((r) => states.contains(r['state'])).toList(),
              proposal,
              folded: true,
            ),
        ListTile(
          title: const Text('資料・関連メモ'),
          leading: const Icon(Icons.library_books_outlined),
          enabled: c.repository != null && !c.work.view.updating,
          onTap: () => showWorkRecords(
            context,
            c,
            project,
            (cmd) => c.sendWork(cmd, gen),
          ),
        ),
        WorkHistory(key: ValueKey(project), controller: c, projectId: project),
        if (p != null && widget.projectId == null)
          TextButton(
            onPressed: () => leave('project:${p.id}'),
            child: const Text('プロジェクトの詳細を見る'),
          ),
      ],
    );
  }

  Widget projectBody() {
    final p = c.repository?.projects[project];
    final index = WorkHistoryIndex(screen);
    final review = summary['review']['items'] as List;
    final held = rows('items')
        .where((r) => r['project_id'] == project && r['state'] == 'held');
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (p != null) current(p),
        for (final (name, kind, add) in [
          ('やること', 'task', '＋追加'),
          ('検討中', 'question', '＋問い'),
        ])
          section(
            name,
            index.openItems(project, kind),
            item,
            add: add,
            action: c.work.view.can('create')
                ? () => addWorkItem(context, c, project, kind)
                : null,
          ),
        for (final (name, due) in [('見直す', true), ('保留中', false)])
          if (held.any((r) => review.contains(r['item_id']) == due))
            section(
              name,
              held.where((r) => review.contains(r['item_id']) == due).toList(),
              item,
              folded: !due,
            ),
        const Divider(),
        WorkDecisions(controller: c, projectId: project),
      ],
    );
    return LayoutBuilder(
      builder: (ctx, size) {
        if (size.maxWidth >= 900 &&
            MediaQuery.textScalerOf(ctx).scale(16) <= 22) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: main),
              const SizedBox(width: 24),
              Expanded(flex: 2, child: side(p)),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [main, const Divider(), side(p)],
        );
      },
    );
  }

  Widget todayBody() {
    final items = {for (final r in rows('items')) r['item_id'] as String: r};
    final selected = c.shareWorkToday
        ? [
            for (final p in rows('picks'))
              if (p['carry'] != true) p['item_id'] as String,
          ]
        : c.work.local;
    final reasons = <String, List<String>>{
      for (final id in selected)
        if (items[id]?['state'] == 'open' &&
            !(summary['someday'] as List).contains(id))
          id: ['本人の選択'],
    };
    const labels = {'due': '今日が期日', 'overdue': '期限超過', 'progress': '取りかかり中'};
    for (final r in summary['today']) {
      for (final key in r['reasons']) {
        if (labels[key] case final label?) {
          (reasons[r['item_id']] ??= []).add(label);
        }
      }
    }
    final ordered = reasons.keys
        .where((id) => selected.contains(id) && items[id]?['legacy'] != true)
        .toList();
    Future<void> move(String id, String? after) async {
      final to = NoticeTarget(context);
      try {
        await c.moveWorkToday(id, after);
        if (mounted) setState(() {});
      } catch (e) {
        to.failure(e);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(c.shareWorkToday ? '本人の選択を共有' : '本人の選択はこの端末だけ'),
        section('今日', [for (final id in reasons.keys) items[id]!], (r) {
          final String id = r['item_id'];
          final n = ordered.indexOf(id);
          final enabled =
              !c.work.view.updating &&
              !c.saving &&
              !c.loading &&
              !c.work.blocked(r);
          return Column(
            children: [
              item(r, reasons: reasons[id]!.join('・')),
              if (n >= 0 && ordered.length > 1)
                Wrap(
                  children: [
                    if (n > 0)
                      IconButton(
                        tooltip: "${r['text']}を上へ",
                        onPressed: enabled
                            ? () => move(id, n == 1 ? null : ordered[n - 2])
                            : null,
                        icon: const Icon(Icons.arrow_upward),
                      ),
                    if (n < ordered.length - 1)
                      IconButton(
                        tooltip: "${r['text']}を下へ",
                        onPressed: enabled
                            ? () => move(id, ordered[n + 1])
                            : null,
                        icon: const Icon(Icons.arrow_downward),
                      ),
                  ],
                ),
            ],
          );
        }),
        if (c.shareWorkToday && (summary['carry'] as List).isNotEmpty)
          section(
            '持ち越し待ち',
            [for (final id in summary['carry']) items[id]!],
            item,
            folded: true,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.projectId != null) return projectBody();
    final ids = <String>{
      ...List<String>.from(view['project_ids']),
      for (final key in [
        'items',
        'decisions',
        'judgments',
        'candidates',
        'changes',
        'tracked',
      ])
        for (final row in rows(key))
          if (row['project_id'] != null) row['project_id'],
    };
    final count = [
      for (final key in ['conflicts', 'questions', 'replies', 'policies'])
        view['confirm'][key]['total'] as int,
    ].fold(0, (sum, n) => sum + n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('今日'),
              selected: today,
              onSelected: (_) => choose(project, day: true),
            ),
            for (final id in [...ids, null])
              ChoiceChip(
                label: Text(
                  id == null ? '未所属' : c.repository?.projects[id]?.title ?? id,
                ),
                selected: !today && id == project,
                onSelected: (_) => choose(id),
              ),
            if (count > 0)
              TextButton(
                onPressed: () => leave('review'),
                child: Text('確認すること $count件'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (today) todayBody() else projectBody(),
      ],
    );
  }
}
