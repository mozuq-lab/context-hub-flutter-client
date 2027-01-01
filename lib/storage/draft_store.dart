import 'dart:async';
import 'dart:convert';

import '../core/happened.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/models.dart';
import 'state_read_failures.dart';
import 'vault_access.dart';

/// 「書く」の「やること」で、文と一緒に選んだもの（期日・繰り返し・期日の重み・手間・札と、決めたいこととして足すか）。
typedef WritingExtras = ({
  String? due,
  RepeatRule? repeat,
  String? firmness,
  String? effort,
  List<String> contexts,
  bool question,
});

/// 「やること」として送ったが、まだ保存を確かめていない1行と、その操作ID。
typedef SentLine = ({String operation, String text});

/// 書きかけの入力。Vaultには書かず、アプリ専用領域の`drafts.json`だけに残す。
class WritingDraft {
  const WritingDraft({
    required this.text,
    this.kind = 'memo',
    this.project,
    this.gitDraftHash,
    this.operationId,
    this.rest,
    this.happenedOn,
    this.reference = false,
    this.referenceTitle,
    this.attachmentName,
    this.way,
    this.extras,
    this.sent = const [],
    this.noResearch = false,
    required this.updatedAt,
  });

  /// まだ足せていない「やること」（[lines]と、送ったが、まだ保存を確かめていない[sent]）の控え。[writing]なら、次に「書く」を開いた
  /// ときに、続きとして出す。
  factory WritingDraft.lines(
    ActionDraft lines, {
    List<SentLine> sent = const [],
    bool writing = true,
  }) => WritingDraft(
    text: lines.texts.join('\n'),
    project: lines.projectId == unassignedScope ? null : lines.projectId,
    way: writing ? 'action' : null,
    extras: (
      due: lines.due,
      repeat: lines.repeat,
      firmness: lines.firmness,
      effort: lines.effort,
      contexts: lines.contexts ?? const [],
      question: lines.question,
    ),
    sent: sent,
    updatedAt: DateTime.now(),
  );

  final String text, kind;
  final String? project;

  /// 「書く」でどの書き方を選んでいたか（`action`＝やること、`think`＝AIと考える。メモならnull）と、やることに選んだもの。
  final String? way;
  final WritingExtras? extras;

  /// 「やること」として送ったが、まだ保存を確かめていない行（[text]には入れない）。途中でアプリが終わっても、次に開いたときに操作の様子を
  /// 見て、保存できていた行を除けるように、送る前に残す。
  final List<SentLine> sent;

  /// 本人が選んだ出来事の日付（YYYY-MM-DD）。今日のことならnull。
  final String? happenedOn;

  /// 資料として保存するか、と本人が付けた資料の名前（空ならnull）。
  final bool reference;
  final String? referenceTitle;

  /// 選んでいたファイルの名前。ファイルそのものは端末の参照で、アプリを閉じると使えないため、
  /// 戻したときに選び直してもらう案内にだけ使う。
  final String? attachmentName;

  /// 最初に「調べて:」などの印を付けたメモを、「調べてまとめる」に頼まないと選んでいたか。
  final bool noResearch;

  /// 作業記録の下書きから書いている場合、書き始めたときの下書きhash。
  final String? gitDraftHash;

  /// 保存を試みた操作ID。保存結果が不明なまま閉じた場合に、同じ操作の確認へ戻すために使う。
  final String? operationId;

