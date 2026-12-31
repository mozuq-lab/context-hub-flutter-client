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
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups)
          if (group.choices.isNotEmpty)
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
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      children: [
                        for (final choice in group.choices)
                          TextButton(
                            key: choice.key,
                            style: TextButton.styleFrom(
                              minimumSize: Size(0, look.touch ? 44 : 30),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              foregroundColor: look.ink,
                              textStyle: look.bodyStyle.copyWith(height: 1.4),
                              alignment: AlignmentDirectional.centerStart,
                            ),
                            onPressed: choice.onPressed,
                            child: Text(choice.label),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
