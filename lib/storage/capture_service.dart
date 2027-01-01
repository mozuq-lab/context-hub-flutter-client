import 'dart:async';
import 'dart:convert';

import '../core/happened.dart';
import '../core/work_activation.dart';
import '../core/work_sync.dart';
import '../core/milestones.dart';
import '../core/revisits.dart';
import '../core/excerpts.dart';
import '../core/metrics.dart';
import '../core/concerns.dart';
import '../core/goals.dart';
import '../core/keyword_hints.dart';
import '../core/decision_checks.dart';
import '../core/decisions.dart';
import '../core/memo_splits.dart';
import '../core/periods.dart';
import '../core/people.dart';
import '../core/models.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/review_candidates.dart';
import '../core/parser.dart';
import '../core/preferences.dart';
import '../core/attachments.dart' as attachments;
import 'vault_access.dart';

part 'capture/capture.dart';
part 'capture/day_week.dart';
part 'capture/work.dart';
part 'capture/item_marks.dart';
part 'capture/item_requests.dart';
part 'capture/other_requests.dart';
part 'capture/project_requests.dart';
part 'capture/review_requests.dart';
part 'capture/withdraw.dart';
part 'capture/excerpts_metrics.dart';
part 'capture/concerns.dart';
part 'capture/goals.dart';

class CaptureResult {
  const CaptureResult(
    this.operationId,
    this.requestId,
    this.state, {
    this.missing = false,
    this.automatic = false,
    this.occurredAt,
  });
  final String operationId;
  final String requestId;
  final String state;
  bool get saved => state == 'saved';

  /// 保存を確かめられず、Inputに依頼のファイルがないと確かめられた。
  /// このときだけ、本人が操作を破棄できる（[CaptureService.discard]）。確かめられなかったときはfalse。
  final bool missing;

  /// 本人の操作でなく、アプリが自動で送った依頼（好みをそろえる依頼）。
  final bool automatic;

  /// 操作した日時（journalに残した依頼の日時）。読めなければnull。
  final DateTime? occurredAt;

  /// ファイルがないことが、書き込みが届いていない証拠にならないほど古い操作か。
  ///
  /// Mac miniの本体は、受け付けてから[intakeArchiveMinDays]日以上過ぎた依頼を、Inputの依頼のファイルと受付の記録ごと
  /// まとめて片付けることがある（アプリはまとめを読まない）。それより新しい操作は、ファイルも受付の記録もなければ届いていない。
  bool staleAt(DateTime now) =>
      occurredAt == null ||
      now.difference(occurredAt!).inDays >= intakeArchiveMinDays;
}

/// Mac miniの本体が受け付けた依頼をまとめて片付けるまでの最短の日数（本体のINTAKE_ARCHIVE_MIN_DAYS）。
const intakeArchiveMinDays = 30;

/// 書き直しの依頼を保存した操作[operationId]と、書き直す前の依頼[before]（受付ID。前の依頼も書き直したものなら、その前の依頼も並べる）。
class SentRewrite {
  const SentRewrite(
    this.operationId,
    this.before, {
    required this.leaves,
    required this.saved,
    required this.withdrawn,
  });
  final String operationId;
  final List<String> before;

  /// 添えていたファイルを選び直さなかったので、前の依頼を片付けずに残すもの。falseなら、前の依頼の後始末が済んでいないもの。
  final bool leaves;

  /// 保存を確かめた。falseなら、届いたかが分からない。
  final bool saved;

  /// 取り消しを始めた。消せたかが分からないままのこともある。
  final bool withdrawn;

  String get requestId => CaptureServiceCapture.requestOf(operationId);
}

DateTime? _journalTime(Map<String, dynamic> j) {
  final at = j['occurredAt'];
  return at is String ? DateTime.tryParse(at) : null;
}

class _CaptureQueue {
  Future<void> tail = Future.value();
}

final _uuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);

