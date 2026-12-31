import 'dart:convert';
import 'dart:math' show min;
import 'intake_features.dart' show unassignedScope;
import 'models.dart'
    show
        contextVocabularyMax,
        dayStartMax,
        validAreaVocabulary,
        validContextTag,
        validScheduleDate;
import 'parser.dart' show clip, projectIdPattern, timestamp;
import 'templates.dart';

/// 端末間でそろえるアプリの好み（ピン留めと並び順・メモのひな形・文脈かごの上限）と、「今日の3つ」。
///
/// アプリは変えたまとまりを受付ファイル（`operation: client-preferences`、本文がJSON）で送り、
/// 本体がまとまりごとに新しい方を残して[clientPreferencesPath]へ書く。ほかの端末は読込のときに、
/// 自分が覚えている日時より新しいまとまりを取り込む。既読・ウインドウ・通知・APIキーのような端末ごとの状態は送らない。
const clientPreferencesPath = '90_system/client-preferences.json';
const preferenceGroups = ['pins', 'templates', 'basket', todayGroup];

/// 「今日の3つ」のまとまり。対応した本体（`IntakeFeatures.todayPicks`）にだけ送る（知らないまとまりのある依頼は、本体が丸ごと断る）。
const todayGroup = 'today';

/// Vaultに置く、端末の間で共有するまとまり。好みをそろえる設定に関係なく、対応した本体ならいつも送り、読む。
/// contextsは場所・道具の札の語彙（札を選ぶときの一覧）、areasはプロジェクトの領域の語彙（並びも本人が決める）、
/// dayは1日の区切りの時刻（本体もこの時刻で日付を決める）。
const vaultPreferenceGroups = ['contexts', 'areas', 'day'];

/// 本体の記録と受付ファイルで扱うまとまり。
const sharedPreferenceGroups = [...preferenceGroups, ...vaultPreferenceGroups];
const preferenceGroupLabels = {
  'pins': 'ピン留めと並び順',
  'templates': 'メモのひな形',
  'basket': '文脈かごの上限',
  todayGroup: '今日の3つ',
  'contexts': '場所・道具の札の一覧',
  'areas': '領域の一覧',
  'day': '1日の区切り',
};

/// 受付ファイルの本文の上限（本体のPREFERENCES_MAX_BYTESと同じ）。
const preferencesMaxBytes = 32 * 1024;
final _device = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// 本体が記録した、1つのまとまりの好み。
class SharedPreference {
  const SharedPreference({
    required this.updatedAt,
    required this.device,
    required this.requestId,
    required this.value,
  });
  final DateTime updatedAt;
  final String device, requestId;
  final Map<String, dynamic> value;
}

/// ピン留めの値（プロジェクトIDの並び）。形式が合わなければnull。
List<String>? pinsValue(Map<String, dynamic> value) {
  final ids = value['ids'];
  if (value.length != 1 ||
      ids is! List ||
      ids.length > 30 ||
      !ids.every((i) => i is String && projectIdPattern.hasMatch(i)) ||
      ids.toSet().length != ids.length) {
    return null;
  }
  return List<String>.from(ids);
}

/// ひな形の値。既定のプロジェクトは、送った端末が開いていたVaultのものだけを持つ。形式が合わなければnull。
List<({MemoTemplate template, String? project})>? templatesValue(
  Map<String, dynamic> value,
) {
  final items = value['items'];
  if (value.length != 1 || items is! List || items.length > maxTemplates) {
    return null;
  }
  final out = <({MemoTemplate template, String? project})>[];
  final seen = <String>{};
  for (final item in items) {
    if (item is! Map ||
        item.keys.any(
          (k) => !const ['id', 'name', 'body', 'project'].contains(k),
        )) {
      return null;
    }
    final project = item['project'];
    final template = MemoTemplate.fromJson({
      'id': item['id'],
      'name': item['name'],
      'body': item['body'],
    });
    if (template == null ||
        !seen.add(template.id) ||
        (project != null &&
            (project is! String || !projectIdPattern.hasMatch(project)))) {
      return null;
    }
    out.add((template: template, project: project as String?));
  }
  return out;
}

/// かごの文字数上限。形式が合わなければnull。
int? basketValue(Map<String, dynamic> value) {
  final max = value['max_chars'];
  if (value.length != 1 ||
      max is! int ||
      !const [6000, 12000, 30000].contains(max)) {
    return null;
  }
  return max;
}

/// 場所・道具の札の語彙（本人が決めた並び）。形式が合わなければnull。
List<String>? contextsValue(Map<String, dynamic> value) {
  final items = value['items'];
  if (value.length != 1 ||
      items is! List ||
      items.length > contextVocabularyMax ||
      !items.every(validContextTag) ||
      items.toSet().length != items.length) {
    return null;
  }
  return List<String>.from(items);
}

