part of '../repository.dart';

/// 項目の印の記録の種類（`90_system/<dir>/<prefix>-<ULID>.json`。本体が依頼を受け付けて書く）。
/// アプリは記録から、依頼の反映を確かめる作成時刻（記録IDごと）と、[latest]の種類では項目ごとの最新の記録IDだけを読む。
/// 有効な印（期日・手間・札など）は項目一覧（`90_system/now-items/`）の各項目の欄を使う。
///
/// 新しい印は、ここに定義を1つ足して[_itemMarkRecordKinds]に並べる（受付の定義`_itemMarkKind`には`records:`で渡す）。
/// 完了・外す報告（`item-resolutions`）は外す記録と統合先への読み替えを持つので、ここに並べず`_readResolutions`で読む。
class _ItemMarkRecords {
  _ItemMarkRecords(
    this.dir,
    this.prefix, {
    required this.valid,
    this.latest = true,
  });

  /// `90_system/`の下の置き場（`item-schedules`など）。
  final String dir;

  /// 記録IDの接頭辞（`SCH`など）。置き場の中でも、ほかの接頭辞の名前のファイルは読まない。
  final String prefix;

  /// 共通の欄（版・ID・項目キー・作成日時）のほかの欄の形。合わなければ読めない記録として注意に出す。
  final bool Function(Map<String, dynamic> j) valid;

  /// 項目ごとの最新の記録IDを覚えるか（`latestScheduleIdFor`などで使う）。
  final bool latest;
}

/// 期日・見直す日（と定例の繰り返し）。
final _scheduleRecords = _ItemMarkRecords(
  'item-schedules',
  'SCH',
  valid: (j) =>
      (j['due'] == null || validScheduleDate(j['due'])) &&
      (j['review_after'] == null || validScheduleDate(j['review_after'])),
);

/// 手間の目安。
final _effortRecords = _ItemMarkRecords(
  'item-efforts',
  'EFF',
  valid: (j) => j['effort'] == null || itemEfforts.contains(j['effort']),
);

/// 場所・道具の札。
final _contextRecords = _ItemMarkRecords(
  'item-contexts',
  'CTX',
  valid: (j) {
    final t = j['contexts'];
    return j.containsKey('contexts') &&
        (t == null ||
            t is List &&
                validContextTags([
                  for (final x in t)
                    if (x is String) x else '',
                ]));
  },
);

/// 次の一手に添えた資料。
final _itemReferenceRecords = _ItemMarkRecords(
  'item-references',
  'IREF',
  valid: (j) {
    final list = j['references'];
    return j.containsKey('references') &&
        (list == null ||
            list is List && !list.map(ItemReference.tryParse).contains(null));
  },
);

/// 手順。
final _stepRecords = _ItemMarkRecords(
  'item-steps',
  'STP',
  valid: (j) =>
      j.containsKey('steps') &&
      (j['steps'] == null || ItemSteps.tryParse(j['steps']) != null),
);

/// 先に済ませること。
final _blockRecords = _ItemMarkRecords(
  'item-blocks',
  'BLK',
  valid: (j) {
    final v = j['after'];
    return j.containsKey('after') &&
        (v == null || v is List && v.isNotEmpty && v.length <= itemBlocksMax);
  },
);

/// 連絡待ち。
final _waitRecords = _ItemMarkRecords(
  'item-waits',
  'WAIT',
  valid: (j) {
    final w = j['waiting'];
    return j.containsKey('waiting') &&
        (w == null || w is Map && validScheduleDate(w['since']));
  },
);

/// 次に話すこと。
final _agendaRecords = _ItemMarkRecords(
  'item-agendas',
  'AGD',
  valid: (j) {
    final who = j['person'];
    return j.containsKey('person') &&
        (who == null || who is String && personIdPattern.hasMatch(who));
  },
);

/// 頼まれたこと（相手は登録した人のIDか名前のどちらか。nullは外した記録）。
final _promiseRecords = _ItemMarkRecords(
  'item-promises',
  'PROM',
  valid: (j) {
    final p = j['promise'];
    return j.containsKey('promise') &&
        (p == null || p is Map && validScheduleDate(p['since']));
  },
);

/// AIに任せる（nullは外した記録）。
final _delegationRecords = _ItemMarkRecords(
  'item-delegations',
  'DELEG',
  valid: (j) {
    final d = j['delegation'];
    return j.containsKey('delegation') &&
        (d == null || d is Map && validScheduleDate(d['since']));
  },
);