  /// 話ごとに分けて保存している途中の、まだ保存していない残りの話（[text]は保存を試みた話）。
  final String? rest;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    't': text,
    'k': kind,
    if (project != null) 'p': project,
    if (gitDraftHash != null) 'g': gitDraftHash,
    if (operationId != null) 'o': operationId,
    if (rest != null) 'w': rest,
    if (happenedOn != null) 'h': happenedOn,
    if (reference) 'r': true,
    if (referenceTitle != null) 'rt': referenceTitle,
    if (attachmentName != null) 'an': attachmentName,
    if (way != null) 'm': way,
    if (extras case final x?)
      'a': {
        'due': ?x.due,
        'repeat': ?x.repeat?.toJson(),
        'firmness': ?x.firmness,
        'effort': ?x.effort,
        if (x.contexts.isNotEmpty) 'contexts': x.contexts,
        if (x.question) 'question': true,
      },
    if (sent.isNotEmpty)
      's': [
        for (final line in sent) [line.operation, line.text],
      ],
    if (noResearch) 'nr': true,
    'at': updatedAt.toUtc().toIso8601String(),
  };

  /// まだ足していない行（[text]）と、一緒に選んだもの。
  ActionDraft get lines => (
    projectId: project ?? unassignedScope,
    texts: text.trim().isEmpty ? const [] : text.split('\n'),
    effort: extras?.effort,
    contexts: extras?.contexts.isEmpty ?? true ? null : extras!.contexts,
    due: extras?.due,
    repeat: extras?.repeat,
    firmness: extras?.firmness,
    question: extras?.question ?? false,
  );

  /// 文だけを[text]に替えたもの。「調べてまとめる」に頼まないと選んだ文を足すときは、[noResearch]を渡す。
  WritingDraft withText(String text, {bool noResearch = false}) => WritingDraft(
    text: text,
    kind: kind,
    project: project,
    gitDraftHash: gitDraftHash,
    operationId: operationId,
    rest: rest,
    happenedOn: happenedOn,
    reference: reference,
    referenceTitle: referenceTitle,
    attachmentName: attachmentName,
    noResearch: this.noResearch || noResearch,
    way: way,
    extras: extras,
    sent: sent,
    updatedAt: updatedAt,
  );

  /// やることに選んだもの。形の合わないものは、選んでいなかったことにする（文は残す）。
  static WritingExtras? _extrasOf(Object? value) {
    if (value is! Map) return null;
    final due = value['due'],
        firmness = value['firmness'],
        effort = value['effort'],
        contexts = value['contexts'];
    final on = due is String && validScheduleDate(due) ? due : null;
    RepeatRule? repeat;
    try {
      if (on != null && value['repeat'] != null) {
        repeat = RepeatRule.parse(value['repeat']);
      }
    } on FormatException {
      repeat = null;
    }
    return (
      due: on,
      repeat: repeat,
      firmness: on != null && dueFirmnesses.contains(firmness)
          ? firmness as String
          : null,
      effort: itemEfforts.contains(effort) ? effort as String : null,
      contexts: contexts is List && contexts.every((t) => t is String)
          ? contexts.cast<String>()
          : const [],
      question: value['question'] == true,
    );
  }

  static WritingDraft? fromJson(Object? value) {
    if (value is! Map) return null;
    final text = value['t'], kind = value['k'], at = value['at'];
    final project = value['p'], hash = value['g'], op = value['o'];
    final happened = value['h'], reference = value['r'], title = value['rt'];
    final attachment = value['an'], rest = value['w'], noResearch = value['nr'];
    if (text is! String ||
        text.length > DraftStore.maxChars ||
        !['memo', 'work-summary'].contains(kind) ||
        at is! String ||
        DateTime.tryParse(at) == null ||
        (project != null && project is! String) ||
        (hash != null && hash is! String) ||
        (op != null && op is! String) ||
        (rest != null &&
            (rest is! String ||
                op == null ||
                rest.length > DraftStore.maxChars)) ||
        (happened != null &&
            (happened is! String || !happenedOnPattern.hasMatch(happened))) ||
        (reference != null && reference != true) ||
        (noResearch != null && noResearch != true) ||
        (title != null && (title is! String || title.length > 1000)) ||
        (attachment != null &&
            (attachment is! String || attachment.length > 1000))) {
      return null;
    }
    return WritingDraft(
      text: text,
      kind: kind as String,
      project: project as String?,
      gitDraftHash: hash as String?,
      operationId: op as String?,
      rest: rest as String?,
      happenedOn: happened as String?,
      reference: reference == true,
      referenceTitle: reference == true ? title as String? : null,
      attachmentName: reference == true ? attachment as String? : null,
      way: switch (value['m']) {
        'action' => 'action',
        'think' => 'think',
        _ => null,
      },
      extras: _extrasOf(value['a']),
      sent: [
        if (value['s'] case final List<Object?> sent)
          for (final line in sent)
            if (line case [final String operation, final String text])
              (operation: operation, text: text),
      ],
      noResearch: noResearch == true,
      updatedAt: DateTime.parse(at),
    );
  }
}

/// 書きかけのメモを端末に残す。キーはVaultのidentityと入力の種類（新規メモ・作業記録の下書きID）。
///
/// 状態ファイルは64KiBまでなので、[budget]を超えるときは、古い書きかけをファイルに書かず、アプリを閉じるまでだけ持つ。
/// 書き込みは直列にし、失敗しても入力は続けられるように例外を外へ出さない（残せたかは[kept]で見る）。
class DraftStore {
  DraftStore(this.access);
  final VaultAccess access;
  static const fileName = 'drafts.json';
  static const maxChars = 8000;
  static const budget = 60 * 1024;

