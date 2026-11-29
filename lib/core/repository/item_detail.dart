part of '../repository.dart';

/// 項目の経緯の1件（本人が付けた印や報告の記録、元のメモ）。[at]の古い順に並べて示す。
class ItemEvent {
  const ItemEvent(
    this.at,
    this.kind,
    this.label, {
    this.id,
    this.former = false,
  });
  final DateTime at;

  /// 記録の種類（origin・schedule・effort・contexts・steps・blocks・wait・progress・someday・resolution）。
  final String kind;

  /// 画面に出す文（「期日を付けた（期日 2026-12-05）」など）。
  final String label;

  /// もとになった記録のID（元のメモは入力ID）。
  final String? id;

  /// 統合する前のプロジェクトや、行動にする前の行のキーに付いていた記録。
  final bool former;
}

/// 項目の詳細画面の読み取り（項目の経緯と、この項目が済むのを待っている項目）。
extension HubRepositoryItemDetail on HubRepository {
  /// 経緯を集める記録の置き場と、記録IDの書き出し。
  static const _eventDirs = {
    'schedule': ('item-schedules', 'SCH'),
    'effort': ('item-efforts', 'EFF'),
    'contexts': ('item-contexts', 'CTX'),
    'steps': ('item-steps', 'STP'),
    'blocks': ('item-blocks', 'BLK'),
    'wait': ('item-waits', 'WAIT'),
    'progress': ('item-progress', 'PROG'),
    'someday': ('item-somedays', 'SMD'),
    'resolution': ('item-resolutions', 'RES'),
  };

