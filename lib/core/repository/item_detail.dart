part of '../repository.dart';

/// 項目の経緯の1件（本人が付けた印や報告の記録、元のメモ）。[at]の古い順に並べて示す。
class ItemEvent {
  const ItemEvent(
    this.at,
    this.kind,
    this.label, {
    this.id,
    this.former = false,
    this.answerId,
  });
  final DateTime at;

  /// 記録の種類（origin・work（作業したAIの名指し）・note（項目についてのメモ）・schedule・effort・contexts・steps・blocks・wait・progress・someday・resolution）。
  final String kind;

  /// 画面に出す文（「期日を付けた（期日 2026-12-05）」など）。
  final String label;

  /// もとになった記録のID（元のメモは入力ID）。
  final String? id;

  /// 統合する前のプロジェクトや、行動にする前の行のキーに付いていた記録。
  final bool former;

  /// 答えの記録なら、そのID（答え合わせの答えと、依頼が残っている繰り返しの回）。元に戻せるかは
  /// [HubRepositoryReversals.answerReversal]で確かめる。
  final String? answerId;
}

/// 項目の印・報告の記録1件（種類・作成日時・本文）。
typedef _ItemRecord = ({String kind, DateTime at, Map<String, dynamic> j});

/// 決めたこと（選んだ案か自分で書いた文・理由・見送った案）。
typedef ResolvedDecision = ({
  String chosen,
  String? reason,
  List<String> others,
});

/// 繰り返しの回を片付けて、次の回の期日が付いた記録の文の始まり。
const _nextRound = '繰り返しの次の回へ進んだ';

/// 項目を押したところに出すものの読み取り（項目の経緯と、この項目が済むのを待っている項目）。
extension HubRepositoryItemDetail on HubRepository {
  /// 経緯を集める記録の置き場と、記録IDの書き出し。
  static const _eventDirs = {
    'schedule': ('item-schedules', 'SCH'),
    'effort': ('item-efforts', 'EFF'),
    'contexts': ('item-contexts', 'CTX'),
    'steps': ('item-steps', 'STP'),
    'blocks': ('item-blocks', 'BLK'),
    'wait': ('item-waits', 'WAIT'),
    'agenda': ('item-agendas', 'AGD'),
    'progress': ('item-progress', 'PROG'),
    'someday': ('item-somedays', 'SMD'),
    'round-keep': ('item-round-keeps', 'RKP'),
    'resolution': ('item-resolutions', 'RES'),
    'milestone': ('item-milestones', 'IMS'),
    'promise': ('item-promises', 'PROM'),
    'delegation': ('item-delegations', 'DELEG'),
    'question': ('item-questions', 'QST'),
    'options': ('item-options', 'OPT'),
    // 決めたことの答え合わせ（答え合わせの日を付けた・答えた）。置き場は項目の印と別（90_system/decision-checks/）。
    'decision-check': ('decision-checks', 'DCK'),
  };