class CaptureService {
  CaptureService(this.access, this.location, {this.protectItems = false});
  final bool protectItems;
  final VaultAccess access;
  final VaultLocation location;
  static final _queues = Expando<_CaptureQueue>();

  /// 保存を確かめた（saved）・本人が破棄した（discarded）journalの名前。どちらも結果が決まっていて、
  /// もう変わらない。journalはこのアプリだけが書き、書くときはここから外すので、一度検証したものは
  /// 再読込のたびに読み直さない（journalは消さずに残るため、読み直すと保存の数だけネイティブ呼び出しが増える）。
  /// アプリを起動し直すと1回ずつ検証する。
  static final _savedJournals = Expando<Set<String>>();
  Set<String> get _saved => _savedJournals[access] ??= <String>{};
  Future<T> _serial<T>(Future<T> Function() action) {
    final queue = _queues[access] ??= _CaptureQueue();
    final next = queue.tail.then((_) => action());
    queue.tail = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return next;
  }

  /// 書き終える前に止まったjournal（空・NULと空白だけ）。以前のAndroidは最終名へ直接書いており、
  /// 作成とfsyncの間で止まるとこの形で残った。Inputへの書込はjournalのfsyncが終わってから行うため、
  /// この操作は何も送っていない。新規保存を止めず、同じ操作IDで書き直せる。
  static bool _incomplete(String raw) =>
      raw.replaceAll(RegExp(r'[\s\u0000]'), '').isEmpty;

  Future<Map<String, dynamic>> _journal(String name) async =>
      await _readJournal(name) ??
      (throw StateError(
        '保存確認情報（${_requestOf(name)}）が書き終わっていません。この操作は保存されていません。',
      ));

  static String _requestOf(String name) =>
      'REQ-${name.replaceFirst(RegExp(r'\.json$'), '').replaceAll('-', '')}';