  /// 項目の印・報告の記録を、項目キーごとに古い順に読む。読めない記録は飛ばす（注意は各読み取りが出す）。
  /// 同じ種類の1つ前の記録と比べて、「付けた・変えた・外した」を決める。
  Map<String, List<ItemEvent>> _readItemEvents() {
    final pattern = RegExp(
      r'^90_system/(item-[a-z]+)/((?:SCH|EFF|CTX|STP|BLK|WAIT|PROG|SMD|RES)-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final kinds = {
      for (final e in _eventDirs.entries) e.value.$1: (e.key, e.value.$2),
    };
    // 種類ごと・項目キーごとの記録（記録IDの順に並べてから比べる）。
    final grouped = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      final kind = match == null ? null : kinds[match.group(1)];
      if (kind == null || !match!.group(2)!.startsWith('${kind.$2}-')) {
        continue;
      }
      try {
        final j = jsonDecode(e.value);
        if (j is! Map<String, dynamic> ||
            j['schema_version'] != 1 ||
            j['id'] != match.group(2) ||
            j['item_key'] is! String ||
            timestamp(j['created_at']) == null) {
          continue;
        }
        grouped
            .putIfAbsent(kind.$1, () => {})
            .putIfAbsent(j['item_key'] as String, () => [])
            .add(j);
      } catch (_) {
        continue;
      }
    }
    final out = <String, List<ItemEvent>>{};
    for (final MapEntry(key: kind, value: byKey) in grouped.entries) {
      for (final MapEntry(key: key, value: list) in byKey.entries) {
        list.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
        Map<String, dynamic>? previous;
        for (final j in list) {
          final label = _eventLabel(kind, j, previous);
          previous = j;
          if (label == null) continue;
          out
              .putIfAbsent(key, () => [])
              .add(
                ItemEvent(
                  timestamp(j['created_at'])!,
                  kind,
                  label,
                  id: j['id'] as String,
                ),
              );
        }
      }
    }
    return out;
  }

  /// 記録1件の文。形が合わない記録はnull（経緯に出さない）。
  static String? _eventLabel(
    String kind,
    Map<String, dynamic> j,
    Map<String, dynamic>? previous,
  ) {
    switch (kind) {
      case 'schedule':
        final due = j['due'], review = j['review_after'];
        if ((due != null && !validScheduleDate(due)) ||
            (review != null && !validScheduleDate(review))) {
          return null;
        }
        if (due == null && review == null) return '期日・見直す日を外した';
        RepeatRule? repeat;
        try {
          repeat = j['repeat'] == null ? null : RepeatRule.parse(j['repeat']);
        } on FormatException {
          repeat = null;
        }
        final hadDates =
            previous != null &&
            (previous['due'] != null || previous['review_after'] != null);
        final parts = [
          if (due != null) '期日 $due',
          if (repeat != null) '定例 ${repeat.label}',
          if (review != null) '見直す日 $review',
        ].join('・');
        return '${hadDates ? '期日・見直す日を変えた' : '期日・見直す日を付けた'}（$parts）';
      case 'effort':
        final label = itemEffortLabels[j['effort']];
        if (j['effort'] != null && label == null) return null;
        return label == null ? '手間の目安を外した' : '手間の目安を「$label」にした';
      case 'contexts':
        final tags = j['contexts'];
        if (tags != null && (tags is! List || tags.any((t) => t is! String))) {
          return null;
        }
        return tags == null || tags.isEmpty
            ? '場所・道具の札を外した'
            : '場所・道具の札を「${tags.join('・')}」にした';
      case 'steps':
        if (j['steps'] == null) return '手順を外した';
        final steps = ItemSteps.tryParse(j['steps']);
        if (steps == null) return null;
        final before = ItemSteps.tryParse(previous?['steps']);
        if (before == null) return '手順に分けた（${steps.items.length}個）';
        final sameItems =
            before.items.length == steps.items.length &&
            before.items.indexed.every((e) => steps.items[e.$1] == e.$2);
        if (sameItems && steps.done > before.done) {
          return '手順を終えた（${steps.done}/${steps.items.length}）';
        }
        if (sameItems && steps.done < before.done) {
          return '手順を戻した（${steps.done}/${steps.items.length}）';
        }
        return '手順を直した（${steps.items.length}個）';
      case 'blocks':
        final after = j['after'];
        if (after != null && after is! List) return null;
        return after == null
            ? '先に済ませることを外した'
            : '${previous?['after'] == null ? '先に済ませることを付けた' : '先に済ませることを変えた'}（${(after as List).length}件）';
      case 'wait':
        final w = j['waiting'];
        if (w == null) return '連絡待ちを外した';
        if (w is! Map || !validScheduleDate(w['since'])) return null;
        final who = w['who'] is String ? '・相手 ${w['who']}' : '';
        return '${previous?['waiting'] == null ? '連絡待ちにした' : '連絡待ちを変えた'}（頼んだ日 ${w['since']}$who）';
      case 'progress':
        final g = j['progress'];
        if (g == null) return '取りかかり中を外した';
        if (g is! Map || !validScheduleDate(g['since'])) return null;
        final note = g['note'] is String ? '「${g['note']}」' : '';
        final before = previous?['progress'];
        if (before is! Map) {
          return note.isEmpty ? '取りかかった' : '取りかかった：$note';
        }
        return note.isEmpty ? 'どこまで進んだかのひとことを消した' : 'どこまで進んだかを書いた：$note';
      case 'someday':
        final d = j['someday'];
        if (d == null) return '「いつかやる」から戻した';
        if (d is! Map || !validScheduleDate(d['since'])) return null;
        return previous?['someday'] is Map
            ? '「いつかやる」で見直した（そのまま）'
            : '「いつかやる」へ移した';
      case 'resolution':
        final done = j['section'] == 'open' ? '解決にした' : '完了にした';
        return switch (j['action']) {
          'resolve' => done,
          'reopen' => '未解決に戻した',
          'exclude' when j['project_id'] == unassignedScope => '却下した',
          'exclude' => switch (exclusionReasonLabels[j['reason']]) {
            final String reason => '誤りとして外した（$reason）',
            _ => '誤りとして外した',
          },
          _ => null,
        };
    }
    return null;
  }

  /// 項目が出てきた元のメモ（AIの読み取りなら元のメモ、本人が足した行動ならその依頼）。原文が届いていなければnull。
  HubRecord? itemOrigin(NowItemRef item) => _inputs[item.inputId];

  /// 項目の経緯（古い順）。元のメモを先頭に置き、統合する前のプロジェクトでのキーと、行動にする前の行のキーに付いた記録も含める。
  /// [scope]は項目の置き場（プロジェクトIDかプロジェクト未定）。定例の回を片付けた記録は読まない（本体の経緯を見る）。
  List<ItemEvent> itemTimeline(String scope, NowItemRef item) {
    final former = <String>{
      ?item.fromKey,
      if (scope != unassignedScope)
        for (final p in mergedSources(scope))
          digest('${p.id}\n${item.section}\n${item.inputId}\n${item.text}'),
    }..remove(item.key);
    final origin = itemOrigin(item);
    final out = <ItemEvent>[
      if (origin != null && (origin.at ?? origin.receivedAt) != null)
        ItemEvent(
          (origin.at ?? origin.receivedAt)!,
          'origin',
          item.action ? '次の一手として足した' : 'メモ「${clip(origin.title, 40)}」から読み取った',
          id: item.inputId,
        ),
      ...?_itemEvents[item.key],
      for (final key in former)
        for (final e in _itemEvents[key] ?? const <ItemEvent>[])
          ItemEvent(e.at, e.kind, e.label, id: e.id, former: true),
    ];
    // 同じ時刻なら元のメモを先に、記録はIDの順（作った順）に並べる。
    out.sort((a, b) {
      final at = a.at.compareTo(b.at);
      if (at != 0) return at;
      if (a.kind == 'origin' || b.kind == 'origin') {
        return a.kind == 'origin' ? -1 : 1;
      }
      return (a.id ?? '').compareTo(b.id ?? '');
    });
    return out;
  }

  /// この項目への、反映を待っている依頼の種類（画面に出す名前）。
  List<String> pendingFor(NowItemRef item) {
    final key = item.key;
    return [
      if (_outstandingItems.containsKey(key)) '完了・解決・外す報告',
      if (_outstandingSchedules.containsKey(key)) '期日・見直す日',
      if (_outstandingEfforts.containsKey(key)) '手間の目安',
      if (_outstandingContexts.containsKey(key)) '場所・道具の札',
      if (_outstandingSteps.containsKey(key)) '手順',
      if (_outstandingBlocks.containsKey(key)) '先に済ませること',
      if (_outstandingWaits.containsKey(key)) '連絡待ち',
      if (_outstandingProgress.containsKey(key)) '取りかかり中',
      if (_outstandingSomedays.containsKey(key)) '「いつかやる」',
    ];
  }

  /// この項目を「先に済ませること」に選んでいる、残っている項目と置き場（先に済ませることの逆向き）。
  /// 先の項目は本体と同じ探し方（[findPrerequisite]）で決めるので、統合・移動した項目も追える。
  List<({String scope, NowItemRef item})> dependentsOf(
    String scope,
    NowItemRef item,
  ) {
    final out = <({String scope, NowItemRef item})>[];
    for (final s in [
      unassignedScope,
      for (final p in projects.values)
        if (!p.merged) p.id,
    ]) {
      for (final other in itemsOf(s) ?? const <NowItemRef>[]) {
        if (other.resolved || other.key == item.key) continue;
        final refs = other.after?.items ?? const <ItemAfterRef>[];
        if (refs.any(
          (r) =>
              _locatePrerequisite(r).item?.key == item.key &&
              prerequisiteScope(r) == scope,
        )) {
          out.add((scope: s, item: other));
        }
      }
    }
    return out;
  }
}
