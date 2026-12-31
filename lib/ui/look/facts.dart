import 'package:flutter/material.dart';

import 'buttons.dart';
import 'choices.dart' show hubLabelWidth;
import 'look.dart';

/// 付いている値の1つ（期日・プロジェクトなど）。[note]は値の後ろに小さく添える文、[late]は朱で出すか、[onTap]は押したときの操作。
typedef HubFact = ({
  Key? key,
  String label,
  String value,
  String? note,
  bool late,
  VoidCallback? onTap,
});

/// 付いている値の一覧。左に小さな見出し、右に値を並べる。
class HubFacts extends StatelessWidget {
  const HubFacts(this.facts, {super.key});
  final List<HubFact> facts;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        value = look.bodyStyle.copyWith(
          fontSize: look.touch ? 16 : look.body,
          height: 1.7,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, f) in facts.indexed)
          Padding(
            key: f.key,
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: hubLabelWidth(context),
                  child: Text(f.label, style: look.noteStyle),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (f.onTap != null)
                        HubLink(
                          f.value,
                          size: value.fontSize,
                          onPressed: f.onTap,
                        )
                      else
                        Text(
                          f.value,
                          style: f.late
                              ? value.copyWith(color: look.shu)
                              : value,
                        ),
                      if (f.note case final note? when note.isNotEmpty)
                        Text(
                          note,
                          style: look.noteStyle.copyWith(
                            color: f.late ? look.shu : null,
                          ),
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
