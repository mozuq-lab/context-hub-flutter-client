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

// 以前の所属の決定を読めても、本体が記録先に挙げていなければ直接の追加も旧報告への追記もできない。
bool _canRecordIn(WorkHistoryIndex index, String? project) =>
    project == null ||
    (index.screen['view']['project_ids'] as List).contains(project);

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
    final canRecord =
        c.work.view.can('record_decision') && _canRecordIn(index, project);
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
              onPressed: canRecord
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
                if (d.containsKey('legacy_judgment')) '旧版から引き継ぎ',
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
    final history = ExpansionTile(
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
            onTap: workEventTap(context, c, index, row),
          ),
        if (rows.length > 6)
          TextButton(
            onPressed: () => setState(() => all = !all),
            child: Text(all ? '先頭だけ表示' : '履歴を全件見る'),
          ),
      ],
    );
    // 外側の一覧のスクロール位置と、履歴の開閉を同じ場所に保存しない。
    return KeyedSubtree(
      key: PageStorageKey((
        'work-history',
        c.location?.identity,
        widget.projectId,
      )),
      child: history,
    );
  }
}

/// 本人の一覧と記録検索から、同じ世代の履歴・項目を開く。
VoidCallback? workEventTap(
  BuildContext context,
  HubController c,
  WorkHistoryIndex index,
  WorkEvent row,
) => row.decision != null
    ? () => _detail(context, c, index, row.decision!)
    : row.item != null
    ? () => showPersonalItem(context, c, row.item!)
    : row.record != null
    ? () => showWorkSource(context, row.record!)
    : null;

Future<void> showPersonalItem(
  BuildContext context,
  HubController c,
  WorkRow row,
) => showWorkItem(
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

String decisionStateLabel(WorkRow d) => switch (d['state']) {
  'withdrawn' => '撤回済み',
  'superseded' => '変更前',
  'active' => '現在の決定',
  _ => '旧版の判断',
};

// 当時の原文が確認できる場合に限り、本人が読み直して出典を選べる。未着や訂正中は履歴としてだけ読む。
typedef _ReportSource = ({
  String resolutionId,
  WorkRow ref,
  String text,
  String question,
});

_ReportSource? _reportSource(HubController c, WorkRow d) {
  final repo = c.repository;
  if (!c.workActive || repo == null || d['report'] is! WorkRow) return null;
  final ref = d['report']['source_ref'];
  if (ref is! WorkRow) return null;
  final root = repo.inputRecord(ref['input_id']);
  final last = root == null ? null : repo.correctionChainOf(root.id)?.last;
  if (last == null ||
      last.sourceId != ref['revision'] ||
      last.pending ||
      last.warnings.isNotEmpty ||
      repo.correctionRequestIdForInput(ref['input_id']) != null) {
    return null;
  }
  final points = last.body.replaceAll(RegExp(r'\r\n?'), '\n').runes.toList();
  final int end = ref['end'];
  if (points.length < end) return null;
  final text = String.fromCharCodes(points.sublist(ref['start'], end));
  if (text.trim().isEmpty) return null;
  return (
    resolutionId: d['resolution_id'],
    ref: ref,
    text: text,
    question: d['question'],
  );
}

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
  final origin = d['legacy_judgment'] is WorkRow
      ? d['legacy_judgment'] as WorkRow
      : index.legacyReports[d['legacy_resolution_id']] ?? d;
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
  final report = d['report'] as WorkRow?;
  final selection = _reportSource(c, d);
  // 同じ原文に複数の問いがある。解決IDで、別の問いへの追記や決定の系列を混ぜない。
  final related = <WorkRow>[
    if (report != null)
      for (final other in index.decisions.values)
        if (other['legacy_resolution_id'] == d['resolution_id']) other,
  ];
  final pending =
      report != null &&
      c.work.blocked({'legacy_resolution_id': d['resolution_id']});
  final sources = <String>{
    if (report?['source_ref']?['revision'] case final String revision)
      revision
    else if (d['input_id'] case final String id)
      id,
    for (final ref in (d['sources'] ?? question?['sources'] ?? []))
      ref['revision'],
  };
  final action = await showForm<Object>(context, (ctx) {
    void done([Object? result]) => Navigator.pop(ctx, result);
    bool ready(String action) =>
        c.work.view.can(action) &&
        !c.work.blocked(d) &&
        (review == null || !c.work.blocked(review));
    return HubAlertDialog(
      title: Text(
        report != null
            ? oldReportLabel(report)
            : d['conclusion'] == null
            ? '旧版の判断（結論なし）'
            : decisionStateLabel(d),
      ),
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
              if (origin['resolution_id'] case final String id)
                SelectableText('旧版の解決ID　$id', style: noteStyle(ctx)),
              if (report != null)
                Text('当時の操作を表示しています。決定としては数えません。', style: noteStyle(ctx))
              else if (d.containsKey('resolution_id'))
                Text('旧版の判断を表示しています。', style: noteStyle(ctx)),
              if (origin['question'] case final String title)
                Text(report == null ? '元の問い　$title' : '元の項目　$title'),
              if (question != null)
                TextButton(
                  onPressed: () => done('question'),
                  child: Text(
                    origin == d
                        ? '元の問い　${question['text']}'
                        : '現在の項目　${question['text']}',
                  ),
                ),
              for (final id in sources)
                if (c.repository?.inputRecord(id) case final record?)
                  TextButton(
                    onPressed: () => showWorkSource(ctx, record),
                    child: Text('出典　${record.title}'),
                  )
                else
                  SelectableText('出典の同期を確認してください。\n$id', style: noteStyle(ctx)),
              for (final other in related)
                TextButton(
                  onPressed: () => done(other),
                  child: Text('この解決に追記した決定　${other['conclusion']}'),
                ),
              if (pending)
                const Text('この解決への追記を反映中です。')
              else if (selection != null && related.isEmpty)
                OutlinedButton(
                  key: const Key('work-confirm-report'),
                  onPressed:
                      ready('record_decision') &&
                          _canRecordIn(index, d['project_id'])
                      ? () => done('record_decision')
                      : null,
                  child: const Text('原文を確認して決定を記録'),
                ),
              if (sameSeries.isNotEmpty) ...[
                const Divider(),
                const Text('同じ決定の経緯'),
                for (final other in sameSeries)
                  TextButton(
                    onPressed: () => done(other),
                    child: Text(
                      '${decisionStateLabel(other)}　${other['conclusion']}',
                    ),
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
                  onPressed: ready('withdraw') ? () => done('withdraw') : null,
                  child: const Text('決定を撤回'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('work-decision-close'),
          onPressed: () => done(),
          child: const Text('閉じる'),
        ),
      ],
    );
  });
  if (action == null || !context.mounted) return;
  if (c.work.view.generation != index.generation) {
    notice(context, '表示が変わりました。決定をもう一度開いてください。');
    return;
  }
  if (action is WorkRow) return _detail(context, c, index, action);
  if (action == 'record_decision' && selection != null) {
    return _form(
      context,
      c,
      index,
      'record_decision',
      projectId: d['project_id'],
      selection: selection,
    );
  }
  if (action == 'question') return showPersonalItem(context, c, question!);
  if (action == 'review') return showPersonalItem(context, c, review!);
  await _form(context, c, index, action as String, decision: d);
}