  /// journalを読む。書き終える前に止まったもの（[_incomplete]）はnull。壊れていればStateError。
  Future<Map<String, dynamic>?> _readJournal(String name) async {
    final valid =
        _uuid.hasMatch(name.replaceFirst(RegExp(r'\.json$'), '')) &&
        name.endsWith('.json');
    try {
      if (!valid) throw const FormatException();
      final raw = await access.readState(name);
      if (raw == null || raw.length > 8192) {
        throw const FormatException();
      }
      if (_incomplete(raw)) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['version'] != 1 ||
          '${j['operationId']}.json' != name ||
          !_uuid.hasMatch(j['operationId'] as String) ||
          j['requestId'] !=
              'REQ-${(j['operationId'] as String).replaceAll('-', '')}' ||
          ![
            'saved',
            'uncertain',
            'prepared',
            'discarded',
          ].contains(j['state']) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['rootHash'] as String) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['fingerprint'] as String) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(j['rawHash'] as String) ||
          DateTime.tryParse(j['occurredAt'] as String) == null) {
        throw const FormatException();
      }
      if (j['state'] == 'saved' || j['state'] == 'discarded') _saved.add(name);
      return j;
    } catch (_) {
      // どの操作の記録かを示し、Vaultの受付状況で同じREQ IDを確かめられるようにする。
      throw StateError(
        '保存確認情報${valid ? '（${_requestOf(name)}）' : ''}が壊れています。新規保存を停止しました。アプリ専用領域のバックアップを保持して復旧してください。',
      );
    }
  }

  /// 操作journalとして扱わない状態ファイル。
  static const nonJournalStates = {
    'settings.json',
    'drafts.json',
    'guided.json',
    'basket.json',
    'templates.json',
    'withdrawn.json',
    'recent.json',
    'item-ops.json',
    'errors.json',
    'work-cache.json',
    'work-drafts.json',
    workSwitchState,
    'work-picks.json',
  };
  Future<List<String>> _journalNames() async => [
    for (final name in await access.listJournals())
      if (!nonJournalStates.contains(name)) name,
  ];

  Future<void> _checkJournals() async {
    for (final name in await _journalNames()) {
      if (_saved.contains(name)) continue;
      await _readJournal(name);
    }
  }

  Future<CaptureResult> _confirm(Map<String, dynamic> j) async {
    if (j['rootHash'] != digest(location.identity)) {
      throw StateError('この操作は別のVaultに属しています。元のVaultを選択してください。');
    }
    if (j['state'] == 'discarded') throw StateError(_discardedMessage);
    // 依頼のファイルが「ない」と確かめられたとき（[missing]）と、確かめられなかったときを分ける。
    // どちらも再送はしないが、ないと確かめられた操作は本人が破棄できる。
    final known = j['state'] == 'saved';
    var state = 'uncertain', missing = false;
    try {
      final raw = await access.readRequest(location, j['requestId'] as String);
      if (raw == null) {
        missing = true;
      } else if (digest(raw) == j['rawHash']) {
        state = 'saved';
      }
    } catch (_) {
      // 不明な結果は再送しない。1度読めなかっただけでは、前に保存を確かめたことを忘れない（送っていないものとして扱うと、2度送れる）。
      if (known) {
        return CaptureResult(
          j['operationId'],
          j['requestId'],
          state,
          occurredAt: _journalTime(j),
        );
      }
    }
    j['state'] = state;
    _saved.remove('${j['operationId']}.json');
    try {
      await access.writeState('${j['operationId']}.json', jsonEncode(j));
    } catch (_) {
      state = 'uncertain';
    }
    return CaptureResult(
      j['operationId'],
      j['requestId'],
      state,
      missing: missing,
      automatic: j['automatic'] == true,
      occurredAt: _journalTime(j),
    );
  }

  static const _discardedMessage = 'この操作は破棄済みです。もう一度操作してください。';

  /// 書き直しの依頼を保存した操作（保存を確かめられていないものも含む）。[journalRequests]を読むと更新する。
  List<SentRewrite> rewrites = const [];

  /// 書き直す前の依頼を残す、journalの欄。`replaces`は保存を確かめた後に片付けるもの（前の版は、1件だけを文字で残した）、
  /// `leaves`は片付けずに残すもの。
  static const _rewriteMarks = ['replaces', 'leaves'];

  /// journalの欄[mark]（[_rewriteMarks]）にある受付ID。
  static List<String> _marked(Map<String, dynamic>? journal, String mark) => [
    for (final id in switch (journal?[mark]) {
      final List<dynamic> ids => ids,
      final id => [id],
    })
      if (id is String && requestIdPattern.hasMatch(id)) id,
  ];

  /// この端末のjournalがある依頼（受付IDから操作IDへ）。名前だけから作り、journalの中身は読まない
  /// （別のVaultの依頼が混ざることがある。取り下げるときにjournalで確かめる）。
  /// 取り下げられる依頼（このVaultへ保存を確かめた依頼）の受付ID→操作ID。
  Future<Map<String, String>> journalRequests() => _serial(() async {
    final out = <String, String>{},
        found = <SentRewrite>[],
        root = digest(location.identity),
        withdrawn = {for (final i in await _readWithdrawn()) i.operationId};
    for (final name in await _journalNames()) {
      final id = name.replaceFirst(RegExp(r'\.json$'), '');
      if (!name.endsWith('.json') || !_uuid.hasMatch(id)) continue;
      final j = await _readJournal(name);
      if (j == null || j['rootHash'] != root || j['state'] == 'discarded') {
        continue;
      }
      final saved = j['state'] == 'saved';
      if (saved) out[_requestOf(name)] = id;
      for (final mark in _rewriteMarks) {
        final before = _marked(j, mark);
        if (before.isEmpty) continue;
        found.add(
          SentRewrite(
            id,
            before,
            leaves: mark == 'leaves',
            saved: saved,
            withdrawn: withdrawn.contains(id),
          ),
        );
      }
    }
    rewrites = found;
    return out;
  });

  Future<CaptureResult> _saveRequest(
    String operationId,
    String fingerprint,
    Map<String, dynamic> fields,
    String text, {
    Future<Map<String, dynamic>> Function(String requestId)? stage,
    String? replaces,
    bool automatic = false,
    String? workAction,
    String? localDay,
    bool leave = false,
  }) async {
    // 旧画面で開いたままの入力も、実際に書く種類を見て止める。メモ・資料は引き続き保存できる。
    final operation = fields['operation'] as String?;
    if (protectItems &&
        (fields['kind'] == 'action' ||
            (operation?.startsWith('item-') ?? false) ||
            operation == 'answer-undo' &&
                !AnswerKind.of(fields['answer_id']).dropped ||
            const {
              'candidate-decline',
              'day-close',
              'project-merge',
              'project-unmerge',
              'memo-split',
            }.contains(operation) ||
            operation == 'client-preferences' &&
                preferenceGroupsOf(text)!.contains(todayGroup))) {
      throw StateError(oldItemMessage);
    }
    await _checkJournals();
    // 取り下げた依頼の操作IDで保存し直さない（消したファイルを書き直すと、取り下げが取り消される）。
    final requestOf = 'REQ-${operationId.replaceAll('-', '')}';
    if ((await _readWithdrawn()).any((i) => i.requestId == requestOf)) {
      throw StateError('この操作は取り消し済みです。もう一度操作してください。');
    }
    final name = '$operationId.json';
    // 書き終える前に止まったjournalは、同じ操作IDで書き直す（何も送っていないため）。
    var incomplete = false;
    if (await access.readState(name) != null) {
      final old = await _readJournal(name);
      if (old != null) {
        // 破棄した操作IDでは保存し直さない（破棄した後で前の書き込みが届いても、同じ受付IDの依頼を2つ作らない）。
        if (old['state'] == 'discarded') throw StateError(_discardedMessage);
        if (old['fingerprint'] != fingerprint) {
          throw StateError('この操作IDの内容は変更できません。まず保存状況を確認してください。');
        }
        return _confirm(old);
      }
      incomplete = true;
    }
    final requestId = 'REQ-${operationId.replaceAll('-', '')}';
    // 前の依頼も書き直したもので、その前の依頼がまだ残っていれば、それも引き継ぐ。
    final before = replaces == null
            ? null
            : '${CaptureServiceCapture.operationOf(replaces)}.json',
        old = before == null || await access.readState(before) == null
            ? null
            : await _readJournal(before),
        marks = {
          for (final mark in _rewriteMarks)
            mark: [
              if ((mark == 'leaves') == leave) ?replaces,
              ..._marked(old, mark),
            ],
        };
    final staged = stage == null ? const {} : await stage(requestId);
    final occurredAt = DateTime.now().toUtc().toIso8601String();
    final raw = encodePacket({
      'schema_version': 1,
      'request_id': requestId,
      'source': 'context-hub-client/$operationId',
      'occurred_at': occurredAt,
      ...fields,
      ...staged,
    }, text);
    final j = <String, dynamic>{
      'version': 1,
      'operationId': operationId,
      'requestId': requestId,
      'rootHash': digest(location.identity),
      'fingerprint': fingerprint,
      'rawHash': digest(raw),
      'workAction': ?workAction,
      'localDay': ?localDay,
      'occurredAt': occurredAt,
      // 書き直しなら、前の依頼を取り下げるまで残す（途中で止まっても続きを行えるように）。
      for (final MapEntry(:key, :value) in marks.entries)
        if (value.isNotEmpty) key: value,
      // アプリが自動で送った依頼。設定で好みをそろえるのをやめた後も、本人の操作と見分けられるように残す。
      if (automatic) 'automatic': true,
      'state': 'prepared',
    };
    // 排他journal公開に失敗した場合、Inputへの書込へ進まない。
    _saved.remove(name);
    await access.writeState(name, jsonEncode(j), exclusive: !incomplete);
    try {
      await access.writeRequest(location, requestId, raw);
    } catch (_) {
      /* readbackでのみ確定する。 */
    }
    return _confirm(j);
  }

  Future<CaptureResult> confirm(String operationId) => _serial(() async {
    if (!_uuid.hasMatch(operationId)) {
      throw const FormatException('操作IDが不正です。');
    }
    final requestId = 'REQ-${operationId.replaceAll('-', '')}';
    if ((await _readWithdrawn()).any((i) => i.requestId == requestId)) {
      throw StateError('この依頼は取り消し済みです。');
    }
    return _confirm(await _journal('$operationId.json'));
  });

  /// 保存を確かめられない操作を、本人が破棄する。Inputに依頼のファイルがないと、いま確かめられたときだけ。
  /// ファイルがある・確かめられないときは破棄しない（結果不明は確認のみ）。
  /// 破棄した操作は保存確認待ちから外れ、同じ操作IDでは保存し直さない（送り直すときは新しい操作IDにする）。
  /// 変えるのはこの端末の記録（journal）だけで、Vaultのファイルには触れない。
  Future<void> discard(String operationId) => _serial(() async {
    if (!_uuid.hasMatch(operationId)) {
      throw const FormatException('操作IDが不正です。');
    }
    final name = '$operationId.json', j = await _journal(name);
    if (j['rootHash'] != digest(location.identity)) {
      throw StateError('この操作は別のVaultに属しています。元のVaultを選択してください。');
    }
    if (j['state'] == 'discarded') return;
    if (j['state'] == 'saved') {
      throw StateError('この操作は保存されています。破棄する必要はありません。');
    }
    final String? raw;
    try {
      raw = await access.readRequest(location, j['requestId'] as String);
    } catch (_) {
      throw StateError('依頼のファイルがあるかを確かめられないため、破棄できません。保存先を確かめてから、もう一度試してください。');
    }
    if (raw != null) {
      throw StateError(
        digest(raw) == j['rawHash']
            ? 'この操作は保存されています。「同じ操作を確認」を押してください。'
            : '同じ受付IDの依頼がInputにあるため、破棄できません。同期の競合を確かめてください。',
      );
    }
    j['state'] = 'discarded';
    _saved.remove(name);
    await access.writeState(name, jsonEncode(j));
  });

  /// 操作journalの状態（saved・uncertain・prepared）。journalがない・破棄した操作はnull
  /// （どちらも、新しい操作IDで保存し直せる）。別のVaultの操作は対象外。
  Future<String?> journalState(String operationId) => _serial(() async {
    if (!_uuid.hasMatch(operationId)) return null;
    if (await access.readState('$operationId.json') == null) return null;
    final j = await _readJournal('$operationId.json');
    if (j == null ||
        j['rootHash'] != digest(location.identity) ||
        j['state'] == 'discarded') {
      return null;
    }
    return j['state'] as String;
  });

  /// 保存を確かめられていない操作（保存確認待ち）。依頼のファイルがないと確かめられた操作には[CaptureResult.missing]を付ける。
  Future<List<CaptureResult>> pending() => _serial(() async {
    final results = <CaptureResult>[];
    for (final name in await _journalNames()) {
      if (_saved.contains(name)) continue;
      final j = await _readJournal(name);
      if (j == null) continue;
      if (j['rootHash'] == digest(location.identity) &&
          j['state'] != 'saved' &&
          j['state'] != 'discarded') {
        var missing = false;
        try {
          missing =
              await access.readRequest(location, j['requestId'] as String) ==
              null;
        } catch (_) {
          /* 確かめられなければ、確認だけを出す。 */
        }
        results.add(
          CaptureResult(
            j['operationId'],
            j['requestId'],
            'uncertain',
            missing: missing,
            automatic: j['automatic'] == true,
            occurredAt: _journalTime(j),
          ),
        );
      }
    }
    return results;
  });
}
