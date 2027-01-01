import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart' show HubRow;
import '../look/tap.dart';
import 'columns.dart';
import 'hub_view.dart';

/// 「11/30」のような週の始まり（月曜）の短い表示。
String flowWeekLabel(String week) {
  final parts = week.split('-');
  if (parts.length != 3) return week;
  return '${int.tryParse(parts[1]) ?? parts[1]}/${int.tryParse(parts[2]) ?? parts[2]}';
}

/// [day]（YYYY-MM-DD）を含む週の月曜日（本体の週の区切りと同じ）。
String flowWeekOf(String day) {
  final d = DateTime.utc(
    int.parse(day.substring(0, 4)),
    int.parse(day.substring(5, 7)),
    int.parse(day.substring(8, 10)),
  );
  final monday = d.subtract(Duration(days: d.weekday - 1));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${monday.year}-${two(monday.month)}-${two(monday.day)}';
}

/// 片付けた数の内訳（完了・決定、外す、繰り返しの回、いつかやる）。0の区分は書かない。
String flowClosedDetail(FlowWeek w) => [
  if (w.resolved > 0) '完了・決定${w.resolved}',
  if (w.excluded > 0) '外す${w.excluded}',
  if (w.rounds > 0) '繰り返しの回${w.rounds}',
  if (w.someday > 0) 'いつかやる${w.someday}',
].join('・');

/// 1週の数。「片付けた」は、外したものなども合わせた数なので、内訳を添える。増えた・残りは、その週にMac miniが数えていないと
/// 分からないので、分かるものだけを並べ、分からないものは終わりに言葉で書く。
String flowCounts(FlowWeek w) {
  final detail = flowClosedDetail(w),
      unknown = [if (w.added == null) '増えた数', if (w.open == null) '残り'];
  return [
    [
      if (w.added case final added?) '増えた$added件',
      '片付けた${w.closed}件${detail.isEmpty ? '' : '（$detail）'}',
      if (w.open case final open?) '残り$open件',
    ].join('・'),
    if (unknown.isNotEmpty) '${unknown.join('と')}は、数えられていません',
  ].join('。');
}

/// 1週の1行（表と読み上げで使う）。
String flowWeekLine(FlowWeek w) =>
    '${flowWeekLabel(w.week)}の週: ${flowCounts(w)}';

/// 増えた・片付けたを週ごとに並べた棒グラフ。棒の高さは全週で共通の目盛り。数は表（数字で見る）で確かめる。
class ItemFlowChart extends StatelessWidget {
  const ItemFlowChart({super.key, required this.weeks, this.height = 88});
  final List<FlowWeek> weeks;
  final double height;

  @override
  Widget build(BuildContext context) => PairBarChart(
    first: '増えた',
    second: '片付けた',
    height: height,
    bars: [
      for (final w in weeks)
        (
          key: Key('flow-week-${w.week}'),
          label: flowWeekLabel(w.week),
          line: flowWeekLine(w),
          first: w.added,
          second: w.closed,
          onTap: null,
        ),
    ],
  );
}

/// 棒グラフの1組。[line]は読み上げとツールチップの文、[onTap]があれば押せる。
typedef PairBar = ({
  Key key,
  String label,
  String line,
  int? first,
  int? second,
  VoidCallback? onTap,
});

/// 2つの数を組にして並べた棒グラフ（週ごとの増えた・片付けた、月ごとのメモ・片付けた項目）。棒の高さは全体で共通の目盛り。
class PairBarChart extends StatelessWidget {
  const PairBarChart({
    super.key,
    required this.first,
    required this.second,
    required this.bars,
    this.height = 88,
  });

  /// 2つの数の名前（凡例）。
  final String first, second;
  final List<PairBar> bars;
  final double height;

  @override
  Widget build(BuildContext context) {
    // 片付けたものは藍、増えたものとメモは灰で示す（色覚の違いでも、明るさの差で見分けられる組み合わせ）。
    final look = HubLook.of(context),
        firstColor = look.ring,
        secondColor = look.acc,
        top = math.max(
          1,
          bars.fold<int>(
            0,
            (m, b) => math.max(m, math.max(b.first ?? 0, b.second ?? 0)),
          ),
        ),
        small = look.noteStyle;
    Widget bar(int? value, Color color) => Container(
      width: 9,
      height: value == null || value == 0
          ? 0
          : math.max(2, height * value / top),
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
      ),
    );
    Widget legend(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: small),
      ],
    );
    Widget pair(PairBar b) {
      final column = Column(
        children: [
          SizedBox(
            height: height,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                bar(b.first, firstColor),
                const SizedBox(width: 2),
                bar(b.second, secondColor),
              ],
            ),
          ),
          Container(height: 1, color: look.line2),
          const SizedBox(height: 3),
          // 狭いところに数字を並べるので、入らなければ、切らずに小さくする。
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              b.label,
              maxLines: 1,
              style: look.numberStyle.copyWith(height: 1.3),
            ),
          ),
        ],
      );
      return Tooltip(
        message: b.line,
        // 読み上げは下のSemanticsの1回だけにする。
        excludeFromSemantics: true,
        triggerMode: b.onTap == null
            ? TooltipTriggerMode.tap
            : TooltipTriggerMode.longPress,
        child: b.onTap == null
            ? Semantics(
                key: b.key,
                label: b.line,
                excludeSemantics: true,
                child: column,
              )
            : HubTap(
                key: b.key,
                label: b.line,
                radius: look.r1,
                onTap: b.onTap,
                child: column,
              ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [legend(firstColor, first), legend(secondColor, second)],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [for (final b in bars) Expanded(child: pair(b))],
        ),
      ],
    );
  }
}

