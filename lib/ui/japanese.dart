import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

/// Flutterの標準の部品（日付を選ぶ画面・文字を選んだときのメニューなど）の日本語。
///
/// 標準の日本語では、日付を選ぶ画面の週が日曜から始まる。「記録」のカレンダーと並びが違うと、隣の日を選びやすいので、
/// 同じく月曜から並べる。
class HubJapanese extends MaterialLocalizationJa {
  HubJapanese._()
    : super(
        fullYearFormat: DateFormat.y(_ja),
        compactDateFormat: DateFormat.yMd(_ja),
        shortDateFormat: DateFormat.yMMMd(_ja),
        mediumDateFormat: DateFormat.MMMEd(_ja),
        longDateFormat: DateFormat.yMMMMEEEEd(_ja),
        yearMonthFormat: DateFormat.yMMMM(_ja),
        shortMonthDayFormat: DateFormat.MMMd(_ja),
        decimalFormat: NumberFormat.decimalPattern(_ja),
        twoDigitZeroPaddedFormat: NumberFormat('00', _ja),
      );
  static const _ja = 'ja';

  /// アプリに渡す言葉の一式。同じ種類は先のものが使われるので、週の並びを替えたものを先に置く。
  static const List<LocalizationsDelegate<dynamic>> delegates = [
    _Delegate(),
    ...GlobalMaterialLocalizations.delegates,
  ];

  @override
  int get firstDayOfWeekIndex => 1;
}

class _Delegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _Delegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == HubJapanese._ja;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    // 日付の言葉は、標準のものを読むときに用意される。
    GlobalMaterialLocalizations.delegate.load(locale);
    return SynchronousFuture(HubJapanese._());
  }

  @override
  bool shouldReload(_Delegate old) => false;
}
