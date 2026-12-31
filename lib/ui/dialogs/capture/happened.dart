part of '../capture_dialog.dart';

/// 出来事の日付（いつのことか）の欄。
extension _CaptureHappened on _CaptureDialogState {
  /// 出来事の日付を選べるか。下書き・問いへの答えは今日の記録なので出さず、対応前の本体にも出さない。
  bool get _canBackdate =>
      widget.draft == null &&
      widget.answer == null &&
      widget.research == null &&
      (widget.controller.repository?.intakeFeatures.happenedOn ?? false);

  /// 本体の設定でさかのぼれる日数。
  int get _maxBackdateDays =>
      widget.controller.repository?.intakeFeatures.maxBackdateDays ??
      defaultMaxBackdateDays;

  Future<void> _pickHappenedOn() async {
    // 暦日で数える（端末の夏時間をまたいでも1日ずれないよう、時刻の引き算にしない）。
    final today = hubToday(),
        last = DateTime.parse(addScheduleDays(today, -1)),
        first = DateTime.parse(addScheduleDays(today, -_maxBackdateDays));
    final current = happenedOn != null ? DateTime.parse(happenedOn!) : last;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first) || current.isAfter(last)
          ? last
          : current,
      firstDate: first,
      lastDate: last,
      helpText: 'いつのことか',
    );
    if (picked == null || !mounted) return;
    _choose(() => happenedOn = scheduleDate(picked));
  }

  Widget _happenedChooser(BuildContext context) {
    final today = hubToday(),
        yesterday = addScheduleDays(today, -1),
        dayBefore = addScheduleDays(today, -2);
    final custom =
        happenedOn != null &&
        happenedOn != yesterday &&
        happenedOn != dayBefore;
    return Column(
      key: const Key('memo-happened'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HubChips([
          for (final (label, value) in [
            ('今日', null),
            ('昨日', yesterday),
            if (_maxBackdateDays >= 2) ('おととい', dayBefore),
          ])
            ChoiceChip(
              key: Key('memo-happened-${value ?? 'today'}'),
              label: Text(label),
              selected: happenedOn == value,
              onSelected: (_) => _choose(() {
                happenedOn = value;
                _lostDate = null;
              }),
            ),
          ChoiceChip(
            key: const Key('memo-happened-pick'),
            label: Text(custom ? nextWritten(happenedOn!, today) : '日付を選ぶ…'),
            selected: custom,
            onSelected: (_) => _pickHappenedOn(),
          ),
        ]),
        if (happenedOn != null)
          const WriteNote('この日の出来事として記録します。本文の「明日」「来週」も、この日を基準に読みます。', top: 6),
      ],
    );
  }
}
