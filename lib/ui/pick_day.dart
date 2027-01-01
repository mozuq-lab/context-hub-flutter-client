import 'package:flutter/material.dart';

import '../core/models.dart';

/// カレンダーを開いて、1日（YYYY-MM-DD）を選ぶ。やめたらnull。
///
/// [day]の月から見せる（なければ今日。選べる範囲[first]〜[last]の外なら、近い方の端）。「今日」の印は、アプリの1日の区切りに合わせる。
Future<String?> pickDay(
  BuildContext context, {
  required String help,
  String? day,
  String first = '2000-01-01',
  String last = '2099-12-31',
}) async {
  final today = hubToday(), shown = day ?? today;
  final picked = await showDatePicker(
    context: context,
    initialDate: DateTime.parse(
      shown.compareTo(first) < 0
          ? first
          : shown.compareTo(last) > 0
          ? last
          : shown,
    ),
    firstDate: DateTime.parse(first),
    lastDate: DateTime.parse(last),
    currentDate: DateTime.parse(today),
    helpText: help,
    cancelText: 'やめる',
    confirmText: '選ぶ',
  );
  return picked == null ? null : scheduleDate(picked);
}
