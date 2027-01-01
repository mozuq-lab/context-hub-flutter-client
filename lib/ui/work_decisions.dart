import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/repository.dart';
import '../core/work_history.dart';
import '../core/work_sync.dart';
import 'notice.dart';
import 'parts.dart';
import 'pick_day.dart';
import 'work_items.dart';

part 'work_decision_form.dart';

/// 比較画面の有効な結論だけ。未所属は projectId が null の一つの欄として扱う。
class WorkDecisions extends StatefulWidget {
  const WorkDecisions({
    super.key,
    required this.controller,
    required this.projectId,
  });
  final HubController controller;
  final String? projectId;
  @override
  State<WorkDecisions> createState() => _WorkDecisionsState();
}

class _WorkDecisionsState extends State<WorkDecisions> {
  bool all = false;
  @override
  void didUpdateWidget(WorkDecisions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.projectId != oldWidget.projectId) all = false;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, project = widget.projectId;
    final index = WorkHistoryIndex(c.work.view.screen!);
    final rows = index.active(project);
    final shown = all ? rows : rows.take(4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  '決めたこと（${rows.length}）',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            TextButton.icon(
              key: const Key('work-record-decision'),
              onPressed: c.work.view.can('record_decision')
                  ? () => _form(
                      context,
                      c,
                      index,
                      'record_decision',
                      projectId: project,
                    )
                  : null,
              icon: const Icon(Icons.add),
              label: const Text('記録', semanticsLabel: '記録、決定を直接記録'),
            ),
          ],
        ),
        if (rows.isEmpty) Text('まだ決めたことはありません。', style: noteStyle(context)),
        for (final d in shown)
          ListTile(
            key: Key('work-decision-${d['decision_id']}'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              d['conclusion'],
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                if (index.reviewing(d) != null) '見直し中',
                if (index.reviewDue(d)) '見直す日です',
                if (d.containsKey('resolution_id')) '旧版',
                index.decidedAt(d),
              ].join(' ・ '),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _detail(context, c, index, d),
          ),
        if (rows.length > 4)
          TextButton(
            onPressed: () => setState(() => all = !all),
            child: Text(all ? '先頭だけ表示' : '決めたことを全件見る'),
          ),
      ],
    );
  }
}

class WorkHistory extends StatefulWidget {
  const WorkHistory({
    super.key,
    required this.controller,
    required this.projectId,
  });
  final HubController controller;
  final String? projectId;
  @override
  State<WorkHistory> createState() => _WorkHistoryState();
}

class _WorkHistoryState extends State<WorkHistory> {
  HistoryKind kind = HistoryKind.all;
  bool all = false;

  @override
  void didUpdateWidget(WorkHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.projectId != oldWidget.projectId) {
      kind = HistoryKind.all;
      all = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final index = WorkHistoryIndex(c.work.view.screen!);
    final rows = index
        .events(widget.projectId, c.repository)
        .where((row) => row.matches(kind))
        .toList();
    return ExpansionTile(
      key: const Key('work-history'),
      tilePadding: EdgeInsets.zero,
      title: const Text('履歴'),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final k in HistoryKind.values)
              ChoiceChip(
                label: Text(k.label),
                selected: k == kind,
                onSelected: (_) => setState(() {
                  kind = k;
                  all = false;
                }),
              ),
          ],
        ),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('この履歴はありません。'),
          ),
        for (final row in all ? rows : rows.take(6))
          ListTile(
            key: Key('work-history-${row.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text(row.label),
            subtitle: Text('${row.text}\n${row.date}'),
            onTap: row.decision != null
                ? () => _detail(context, c, index, row.decision!)
                : row.item != null
                ? () => _item(context, c, row.item!)
                : row.record != null
                ? () => showWorkSource(context, row.record!)
                : null,
          ),
        if (rows.length > 6)
          TextButton(
            onPressed: () => setState(() => all = !all),
            child: Text(all ? '先頭だけ表示' : '履歴を全件見る'),
          ),
      ],
    );
  }
}

Future<void> _item(BuildContext context, HubController c, WorkRow row) =>
    showWorkItem(
      context,
      c,
      row,
      candidate: false,
      decide:
          row['kind'] == 'question' &&
              row['legacy'] != true &&
              const {'open', 'held', 'closed'}.contains(row['state'])
          ? () => showWorkDecision(context, c, row)
          : null,
    );

