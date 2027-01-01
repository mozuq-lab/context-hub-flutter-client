import 'package:flutter/material.dart';

import 'parts.dart';

/// 送る前に確かめる。[action]は送るボタンの言葉（題かボタンが「…をやめる」「もうやらない」のときは、閉じるほうを「戻る」にして
/// 紛れないようにする）。[keep]は、閉じるほうの言葉を別にするとき（「続きを書く」など）。[name]は、送るボタンの鍵。
Future<bool> askBefore(
  BuildContext context,
  String title,
  String body,
  String action, {
  String? keep,
  String name = 'confirm-action',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => HubAlertDialog(
        title: Text(title),
        onClose: () => Navigator.pop(context, false),
        content: SizedBox(width: 520, child: DialogScroll(child: Text(body))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
              keep ??
                  (RegExp('やめ|やらない').hasMatch('$title$action') ? '戻る' : 'やめる'),
            ),
          ),
          FilledButton(
            key: Key(name),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;