  /// 項目の印・報告の記録をすべて読む（記録IDの順）。読めない記録は飛ばす（注意は各読み取りが出す）。
  List<_ItemRecord> _readItemRecords() {
    final pattern = RegExp(
      r'^90_system/(item-[a-z-]+|decision-checks)/((?:SCH|EFF|CTX|STP|BLK|WAIT|PROG|SMD|RKP|RES|AGD|IMS|PROM|DELEG|QST|OPT|DCK)-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final kinds = {
      for (final e in _eventDirs.entries) e.value.$1: (e.key, e.value.$2),
    };
    final out = <_ItemRecord>[];
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      final kind = match == null ? null : kinds[match.group(1)];
      if (kind == null || !match!.group(2)!.startsWith('${kind.$2}-')) {
        continue;
      }
      try {
        final j = jsonDecode(e.value);
        final at = j is Map<String, dynamic>
            ? timestamp(j['created_at'])
            : null;
        if (j is! Map<String, dynamic> ||
            j['schema_version'] != 1 ||
            j['id'] != match.group(2) ||
            j['item_key'] is! String ||
            j['project_id'] is! String ||
            j['input_id'] is! String ||
            at == null) {
          continue;
        }
        out.add((kind: kind.$1, at: at, j: j));
      } catch (_) {
        continue;
      }
    }
    out.sort((a, b) => _ulid(a.j['id']).compareTo(_ulid(b.j['id'])));
    return out;
  }

  /// 決めたこと（解決の記録IDで引く。本体のdecisionsByResolutionと同じ）。選択肢から決めた記録と、
  /// 解決の記録に本人が書いた決めたこと（`decided`。見送った案は、そのとき並んでいた選択肢）を合わせる。
  Map<String, ResolvedDecision> _readResolutionDecisions() {
    final decisions = <String, ResolvedDecision>{};
    for (final r in _itemRecords) {
      if (r.kind != 'resolution') continue;
      final d = r.j['decided'];
      if (r.j['action'] != 'resolve' || d is! Map || d['text'] is! String) {
        continue;
      }
      decisions[r.j['id'] as String] = (
        chosen: d['text'] as String,
        reason: d['reason'] is String ? d['reason'] as String : null,
        others: [
          if (d['passed'] is List)
            for (final x in d['passed'] as List)
              if (x is String) x,
        ],
      );
    }
    for (final r in _itemRecords) {
      final d = r.j['decision'], o = r.j['options'];
      if (r.kind != 'options' || d is! Map || o is! Map || o['list'] is! List) {
        continue;
      }
      final labels = [
        for (final x in o['list'] as List)
          if (x is Map && x['label'] is String) x['label'] as String,
      ];
      if (d['resolution'] is! String || !labels.contains(d['chosen'])) continue;
      decisions[d['resolution'] as String] = (
        chosen: d['chosen'] as String,
        reason: d['reason'] as String?,
        others: [
          for (final l in labels)
            if (l != d['chosen']) l,
        ],
      );
    }
    return decisions;
  }

  /// 片付いた問い[item]の、決めたこと（選んだ案か本人が書いた文・理由・見送った案）。書いていなければnull。
  ResolvedDecision? decisionOf(NowItemRef item) =>
      _resolutionDecisions[item.resolutionId];

  /// 片付いた問い[item]の、決めたことの文。書いていなければnull。
  String? decidedAs(NowItemRef item) => decisionOf(item)?.chosen;

  /// 行動にしたとき・移したときに写した記録なら、写す元の記録のID。
  static String? _takeOverSource(Map<String, dynamic> j) {
    final event = j['source_event_id'];
    if (event is! String || !event.startsWith('take-over:')) return null;
    return event.substring(event.lastIndexOf(':') + 1);
  }

  /// 記録IDの時刻と乱数の部分（種類の頭を除く）。種類をまたいで作った順に並べるのに使う。
  static String _ulid(Object? id) {
    final s = id as String;
    return s.substring(s.indexOf('-') + 1);
  }

  /// 記録1件の文。形が合わない記録はnull（経緯に出さない）。
  static String? _eventLabel(
    String kind,
    Map<String, dynamic> j,
    Map<String, dynamic>? previous,
    Map<String, HubPerson> people, {
    required bool question,
  }) {
    switch (kind) {
      case 'schedule':
        final due = j['due'], review = j['review_after'];
        if ((due != null && !validScheduleDate(due)) ||
            (review != null && !validScheduleDate(review))) {
          return null;
        }
        if (due == null && review == null) return '期日・見直す日を外した';
        if (due != null && undoneAnswerOf(j['source_event_id']) != null) {
          return '繰り返しの回を片付けたのを取り消し、前の期日に戻した（期日 $due）';
        }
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
          if (due != null && dueFirmnessLabels[j['firmness']] is String)
            dueFirmnessLabels[j['firmness']]!,
          if (repeat != null) '繰り返し ${repeat.label}',
          if (review != null) '見直す日 $review',
        ].join('・');
        // 定例の回を片付けると、本体は同じ繰り返しの次の期日の記録を書く（見直す日は外れる）。印を付けた記録と分けて示す。
        // 回の記録（item-occurrences）はアプリが読まないため、繰り返しが同じで期日だけが先へ進んだ記録をこれとみなす。
        // 本人の依頼で付けた期日には受付IDが付き、回を片付けたときの記録には付かないので、受付IDのある記録は除く。
        final before = previous?['repeat'];
        if (repeat != null &&
            j['source_event_id'] == null &&
            review == null &&
            before != null &&
            jsonEncode(before) == jsonEncode(j['repeat']) &&
            previous!['due'] is String &&
            due is String &&
            due.compareTo(previous['due'] as String) > 0) {
          return '$_nextRound（期日 $due）';
        }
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
        // 定例の回を片付けたときに、本体が手順を最初に戻した記録。
        if (j['source_event_id'] case final String e
            when e.startsWith('occurrence:')) {
          return '繰り返しの回を終えて、手順を最初に戻した';
        }
        if (undoneAnswerOf(j['source_event_id']) != null) {
          return '繰り返しの回を片付けたのを取り消し、手順を戻した（${steps.done}/${steps.items.length}）';
        }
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
        if (w == null) return '返事待ちを外した';
        if (w is! Map || !validScheduleDate(w['since'])) return null;
        final who = w['who'] is String ? '・相手 ${w['who']}' : '';
        return '${previous?['waiting'] == null ? '返事待ちにした' : '返事待ちを変えた'}（頼んだ日 ${w['since']}$who）';
      case 'agenda':
        final who = j['person'];
        if (who == null) return '次に話すことから外した';
        if (who is! String || !personIdPattern.hasMatch(who)) return null;
        final name = people[who]?.name ?? who;
        return previous?['person'] == null
            ? '次に話すことにした（相手 $name）'
            : '話す相手を変えた（$name）';
      case 'promise':
        // 本体のhistoryLabelと同じ文（登録した人の相手は、アプリでは名前で示す）。
        final o = j['promise'];
        if (o == null) return '「頼まれたこと」から外した';
        if (o is! Map || !validScheduleDate(o['since'])) return null;
        final person = o['person'], who = o['who'];
        final from = person is String
            ? people[person]?.name ?? person
            : who is String
            ? who
            : null;
        return '${previous?['promise'] is Map ? '「頼まれたこと」を変えた' : '頼まれたことにした'}（頼まれた日 ${o['since']}${from == null ? '' : '・相手 $from'}）';
      case 'delegation':
        // 本体のhistoryLabelと同じ文（ひとことは経緯に書かない）。
        final l = j['delegation'];
        if (l == null) return 'AIに任せるのをやめた';
        if (l is! Map || !validScheduleDate(l['since'])) return null;
        final to = l['to'] is String ? '・相手 ${l['to']}' : '';
        return previous?['delegation'] is Map
            ? 'AIへの任せ方を変えた（${l['since']}$to）'
            : 'AIに任せた（${l['since']}$to）';
      case 'question':
        // 本体のhistoryLabelと同じことを、画面の言葉で書く。
        final raw = j['question'], prior = previous?['question'];
        final q = raw is Map
            ? ItemQuestion.tryParse({...raw, 'id': j['id']})
            : null;
        if (q == null) return null;
        final again =
            prior is Map &&
            prior['ask_id'] == q.askId &&
            prior['state'] == 'answered';
        return switch (q.state) {
          'open' =>
            'AIからの質問: ${q.text}${q.asker == null ? '' : '（${q.asker}）'}',
          'dismissed' => '質問に答えなくてよいことにした',
          _ =>
            '${again ? '質問への答えを直した' : '質問に答えた'}: ${q.answer!.replaceAll(RegExp(r'\n+'), ' ')}',
        };
      case 'milestone':
        // 本体のhistoryLabelと同じ文（節目は名前を変えられるので、付けた・移した・外したことだけを書く）。
        final m = j['milestone'];
        if (m == null) return '節目から外した';
        if (m is! String || !milestoneIdPattern.hasMatch(m)) return null;
        return previous?['milestone'] != null ? '別の節目へ移した' : '節目に入れた';
      case 'progress':
        final g = j['progress'];
        if (g == null) return '取りかかり中を外した';
        if (g is! Map || !validScheduleDate(g['since'])) return null;
        final note = g['note'] is String ? '「${g['note']}」' : '';
        final before = previous?['progress'];
        if (before is! Map) {
          return note.isEmpty ? '取りかかった' : '取りかかった：$note';
        }
        if (before['since'] != g['since']) {
          final changed = '取りかかった日を${g['since']}にした';
          return note.isEmpty ? changed : '$changed：$note';
        }
        if ((before['note'] ?? '') == (g['note'] ?? '')) return null;
        return note.isEmpty ? 'どこまで進んだかのひとことを消した' : 'どこまで進んだかを書いた：$note';
      case 'round-keep':
        // 本体のhistoryLabelと同じ文。
        return '続いていない繰り返しを、そのままにした';
      case 'someday':
        final d = j['someday'];
        if (d == null) return '「いつかやる」から戻した';
        if (d is! Map || !validScheduleDate(d['since'])) return null;
        return previous?['someday'] is Map
            ? '「いつかやる」で見直した（そのまま）'
            : '「いつかやる」へ移した';
      case 'options':
        // 決めた記録は、同時に書いた解決の記録の行（「解決にした：◯◯にした」）で示す（本体のhistoryLabelと同じ）。
        if (j['decision'] != null) return null;
        final o = j['options'];
        if (o == null) return '選択肢を外した';
        if (o is! Map || o['list'] is! List) return null;
        final n = (o['list'] as List).length;
        return previous?['options'] is Map ? '選択肢を直した（$n個）' : '選択肢を並べた（$n個）';
      case 'decision-check':
        final outcome = j['outcome'], on = j['check_on'], note = j['note'];
        if (!validScheduleDate(on) ||
            (outcome != null && !decisionCheckOutcomes.contains(outcome)) ||
            (note != null && note is! String)) {
          return null;
        }
        final said = note is String ? '「$note」' : '';
        if (undoneAnswerOf(j['source_event_id']) != null) {
          return '答え合わせの答えを取り消した（答え合わせの日 $on）';
        }
        return switch (outcome) {
          null => '答え合わせの日を付けた：$on',
          'unsure' => '答え合わせ：まだ分からない（次は$on）$said',
          _ => '答え合わせ：${decisionCheckOutcomeLabels[outcome]}$said',
        };
      case 'resolution':
        final done = question ? '決まった' : '完了にした';
        final decided = j['decision'];
        return switch (j['action']) {
          'resolve'
              when decided
                  is ({String chosen, String? reason, List<String> others}) =>
            '決まった：${decisionLabel(decided.chosen, decided.reason, decided.others)}',
          'resolve' => done,
          'reopen' => '元に戻した',
          'exclude' when j['project_id'] == unassignedScope => '「もうやらない」にした',
          'exclude' when exclusionReasonLabels.containsKey(j['reason']) =>
            '外した（${exclusionReasonText(j['reason'] as String, j['not_doing_line'] is String ? j['not_doing_line'] as String : null)}）',
          'exclude' => '外した',
          _ => null,
        };
    }
    return null;
  }

  /// 項目が出てきた元のメモ（AIの読み取りなら元のメモ、本人が足した行動ならその依頼）。原文が届いていなければnull。
  HubRecord? itemOrigin(NowItemRef item) => _inputs[item.inputId];

  /// 入力IDの原文（届いていなければnull）。
  HubRecord? itemOriginOf(String inputId) => _inputs[inputId];

  /// 項目の経緯（古い順）。元のメモを先頭に置く。本体が印を引き継ぐ先のキーの記録も含める（統合する前のプロジェクトでのキー、
  /// 行動にする前・移す前の行のキー、いま効いている印の記録のキー、本人が足した行動の直す前の文面のキー）。
  /// 行動にしたときに本体が写した記録は、写す元の記録と重なるので出さない。[scope]は項目の置き場（プロジェクトIDかプロジェクト未定）。
  List<ItemEvent> itemTimeline(String scope, NowItemRef item) {
    final ids = {
      item.scheduleId,
      item.waitingId,
      item.agendaId,
      item.promiseId,
      item.delegationId,
      item.question?.id,
      item.optionsId,
      item.milestoneMarkId,
      item.progressId,
      item.somedayId,
      item.after?.id,
      item.resolutionId,
    }.nonNulls.toSet();
    final keys = <String>{
      item.key,
      ?item.fromKey,
      if (scope != unassignedScope)
        for (final p in mergedSources(scope))
          digest('${p.id}\n${item.section}\n${item.inputId}\n${item.text}'),
      for (final r in _itemRecords)
        if (ids.contains(r.j['id']) ||
            // 本人が足した行動は、文面を直しても同じ入力の同じ行動（本体のlineageと同じ）。
            (item.action &&
                r.j['input_id'] == item.inputId &&
                r.j['section'] == item.section &&
                resolveProject(r.j['project_id'] as String) ==
                    resolveProject(scope)))
          r.j['item_key'] as String,
    };
    // 行動にしたとき・移したときの写し（take-over:）をたどり、写す元の記録のキーも含める。移した行動をさらに移した場合も追う。
    for (var grew = true; grew;) {
      grew = false;
      for (final r in _itemRecords) {
        final source = _takeOverSource(r.j);
        final original = source != null && keys.contains(r.j['item_key'])
            ? _itemRecordById[source]
            : null;
        if (original != null && keys.add(original['item_key'] as String)) {
          grew = true;
        }
      }
    }
    final chosen = [
      for (final r in _itemRecords)
        if (keys.contains(r.j['item_key'])) r,
    ];
    final chosenIds = {for (final r in chosen) r.j['id']};
    final previous = <String, Map<String, dynamic>>{};
    final events = <ItemEvent>[];
    final decisions = _resolutionDecisions;
    for (final r in chosen) {
      // 行動にしたとき・移したときの写し。写す元の記録が経緯にあれば重ねない（状態は元の記録と同じ）。
      final source = _takeOverSource(r.j);
      if (source != null && chosenIds.contains(source)) continue;
      // 解決の記録がない答え合わせの記録（解決を書く前に止まった・書き直した）は出さない（本体と同じ）。
      if (r.kind == 'decision-check' &&
          !_resolutionTimes.containsKey(r.j['resolution'])) {
        continue;
      }
      final decided = r.kind == 'resolution' ? decisions[r.j['id']] : null;
      final label = _eventLabel(
        r.kind,
        decided == null ? r.j : {...r.j, 'decision': decided},
        previous[r.kind],
        people,
        question: r.j['section'] == 'open' && !unverifiedNext(item),
      );
      previous[r.kind] = r.j;
      if (label == null) continue;
      events.add(
        ItemEvent(
          r.at,
          r.kind,
          label,
          id: r.j['id'] as String,
          former: r.j['item_key'] != item.key,
          answerId: switch (r.kind) {
            'decision-check' when r.j['outcome'] != null => r.j['id'] as String,
            'schedule' when label.startsWith(_nextRound) => _roundAnswer(
              item,
              r.j,
            ),
            _ => null,
          },
        ),
      );
    }
    // 作業したAIが作業要約でこの項目を名指しした作業（本体のitem showの'work'と同じ）。本人の報告ではないので、完了・解決とは別に並べる。
    // 項目一覧の名指しと同じく、統合元のプロジェクトで書いた作業要約も読む（統合元でのキーは[keys]に入っている）。
    final owners = {
      scope,
      if (scope != unassignedScope)
        for (final p in mergedSources(scope)) p.id,
    };
    for (final w in _inputs.values) {
      final named = w.metadata['worked_items'];
      if (w.kind != 'work-summary' ||
          !owners.contains(w.metadata['project']) ||
          w.sourceId == item.inputId ||
          named is! List) {
        continue;
      }
      final at = w.at ?? w.receivedAt;
      if (at == null) continue;
      final tool = w.metadata['tool'];
      // 同じ作業要約が今のキーと引き継ぐ前のキーの両方を名指ししていても、1件だけにする（今のキーを優先）。
      final matched =
          [
            for (final n in named)
              if (n is Map &&
                  n['key'] is String &&
                  keys.contains(n['key']) &&
                  ItemWorked.stateLabels.containsKey(n['state']))
                n,
          ]..sort(
            (a, b) =>
                (a['key'] == item.key ? 0 : 1) - (b['key'] == item.key ? 0 : 1),
          );
      if (matched.isEmpty) continue;
      final n = matched.first;
      events.add(
        ItemEvent(
          at,
          'work',
          '作業したAI${tool is String && tool.isNotEmpty ? '（${agentLabel(tool)}）' : ''}がAIの作業の記録で「${ItemWorked.stateLabels[n['state']]}」と添えた',
          id: w.sourceId,
          former: n['key'] != item.key,
        ),
      );
    }
    // 本人がこの項目について書いたメモ（本体のitem showの'note'と同じ。どの項目のメモかは、本体が項目一覧で決める）。
    for (final id in item.notes?.inputIds ?? const <String>[]) {
      final note = _inputs[id], at = note?.at ?? note?.receivedAt;
      if (at != null) events.add(ItemEvent(at, 'note', 'メモを書いた', id: id));
    }
    final origin = itemOrigin(item);
    final originAt = origin == null ? null : origin.at ?? origin.receivedAt;
    final out = <ItemEvent>[
      if (origin != null && originAt != null)
        ItemEvent(
          originAt,
          'origin',
          item.action
              ? '${item.section == 'open' ? 'まだ決めていないこと' : '次の一手'}として足した'
              : 'メモ「${clip(origin.title, 40)}」から読み取った',
          id: item.inputId,
        ),
      ...events,
    ];
    // 同じ時刻なら元のメモを先に、記録は作った順に並べる（Dartのsortは安定ではないので、明示して比べる）。
    final order = {for (final (i, e) in events.indexed) e: i};
    out.sort((a, b) {
      final at = a.at.compareTo(b.at);
      if (at != 0) return at;
      if (a.kind == 'origin' || b.kind == 'origin') {
        return a.kind == b.kind ? 0 : (a.kind == 'origin' ? -1 : 1);
      }
      return order[a]!.compareTo(order[b]!);
    });
    return out;
  }

  /// 本人がこの項目について書いたメモ（新しい順）。[record]は元のメモ、[latest]は最新の訂正。原文がまだ届いていなければnull。
  List<({String inputId, HubRecord? record, HubRecord? latest})> notesOf(
    NowItemRef item,
  ) => [
    for (final id in item.notes?.inputIds ?? const <String>[])
      (
        inputId: id,
        record: _inputs[id],
        latest: _inputs[id] == null
            ? null
            : correctionChainOf(_inputs[id]!.id)?.last ?? _inputs[id],
      ),
  ];

  /// 保存したがまだ項目に載っていない、この項目についてのメモの件数。
  int pendingNotesFor(String itemKey) =>
      _pendingItemNotes[itemKey]?.length ?? 0;

  /// 入力[inputId]（メモ・足した行動）から来た項目と置き場。いまの一覧にあるものを先に、片付けたもの・外したものを後に並べる。
  List<({String scope, NowItemRef item})> itemsFromInput(String inputId) {
    final now = <({String scope, NowItemRef item})>[],
        closed = <({String scope, NowItemRef item})>[];
    for (final scope in [
      for (final p in orderedProjects)
        if (!p.merged) p.id,
      unassignedScope,
    ]) {
      for (final item in itemsOf(scope) ?? const <NowItemRef>[]) {
        if (item.inputId != inputId && item.fromInputId != inputId) continue;
        (item.resolved || item.excluded ? closed : now).add((
          scope: scope,
          item: item,
        ));
      }
    }
    return [...now, ...closed];
  }

  /// このメモ（元の入力ID）を書いた項目と置き場。本体が今の項目に結び付けていなければnull。
  /// 一覧の`notes`に載るのは新しい20件までなので、載っていないメモは、原文に残る書いたときの項目（`about_item`）から今の項目を探す。
  ({String scope, NowItemRef item})? itemOfNote(String inputId) {
    for (final scope in [
      unassignedScope,
      for (final p in projects.values)
        if (!p.merged) p.id,
    ]) {
      for (final item in itemsOf(scope) ?? const <NowItemRef>[]) {
        if (item.notes?.inputIds.contains(inputId) ?? false) {
          return (scope: scope, item: item);
        }
      }
    }
    final about = _inputs[inputId]?.metadata['about_item'];
    if (about is! Map || about['project_id'] is! String) return null;
    final written = about['project_id'] as String,
        scope = projects[written]?.mergeTarget ?? written,
        items = itemsOf(scope) ?? const <NowItemRef>[];
    final item =
        items.where((i) => i.key == about['item_key']).firstOrNull ??
        items
            .where(
              (i) =>
                  !i.resolved &&
                  i.section == about['section'] &&
                  i.text == about['text'],
            )
            .firstOrNull;
    return item == null ? null : (scope: scope, item: item);
  }

  /// この項目への、反映を待っている依頼（画面に出す名前と、依頼のID）。
  List<({String name, String requestId})> pendingRequestsFor(NowItemRef item) {
    final key = item.key;
    return [
      for (final (name, ids) in [
        (itemRequestNameFor(item) ?? '完了', _outstandingItems),
        (roundRequested(key) ? '今回の完了・見送り' : '期日・見直す日', _outstandingSchedules),
        ('手間の目安', _outstandingEfforts),
        ('場所・道具の札', _outstandingContexts),
        ('資料', _outstandingItemReferences),
        ('手順', _outstandingSteps),
        ('先に済ませること', _outstandingBlocks),
        ('返事待ち', _outstandingWaits),
        ('次に話すこと', _outstandingAgendas),
        ('頼まれたこと', _outstandingPromises),
        ('AIに任せる', _outstandingDelegations),
        ('AIからの質問への答え', _outstandingAnswers),
        ('選択肢', _outstandingOptions),
        ('繰り返しの「そのまま」', _outstandingRoundKeeps),
        ('取りかかり中', _outstandingProgress),
        (
          _outstandingSomedayMoves[key]?.name ?? '「いつかやる」',
          _outstandingSomedays,
        ),
        ('節目', _outstandingItemMilestones),
      ])
        if (ids[key] case final id?) (name: name, requestId: id),
    ];
  }

  /// この項目への、反映を待っている依頼の種類（画面に出す名前）。
  List<String> pendingFor(NowItemRef item) => [
    for (final r in pendingRequestsFor(item)) r.name,
    if (pendingNotesFor(item.key) case final n when n > 0) 'メモ$n件',
  ];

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
        if (refs.any((r) {
          final found = _locatePrerequisite(r);
          return found.item?.key == item.key && found.scope == scope;
        })) {
          out.add((scope: s, item: other));
        }
      }
    }
    return out;
  }
}
