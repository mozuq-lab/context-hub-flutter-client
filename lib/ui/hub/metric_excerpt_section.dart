import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/excerpt_dialog.dart';
import '../dialogs/metric_value_dialog.dart';
import '../dialogs/metrics_dialog.dart';
import '../labels.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// プロジェクトの画面の「数字」の欄（本人が追っている数字の今の値・推移・見込み）と、「抜き書き」の欄。
extension HubMetricsExcerpts on HubViewState {
  /// 数字の欄。数字がなく本体も対応していなければ出さない。
  Widget metricsPanel(HubProject project, bool editable) {
    final supported = repo.intakeFeatures.metrics;
    final list = repo.metricsOf(project.id);
    final metrics = list?.metrics ?? const <Metric>[];
    if (metrics.isEmpty && !supported) return const SizedBox.shrink();
    final pending = repo.metricsRequestIdFor(project.id) != null;
    final edit = supported && !project.merged
        ? TextButton.icon(
            key: const Key('project-metrics-edit'),
            onPressed: editable && !pending ? () => editMetrics(project) : null,
            icon: const Icon(Icons.show_chart, size: 16),
            label: Text(metrics.isEmpty ? '数字を置く' : '数字を編集'),
          )
        : null;
    if (metrics.isEmpty) {
      return Padding(
        key: const Key('project-metrics'),
        padding: const EdgeInsets.only(bottom: 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              pending ? '数字: 依頼済み（反映待ち）' : '数字: なし',
              key: const Key('project-metrics-empty'),
              style: inlineLabelStyle(context),
            ),
            ?edit,
          ],
        ),
      );
    }
    final summaries = repo.metricSummariesOf(project.id, hubToday());
    return Padding(
      key: const Key('project-metrics'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in summaries)
                metricRow(project, s, editable: editable && supported),
              if (pending)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '数字の変更を依頼済み（反映待ち）',
                    key: const Key('project-metrics-requested'),
                    style: noteStyle(context),
                  ),
                ),
              if (edit != null)
                Align(alignment: Alignment.centerRight, child: edit),
            ],
          ),
        ),
      ),
    );
  }

  /// 数字1つの行（まとめの1行・推移の小さな線・値を記録）。
  Widget metricRow(
    HubProject project,
    MetricSummary s, {
    required bool editable,
  }) {
    final id = s.metric.id!;
    final pending = repo.metricValueRequestIdFor(id) != null;
    final late = s.onTrack == false;
    final daysNote = s.daysSince == null
        ? null
        : s.stale
        ? '最後の記録から${s.daysSince}日'
        : null;
    return Padding(
      key: Key('project-metric-$id'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.label,
                  key: Key('project-metric-label-$id'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                if (late || daysNote != null || pending)
                  Text(
                    [
                      if (late) '目標日 ${s.metric.targetOn}',
                      ?daysNote,
                      if (pending) '値の記録を依頼済み（反映待ち）',
                    ].join('・'),
                    style: noteStyle(context),
                  ),
              ],
            ),
          ),
          if (s.series.length >= 2)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: MetricSparkline(
                points: s.series.reversed.take(12).toList().reversed.toList(),
                unit: s.metric.unit,
              ),
            ),
          if (editable && !project.merged)
            TextButton(
              key: Key('project-metric-record-$id'),
              onPressed: pending || busy
                  ? null
                  : () => recordMetricValue(project, s),
              child: const Text('値を記録'),
            ),
        ],
      ),
    );
  }

  /// 数字の並びを編集して依頼する。
  Future<void> editMetrics(HubProject project) async {
    final list = repo.metricsOf(project.id);
    final limits = repo.intakeFeatures.metricLimits;
    if (limits == null) return;
    final next = await showDialog<List<Metric>>(
      context: context,
      builder: (_) => MetricsDialog(
        projectTitle: project.title,
        metrics: list?.metrics ?? const [],
        max: limits.max,
        nameMaxChars: limits.nameMaxChars,
        unitMaxChars: limits.unitMaxChars,
        valueMax: limits.valueMax,
      ),
    );
    if (next == null || !mounted) return;
    try {
      final result = await c.requestProjectMetrics(
        project.id,
        list?.recordId,
        next,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '数字の依頼を保存しました。Mac miniで処理されると反映されます。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 数字に値を記録する（ひとことは保存の前に秘密情報らしい文字列を確かめる）。
  Future<void> recordMetricValue(HubProject project, MetricSummary s) async {
    final limits = repo.intakeFeatures.metricLimits;
    if (limits == null) return;
    final input = await showDialog<MetricValueInput>(
      context: context,
      builder: (_) => MetricValueDialog(
        summary: s,
        noteMaxChars: limits.noteMaxChars,
        valueMax: limits.valueMax,
      ),
    );
    if (input == null || !mounted) return;
    var note = input.note;
    if (note != null) {
      note = await checkSecretsBeforeSave(
        context,
        note,
        secrets: repo.secretPolicy,
      );
      if (note == null || !mounted) return;
      if (!validMetricNote(note, limits.noteMaxChars)) {
        notice(context, '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。');
        return;
      }
    }
    try {
      final result = await c.requestMetricValue(
        project.id,
        s.metric.id!,
        input.on,
        input.value,
        note: note,
      );
      if (mounted) {
        notice(
          context,
          !result.saved
              ? '保存できたか確かめられません。「反映待ち」で確かめてください。'
              : input.value == null
              ? '${input.on}の値を取り消す依頼を保存しました。Mac miniで処理されると反映されます。'
              : '${s.metric.name}の値（${input.on}）の依頼を保存しました。Mac miniで処理されると反映されます。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// プロジェクトに載る抜き書きの欄（新しい順）。抜き書きがなければ出さない。
  List<Widget> excerptsSection(HubProject project) {
    if (project.merged) return const [];
    final entries = repo.excerptEntries(projectId: project.id).entries;
    if (entries.isEmpty) return const [];
    const shown = 10;
    return [
      sectionHeading(
        '抜き書き（${entries.length}件）',
        note: '自分で記録から残した文です。AIの読み取りにも、AIに渡す文章にも使いません。',
      ),
      Card(
        key: const Key('project-excerpts'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in entries.take(shown))
                Padding(
                  key: Key('project-excerpt-${e.excerpt.id}'),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2, right: 6),
                        child: Icon(Icons.format_quote, size: 16),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(excerptLine(e.excerpt.quote!, 300)),
                            Text(
                              [
                                if (e.excerpt.note != null) e.excerpt.note!,
                                '${e.record.title}（${timeLabel(e.record.at)}）',
                                if (e.changed) '元の記録が訂正され、この文は最新の本文にありません',
                              ].join(' · '),
                              style: noteStyle(context),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '元の記録を開く',
                        icon: const Icon(Icons.open_in_new, size: 18),
                        onPressed: () => openRecordFrom(context, e.record),
                      ),
                      if (repo.excerptRemovalRequestIdFor(e.excerpt.id) == null)
                        IconButton(
                          key: Key('project-excerpt-remove-${e.excerpt.id}'),
                          tooltip: '抜き書きから外す',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: busy
                              ? null
                              : () => removeExcerpt(context, c, e.excerpt),
                        ),
                    ],
                  ),
                ),
              if (entries.length > shown)
                Text(
                  'ほか${entries.length - shown}件（REFERENCES.mdと、Mac miniの「ctx excerpt list」で見られます）',
                  style: noteStyle(context),
                ),
            ],
          ),
        ),
      ),
    ];
  }
}

