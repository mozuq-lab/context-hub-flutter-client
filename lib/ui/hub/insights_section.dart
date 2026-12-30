import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/capture_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/selectable_phrase.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate;
import 'action_add.dart' show canAddAction;

/// 「今週の気づき」（本体が、たまったメモをAIでまとめて読み直した結果。未検証）と、その反応。
///
/// AIが書いた文なので、もとのメモを線でつないで出し、「AIの推測」と書く。
extension HubInsights on HubViewState {
  /// 「今日」に添える「今週の気づき」。1件ずつ出し、矢印でめくる。出すものがなければnull。[size]は見出しの大きさ。
  Widget? insightPane({double? size}) {
    final insights = repo.insights;
    if (insights == null) return null;
    final items = insights.items, notes = _insightNotes(insights);
    if (items.isEmpty && notes.isEmpty) return null;
    final look = HubLook.of(context),
        at = items.isEmpty ? 0 : insightAt.clamp(0, items.length - 1);
    Widget turn(String name, String label, HubIcons icon, int to) => IconButton(
      key: Key('insight-$name'),
      tooltip: label,
      constraints: BoxConstraints.tightFor(
        width: look.touch ? 48 : 28,
        height: look.touch ? 48 : 28,
      ),
      padding: EdgeInsets.zero,
      onPressed: () => refresh(() => insightAt = to % items.length),
      icon: HubIcon(icon, size: 16),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        nextInset(
          HubSection(
            '今週の気づき',
            key: const Key('today-insights'),
            size: size,
            note: items.isEmpty ? null : _insightOrigin(insights),
            trailing: items.length < 2
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      turn('back', '前の気づき', HubIcons.back, at - 1),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: look.touch ? 0 : 6,
                        ),
                        child: Text(
                          '${at + 1} / ${items.length}',
                          key: const Key('insight-at'),
                          style: look.numberStyle,
                        ),
                      ),
                      turn('next', '次の気づき', HubIcons.forward, at + 1),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 4),
        for (final note in notes) nextInset(note),
        if (items.isNotEmpty) ...[
          if (insights.mode == 'quiet')
            nextInset(
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _insightQuiet(),
              ),
            ),
          nextInset(insightEntry(items[at])),
        ],
      ],
    );
  }

  /// 週次レビューの「今週の気づき」。全部を並べる。
  List<Widget> insightList() {
    final insights = repo.insights;
    if (insights == null) return const [];
    final look = HubLook.of(context), items = insights.items;
    return [
      ..._insightNotes(insights),
      if (items.isNotEmpty) ...[
        HubSection(
          '今週の気づき',
          key: const Key('weekly-insights'),
          count: items.length,
          note: _insightOrigin(insights),
        ),
        if (insights.mode == 'quiet') _insightQuiet(),
        for (final item in items)
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.only(top: 14),
            child: insightEntry(item, section: true),
          ),
      ],
    ];
  }

  Widget _insightQuiet() => PhraseText(
    '新しいメモが少なかったので、以前のメモの見直しが中心です。',
    key: const Key('insights-quiet'),
    style: HubLook.of(context).noteStyle,
  );

  /// 気づきの出どころ（「AIの推測・12/27」）。間隔を過ぎても新しいものが届いていなければ、何日前かも添える。
  String _insightOrigin(Insights insights) {
    final now = DateTime.now(), at = insights.createdAt;
    return [
      'AIの推測',
      if (at != null) nextDate(hubToday(at), hubToday(now), weekday: false),
      if (at != null && insights.stale(now)) '${daysAgo(at, now)}日前',
    ].join('・');
  }

  /// 失敗と、もとのメモが届いていない気づきの知らせ。
  List<Widget> _insightNotes(Insights insights) {
    final look = HubLook.of(context);
    Widget failed(Key key, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: HubNote(
        key: key,
        late: true,
        children: [
          PhraseText(text, style: look.noteStyle.copyWith(color: look.ink)),
        ],
      ),
    );
    return [
      if (insights.failure != null)
        failed(
          const Key('insights-failure'),
          'AIが今週のメモをまとめるのに失敗しました（${insights.failure}）。${insights.items.isEmpty ? '' : '前の気づきを出しています。'}もう一度まとめる方法は、Vaultのフォルダーにある「HOME.md」の「失敗と競合」に書いてあります。',
        ),
      if (insights.recordProblems > 0)
        failed(
          const Key('insights-records'),
          '気づきの記録に読めないものがあり、自動のまとめが止まっています。どの記録かは、Vaultのフォルダーにある「HOME.md」の「失敗と競合」に書いてあります。',
        ),
      if (insights.waiting > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: PhraseText(
            '気づき${insights.waiting}件は、もとのメモがこの端末に届いてから出します。',
            key: const Key('insights-waiting'),
            style: look.noteStyle,
          ),
        ),
    ];
  }

  /// 今週の気づきの1件。本文はAIが書いたもので、そのまま文字として出す（Markdownとして解釈しない）。
  /// 反応（役に立った・的外れ）を付けられ、問いと止まっている意図には答えられる。[section]なら、欄の名前も出す。
  Widget insightEntry(InsightItem item, {bool section = false}) {
    final look = HubLook.of(context),
        // 反応と答えに対応していない本体には、依頼を出さない。
        runId = repo.insights?.feedback == true
            ? repo.insights?.runId
            : null;
    final (:reaction, :pending) = repo.insightReactionOf(item);
    Widget answer(String value) => HubLink(
      insightReactionLabels[value]!,
      key: Key('insight-$value-${item.key}'),
      color: reaction == value ? look.acc : null,
      semanticLabel:
          '${insightReactionLabels[value]!}${reaction == value ? '（選んでいます。もう一度押すと外します）' : ''}',
      onPressed: busy
          ? null
          : () => reactToInsight(
              runId!,
              item,
              reaction == value ? 'none' : value,
            ),
    );
    return Column(
      key: Key('insight-${item.key}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SourceThread(
          mark: const AiMark(),
          head: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (section)
                Text(
                  insightSectionLabels[item.section] ?? item.section,
                  style: look.noteStyle,
                ),
              Semantics(
                liveRegion: true,
                child: SelectablePhrase(
                  item.text,
                  style: look.bodyStyle.copyWith(
                    fontSize: look.row,
                    height: 1.75,
                  ),
                ),
              ),
            ],
          ),
          sources: [
            for (final source in item.sources)
              if (nextSource(source.inputId, item: item.text) case final memo?)
                sourceView(
                  memo,
                  key: Key('insight-source-${item.key}-${source.inputId}'),
                  edited: source.corrected,
                ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.firstStep case final step?) ...[
                const SizedBox(height: 14),
                Text('最初の一歩', style: look.noteStyle),
                PhraseText(step, style: look.bodyStyle),
                if (repo.ownActionAdded(step))
                  Text(
                    'やることに足してあります。',
                    key: Key('insight-step-added-${item.key}'),
                    style: look.noteStyle,
                  )
                else if (canAddAction(c) &&
                    repo.intakeFeatures.unassignedActions &&
                    validActionText(step))
                  HubLink(
                    'やることにする',
                    key: Key('insight-step-${item.key}'),
                    onPressed: busy ? null : () => _takeStep(step),
                  ),
              ],
              if (item.answers.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('自分の答え', style: look.noteStyle),
                for (final answer in item.answers)
                  if (nextSource(answer.inputId) case final memo?)
                    sourceView(
                      memo,
                      key: Key(
                        'insight-answered-${item.key}-${answer.inputId}',
                      ),
                      name: '自分の答え',
                    ),
              ],
              if (runId != null) ...[
                SizedBox(height: look.touch ? 4 : 12),
                Wrap(
                  spacing: 24,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (insightAnswerSections.contains(item.section))
                      HubLink(
                        '答える',
                        key: Key('insight-answer-${item.key}'),
                        onPressed: busy
                            ? null
                            : () => showCapture(
                                context,
                                c,
                                onNavigate: widget.onNavigate,
                                answer: InsightAnswerTarget(
                                  runId: runId,
                                  itemKey: item.key,
                                  question: item.text,
                                ),
                              ),
                      ),
                    answer('useful'),
                    answer('off-target'),
                    if (pending)
                      Text(
                        '反映待ち',
                        key: Key('insight-pending-${item.key}'),
                        style: look.noteStyle,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 気づきに付いた最初の一歩を、プロジェクト未定の次の一手として足す。
  Future<void> _takeStep(String step) async {
    // 確かめている間にもう一度押しても、2つは足さない。
    final sending = 'insight-step:$step';
    if (!nextSending.add(sending)) return;
    try {
      final texts = await checkSecretLinesBeforeSave(context, [
        step,
      ], secrets: repo.secretPolicy);
      if (!mounted || texts == null) return;
      final result = await c.requestActions(unassignedScope, texts);
      if (!mounted) return;
      requestNotice(
        context,
        c,
        result.last,
        '「${clip(texts.single, 40)}」を、やることにしました。',
      );
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    } finally {
      nextSending.remove(sending);
    }
  }

  /// 今週の気づきの項目へ反応を付ける（同じ反応をもう一度押すと外す）。
  Future<void> reactToInsight(
    String runId,
    InsightItem item,
    String reaction,
  ) async {
    try {
      final result = await c.requestInsightReaction(runId, item.key, reaction);
      if (mounted && !result.saved) notice(context, unsavedNotice);
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
