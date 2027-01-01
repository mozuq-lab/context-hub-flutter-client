import 'package:flutter/material.dart';

import '../look/buttons.dart';
import '../look/look.dart';
import '../parts.dart';

/// [chooseOne]に並べる1つ。[key]は行の鍵。いま選べないものは[able]をfalseにして、[note]に訳を書く。
typedef Choice = ({
  String key,
  String id,
  String label,
  String? note,
  bool able,
});

/// 1つを押すと、それを選んで閉じる小さな画面。選んだものの[Choice.id]を返す（選ばずに閉じたらnull）。[about]は何について選ぶか、
/// [note]は選ぶとどうなるか。
Future<String?> chooseOne(
  BuildContext context, {
  required String name,
  required String title,
  required String about,
  required String note,
  required List<Choice> choices,
}) => showDialog<String>(
  context: context,
  builder: (context) {
    final look = HubLook.of(context);
    return HubAlertDialog(
      key: Key(name),
      title: Text(title),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 440,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(about, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(note, style: look.noteStyle),
              const SizedBox(height: 12),
              for (final (i, c) in choices.indexed)
                HubLine(
                  c.label,
                  key: Key(c.key),
                  note: c.note,
                  ruled: i > 0,
                  onPressed: c.able ? () => Navigator.pop(context, c.id) : null,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
      ],
    );
  },
);