/// 数字の推移の小さな線（直近の値。1本の線なので凡例は付けず、最後の値に印を付ける）。
/// 値そのものは、まとめの1行と値の記録のダイアログの「最近の値」に文字で出す。
class MetricSparkline extends StatelessWidget {
  const MetricSparkline({super.key, required this.points, this.unit});
  final List<MetricPoint> points;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final first = points.first, last = points.last;
    return Tooltip(
      message:
          '${first.on}: ${metricNumber(first.value)}${unit ?? ''} → ${last.on}: ${metricNumber(last.value)}${unit ?? ''}',
      child: Semantics(
        label:
            '推移 ${points.map((p) => '${p.on} ${metricNumber(p.value)}').join('、')}',
        child: SizedBox(
          width: 96,
          height: 28,
          child: CustomPaint(painter: _SparklinePainter(points, color)),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.points, this.color);
  final List<MetricPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // 日付の間隔どおりに横へ並べる（記録の間が空いた日も詰めない）。
    final days = [
      for (final p in points)
        DateTime.parse('${p.on}T00:00:00Z').millisecondsSinceEpoch / 86400000,
    ];
    final minX = days.first, spanX = (days.last - minX).abs();
    var minY = points.first.value.toDouble(), maxY = minY;
    for (final p in points) {
      final v = p.value.toDouble();
      if (v < minY) minY = v;
      if (v > maxY) maxY = v;
    }
    final spanY = maxY - minY;
    const pad = 4.0;
    Offset at(int i) => Offset(
      pad +
          (spanX == 0 ? 0.5 : (days[i] - minX) / spanX) *
              (size.width - pad * 2),
      pad +
          (spanY == 0 ? 0.5 : 1 - (points[i].value.toDouble() - minY) / spanY) *
              (size.height - pad * 2),
    );
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(at(points.length - 1), 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.color != color || old.points != points;
}