  Map<String, WritingDraft>? _drafts;

  /// 書きかけを残さない設定の間の、まだ足せていない「やること」の控え（アプリを閉じるまで。[writeLines]）。
  final _held = <String, WritingDraft>{};
  Future<void>? _loading;
  bool _enabled = true;

  /// メモを書いている途中に、関係ありそうな過去の記録を示すか（この端末の設定）。
  bool _related = true;
  Future<void> _tail = Future.value();

  /// [answerTo]は、今週の気づきの項目へ答えるときの「実行ID/項目キー」。
  /// [aboutItem]は、項目についてのメモの項目（作業要約が届いてもキーが変わらないよう、置き場・欄・本文から作った値）。
  /// [refused]は、書き直している、受け付けられなかった依頼のID。
  static String keyFor(
    String identity, {
    String? gitDraftId,
    String? answerTo,
    String? continues,
    String? research,
    String? aboutItem,
    String? refused,
  }) =>
      '$identity\u001f${gitDraftId != null
          ? 'git:$gitDraftId'
          : answerTo != null
          ? 'insight:$answerTo'
          : continues != null
          ? 'continue:$continues'
          : research != null
          ? 'research:$research'
          : aboutItem != null
          ? 'item:$aboutItem'
          : refused != null
          ? 'refused:$refused'
          : 'memo'}';

  /// まだ足せていない「やること」の控えのキー。[id]は、一緒に送る行ごとに新しく作る値。
  static String linesKey(String identity, String id) =>
      '$identity\u001flines:$id';

  /// [key]の書きかけを読めないまま（[unreadable]）書いたものを、別に残すキー。ファイルに残っている前の書きかけは、まだ誰も見ていないので、
  /// 消しも上書きもしない。
  static String sideKey(String key) => '$key\u001fside';

  /// 状態ファイルを読めなかった（壊れた内容ではなく、読み出しそのものの失敗）。
  /// 残っている書きかけと操作IDを空で上書きしないよう、読めるまで書かずに次の操作で読み直す。
  /// 読めない間に変えた分（[_touched]のキーと設定）は手元に持ち、読めたときに読んだ内容へ重ねる。
  /// 続けて読めないときは、受け付けない中身とみなして空から書き直す（[StateReadFailures]）。
  bool _unreadable = false, _reading = false;
  final _touched = <String>{};
  bool? _enabledSet, _relatedSet;
  final _failures = StateReadFailures();

  /// 読めない間の変更を、読めた内容へ重ねた後、まだ書いていない。
  bool _recovered = false;

  /// 読めない間に「残さない」へ変えたことがある（後で戻しても、その時点で残っていた本文は消す）。
  bool _disabledMeanwhile = false;

  /// 前の書きかけがあるかどうかを、まだ確かめられていないか（状態ファイルを読めていない）。
  bool get unreadable => _unreadable;

  /// 最後の書き込みに失敗したか。ファイルに書けていない（文を外して書いた）書きかけのキー。
  bool _failed = false;
  var _unwritten = <String>{};

  /// [key]の書きかけを、端末のファイルに残せたか（書いている途中なら、終わるのを待つ）。残せていなければ、アプリを閉じると消える。
  Future<bool> kept(String key) async {
    await _tail;
    return !(_drafts?.containsKey(key) ?? false) ||
        !_unreadable && !_failed && !_unwritten.contains(key);
  }

  /// 大きさの上限を超えるので、ファイルに書いていない書きかけがあるか。
  bool get crowded => _unwritten.isNotEmpty;

  /// 読込は1回だけ行い、同時の呼び出しは同じ読込を待つ。読めなかった後は、次の呼び出しで読み直す。
  Future<void> _load() {
    if (_unreadable && !_reading) _loading = null;
    return _loading ??= _read();
  }

  Future<void> _read() async {
    _reading = true;
    try {
      final drafts = <String, WritingDraft>{};
      var enabled = true, related = true;
      String? raw;
      try {
        raw = await access.readState(fileName);
        _failures.succeed();
      } catch (_) {
        if (!_failures.fail()) {
          _unreadable = true;
          _drafts ??= drafts;
          return;
        }
        // 続けて読めない中身は、壊れた記録と同じに空として扱う。
        raw = null;
      }
      try {
        final value = raw == null ? null : jsonDecode(raw);
        if (value is Map && value['version'] == 1) {
          enabled = value['enabled'] != false;
          related = value['related'] != false;
          final items = value['drafts'];
          if (items is Map) {
            for (final e in items.entries) {
              final d = WritingDraft.fromJson(e.value);
              if (e.key is String && d != null) drafts[e.key as String] = d;
            }
          }
        }
      } catch (_) {
        // 壊れた記録は空として扱う。書きかけは補助であり、保存や閲覧を止めない。
      }
      final kept = _drafts;
      if (_unreadable && kept != null) {
        for (final key in _touched) {
          final d = kept[key], stored = drafts[key];
          // 保存結果を確かめていない書きかけ（操作IDあり）は、読めない間に開いた空のフォームなどで消さない
          // （消すと同じ操作の確認へ戻れず、同じメモを二重に送れてしまう）。
          if (stored?.operationId != null && d?.operationId == null) continue;
          d == null ? drafts.remove(key) : drafts[key] = d;
        }
        enabled = _enabledSet ?? enabled;
        related = _relatedSet ?? related;
        if (_disabledMeanwhile) {
          final untouched = {
            for (final e in drafts.entries)
              if (!_touched.contains(e.key)) e.key: e.value,
          };
          _dropTexts(untouched);
          drafts
            ..removeWhere((k, _) => !_touched.contains(k))
            ..addAll(untouched);
        }
        _recovered = true;
      }
      // 残さない設定なら、読めない間に書いた本文も残さない。
      if (!enabled) _dropTexts(drafts);
      _unreadable = false;
      _touched.clear();
      _enabledSet = _relatedSet = null;
      _disabledMeanwhile = false;
      _enabled = enabled;
      _related = related;
      _drafts = drafts;
    } finally {
      _reading = false;
    }
  }

  Future<bool> enabled() async {
    await _load();
    _flushRecovered();
    return _enabled;
  }

  Future<bool> relatedEnabled() async {
    await _load();
    _flushRecovered();
    return _related;
  }

  /// 読めない間の変更を読めた内容へ重ねたら、次の書き込みを待たずに書く。
  void _flushRecovered() {
    if (!_recovered) return;
    _recovered = false;
    _serial(() async {});
  }

  Future<void> setRelatedEnabled(bool value) => _serial(() async {
    await _load();
    _related = value;
    if (_unreadable) _relatedSet = value;
  });

  Future<WritingDraft?> read(String key) async {
    await _load();
    _flushRecovered();
    final draft = _drafts![key];
    return _enabled || draft?.operationId != null ? draft : null;
  }

  /// 操作[operationId]で保存しようとした書きかけの種類（[keyFor]の「:」の前。ふつうのメモは`memo`、「やること」の行は`lines`）と、
  /// 書いた文が残っているか。その操作の書きかけがなければnull。
  Future<({String kind, bool text})?> ofOperation(String operationId) async {
    await _load();
    for (final MapEntry(:key, value: draft) in {
      ..._drafts!,
      ..._held,
    }.entries) {
      if (draft.sent.any((line) => line.operation == operationId)) {
        return (kind: 'lines', text: true);
      }
      if (draft.operationId != operationId) continue;
      return (
        kind: key.split('\u001f').last.split(':').first,
        text: draft.text.isNotEmpty,
      );
    }
    return null;
  }

  /// 「書き直す」で保存しようとした書きかけの、前の依頼の受付IDと、その操作ID。
  /// 読み込むたびに見るので、読めなかったときは、ほかの操作で読めるまで空を返す（読めない回数を数え進めない）。
  Future<Map<String, String>> rewritten(String identity) async {
    if (_unreadable) return const {};
    // 読み終えていれば、待たずに見る。
    if (_drafts == null) await _load();
    final head = keyFor(identity, refused: '');
    return {
      for (final MapEntry(:key, value: draft) in _drafts!.entries)
        if (key.startsWith(head))
          key.substring(head.length).split('\u001f').first: ?draft.operationId,
    };
  }

  /// まだ足せていない「やること」の控え（[identity]のVaultの分。書いた順）。
  Future<Map<String, WritingDraft>> lines(String identity) async {
    await _load();
    _flushRecovered();
    final head = linesKey(identity, '');
    return {
      for (final MapEntry(:key, value: draft) in {
        ..._drafts!,
        ..._held,
      }.entries)
        if (key.startsWith(head)) key: draft,
    };
  }

  /// まだ足せていない「やること」の控え[key]を書く。[instead]は、行をそこから移したので、同時に消す書きかけ。
  /// 残さない設定では、アプリを閉じるまでだけ持つ。
  Future<void> writeLines(String key, WritingDraft draft, {String? instead}) =>
      _serial(() async {
        await _load();
        // 書き直した控えは、いちばん新しいものにする。
        _drop(key);
        if (instead != null) _drop(instead);
        (_enabled ? _drafts! : _held)[key] = draft;
      });

  void _drop(String key) {
    if (_unreadable) _touched.add(key);
    _drafts!.remove(key);
    _held.remove(key);
  }

  /// 残さない設定でも、保存を試みた操作（[WritingDraft.operationId]あり）は、同じ操作の確認へ
  /// 戻れるよう本文を外して操作IDだけを残す（保存中にアプリが終わっても二重に保存しないため）。
  Future<void> write(String key, WritingDraft draft) => _serial(() async {
    await _load();
    if (_unreadable) _touched.add(key);
    if (!_enabled) {
      if (draft.operationId != null) _drafts![key] = _withoutText(draft);
      return;
    }
    if (draft.text.trim().isEmpty && draft.operationId == null) {
      _drafts!.remove(key);
    } else {
      _drafts![key] = draft;
    }
  });

  Future<void> remove(String key) => _serial(() async {
    await _load();
    _drop(key);
  });

  /// 書きかけを残すかどうか。残さない場合は、この端末の書きかけの本文をすべて消す。
  /// ただし保存結果が不明な操作は、同じ操作の確認へ戻れるように操作IDだけを残す。
  Future<void> setEnabled(bool value) => _serial(() async {
    await _load();
    _enabled = value;
    if (_unreadable) {
      _enabledSet = value;
      if (!value) _disabledMeanwhile = true;
    }
    if (value) {
      _drafts!.addAll(_held);
      _held.clear();
      return;
    }
    // まだ足せていない「やること」は、アプリを閉じるまでは戻せるようにしておく。
    _held.addAll({
      for (final MapEntry(:key, value: draft) in _drafts!.entries)
        if (key.contains('\u001flines:')) key: draft,
    });
    _dropTexts(_drafts!);
  });

  static void _dropTexts(Map<String, WritingDraft> drafts) {
    drafts.removeWhere((_, d) => d.operationId == null);
    drafts.updateAll((_, d) => _withoutText(d));
  }

  static WritingDraft _withoutText(WritingDraft d) => WritingDraft(
    text: '',
    kind: d.kind,
    project: d.project,
    gitDraftHash: d.gitDraftHash,
    operationId: d.operationId,
    updatedAt: d.updatedAt,
  );

  Future<void> _serial(Future<void> Function() change) {
    final next = _tail.then((_) async {
      await change();
      await _flush();
    });
    _tail = next.catchError((Object _) {});
    return _tail;
  }

  String _encode(Map<String, WritingDraft> drafts) => jsonEncode({
    'version': 1,
    'enabled': _enabled,
    'related': _related,
    'drafts': {for (final e in drafts.entries) e.key: e.value.toJson()},
  });

  Future<void> _flush() async {
    if (_unreadable) return;
    _recovered = false;
    final drafts = {..._drafts!};
    var raw = _encode(drafts);
    bool over() => utf8.encode(raw).length > budget;
    List<String> oldest(bool Function(WritingDraft) test) => [
      for (final e in drafts.entries)
        if (test(e.value)) e.key,
    ]..sort((a, b) => drafts[a]!.updatedAt.compareTo(drafts[b]!.updatedAt));
    // 容量を超える間は、まず保存を試みていない書きかけを古いものから外す（最新の1件は残す）。
    final plain = oldest((d) => d.operationId == null);
    final all = oldest((_) => true);
    final newest = all.isEmpty ? null : all.last;
    plain.remove(newest);
    while (over() && plain.isNotEmpty) {
      drafts.remove(plain.removeAt(0));
      raw = _encode(drafts);
    }
    // 保存結果が不明な書きかけは外さない。足りなければ本文だけを外し、同じ操作の確認へ戻れるようにする。
    for (final key in oldest(
      (d) => d.operationId != null && d.text.isNotEmpty,
    )) {
      if (!over()) break;
      drafts[key] = _withoutText(drafts[key]!);
      raw = _encode(drafts);
    }
    if (over() && newest != null && drafts[newest]?.operationId == null) {
      drafts.remove(newest);
      raw = _encode(drafts);
    }
    _unwritten = {
      for (final MapEntry(:key, :value) in _drafts!.entries)
        if (!identical(drafts[key], value)) key,
    };
    _failed = true;
    if (over()) return;
    try {
      await access.writeState(fileName, raw);
      _failed = false;
    } catch (_) {
      // 書きかけの保存に失敗しても入力は続ける。
    }
  }
}
