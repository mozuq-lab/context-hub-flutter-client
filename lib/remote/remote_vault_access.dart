import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../storage/capture_service.dart' show CaptureService;
import '../storage/secret_store.dart';
import '../storage/vault_access.dart';
import 'hub_api.dart';
import 'local_files.dart';

/// Mac miniとのつながりの様子。画面はこれだけを見る。
@immutable
class RemoteStatus {
  const RemoteStatus({
    this.contactAt,
    this.problem,
    this.unsent = 0,
    this.refused = 0,
    this.refusal,
    this.broken = 0,
    this.elsewhere = 0,
  });

  /// 最後に記録を受け取れた時刻。まだ受け取っていなければnull。
  final DateTime? contactAt;

  /// つながらない理由。最後のやり取りがうまくいっていればnull。
  final String? problem;

  /// まだMac miniへ届いていない依頼の数と、そのうち送り直しても受け付けられないものの数・理由。
  final int unsent, refused;
  final String? refusal;

  /// 端末に残したが、壊れていて読めない依頼の数。
  final int broken;

  /// 前につないでいた別のVaultあてで、まだ届いていない依頼の数。
  final int elsewhere;

  @override
  bool operator ==(Object other) =>
      other is RemoteStatus &&
      other.contactAt == contactAt &&
      other.problem == problem &&
      other.unsent == unsent &&
      other.refused == refused &&
      other.refusal == refusal &&
      other.broken == broken &&
      other.elsewhere == elsewhere;
  @override
  int get hashCode => Object.hash(
    contactAt,
    problem,
    unsent,
    refused,
    refusal,
    broken,
    elsewhere,
  );
}

/// Vaultのフォルダーを開けない端末（iPad）で、Mac miniの窓口につなぐ操作。
abstract interface class RemoteVault {
  ValueListenable<RemoteStatus> get status;

  /// 窓口を確かめて、つなぐ先を返す。[token]が空なら、前と同じ先に限って、前に入れた合鍵を使う。Vaultは変えない。
  Future<VaultLocation> connect(String url, String token);

  /// 読み込みで、窓口に聞かずに端末の写しをそのまま返したか（起動した直後の1回）。
  bool takeOpenedFromCopy();

  /// 送っていない依頼があれば送ってみる。記録の受け取りはしない（自動の読み込みを切っていても、つながったら送るため）。
  Future<void> sendWaiting();
}

/// 端末に置く、前回受け取った記録の写し。
class _Mirror {
  _Mirror(this.files, this.hashes, this.warnings, this.recognized);
  final Map<String, String> files, hashes;
  final List<String> warnings;
  final bool recognized;

  static _Mirror? parse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['version'] != 1) return null;
      final files = Map<String, String>.from(j['files'] as Map);
      return _Mirror(
        files,
        {for (final e in files.entries) e.key: digest(e.value)},
        List<String>.from(j['warnings'] as List),
        j['recognized'] as bool,
      );
    } catch (_) {
      // 写しは受け取り直せるので、読めなければないものとして扱う。
      return null;
    }
  }

  String encode() => jsonEncode({
    'version': 1,
    'files': files,
    'warnings': warnings,
    'recognized': recognized,
  });
}

/// 送るのを待っている依頼。
class _Unsent {
  _Unsent(
    this.id,
    this.raw,
    this.at, {
    this.attempted = false,
    this.withdrawing = false,
    this.refusal,
  });
  final String id;

  /// 依頼の本文。端末に残したものを読めなければnull（送らず、消しもしない）。
  final String? raw;
  final DateTime at;

  /// Mac miniへ届いた可能性があるか。届いていないと分かっている間だけ、端末の中だけで取り下げられる。
  bool attempted;

  /// 本人が取り下げ、窓口の返事を待っているか。送らずに、取り下げの続きを行う。
  bool withdrawing;

  /// 送り直しても受け付けられない理由。
  String? refusal;