/// 増えた・片付けたの推移（本体の90_system/item-flow.json）を、「この7日間」とプロジェクトの画面に出す。
extension HubFlow on HubViewState {
  /// プロジェクト[scope]の推移。畳んでおき、残りが増え続けているときだけ、見出しでそう伝える。
  Widget? flowFold(String scope) {
    final flow = repo.itemFlow, target = flow?.scopeOf(scope);
    if (flow == null || target == null || !_moved(target.weeks)) return null;
    final name = 'flow-$scope', look = HubLook.of(context);
    return FocusBlock(
      key: ValueKey('part-$name'),
      child: HubFold(
        '増えた数と片付けた数',
        tapKey: Key(name),
        late: target.growing,
        note: target.growing ? '残りが増えています' : null,
        open: nextOpened.contains(name),
        onChanged: (open) => refresh(
          () => open ? nextOpened.add(name) : nextOpened.remove(name),
        ),
        children: [
          nextInset(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PhraseText(
                  _latest(target.weeks),
                  key: Key('$name-summary'),
                  style: look.bodyStyle,
                ),
                if (target.growing)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: PhraseText(
                      '次の一手を絞るか、「いつかやる」へ移すかを考えてみてください。',
                      key: Key('$name-growing'),
                      style: look.noteStyle,
                    ),
                  ),
                const SizedBox(height: 12),
                ItemFlowChart(key: Key('$name-chart'), weeks: target.weeks),
                const SizedBox(height: 8),
                for (final w in target.weeks.reversed)
                  Text(flowWeekLine(w), style: look.numberStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 1件でも動きがあったか（すべて0か不明なら、グラフは出さない）。
  static bool _moved(List<FlowWeek> weeks) =>
      weeks.any((w) => (w.added ?? 0) > 0 || w.closed > 0);

  /// 最後の週の1文。最後の週が今週でない（本体がしばらくHOMEを作っていない）ときは、「今週」と書かずに週の日付で示す。
  static String _latest(List<FlowWeek> weeks) {
    final last = weeks.last, current = last.week == flowWeekOf(hubToday());
    return '${current ? '今週' : '${flowWeekLabel(last.week)}の週（最後の集計）'}: ${flowCounts(last)}';
  }

  /// 全体の推移（「この7日間」のいちばん下）。本体が作っていなければ出さない。
  Widget? flowPart() {
    final flow = repo.itemFlow, weeks = flow?.weeks;
    if (flow == null || weeks == null || !_moved(weeks)) return null;
    const table = 'flow-all-table';
    final look = HubLook.of(context),
        growing = flow.scopes.where((s) => s.growing).toList(),
        open = nextOpened.contains(table);
    return screenPart('flow-all', [
      nextInset(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const HubSection('増えた数と片付けた数', key: Key('flow-all'), note: '週ごと'),
            const SizedBox(height: 2),
            PhraseText(
              _latest(weeks),
              key: const Key('flow-all-summary'),
              style: look.bodyStyle,
            ),
            if (growing.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: PhraseText(
                  '${growing.map((s) => '「${s.title}」').join()}は、残りが${flow.growingWeeks}週続けて増えています。',
                  key: const Key('flow-all-growing'),
                  style: look.noteStyle.copyWith(color: look.shu),
                ),
              ),
            const SizedBox(height: 14),
            ItemFlowChart(key: const Key('flow-all-chart'), weeks: weeks),
            const SizedBox(height: 6),
          ],
        ),
      ),
      HubFold(
        '数字で見る',
        tapKey: const Key(table),
        open: open,
        onChanged: (open) => refresh(
          () => open ? nextOpened.add(table) : nextOpened.remove(table),
        ),
        children: [
          foldNote('「増えた」は、週ごとの残りの数から求めたものです。繰り返しの回は入りません。'),
          for (final w in weeks.reversed)
            Padding(
              padding: EdgeInsets.fromLTRB(
                HubRow.textInset(look),
                2,
                HubRow.overhang(look),
                2,
              ),
              child: Text(flowWeekLine(w), style: look.numberStyle),
            ),
        ],
      ),
    ]);
  }
}
