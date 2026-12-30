import 'dart:convert';
import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'next_list.dart' show nextListOf, nextMarked;
import 'parser.dart' show clip;
import 'repository.dart';
import 'today.dart';

/// Androidのホーム画面ウィジェットの表示設定。端末ごとの設定で、Vaultには書かない。
///
/// ホーム画面は周りの人からも見えるため、既定では件数と読込時刻だけを出す。
class HomeWidgetSettings {
  const HomeWidgetSettings({this.showText = false, this.projectId});

  /// 次の一手の本文とプロジェクト名を出すか。
  final bool showText;

  /// 表示を絞るプロジェクト。nullなら進行中のすべて。
  final String? projectId;

  Map<String, Object?> toJson() => {
    'showText': showText,
    if (projectId != null) 'project': projectId,
  };

  /// 読めない値は既定（件数だけ）として扱う。
  static HomeWidgetSettings fromJson(Object? value) {
    if (value is! Map) return const HomeWidgetSettings();
    final project = value['project'];
    return HomeWidgetSettings(
      showText: value['showText'] == true,
      projectId: project is String && project.isNotEmpty ? project : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetSettings &&
      other.showText == showText &&
      other.projectId == projectId;
  @override
  int get hashCode => Object.hash(showText, projectId);
}

/// ウィジェットに出す次の一手の行数と、1行の長さ。
const homeWidgetMaxLines = 3;
const homeWidgetLineChars = 48;

/// ネイティブへ渡すJSONの上限。ネイティブ側も同じ値で確かめる。
const homeWidgetMaxBytes = 4096;

/// ウィジェットに出す内容を、読込済みの記録から作る。
///
/// 表示用の文字列まで組み立てて渡し、ネイティブ側は並べるだけにする。
/// 本文を出す場合も、秘密情報らしい文字列は伏せる。
/// 件数は「次の一手」の画面の見出しと同じにする。行は、期日が近い項目を先に並べ、いま手を付けられないもの
/// （見直す日まで休ませている項目・次の回を待っている定例・片付ける報告を送った項目）は出さない。
/// 本人が[focus]（今日の3つ）に選んだ項目は、期日の近い項目よりも先に並べる。
/// [confirm]は、「確認」の画面で1件ずつ答えるものの数。
Map<String, Object?> homeWidgetContent(
  HubRepository repo, {
  required int confirm,
  HomeWidgetSettings settings = const HomeWidgetSettings(),
  DateTime? now,
  TodayFocus focus = const TodayFocus(),
}) {
  final active = repo.actionableProjects;
  final scoped = settings.projectId != null;
  final chosen = scoped
      ? active.where((p) => p.id == settings.projectId).firstOrNull
      : null;
  // 選んだプロジェクトが進行中でなくなったら、ほかのプロジェクトへ広げずに何も出さない。
  final projects = scoped ? [?chosen] : active;
  final today = hubToday(now);
  final picked = focus.keys,
      list = nextListOf(repo, now: now ?? DateTime.now(), picked: picked),
      count = scoped ? list.counts[chosen?.id] ?? 0 : list.count;
  // AIが拾っただけの行は、「次の一手」の画面と同じく候補として分け、出さない。
  bool candidate(NowItemRef? item) =>
      repo.intakeFeatures.actions && item != null && !nextMarked(item, picked);
  bool reported(NowItemRef item) =>
      repo.itemRequestIdFor(item.key) != null || repo.roundRequested(item.key);
  // 行は（置き場のID・題・行）。置き場はプロジェクトか、プロジェクト未定（unassignedScope）。
  final soon = <(String, String, NowEntry, String, int)>[],
      rest = <(String, String, NowEntry)>[];
  for (final p in projects) {
    // 本人が追加して、まだNOWに反映されていない行動も次の一手として出す。
    for (final a in p.pendingActions) {
      rest.add((p.id, p.title, NowEntry('$actionLabel${a.text}')));
    }
    var order = 0;
    // 連絡待ちの印を付けた行は出さない（自分では進められないため。相手の名前も出さない）。
    for (final e in p.activeEntries('next')) {
      order++;
      final item = e.itemKey == null
          ? null
          : p.nowItems.where((i) => i.key == e.itemKey).firstOrNull;
      if (candidate(item) || (item != null && reported(item))) continue;
      if (item == null || !item.scheduled) {
        rest.add((p.id, p.title, e));
        continue;
      }
      final b = scheduleBucket(item.due, item.reviewAfter, today);
      // 見直す日まで休ませている項目と、次の回を待っている定例は出さない（定例は期日が来た回だけを出す）。
      if (b.hidden || awaitingRound(item, today)) continue;
      // 「目安」を過ぎた項目は先頭に出さない（次の一手の画面・通知と同じ）。
      if (scheduleBucketLabels.containsKey(b.bucket) &&
          duePlacement(b.bucket, item.firmness) != DuePlacement.softLate) {
        soon.add((p.id, p.title, e, item.due!, order));
      } else {
        rest.add((p.id, p.title, e));
      }
    }
  }
  // プロジェクトを決めずに本人が追加した行動（反映待ちを含む）。プロジェクトを選んで絞っているときは出さない。
  if (!scoped) {
    for (final a in repo.unassignedPendingActions) {
      rest.add((
        unassignedScope,
        'プロジェクト未定',
        NowEntry('$actionLabel${a.text}'),
      ));
    }
    // 本人が付けた期日が近い行動はプロジェクトの項目と一緒に先頭へ、見直す日まで休ませている行動は出さない。
    // 「今日の3つ」に選んだAIの行は、件数と同じく本人のものとして出す。
    var order = 0;
    for (final i in [
      ...repo.unassignedOwnActions,
      for (final row in list.rows)
        if (row.unassigned && !row.candidate)
          if (row.item case final item? when !item.action) item,
    ]) {
      order++;
      if (reported(i)) continue;
      final row = (
        unassignedScope,
        'プロジェクト未定',
        NowEntry(i.display)..itemKey = i.key,
      );
      if (!i.scheduled) {
        rest.add(row);
        continue;
      }
      final b = scheduleBucket(i.due, i.reviewAfter, today);
      if (b.hidden || awaitingRound(i, today)) continue;
      if (scheduleBucketLabels.containsKey(b.bucket) &&
          duePlacement(b.bucket, i.firmness) != DuePlacement.softLate) {
        soon.add((row.$1, row.$2, row.$3, i.due!, order));
      } else {
        rest.add(row);
      }
    }
  }
  soon.sort(
    (a, b) => a.$4.compareTo(b.$4) != 0
        ? a.$4.compareTo(b.$4)
        : a.$1.compareTo(b.$1) != 0
        ? a.$1.compareTo(b.$1)
        : a.$5.compareTo(b.$5),
  );
  final ordered = [for (final e in soon) (e.$1, e.$2, e.$3), ...rest];
  int rank((String, String, NowEntry) e) {
    final i = focus.picks.indexWhere(
      (t) => t.projectId == e.$1 && t.itemKey == e.$3.itemKey,
    );
    return i < 0 ? focus.picks.length : i;
  }

  // 安定した並べ替え（今日の3つの順、残りは元の順）。
  final entries = [
    for (final (i, e) in ordered.indexed) (rank(e), i, e),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  final listed = [for (final e in entries) e.$3];
  // ロック画面にも出るため、本体の設定で足した規則も当てる。規則を確かめられないときは本文を出さない。
  final policy = repo.secretPolicy;
  String line(String title, String text) {
    // 自分で足したことを示す「本人が追加: 」は、画面と同じく付けない。
    final own = [actionLabel, questionLabel].where(text.startsWith).firstOrNull,
        flat = policy
            .redact(text.substring(own?.length ?? 0))
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    final body = flat.length > homeWidgetLineChars
        ? '${clip(flat, homeWidgetLineChars)}…'
        : flat;
    return scoped ? body : '$body（${clip(title, 16)}）';
  }

  final known = scoped ? repo.projects[settings.projectId] : null;
  return {
    'schema_version': 1,
    'title': !scoped
        ? 'ContextHub'
        : settings.showText && known != null
        ? clip(known.title, 24)
        : '選んだプロジェクト',
    'counts': scoped && chosen == null
        ? '進行中ではありません · 確認 $confirm件'
        : '次の一手 $count件 · 確認 $confirm件',
    'lines': settings.showText && policy.usable
        ? [
            for (final (_, title, e) in listed.take(homeWidgetMaxLines))
              line(title, e.text),
          ]
        : const <String>[],
    'footer': '読込 ${displayTime(repo.snapshot.loadedAt)}',
  };
}

/// ネイティブへ渡すJSON。上限を超える場合は本文を外して件数だけにする。
String encodeHomeWidget(Map<String, Object?> content) {
  final raw = jsonEncode(content);
  if (utf8.encode(raw).length <= homeWidgetMaxBytes) return raw;
  return jsonEncode({...content, 'lines': const <String>[]});
}