String _state(WorkRow d) => switch (d['state']) {
  'withdrawn' => '撤回済み',
  'superseded' => '変更前',
  'active' => '現在の決定',
  _ => '旧版の判断',
};

/// 過去の版からも同じ系列の決定をたどれる。変更前・撤回済みの結論には操作を出さない。
Future<void> _detail(
  BuildContext context,
  HubController c,
  WorkHistoryIndex index,
  WorkRow d,
) async {
  // 旧版の項目は移動や編集後の文になり得る。判断時の問いと出典をそのまま示す。
  final question = d.containsKey('resolution_id')
      ? null
      : index.items[d['item_id']];
  final review = index.reviewing(d);
  final editable = d['state'] == 'active' && !d.containsKey('resolution_id');
  final sameSeries = index.decisions.values
      .where(
        (other) =>
            d['series_id'] != null &&
            other['series_id'] == d['series_id'] &&
            other != d,
      )
      .toList();
  final sources = <String>{
    if (d['input_id'] case final String id) id,
    for (final ref in (d['sources'] ?? question?['sources'] ?? []))
      ref['revision'],
  };
  final action = await showDialog<Object>(
    context: context,
    builder: (ctx) {
      void done([Object? result]) => Navigator.pop(ctx, result);
      bool ready(String action) =>
          c.work.view.can(action) &&
          !c.work.blocked(d) &&
          (review == null || !c.work.blocked(review));
      return HubAlertDialog(
        title: Text(d['conclusion'] == null ? '旧版の判断（結論なし）' : _state(d)),
        onClose: () => done(),
        content: SizedBox(
          width: 520,
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (d['conclusion'] case final String text)
                  SelectableText(
                    text,
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                Text(index.decidedAt(d), style: noteStyle(ctx)),
                if (d['reason'] case final String reason) ...[
                  const SizedBox(height: 12),
                  const Text('理由'),
                  SelectableText(reason),
                ],
                if (d['alternatives'] case final List alternatives
                    when alternatives.isNotEmpty)
                  Text('見送った案\n${alternatives.join('、')}'),
                if (d['review_on'] case final String day) Text('見直す日　$day'),
                if (d.containsKey('resolution_id'))
                  Text('旧版の判断です。変更は従来の画面で行ってください。', style: noteStyle(ctx)),
                if (question != null)
                  TextButton(
                    onPressed: () => done('question'),
                    child: Text('元の問い　${question['text']}'),
                  )
                else if (d['question'] case final String title)
                  Text('元の問い　$title'),
                for (final id in sources)
                  if (c.repository?.inputRecord(id) case final record?)
                    TextButton(
                      onPressed: () => showWorkSource(ctx, record),
                      child: Text('出典　${record.title}'),
                    )
                  else
                    SelectableText(
                      '出典の同期を確認してください。\n$id',
                      style: noteStyle(ctx),
                    ),
                if (sameSeries.isNotEmpty) ...[
                  const Divider(),
                  const Text('同じ決定の経緯'),
                  for (final other in sameSeries)
                    TextButton(
                      onPressed: () => done(other),
                      child: Text('${_state(other)}　${other['conclusion']}'),
                    ),
                ],
                if (editable) ...[
                  const Divider(),
                  if (review != null)
                    OutlinedButton(
                      onPressed: () => done('review'),
                      child: Text('見直し中の問い　${review['text']}'),
                    )
                  else
                    OutlinedButton(
                      key: const Key('work-reconsider'),
                      onPressed: ready('reconsider')
                          ? () => done('reconsider')
                          : null,
                      child: const Text('再検討する'),
                    ),
                  TextButton(
                    key: const Key('work-withdraw'),
                    onPressed: ready('withdraw')
                        ? () => done('withdraw')
                        : null,
                    child: const Text('決定を撤回'),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => done(), child: const Text('閉じる')),
        ],
      );
    },
  );
  if (action == null || !context.mounted) return;
  if (c.work.view.generation != index.generation) {
    notice(context, '表示が変わりました。決定をもう一度開いてください。');
    return;
  }
  if (action is WorkRow) return _detail(context, c, index, action);
  if (action == 'question') return _item(context, c, question!);
  if (action == 'review') return _item(context, c, review!);
  await _form(context, c, index, action as String, decision: d);
}