/// 任されたAIからの質問と本人の答え（1件の記録は質問の今の状態の全体）。
final _questionRecords = _ItemMarkRecords(
  'item-questions',
  'QST',
  valid: (j) {
    final q = j['question'];
    return q is Map && ItemQuestion.tryParse({...q, 'id': j['id']}) != null;
  },
);

/// 未解決に並べた選択肢（nullは外した記録。decisionは選んで解決にしたときの記録）。
final _optionsRecords = _ItemMarkRecords(
  'item-options',
  'OPT',
  valid: (j) {
    final o = j['options'], d = j['decision'];
    return j.containsKey('options') &&
        (o == null ||
            o is Map && validScheduleDate(o['since']) && o['list'] is List) &&
        (d == null || (o is Map && d is Map && d['chosen'] is String));
  },
);

/// 続いていない定例を「そのまま」にした記録（続き具合は項目一覧のroundsを使うので、最新の記録は覚えない）。
final _roundKeepRecords = _ItemMarkRecords(
  'item-round-keeps',
  'RKP',
  valid: (j) => true,
  latest: false,
);

/// 取りかかり中。
final _progressRecords = _ItemMarkRecords(
  'item-progress',
  'PROG',
  valid: (j) {
    final g = j['progress'];
    return j.containsKey('progress') &&
        (g == null || g is Map && validScheduleDate(g['since']));
  },
);

/// いつかやる（項目。アイデア・休止中のプロジェクトの見直しは`_readSomeday`で読む）。
final _somedayRecords = _ItemMarkRecords(
  'item-somedays',
  'SMD',
  valid: (j) {
    final d = j['someday'];
    return j.containsKey('someday') &&
        (d == null || d is Map && validScheduleDate(d['since']));
  },
);

/// プロジェクトの節目への振り分け（`milestone`がnullは外した記録）。
final _itemMilestoneRecords = _ItemMarkRecords(
  'item-milestones',
  'IMS',
  valid: (j) {
    final m = j['milestone'];
    return j.containsKey('milestone') &&
        (m == null || m is String && milestoneIdPattern.hasMatch(m));
  },
);

/// 項目の印の記録の種類の一覧。読めない記録の注意はこの順に出す。
final List<_ItemMarkRecords> _itemMarkRecordKinds = [
  _scheduleRecords,
  _effortRecords,
  _contextRecords,
  _itemReferenceRecords,
  _stepRecords,
  _blockRecords,
  _waitRecords,
  _agendaRecords,
  _roundKeepRecords,
  _progressRecords,
  _somedayRecords,
  _itemMilestoneRecords,
  _promiseRecords,
  _delegationRecords,
  _questionRecords,
  _optionsRecords,
];

final Map<String, _ItemMarkRecords> _itemMarkRecordsByDir = {
  for (final kind in _itemMarkRecordKinds) kind.dir: kind,
};

final _itemMarkRecordPath = RegExp(
  r'^90_system/(item-[a-z-]+)/(([A-Z]+)-[0-9A-HJKMNP-TV-Z]{26})\.json$',
);

/// 項目の印の記録の読み取り。
extension HubRepositoryItemMarkRecords on HubRepository {
  /// 項目の印の記録を、Vaultのファイルを1回だけ走査して読む。
  void _readItemMarkRecords() {
    final problems = {
      for (final kind in _itemMarkRecordKinds) kind: <String>[],
    };
    for (final e in _files.entries) {
      final match = _itemMarkRecordPath.firstMatch(e.key);
      if (match == null) continue;
      final kind = _itemMarkRecordsByDir[match.group(1)];
      if (kind == null || kind.prefix != match.group(3)) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(2) ||
            j['item_key'] is! String ||
            at == null ||
            !kind.valid(j)) {
          throw const FormatException();
        }
        final id = j['id'] as String;
        _markTimes[kind]![id] = at;
        if (!kind.latest) continue;
        final latest = _latestMarks[kind]!, key = j['item_key'] as String;
        final last = latest[key];
        if (last == null || id.compareTo(last) > 0) latest[key] = id;
      } catch (_) {
        problems[kind]!.add(e.key);
      }
    }
    // 注意は種類ごとにまとめ、一覧の順に、種類の中ではファイルの順に出す（種類ごとに走査していたときと同じ並び）。
    // ただし、いつかやるの記録は以前は`_readSomeday`で読んでいたので、その注意はほかの読み取りの注意より前に出るようになった。
    for (final paths in problems.values) {
      paths.forEach(_problem);
    }
  }

  /// [kind]の印の、項目ごとの最新の記録ID。
  String? _latestMarkOf(_ItemMarkRecords kind, String itemKey) =>
      _latestMarks[kind]![itemKey];
}
