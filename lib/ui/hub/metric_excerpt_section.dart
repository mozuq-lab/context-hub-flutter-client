import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/metric_value_dialog.dart';
import '../dialogs/metrics_dialog.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../send_written.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_pane.dart';
import 'record_pane.dart';

/// プロジェクトの画面の「数字」（本人が追っている数字の今の値・推移・見込み）と「抜き書き」。
extension HubMetricsExcerpts on HubViewState {
  /// 「数字」の欄。数字を置いていなければ出さない（置く・直すのは「このプロジェクトについて」から）。
  Widget? metricsPart(HubProject project, {required bool editable}) {
    final summaries = repo.metricSummariesOf(project.id, hubToday()),
        requested = repo.metricsRequestIdFor(project.id);
    if (summaries.isEmpty && requested == null) return null;
    return asidePart('project-metrics', '数字', [
      for (final (i, s) in summaries.indexed)
        nextInset(_metricRow(project, s, editable: editable, first: i == 0)),
      if (requested != null)
        nextInset(
          waitingLine(
            '数字の変更は、まだ反映されていません。',
            key: const Key('project-metrics-requested'),
            requestId: requested,
          ),
        ),
    ]);
  }

  /// 数字を置く・直せるか。
  bool canEditMetrics(HubProject project, {required bool editable}) =>
      repo.intakeFeatures.metrics &&
      !project.merged &&
      editable &&
      repo.metricsRequestIdFor(project.id) == null;