/// プロジェクトの領域の語彙（本人が決めた並び）。形式が合わなければnull。
List<String>? areasValue(Map<String, dynamic> value) {
  final items = value['items'];
  if (value.length != 1 ||
      items is! List ||
      !items.every((v) => v is String) ||
      !validAreaVocabulary(List<String>.from(items))) {
    return null;
  }
  return List<String>.from(items);
}

/// 「今日の3つ」で選べる件数。
const todayMax = 3;

/// 持ち越しの確認に残す件数。端末の設定の大きさを抑えるため、古いものから手放す。
const todayCarryMax = todayMax * 2;

/// 「今日の3つ」に選んだ1件の文（一覧から見つからなくなったときに示す）の文字数。
const todayTextMax = 40;

/// 「今日の3つ」に選んだ1件を、端末の間でそろえる形。[due]は選んだときの期日、[carried]は続けて持ち越した日数。
typedef SharedTodayPick = ({
  String scope,
  String key,
  String text,
  String? due,
  int carried,
});

/// 端末の間でそろえる「今日の3つ」。[date]は選んだ日、[carry]は前の日の残りで、続けるかをまだ決めていないもの。
///
/// 全体を1つの選択として扱う（2台で別々に選んだら、後から選んだほうの3つになる。1件ずつは混ぜない）。
typedef SharedToday = ({
  String date,
  List<SharedTodayPick> picks,
  List<SharedTodayPick> carry,
});

final _itemKey = RegExp(r'^[a-f0-9]{64}$'),
    _notOneLine = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

/// 「今日の3つ」の値（本体の`todayValue`と同じ形）。形式が合わなければnull。
SharedToday? todayValue(Map<String, dynamic> value) {
  final date = value['date'], seen = <String>{};
  List<SharedTodayPick>? read(Object? raw, int max) {
    if (raw is! List || raw.length > max) return null;
    final out = <SharedTodayPick>[];
    for (final v in raw) {
      if (v case {
        'project_id': final String scope,
        'item_key': final String key,
        'text': final String text,
      } when (scope == unassignedScope || projectIdPattern.hasMatch(scope)) &&
          _itemKey.hasMatch(key) &&
          text.trim().isNotEmpty &&
          text.length <= todayTextMax &&
          !_notOneLine.hasMatch(text) &&
          seen.add('$scope\n$key')) {
        final due = v['due'], carried = v['carried'];
        if (v.keys.any(
              (k) => !const [
                'project_id',
                'item_key',
                'text',
                'due',
                'carried',
              ].contains(k),
            ) ||
            v.containsKey('due') && !validScheduleDate(due) ||
            v.containsKey('carried') &&
                (carried is! int || carried < 1 || carried > 365)) {
          return null;
        }
        out.add((
          scope: scope,
          key: key,
          text: text,
          due: due as String?,
          carried: carried as int? ?? 0,
        ));
      } else {
        return null;
      }
    }
    return out;
  }

  if (value.keys.any((k) => !const ['date', 'picks', 'carry'].contains(k)) ||
      !validScheduleDate(date)) {
    return null;
  }
  final picks = read(value['picks'], todayMax),
      carry = value.containsKey('carry')
          ? read(value['carry'], todayCarryMax)
          : const <SharedTodayPick>[];
  return picks == null || carry == null
      ? null
      : (date: date as String, picks: picks, carry: carry);
}

/// 「今日の3つ」を、送る形にする。[limits]は本体が受け付ける上限（`IntakeFeatures.todayPickLimits`）。
/// 送れない1件（文がない・同じ項目が重なるなど、本体が依頼ごと断るもの）は除く。
Map<String, Object?> encodeToday(
  SharedToday today, [
  ({int max, int carryMax, int textMaxChars}) limits = (
    max: todayMax,
    carryMax: todayCarryMax,
    textMaxChars: todayTextMax,
  ),
]) {
  final seen = <String>{};
  List<Map<String, Object?>> list(List<SharedTodayPick> picks, int max) => [
    for (final p in picks)
      if ((p.scope == unassignedScope || projectIdPattern.hasMatch(p.scope)) &&
          _itemKey.hasMatch(p.key))
        if (clip(
              p.text.replaceAll(_notOneLine, ' ').trim(),
              min(todayTextMax, limits.textMaxChars),
            )
            case final text
            when text.isNotEmpty && seen.add('${p.scope}\n${p.key}'))
          {
            'project_id': p.scope,
            'item_key': p.key,
            'text': text,
            'due': ?(validScheduleDate(p.due) ? p.due : null),
            if (p.carried > 0) 'carried': min(p.carried, 365),
          },
  ].take(max).toList();
  final picks = list(today.picks, min(todayMax, limits.max)),
      carry = list(today.carry, min(todayCarryMax, limits.carryMax));
  return {
    'date': today.date,
    'picks': picks,
    if (carry.isNotEmpty) 'carry': carry,
  };
}

