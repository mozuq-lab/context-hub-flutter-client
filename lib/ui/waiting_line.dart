import 'package:flutter/material.dart';

import '../app/controller.dart';
import 'look/buttons.dart';
import 'look/icons.dart';
import 'look/look.dart';
import 'undo.dart' show Undone;
import 'withdraw.dart';

/// 反映を待っている依頼の1行。この端末から送ったものは、ここから取り消せる。
///
/// [requestId]は依頼のID（なければ文だけ）、[undone]は、取り消せたときに行うこと（案内に出す文を返す）。
class WaitingLine extends StatelessWidget {
  const WaitingLine(
    this.text, {
    super.key,
    required this.controller,
    this.requestId,
    this.undone,
  });
  final String text;
  final HubController controller;
  final String? requestId;
  final Undone? undone;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        c = controller,
        status = requestId == null
            ? null
            : c.repository?.intake.where((s) => s.id == requestId).firstOrNull;
    return Wrap(
      spacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HubIcon(HubIcons.up, size: 15, color: look.sub),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: look.noteStyle)),
          ],
        ),
        if (status != null && c.canWithdraw(status))
          HubLink(
            '取り消す',
            key: Key('pane-withdraw-$requestId'),
            size: look.small,
            semanticLabel: '取り消す（$text）',
            onPressed: c.loading || c.saving || c.captureWarning != null
                ? null
                : () => withdrawOne(context, c, status, undone: undone),
          ),
      ],
    );
  }
}