  /// 届けたことを確かめたか。次に受け取った記録に取り込まれるまで残す。
  bool sent = false;

  static _Unsent parse(String id, String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['version'] != 1) throw const FormatException();
      return _Unsent(
        id,
        j['raw'] as String,
        DateTime.parse(j['at'] as String),
        attempted: j['attempted'] as bool,
        withdrawing: j['withdrawing'] == true,
        refusal: j['refusal'] as String?,
      );
    } catch (_) {
      return _Unsent(
        id,
        null,
        DateTime.fromMillisecondsSinceEpoch(0),
        attempted: true,
      );
    }
  }

  String encode() => jsonEncode({
    'version': 1,
    'raw': raw,
    'at': at.toUtc().toIso8601String(),
    'attempted': attempted,
    if (withdrawing) 'withdrawing': true,
    'refusal': ?refusal,
  });
}

/// 開いているVault1つ分の、端末にある写しと未送信の依頼。
class _Session {
  _Session(this.location);
  final VaultLocation location;
  _Mirror? mirror;
  final Map<String, _Unsent> unsent = {};
  DateTime? contactAt, failedAt;
  String? problem;

  /// 窓口に聞いたか（起動してから。つながらなかったときも含む）。
  bool asked = false;

  /// 前につないでいた別のVaultあてで、まだ届いていない依頼の数。
  int elsewhere = 0;
  String get folder => 'vaults/${location.identity}';
  String outbox(String id) => '$folder/outbox/$id.json';
}

/// Mac miniの窓口とやり取りし、記録の写しと未送信の依頼を端末に置く[VaultAccess]（iPad用）。
///
/// - 読み込みは、写しとの差分だけを受け取り、全体の指紋が合うことを確かめてから使う。つながらなければ前回の写しを使う。
/// - 保存は、先に端末へ残してから送る。つながらなければ、つながったときに同じ受付IDのまま送り直す（本体は同じ内容を1件として扱う）。
/// - 窓口とのやり取りは1つずつ順に行う（送る・受け取る・取り下げるが入れ替わらないように）。
class RemoteVaultAccess extends NativeVaultAccess implements RemoteVault {
  RemoteVaultAccess({
    required this.directory,
    required this.token,
    HubApi Function(Uri url, String token)? api,
    DateTime Function()? clock,
  }) : _api = api ?? HttpHubApi.new,
       _clock = clock ?? DateTime.now;

  /// アプリ専用領域の場所。
  final Future<Directory> Function() directory;
  final SecretStore token;
  final HubApi Function(Uri url, String token) _api;
  final DateTime Function() _clock;

