import 'package:flutter/material.dart';

import 'look.dart';

/// 「ほか」に並べる操作の1つ。[onPressed]がnullなら、押せない。
typedef HubChoice = ({Key key, String label, VoidCallback? onPressed});

/// 「ほか」の1つのまとまり（左に小さく出す見出しと、その操作）。
typedef HubChoiceGroup = ({String label, List<HubChoice> choices});

/// 見出しの列の幅。値の一覧（`HubFacts`）とそろえる。文字を大きくしていれば、その分広げる。
double hubLabelWidth(BuildContext context) =>
    (HubLook.of(context).touch ? 82 : 78) *
    (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1, 1.4);

/// 「ほか」の操作。まとまりごとに、上に細い線を引いて並べる。操作のないまとまりは出さない。
class HubChoices extends StatelessWidget {
  const HubChoices(this.groups, {super.key});
  final List<HubChoiceGroup> groups;

  @override
  Widget build(BuildContext context) => HubGroups([
    for (final group in groups)
      if (group.choices.isNotEmpty)
        (label: group.label, child: HubChoiceRow(group.choices)),
  ]);
}

/// 見出しを左に小さく置き、右に中身を並べたまとまり。まとまりごとに、上に細い線を引く。
class HubGroups extends StatelessWidget {
  const HubGroups(this.groups, {super.key});
  final List<({String label, Widget child})> groups;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: hubLabelWidth(context),
                  child: Padding(
                    padding: EdgeInsets.only(top: look.touch ? 12 : 5),
                    child: Semantics(
                      header: true,
                      child: Text(group.label, style: look.noteStyle),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(child: group.child),
              ],
            ),
          ),
      ],
    );
  }
}

/// 押して選ぶ札（[ChoiceChip]など）の並び。指で押す端末では、札の押せる範囲が見た目より上下に広いので、行の間を空けない。
class HubChips extends StatelessWidget {
  const HubChips(this.chips, {super.key});
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: HubLook.of(context).touch ? 0 : 6,
    children: chips,
  );
}

/// まとまりの中に、続けて並べる操作。
class HubChoiceRow extends StatelessWidget {
  const HubChoiceRow(this.choices, {super.key});
  final List<HubChoice> choices;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Wrap(
      spacing: 6,
      children: [
        for (final choice in choices)
          TextButton(
            key: choice.key,
            style: TextButton.styleFrom(
              minimumSize: Size(0, look.touch ? 44 : 30),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: look.ink,
              textStyle: look.bodyStyle.copyWith(height: 1.4),
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: choice.onPressed,
            child: Text(choice.label),
          ),
      ],
    );
  }
}
