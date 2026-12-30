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
  });

  /// 最後に記録を受け取れた時刻。まだ受け取っていなければnull。
  final DateTime? contactAt;

  /// つながらない理由。最後のやり取りがうまくいっていればnull。
  final String? problem;

  /// まだMac miniへ届いていない依頼の数と、そのうち送り直しても受け付けられないものの数・理由。
  final int unsent, refused;
  final String? refusal;

  @override
  bool operator ==(Object other) =>
      other is RemoteStatus &&
      other.contactAt == contactAt &&
      other.problem == problem &&
      other.unsent == unsent &&
      other.refused == refused &&
      other.refusal == refusal;
  @override
  int get hashCode => Object.hash(contactAt, problem, unsent, refused, refusal);
}

/// Vaultのフォルダーを開けない端末（iPad）で、Mac miniの窓口につなぐ操作。
abstract interface class RemoteVault {
  ValueListenable<RemoteStatus> get status;

  /// 窓口を確かめて、つなぐ先を返す。[token]が空なら、前に入れた合鍵を使う。Vaultは変えない。
  Future<VaultLocation> connect(String url, String token);

  /// 読み込みで、窓口に聞かずに端末の写しをそのまま返したか（起動した直後の1回）。
  bool takeOpenedFromCopy();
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
  _Unsent(this.id, this.raw, this.at, {this.attempted = false, this.refusal});
  final String id;

  /// 依頼の本文。端末に残したものを読めなければnull（送らず、消しもしない）。
  final String? raw;
  final DateTime at;

  /// Mac miniへ届いた可能性があるか。届いていないと分かっている間だけ、端末の中だけで取り下げられる。
  bool attempted;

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
        refusal: j['refusal'] as String?,
      );
    } catch (_) {
      return _Unsent(
        id,
        null,
        DateTime.fromMillisecondsSinceEpoch(0),
        attempted: true,
        refusal: '端末に残した依頼を読めません。',
      );
    }
  }

  String encode() => jsonEncode({
    'version': 1,
    'raw': raw,
    'at': at.toUtc().toIso8601String(),
    'attempted': attempted,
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
    final key = typed.isEmpty ? await this.token.read() ?? '' : typed;
    if (hubTokenProblem(key) case final problem?) throw StateError(problem);
    final info = await _api(uri, key).info();
    if (typed.isNotEmpty) await this.token.write(typed);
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
      session.unsent[id] = _Unsent.parse(
        id,
        await files.read(session.outbox(id)) ?? '',
      );
    }
    _session = session;
    _publish(session);
    return session;
  }

  void _publish(_Session session) {
    if (!identical(session, _session)) return;
    final waiting = session.unsent.values.where((u) => !u.sent),
        refused = waiting.where((u) => u.refusal != null);
    _status.value = RemoteStatus(
      contactAt: session.contactAt,
      problem: session.problem,
      unsent: waiting.length,
      refused: refused.length,
      refusal: refused.firstOrNull?.refusal,
    );
  }

  Future<HubApi> _apiFor(_Session session) async {
    final key = await token.read();
    if (key == null) {
      throw HubApiException(
        '合鍵が端末にありません。設定の「Mac miniにつなぐ」で入れ直してください。',
        sent: false,
      );
    }
    return _api(Uri.parse(session.location.handle), key);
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
      await _flush(session, api);
      final arrived = [
        for (final u in session.unsent.values)
          if (u.sent) u,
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
        ..problem = null;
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
      base?.hashes ?? const {},
      snapshotSkippedPaths,
    );
    if (delta.vaultId != session.location.identity) {
      throw HubApiException(
        'つないだ先が、前と別のVaultです。設定の「Mac miniにつなぐ」からつなぎ直してください。',
      );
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
  /// 未送信の依頼を、保存した順に送る。通信の失敗は投げ、断られた依頼は理由を残して次へ進む。
  Future<void> _flush(_Session session, HubApi api) async {
    final files = await _files;
    final queue =
        [
          for (final u in session.unsent.values)
            if (!u.sent && u.refusal == null && u.raw != null) u,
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
        await api.send(u.id, u.raw!);
        u.sent = true;
        session.problem = null;
      } on HubApiException catch (error) {
        if (error.refused) {
          u.refusal = error.message;
          await files.write(session.outbox(u.id), u.encode());
          continue;
        }
        if (!error.sent && !before) {
          u.attempted = false;
          await files.write(session.outbox(u.id), u.encode());
        }
        rethrow;
      }
    }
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
    if (session.unsent.values.every((u) => u.sent || u.refusal != null)) return;
    try {
      await _flush(session, await _apiFor(session));
      session.failedAt = null;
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
      return unsent.raw ?? (throw StateError('端末に残した依頼を読めません。'));
    }
    return session.mirror?.files[path];
  }

  // ---- 取り下げる ----
  @override
  Future<String> withdrawRequest(
    VaultLocation location,
    String requestId,
    String expectedSha256,
  ) async {
    if (!_requestId.hasMatch(requestId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha256)) {
      throw const FormatException('取り下げる依頼を確かめられません。');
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
      final unsent = session.unsent[requestId];
      if (unsent != null && unsent.raw == null) {
        throw StateError('端末に残した依頼を読めません。');
      }
      if (unsent != null && digest(unsent.raw!) != expectedSha256) {
        return 'changed';
      }
      var result = 'withdrawn';
      // まだ届いていない（窓口が受け付けなかったものを含む）依頼は、端末の中だけで取り下げる。
      if (unsent == null || (unsent.attempted && unsent.refusal == null)) {
        try {
          result = await (await _apiFor(
            session,
          )).withdraw(requestId, expectedSha256);
        } catch (error) {
          _failed(session, error);
          rethrow;
        }
        if (result != 'withdrawn' && result != 'missing') return result;
      }
      if (unsent != null) {
        await files.delete(session.outbox(requestId));
        session.unsent.remove(requestId);
        result = 'withdrawn';
      }
      final mirror = session.mirror;
      if (mirror != null && mirror.files.remove(path) != null) {
        mirror.hashes.remove(path);
        // 残せなくても、次に受け取った記録で直る。
        await files
            .write('${session.folder}/mirror.json', mirror.encode())
            .catchError((Object _) {});
      }
      _publish(session);
      return result;
    });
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