/// 1日の区切りの時刻（0〜6時）。形式が合わなければnull。
int? dayStartValue(Map<String, dynamic> value) {
  final hour = value['starts_at'];
  return value.length == 1 && hour is int && hour >= 0 && hour <= dayStartMax
      ? hour
      : null;
}

bool _validValue(String group, Object? value) =>
    value is Map<String, dynamic> &&
    switch (group) {
      'pins' => pinsValue(value) != null,
      'templates' => templatesValue(value) != null,
      'basket' => basketValue(value) != null,
      'contexts' => contextsValue(value) != null,
      'areas' => areasValue(value) != null,
      todayGroup => todayValue(value) != null,
      'day' => dayStartValue(value) != null,
      _ => false,
    };

/// 本体の記録を読む。形式が合わなければFormatException（どのまとまりも使わない）。
Map<String, SharedPreference> parseSharedPreferences(Object? json) {
  if (json is! Map ||
      json['schema_version'] != 1 ||
      json['groups'] is! Map ||
      json.length != 2) {
    throw const FormatException();
  }
  final out = <String, SharedPreference>{};
  for (final e in (json['groups'] as Map).entries) {
    // 新しい本体が足したまとまりは読み飛ばす（知っているまとまりは使い続ける）。
    if (!sharedPreferenceGroups.contains(e.key)) continue;
    final v = e.value;
    final at = v is Map ? timestamp(v['updated_at']) : null;
    if (v is! Map ||
        at == null ||
        v['device'] is! String ||
        !_device.hasMatch(v['device']) ||
        v['request_id'] is! String ||
        (v['request_id'] as String).isEmpty ||
        !_validValue(e.key as String, v['value'])) {
      throw const FormatException();
    }
    out[e.key as String] = SharedPreference(
      updatedAt: at,
      device: v['device'] as String,
      requestId: v['request_id'] as String,
      value: v['value'] as Map<String, dynamic>,
    );
  }
  return out;
}

/// 本体の記録から1日の区切りだけを読む。ほかのまとまりが読めなくても、本体は区切りを使い続けるため。読めなければnull。
SharedPreference? sharedDayStart(Object? json) {
  try {
    return parseSharedPreferences({
      'schema_version': (json as Map)['schema_version'],
      'groups': {'day': (json['groups'] as Map)['day']},
    })['day'];
  } catch (_) {
    return null;
  }
}

/// 受付ファイルの本文（JSON）を作る。[groups]はまとまり名 → (変えた日時, 値)。
String encodePreferencesPayload(
  String device,
  Map<String, ({DateTime at, Map<String, Object?> value})> groups,
) => jsonEncode({
  'schema_version': 1,
  'device': device,
  'groups': {
    for (final g in sharedPreferenceGroups)
      if (groups[g] case final entry?)
        g: {
          'updated_at': entry.at.toUtc().toIso8601String(),
          'value': entry.value,
        },
  },
});

/// 受付ファイルの本文から、まとまりの変えた日時と値を読む。形式が合わないか、そのまとまりがなければnull。
({DateTime at, Map<String, dynamic> value})? preferenceEntryOf(
  String body,
  String group,
) {
  if (!(preferenceGroupsOf(body)?.contains(group) ?? false)) return null;
  final v = (jsonDecode(body) as Map)['groups'][group] as Map;
  return (
    at: timestamp(v['updated_at'])!,
    value: Map<String, dynamic>.from(v['value'] as Map),
  );
}

/// 端末ごとの好みだけを送る受付ファイルの、端末とまとまりを表す文字列。Vaultで1つの語彙（[vaultPreferenceGroups]）を含むものは、
/// 続けて送ったどれも本人の変更なので、nullにする。
String? preferenceSharingOf(String body) {
  final groups = preferenceGroupsOf(body);
  return groups == null || groups.any(vaultPreferenceGroups.contains)
      ? null
      : [(jsonDecode(body) as Map)['device'], ...groups..sort()].join('\n');
}

/// 受付ファイルの本文を読み、送ったまとまりを返す。形式が合わなければnull。
List<String>? preferenceGroupsOf(String body) {
  try {
    if (utf8.encode(body).length > preferencesMaxBytes) return null;
    final j = jsonDecode(body);
    if (j is! Map ||
        j.length != 3 ||
        j['schema_version'] != 1 ||
        j['device'] is! String ||
        !_device.hasMatch(j['device']) ||
        j['groups'] is! Map ||
        (j['groups'] as Map).isEmpty) {
      return null;
    }
    final groups = <String>[];
    for (final e in (j['groups'] as Map).entries) {
      final v = e.value;
      if (!sharedPreferenceGroups.contains(e.key) ||
          v is! Map ||
          v.length != 2 ||
          timestamp(v['updated_at']) == null ||
          !_validValue(e.key as String, v['value'])) {
        return null;
      }
      groups.add(e.key as String);
    }
    return groups;
  } catch (_) {
    return null;
  }
}
