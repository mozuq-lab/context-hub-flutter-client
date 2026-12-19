import 'dart:convert';

import 'intake_features.dart' show unassignedScope;
import 'models.dart' show newerSchema, validScheduleDate;
import 'parser.dart' show inputIdPattern, projectIdPattern;

/// 連絡待ちの「返事が来たかも」（本体の`packages/core/src/item-wait-replies.ts`）。
/// 連絡待ちの項目ごとに、頼んだ日より後のメモ・作業要約に相手の名前と項目の語がどちらも出たものを、本体がモデルを使わずに拾い、
/// `90_system/wait-replies.json`に書く。アプリはその一覧を読んで連絡待ちの行に出し、本人が「返事が来た（連絡待ちを外す）」
/// 「返事が来て片付いた（完了・解決）」「違う」（`item-wait-reply`。そのメモについてだけ見送る）を選ぶ。判定は文字列の一致だけで、
/// 自動では何も変えない。

/// 本体が書く一覧の置き場（`intake-features.json`の`wait_replies.path`と同じ）。
const waitRepliesPath = '90_system/wait-replies.json';

/// 一覧の1件。[excerpt]は返事らしいメモの、相手の名前の前後の抜き書き（本体が伏せ字を通したもの）。
class WaitReply {
  const WaitReply({
    required this.scope,
    required this.itemKey,
    required this.section,
    required this.text,
    required this.since,
    required this.inputId,
    required this.on,
    required this.excerpt,
    this.who,
    this.personId,
  });

  /// 項目の置き場（プロジェクトIDか、プロジェクト未定の[unassignedScope]）と項目キー。
  final String scope, itemKey;

  /// 項目の欄（next・open）と本文、頼んだ日。
  final String section, text, since;

  /// 返事らしいメモの入力IDと、その日（出来事の日付があればその日）。
  final String inputId, on;
  final String excerpt;

  /// 連絡待ちの相手と、相手が登録した人ならそのID。
  final String? who, personId;
}

final _itemKey = RegExp(r'^[a-f0-9]{64}$');

/// 本体が書いた一覧を読む。形が合わなければFormatException、上位の版ならnull（呼び出し側が「新しい形式」として示す）。
List<WaitReply>? parseWaitReplies(String raw) {
  final j = jsonDecode(raw);
  if (newerSchema(j)) return null;
  if (j is! Map ||
      j['schema_version'] != 1 ||
      j['max'] is! int ||
      (j['max'] as int) < 1 ||
      j['replies'] is! List ||
      (j['replies'] as List).length > (j['max'] as int)) {
    throw const FormatException();
  }
  return [
    for (final r in j['replies'] as List)
      if (r is! Map ||
          r['project_id'] is! String ||
          (r['project_id'] != unassignedScope &&
              !projectIdPattern.hasMatch(r['project_id'])) ||
          r['item_key'] is! String ||
          !_itemKey.hasMatch(r['item_key']) ||
          !const ['next', 'open'].contains(r['section']) ||
          r['text'] is! String ||
          !validScheduleDate(r['since']) ||
          r['input_id'] is! String ||
          !inputIdPattern.hasMatch(r['input_id']) ||
          !validScheduleDate(r['on']) ||
          r['excerpt'] is! String ||
          (r['who'] != null && r['who'] is! String) ||
          (r['person_id'] != null && r['person_id'] is! String))
        throw const FormatException()
      else
        WaitReply(
          scope: r['project_id'] as String,
          itemKey: r['item_key'] as String,
          section: r['section'] as String,
          text: r['text'] as String,
          since: r['since'] as String,
          inputId: r['input_id'] as String,
          on: r['on'] as String,
          excerpt: r['excerpt'] as String,
          who: r['who'] as String?,
          personId: r['person_id'] as String?,
        ),
  ];
}