  /// 数字1つ。今の値と目標、推移の小さな線、進み具合と見込み。
  Widget _metricRow(
    HubProject project,
    MetricSummary s, {
    required bool editable,
    required bool first,
  }) {
    final look = HubLook.of(context),
        id = s.metric.id!,
        unit = s.metric.unit ?? '',
        value = s.current?.value,
        target = s.metric.target,
        on = s.metric.targetOn,
        requested = repo.metricValueRequestIdFor(id),
        progress = s.progress;
    String day(String date) => nextDate(date, hubToday(), weekday: false);
    final notes = [
      ?s.changeText,
      if (s.outlookText(day) case final text?)
        on == null || s.reached
            ? text
            : text.replaceFirst('目標日', '目標日（${day(on)}）')
      else if (on != null)
        '目標日 ${day(on)}',
      if (s.stale && s.daysSince != null) '最後の記録から${s.daysSince}日',
    ];
    return Container(
      key: Key('project-metric-$id'),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EndsRow(
            labels: [
              if (repo.intakeFeatures.metrics && !project.merged) '値を記録',
            ],
            ends: [
              if (repo.intakeFeatures.metrics && !project.merged)
                HubLink(
                  '値を記録',
                  key: Key('project-metric-record-$id'),
                  size: look.small,
                  semanticLabel: '「${s.metric.name}」の値を記録',
                  onPressed: requested != null || busy || !editable
                      ? null
                      : () => recordMetricValue(project, s),
                ),
            ],
            child: PhraseText(s.metric.name, style: look.noteStyle),
          ),
          Semantics(
            label: s.label,
            excludeSemantics: true,
            child: Row(
              key: Key('project-metric-label-$id'),
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: value == null ? 'まだ記録なし' : metricNumber(value),
                          style: value == null
                              ? look.bodyStyle.copyWith(color: look.sub)
                              : look
                                    .sectionStyle(look.title)
                                    .copyWith(fontFeatures: hubTabular),
                        ),
                        if (value != null)
                          TextSpan(
                            text:
                                '${target == null ? '' : ' / ${metricNumber(target)}'}$unit',
                            style: look.numberStyle,
                          )
                        else if (target != null)
                          TextSpan(
                            text: '　目標 ${metricNumber(target)}$unit',
                            style: look.numberStyle,
                          ),
                      ],
                    ),
                  ),
                ),
                if (s.series.length >= 2) ...[
                  const SizedBox(width: 12),
                  MetricSparkline(
                    points: s.series.reversed
                        .take(12)
                        .toList()
                        .reversed
                        .toList(),
                    unit: unit,
                  ),
                ],
              ],
            ),
          ),
          if (progress != null)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    color: look.acc,
                    backgroundColor: look.line,
                  ),
                ),
              ),
            ),
          if (notes.isNotEmpty)
            PhraseText(
              notes.join('・'),
              style: look.noteStyle.copyWith(
                color: s.onTrack == false && !s.reached ? look.shu : null,
              ),
            ),
          if (requested != null)
            waitingLine('値の記録は、まだ反映されていません。', requestId: requested),
        ],
      ),
    );
  }

  /// 数字の並びを編集して依頼する。
  Future<void> editMetrics(HubProject project) async {
    final limits = repo.intakeFeatures.metricLimits;
    if (limits == null) return;
    // 開くたびに控える、いまの並び（書いている間に、別の端末などで変わっていたら、書いた内容をその並びに合わせる）。
    ProjectMetrics? seen;
    await sendWritten<MetricsEdit>(
      context,
      c,
      name: 'metrics/${project.id}',
      form: (written) {
        seen = repo.metricsOf(project.id);
        final now = seen?.metrics ?? const <Metric>[];
        return MetricsDialog(
          projectTitle: project.title,
          metrics: now,
          initial: written == null
              ? null
              : rebaseMetrics(written.seen, written.next, now),
          max: limits.max,
          nameMaxChars: limits.nameMaxChars,
          unitMaxChars: limits.unitMaxChars,
          valueMax: limits.valueMax,
        );
      },
      hasWords: (list) => list.next.any((m) => !list.seen.contains(m)),
      send: (list) =>
          c.requestProjectMetrics(project.id, seen?.recordId, list.next),
      saved: (_) => '数字の依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  /// 数字に値を記録する（ひとことは保存の前に秘密情報らしい文字列を確かめる）。
  Future<void> recordMetricValue(HubProject project, MetricSummary s) async {
    final limits = repo.intakeFeatures.metricLimits;
    if (limits == null) return;
    await sendWritten<MetricValueInput>(
      context,
      c,
      name: 'metric-value/${s.metric.id}',
      form: (written) => MetricValueDialog(
        summary:
            repo
                .metricSummariesOf(project.id, hubToday())
                .where((now) => now.metric.id == s.metric.id)
                .firstOrNull ??
            s,
        initial: written,
        noteMaxChars: limits.noteMaxChars,
        valueMax: limits.valueMax,
      ),
      check: (context, input) => checkWords(
        context,
        c,
        input,
        input.note,
        put: (note) => (on: input.on, value: input.value, note: note),
        fits: (note) => validMetricNote(note, limits.noteMaxChars),
        over: '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。',
      ),
      hasWords: (input) => input.value != null,
      send: (input) => c.requestMetricValue(
        project.id,
        s.metric.id!,
        input.on,
        input.value,
        note: input.note,
      ),
      saved: (input) => input.value == null
          ? '${input.on}の値を取り消す依頼を保存しました。Mac miniで処理されると反映されます。'
          : '${s.metric.name}の値（${input.on}）の依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  /// 「抜き書き」の欄（新しい順）。押すと、もとの記録を欄に出す（外すのも、そこから）。抜き書きがなければ出さない。
  Widget? excerptsPart(HubProject project) {
    if (project.merged) return null;
    final entries = repo.excerptEntries(projectId: project.id).entries;
    if (entries.isEmpty) return null;
    final look = HubLook.of(context), today = hubToday();
    return asidePart('project-excerpts', '抜き書き', count: entries.length, [
      ...cutList('project-excerpts', '抜き書き', entries, limit: 3, (e, i) {
        final own = e.record.origin == 'user-note',
            at = e.record.at,
            quote = excerptLine(e.excerpt.quote!, 300);
        return asideLine(
          key: Key('project-excerpt-${e.excerpt.id}'),
          label: '抜き書き: $quote',
          onTap: () => openMemo(e.record),
          text: quote,
          style: own ? look.ownStyle(look.row) : look.bodyStyle,
          note: [
            if (e.excerpt.note != null) e.excerpt.note!,
            if (at != null) nextWritten(hubToday(at), today),
            if (repo.excerptRemovalRequestIdFor(e.excerpt.id) != null)
              '外す依頼が反映待ち',
            if (e.changed) 'もとの記録が編集され、いまの本文にはない文です',
          ].join('・'),
        );
      }),
    ]);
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
    final color = HubLook.of(context).acc;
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