  /// つながらなかった直後は、操作のたびに待たせないよう、この間は写しだけを使う（本人の再読込では待たずに試す）。
  static const retryAfter = Duration(seconds: 15);
  static const _stateLimit = 65536;
  static final _requestId = RegExp(r'^REQ-[a-f0-9]{32}$');
  static final _stateName = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\.json$',
  );
  static final _vaultId = RegExp(r'^VLT-[a-f0-9]{32}$');

  final _status = ValueNotifier(const RemoteStatus());
  @override
  ValueListenable<RemoteStatus> get status => _status;

  late final Future<LocalFiles> _files = directory().then(LocalFiles.new);
  Future<_Session>? _opening;
  String? _openingFor;
  _Session? _session;
  Future<void> _tail = Future.value();

  /// 保管している合鍵の宛先（起動してからつないだとき。まだつないでいなければnull）。
  String? _keyFor;

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  // ---- つなぐ ----
  @override
  Future<VaultLocation?> pickVault() =>
      throw StateError('この端末では、フォルダーの代わりに「Mac miniにつなぐ」を使います。');

  @override
  Future<VaultLocation> connect(String url, String token) async {
    final uri = parseHubUrl(url), typed = token.trim();
    // 前に入れた合鍵を、打ち間違えた別の宛先へ送らない。
    final before = _session?.location.handle;
    final same = before != null && Uri.parse(before).origin == uri.origin;
    final key = typed.isEmpty && same
        ? await this.token.read() ?? ''
        : typed;
    if (hubTokenProblem(key) case final problem?) throw StateError(problem);
    final info = await _api(uri, key).info();
    if (typed.isNotEmpty) {
      // 合鍵を替える前に宛先を替え、前の宛先とのやり取りがまだ残っていても、新しい合鍵を渡さない。
      final last = _keyFor;
      _keyFor = uri.origin;
      try {
        await this.token.write(typed);
      } catch (_) {
        _keyFor = last;
        rethrow;
      }
    }
    // 端末に置く記録の写しは、つないでいるVaultの分だけにする。未送信の依頼は、つなぎ直したときに送れるよう残す。
    final files = await _files;
    for (final id in await files.list('vaults')) {
      if (id != info.vaultId && _vaultId.hasMatch(id)) {
        await files.delete('vaults/$id/mirror.json');
      }
    }
    // 次の読み込みでは、前の写しで済ませずに窓口から受け取る。
    final location = VaultLocation(
      uri.toString(),
      info.name,
      identity: info.vaultId,
    );
    (await _open(location))
      ..asked = true
      ..failedAt = null;
    return location;
  }

  Future<_Session> _open(VaultLocation location) {
    if (!_vaultId.hasMatch(location.identity)) {
      throw StateError('つなぐ先を確かめられません。設定の「Mac miniにつなぐ」からつなぎ直してください。');
    }
    final key = '${location.identity}\n${location.handle}';
    if (_openingFor == key) return _opening!;
    _openingFor = key;
    final opening = _opening = _load(location);
    // 読めなかったときは、次の操作で読み直す。
    opening.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        if (identical(_opening, opening)) _openingFor = null;
      },
    );
    return opening;
  }

  Future<_Session> _load(VaultLocation location) async {
    final files = await _files, session = _Session(location);
    session.mirror = _Mirror.parse(
      await files.read('${session.folder}/mirror.json').catchError((_) => null),
    );
    final contact = await files
        .read('${session.folder}/contact.txt')
        .catchError((_) => null);
    session.contactAt = contact == null ? null : DateTime.tryParse(contact);
    for (final name in await files.list('${session.folder}/outbox')) {
      final id = name.replaceFirst(RegExp(r'\.json$'), '');
      if (!_requestId.hasMatch(id)) continue;
      // 1件が壊れていても、ほかの依頼と写しは使えるようにする。
      final raw = await files
          .read(session.outbox(id))
          .catchError((Object _) => null);
      session.unsent[id] = _Unsent.parse(id, raw ?? '');
    }
    for (final id in await files.list('vaults')) {
      if (id != location.identity && _vaultId.hasMatch(id)) {
        session.elsewhere += (await files.list('vaults/$id/outbox')).length;
      }
    }
    _session = session;
    _publish(session);
    return session;
  }

  void _publish(_Session session) {
    if (!identical(session, _session)) return;
    final waiting = session.unsent.values.where(
          (u) => !u.sent && !u.withdrawing && u.raw != null,
        ),
        refused = waiting.where((u) => u.refusal != null);
    _status.value = RemoteStatus(
      contactAt: session.contactAt,
      problem: session.problem,
      unsent: waiting.length,
      refused: refused.length,
      refusal: refused.firstOrNull?.refusal,
      broken: session.unsent.values.where((u) => u.raw == null).length,
      elsewhere: session.elsewhere,
    );
  }

  Future<HubApi> _apiFor(_Session session) async {
    final String? key;
    try {
      key = await token.read();
    } catch (_) {
      throw HubApiException(
        '端末の安全な保管場所から合鍵を読めません。少し待ってから、もう一度試してください。',
        HubFailure.notDone,
      );
    }
    if (key == null) {
      throw HubApiException(
        '合鍵が端末にありません。設定の「Mac miniにつなぐ」で入れ直してください。',
        HubFailure.notDone,
      );
    }
    final uri = Uri.parse(session.location.handle);
    if (_keyFor case final origin? when origin != uri.origin) {
      throw HubApiException(
        'つなぐ先が替わりました。設定の「Mac miniにつなぐ」でつなぎ直してください。',
        HubFailure.notDone,
      );
    }
    return _api(uri, key);
  }

  void _failed(_Session session, Object error) {
    session
      ..failedAt = _clock()
      ..problem = error is StateError
          ? error.message
          : '端末に保存できませんでした。端末の空き容量を確かめてください。';
    _publish(session);
  }

  // ---- 読む ----
  static bool _isSample(VaultLocation l) => l.handle == 'sample';

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    if (_isSample(location)) return VaultSnapshot(await _sample());
    final session = await _open(location);
    if (session.mirror != null && !session.asked) {
      // 起動した直後は、つながるのを待たずに前回の写しで画面を出す（すぐ後にHubControllerが受け取り直す）。
      session.asked = _openedFromCopy = true;
      return _snapshot(session);
    }
    final failed = session.failedAt;
    final wait =
        session.mirror != null &&
        failed != null &&
        _clock().difference(failed).abs() < retryAfter;
    if (!wait) await _pull(session);
    return _snapshot(session);
  }

  bool _openedFromCopy = false;

  @override
  bool takeOpenedFromCopy() {
    final value = _openedFromCopy;
    _openedFromCopy = false;
    return value;
  }

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async {
    if (_isSample(location)) return readSnapshot(location);
    final session = await _open(location);
    await _pull(session);
    return _snapshot(session);
  }

  VaultSnapshot _snapshot(_Session session) {
    final mirror = session.mirror;
    if (mirror == null) {
      throw StateError(session.problem ?? 'Mac miniの記録をまだ受け取っていません。');
    }
    final files = {...mirror.files}, stamps = {...mirror.hashes};
    for (final unsent in session.unsent.values) {
      final raw = unsent.raw, path = 'Input/${unsent.id}.md';
      // 取り下げの結果が分からない間は、まだ残っているかもしれない依頼として出しておく（消えたと取り違えて送り直さないように）。
      if (raw == null || files.containsKey(path)) continue;
      files[path] = raw;
      stamps[path] = digest(raw);
    }
    return VaultSnapshot(
      files,
      warnings: mirror.warnings,
      recognized: mirror.recognized,
      stamps: stamps,
      // 写しを出しているときも、いつの内容かが分かるように、受け取った時刻を付ける。
      loadedAt: session.contactAt,
    );
  }

  /// 未送信の依頼を送ってから、記録の差分を受け取る。つながらなければ、理由を残して前回の写しのままにする。
  Future<void> _pull(_Session session) => _serial(() async {
    session.asked = true;
    try {
      final api = await _apiFor(session);
      // 1件が窓口で失敗し続けても、記録の受け取りは止めない。
      final failure = await _flush(session, api);
      final arrived = [
        for (final u in session.unsent.values)
          if (u.sent && !u.withdrawing) u,
      ];
      var next = await _receive(session, api, session.mirror);
      // 差分を当てた結果が合わなければ、全部を受け取り直す。
      next ??= await _receive(session, api, null);
      if (next == null) {
        throw HubApiException('受け取った記録がMac miniの記録と一致しません。もう一度読み直してください。');
      }
      session
        ..mirror = next
        ..contactAt = _clock()
        ..failedAt = null
        ..problem = failure?.message;
      final files = await _files;
      await files.write(
        '${session.folder}/contact.txt',
        session.contactAt!.toUtc().toIso8601String(),
      );
      for (final u in arrived) {
        // 読み切れていない記録しか受け取れなかったときは、届けた依頼の控えを残しておく。
        if (!next.files.containsKey('Input/${u.id}.md') &&
            next.warnings.isNotEmpty) {
          continue;
        }
        await files.delete(session.outbox(u.id));
        session.unsent.remove(u.id);
      }
      _publish(session);
    } catch (error) {
      _failed(session, error);
    }
  });

  /// 差分を受け取り、当てた結果の指紋が合えば端末に残して返す。合わなければnull。
  Future<_Mirror?> _receive(_Session session, HubApi api, _Mirror? base) async {
    final delta = await api.snapshot(
      session.location.identity,
      base?.hashes ?? const {},
      snapshotSkippedPaths,
    );
    if (delta.vaultId != session.location.identity) {
      throw HubApiException(
        'つないだ先が、前と別のVaultです。設定の「Mac miniにつなぐ」からつなぎ直してください。',
      );
    }
    // 読めないVault（外れたディスクなど）で、端末の写しを空にしない。
    if (!delta.recognized) {
      throw HubApiException('Mac miniがVaultのフォルダーを読めません。Mac miniを確かめてください。');
    }
    final files = {...?base?.files}, hashes = {...?base?.hashes};
    for (final path in delta.removed) {
      files.remove(path);
      hashes.remove(path);
    }
    for (final MapEntry(key: path, value: raw) in delta.files.entries) {
      files[path] = raw;
      hashes[path] = digest(raw);
    }
    if (snapshotDigest(hashes) != delta.digest) return null;
    final next = _Mirror(files, hashes, delta.warnings, delta.recognized);
    if (base == null ||
        delta.files.isNotEmpty ||
        delta.removed.isNotEmpty ||
        base.recognized != next.recognized ||
        !listEquals(base.warnings, next.warnings)) {
      await (await _files).write(
        '${session.folder}/mirror.json',
        next.encode(),
      );
    }
    return next;
  }

  // ---- 送る ----
  /// 取り下げの続きを行い、未送信の依頼を保存した順に送る。つながらない失敗は投げる。
  /// 断られた依頼は理由を残し、窓口で失敗した依頼は次の機会に回して、どちらも次へ進む（最初の失敗を返す）。
  Future<HubApiException?> _flush(_Session session, HubApi api) async {
    final files = await _files;
    HubApiException? failure;
    for (final u in session.unsent.values.where((u) => u.withdrawing).toList()) {
      try {
        await _finishWithdraw(session, api, u);
      } on HubApiException catch (error) {
        if (error.failure != HubFailure.failed) rethrow;
        failure ??= error;
      }
    }
    final queue =
        [
          for (final u in session.unsent.values)
            if (!u.sent &&
                !u.withdrawing &&
                u.refusal == null &&
                u.raw != null)
              u,
        ]..sort(
          (a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id),
        );
    for (final u in queue) {
      final before = u.attempted;
      if (!before) {
        // 届いたかもしれないことを、送る前に残す（送った直後に止まっても、端末の中だけで取り下げないように）。
        u.attempted = true;
        await files.write(session.outbox(u.id), u.encode());
      }
      try {
        await api.send(session.location.identity, u.id, u.raw!);
        u.sent = true;
      } on HubApiException catch (error) {
        if (error.failure == HubFailure.refused) {
          u.refusal = error.message;
          await files.write(session.outbox(u.id), u.encode());
          continue;
        }
        if (!error.failure.maybeDone && !before) {
          u.attempted = false;
          await files.write(session.outbox(u.id), u.encode());
        }
        if (error.failure != HubFailure.failed) rethrow;
        failure ??= error;
      }
    }
    return failure;
  }

  @override
  Future<void> writeRequest(
    VaultLocation location,
    String requestId,
    String raw,
  ) async {
    if (!_requestId.hasMatch(requestId)) {
      throw const FormatException('受付IDが正しくありません。');
    }
    final path = 'Input/$requestId.md', files = await _files;
    if (_isSample(location)) {
      final sample = await _sample();
      if (sample.containsKey(path)) throw StateError('同じ受付IDの依頼があります。');
      await files.write('sample.json', jsonEncode({...sample, path: raw}));
      return;
    }
    final session = await _open(location);
    if (session.unsent.containsKey(requestId) ||
        (session.mirror?.files.containsKey(path) ?? false)) {
      throw StateError('同じ受付IDの依頼があります。');
    }
    final unsent = _Unsent(requestId, raw, _clock());
    await files.write(
      session.outbox(requestId),
      unsent.encode(),
      exclusive: true,
    );
    session.unsent[requestId] = unsent;
    _publish(session);
    // 端末に残したので、保存の結果は待たせない。送れなければ、次に読み直すときに送る。
    unawaited(_sendSoon(session));
  }

  Future<void> _sendSoon(_Session session) => _serial(() async {
    if (!session.unsent.values.any(
      (u) =>
          u.withdrawing || (!u.sent && u.refusal == null && u.raw != null),
    )) {
      return;
    }
    try {
      final failure = await _flush(session, await _apiFor(session));
      session
        ..failedAt = null
        ..problem = failure?.message;
      _publish(session);
    } catch (error) {
      _failed(session, error);
    }
  });

  @override
  Future<String?> readRequest(VaultLocation location, String requestId) async {
    if (!_requestId.hasMatch(requestId)) {
      throw const FormatException('受付IDが正しくありません。');
    }
    final path = 'Input/$requestId.md';
    if (_isSample(location)) return (await _sample())[path];
    final session = await _open(location);
    if (session.unsent[requestId] case final unsent?) {
      if (unsent.withdrawing) {
        throw StateError('取り消せたかを、Mac miniにまだ確かめられていません。');
      }
      return unsent.raw ?? (throw StateError('端末に残した依頼を読めません。'));
    }
    final mirror = session.mirror, raw = mirror?.files[path];
    // 読み切れていない写しにないことを、依頼がないことの証拠にしない。
    if (raw == null &&
        (mirror == null ||
            mirror.warnings.any(
              (w) =>
                  w.contains('Input') ||
                  w.startsWith(snapshotLimitWarningPrefix),
            ))) {
      throw StateError('依頼があるかを、Mac miniにまだ確かめられていません。');
    }
    return raw;
  }

  @override
  Future<void> sendWaiting() async {
    if (_session case final session?) await _sendSoon(session);
  }

  /// 裏で送っている依頼と、並んでいる処理が終わるまで待つ。
  @visibleForTesting
  Future<void> idle() => _serial(() async {});

  // ---- 取り下げる ----
  @override
  Future<String> withdrawRequest(
    VaultLocation location,
    String requestId,
    String expectedSha256,
  ) async {
    if (!_requestId.hasMatch(requestId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha256)) {
      throw const FormatException('取り消す依頼を確かめられません。');
    }
    final path = 'Input/$requestId.md', files = await _files;
    if (_isSample(location)) {
      final sample = await _sample(), raw = sample[path];
      if (raw == null) return 'missing';
      if (digest(raw) != expectedSha256) return 'changed';
      await files.write('sample.json', jsonEncode({...sample}..remove(path)));
      return 'withdrawn';
    }
    final session = await _open(location);
    return _serial(() async {
      var unsent = session.unsent[requestId];
      if (unsent != null && unsent.raw == null) {
        throw StateError('端末に残した依頼を読めません。');
      }
      final raw = unsent?.raw ?? session.mirror?.files[path];
      if (raw == null) {
        // 端末に写しがない依頼は、窓口にだけ聞く。
        try {
          return await (await _apiFor(
            session,
          )).withdraw(location.identity, requestId, expectedSha256);
        } catch (error) {
          _failed(session, error);
          rethrow;
        }
      }
      if (digest(raw) != expectedSha256) return 'changed';
      // まだ届いていない（窓口が受け付けなかったものを含む）依頼は、端末の中だけで取り下げる。
      if (unsent != null && (!unsent.attempted || unsent.refusal != null)) {
        await _forget(session, requestId);
        return 'withdrawn';
      }
      // 取り下げることを先に端末へ残す。返事が届かなくても・途中で止まっても、送り直さずに取り下げの続きを行えるように。
      unsent ??= _Unsent(requestId, raw, _clock(), attempted: true)
        ..sent = true;
      // 前の取り下げの結果がまだ分からないか。
      final unresolved = unsent.withdrawing;
      unsent.withdrawing = true;
      try {
        await files.write(session.outbox(requestId), unsent.encode());
      } catch (error) {
        unsent.withdrawing = unresolved;
        _failed(session, error);
        rethrow;
      }
      session.unsent[requestId] = unsent;
      try {
        return await _finishWithdraw(session, await _apiFor(session), unsent);
      } catch (error) {
        _failed(session, error);
        // 窓口が何もしていないと分かっているときだけ、取り下げる前の状態へ戻す
        // （窓口が消した後に端末へ書けなかったときに戻すと、消えた依頼を送り直してしまう）。
        // 今回は届かなくても、前の取り下げが行われたかもしれない間は戻さない。
        if (!unresolved &&
            error is HubApiException &&
            !error.failure.maybeDone) {
          await _keep(session, unsent);
        }
        rethrow;
      }
    });
  }

  /// 取り下げを窓口へ頼み、結果を端末の写しへ反映する。
  Future<String> _finishWithdraw(
    _Session session,
    HubApi api,
    _Unsent unsent,
  ) async {
    final result = await api.withdraw(
      session.location.identity,
      unsent.id,
      digest(unsent.raw!),
    );
    if (result == 'withdrawn' || result == 'missing') {
      await _forget(session, unsent.id);
      return 'withdrawn';
    }
    // 受け付けが始まっていた・内容が変わっていた。届いているので、控えは次に受け取った記録と入れ替える。
    await _keep(session, unsent..sent = true);
    return result;
  }

  /// 取り下げなかった依頼を、送った・送るのを待つ依頼へ戻す。
  Future<void> _keep(_Session session, _Unsent unsent) async {
    unsent.withdrawing = false;
    session.unsent[unsent.id] = unsent;
    await (await _files).write(session.outbox(unsent.id), unsent.encode());
    _publish(session);
  }

  /// 取り下げた依頼を、控えと写しの両方から消す。写しを先に消す（控えだけ消えて、写しから戻って見えないように）。
  Future<void> _forget(_Session session, String requestId) async {
    final files = await _files,
        mirror = session.mirror,
        path = 'Input/$requestId.md';
    if (mirror != null && mirror.files.remove(path) != null) {
      mirror.hashes.remove(path);
      await files.write('${session.folder}/mirror.json', mirror.encode());
    }
    await files.delete(session.outbox(requestId));
    session.unsent.remove(requestId);
    _publish(session);
  }

  // ---- サンプル ----
  Future<Map<String, String>> _sample() async => Map<String, String>.from(
    jsonDecode(
          await (await _files).read('sample.json') ??
              (throw StateError('サンプルを開き直してください。')),
        )
        as Map,
  );

  @override
  Future<VaultLocation> sampleVault(Map<String, String> files) async {
    final local = await _files;
    if (await local.read('sample.json') == null) {
      await local.write('sample.json', jsonEncode(files));
    }
    return const VaultLocation('sample', '架空サンプル');
  }

  // ---- 端末の状態ファイル ----
  static String _state(String name) {
    if (!CaptureService.nonJournalStates.contains(name) &&
        !_stateName.hasMatch(name)) {
      throw const FormatException('状態ファイルの名前が正しくありません。');
    }
    return 'state/$name';
  }

  @override
  Future<String?> readState(String name) async =>
      (await _files).read(_state(name));

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (utf8.encode(raw).length > _stateLimit) {
      throw const FormatException('状態ファイルが大きすぎます。');
    }
    await (await _files).write(_state(name), raw, exclusive: exclusive);
  }

  @override
  Future<List<String>> listJournals() async => [
    for (final name in await (await _files).list('state'))
      if (!CaptureService.nonJournalStates.contains(name)) name,
  ];
}
