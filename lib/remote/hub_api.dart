import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../core/models.dart' show digest;

/// 窓口とのやり取りの失敗。[message]は本人向けの説明で、合鍵や記録の本文を含めない。
class HubApiException extends StateError {
  HubApiException(super.message, [this.failure = HubFailure.failed]);
  final HubFailure failure;
}

/// 失敗したときに、頼んだことが窓口で行われた可能性があるかと、続けて試す意味があるか。
enum HubFailure {
  /// つなぐ前に失敗した。または、窓口が何もせずに断った（合鍵・Vaultの違い・処理中など）。行われていない。
  notDone,

  /// 返事が届かなかった。行われたかもしれない。
  lost,

  /// 窓口が失敗と答えた・読めない返事だった。行われたかもしれない。ほかの要求はできるかもしれない。
  failed,

  /// 窓口が依頼そのものを断った。送り直しても受け付けられない。
  refused;

  bool get maybeDone => this == lost || this == failed;
}

/// 窓口が返す、Vaultの印と名前。
class HubInfo {
  const HubInfo(this.vaultId, this.name);
  final String vaultId, name;
}

/// 前回の写しからの差分。[digest]は、当てた後の全体の指紋（[snapshotDigest]と同じ計算）。
class HubDelta {
  const HubDelta({
    required this.vaultId,
    required this.files,
    required this.removed,
    required this.digest,
    required this.warnings,
    required this.recognized,
  });
  final String vaultId;
  final Map<String, String> files;
  final List<String> removed, warnings;
  final String digest;
  final bool recognized;
}

/// 記録の一覧の指紋。本体の`snapshotDigest`と同じ計算。
String snapshotDigest(Map<String, String> hashes) => digest(
  ([
    for (final MapEntry(:key, :value) in hashes.entries) '$key\u0000$value',
  ]..sort()).join('\n'),
);

/// Mac miniの窓口（本体の`ctx app-server`）との約束。テストでは偽物に差し替える。
/// [vaultId]は、つないだVaultの印。窓口のVaultが違えば、窓口は何もせずに断る。
abstract class HubApi {
  Future<HubInfo> info();
  Future<HubDelta> snapshot(
    String vaultId,
    Map<String, String> known,
    List<String> skip,
  );

  /// 依頼を1件置く。同じ内容がもう届いていれば成功とみなす。
  Future<void> send(String vaultId, String requestId, String raw);

  /// 取り下げる。結果の語は`VaultAccess.withdrawRequest`と同じ。
  Future<String> withdraw(String vaultId, String requestId, String sha256);
}

/// 本人が入れた窓口のURLを確かめて整える。使えなければFormatException。
/// 合鍵と記録を平文で流さないよう、httpsだけを受け付ける（同じ端末の中のhttpは、開発の確認用に認める）。
Uri parseHubUrl(String text) {
  final trimmed = text.trim();
  final uri = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  if (uri == null || uri.host.isEmpty) {
    throw const FormatException(
      'URLを確かめてください（例: https://mac-mini.example.ts.net）。',
    );
  }
  final loopback = const {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
    throw const FormatException('httpsで始まるURLを入れてください。');
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const FormatException('URLには、?や#の後ろ・ユーザー名を含めないでください。');
  }
  return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
}

/// 合鍵の形の問題。なければnull。
String? hubTokenProblem(String token) =>
    RegExp(r'^[A-Za-z0-9_-]{20,200}$').hasMatch(token)
    ? null
    : token.isEmpty
    ? '合鍵を入れてください。'
    : '合鍵の形が違います。Mac miniで表示された1行を、そのまま貼り付けてください。';

class HttpHubApi implements HubApi {
  HttpHubApi(
    this.base,
    this.token, {
    this.connectTimeout = const Duration(seconds: 6),
    this.replyTimeout = const Duration(seconds: 30),
  });
  final Uri base;
  final String token;
  final Duration connectTimeout, replyTimeout;

  /// 本体の読取の上限（合計64MiB）を、JSONの逃がし文字の分だけ広げた値。
  static const maxReply = 160 * 1024 * 1024;
  static const _version = 1;

  @override
  Future<HubInfo> info() async {
    final j = await _call('GET', '/v1/info');
    if (j case {
      'vault_id': final String id,
      'name': final String name,
    } when _vaultId.hasMatch(id)) {
      return HubInfo(id, name.isEmpty ? 'Mac mini' : name);
    }
    throw _malformed();
  }

  @override
  Future<HubDelta> snapshot(
    String vaultId,
    Map<String, String> known,
    List<String> skip,
  ) async {
    final j = await _call(
      'POST',
      '/v1/snapshot',
      vaultId: vaultId,
      body: utf8.encode(jsonEncode({'skip': skip, 'known': known})),
      type: 'application/json',
    );
    try {
      return HubDelta(
        vaultId: j['vault_id'] as String,
        files: Map<String, String>.from(j['files'] as Map),
        removed: List<String>.from(j['removed'] as List),
        digest: j['digest'] as String,
        warnings: List<String>.from(j['warnings'] as List),
        recognized: j['recognized'] as bool,
      );
    } on TypeError {
      throw _malformed();
    }
  }

  @override
  Future<void> send(String vaultId, String requestId, String raw) async {
    final j = await _call(
      'PUT',
      '/v1/requests/$requestId',
      vaultId: vaultId,
      body: utf8.encode(raw),
      type: 'text/markdown; charset=utf-8',
    );
    if (!const {'created', 'same', 'accepted'}.contains(j['result'])) {
      throw _malformed();
    }
  }

  @override
  Future<String> withdraw(
    String vaultId,
    String requestId,
    String sha256,
  ) async {
    final result = (await _call(
      'DELETE',
      '/v1/requests/$requestId?sha256=$sha256',
      vaultId: vaultId,
    ))['result'];
    if (!const {
      'withdrawn',
      'missing',
      'changed',
      'started',
    }.contains(result)) {
      throw _malformed();
    }
    return result as String;
  }

  static final _vaultId = RegExp(r'^VLT-[a-f0-9]{32}$');
  static HubApiException _malformed() =>
      HubApiException('Mac miniの窓口の返事を読めません。URLと、本体・アプリの版を確かめてください。');

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    String? vaultId,
    List<int>? body,
    String? type,
  }) async {
    final client = HttpClient()..connectionTimeout = connectTimeout;
    try {
      final HttpClientRequest request;
      try {
        request = await client
            .openUrl(method, Uri.parse('$base$path'))
            .timeout(connectTimeout + const Duration(seconds: 2));
      } on HandshakeException {
        throw HubApiException(
          'Mac miniとの暗号化された接続を確かめられません。URLを確かめてください。',
          HubFailure.notDone,
        );
      } catch (_) {
        throw HubApiException(
          'Mac miniにつながりません。この端末とMac miniのTailscaleが動いているか確かめてください。',
          HubFailure.notDone,
        );
      }
      // 合鍵を別の宛先へ渡さないよう、転送には従わない。
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      if (vaultId != null) request.headers.set('x-context-hub-vault', vaultId);
      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, type!);
        request.contentLength = body.length;
        request.add(body);
      }
      final (status, bytes) = await _reply(request);
      return _parse(status, bytes);
    } on HubApiException {
      rethrow;
    } catch (_) {
      throw HubApiException(
        'Mac miniとの通信が途中で切れました。少し待ってから、もう一度試してください。',
        HubFailure.lost,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<(int, List<int>)> _reply(HttpClientRequest request) async {
    // 記録が多いと受け取り終えるまで長くかかるので、全体ではなく、届かない間の長さで区切る。
    final response = await request.close().timeout(replyTimeout);
    final out = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(replyTimeout)) {
      out.add(chunk);
      if (out.length > maxReply) throw _malformed();
    }
    return (response.statusCode, out.takeBytes());
  }

  static Map<String, dynamic> _parse(int status, List<int> bytes) {
    Object? j;
    try {
      j = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      j = null;
    }
    if (status == 200 || status == 201) {
      if (j is! Map<String, dynamic>) throw _malformed();
      if (j['api'] != _version) {
        throw HubApiException('Mac miniの窓口の版が、このアプリと合いません。本体とアプリを更新してください。');
      }
      return j;
    }
    // 窓口の返事の形でなければ、途中の中継などの返事。送り直せばよい失敗として扱う。
    final code = j is Map ? j['error'] : null;
    throw switch ((status, code)) {
      (401, 'unauthorized') => HubApiException(
        '合鍵が違います。Mac miniで合鍵を作り直したときは、設定の「Mac miniにつなぐ」で入れ直してください。',
        HubFailure.notDone,
      ),
      (409, 'other_vault') => HubApiException(
        'つないだ先が、前と別のVaultです。設定の「Mac miniにつなぐ」からつなぎ直してください。',
        HubFailure.notDone,
      ),
      (503, 'not_ready') => HubApiException(
        'Mac miniに合鍵がまだありません。Mac miniで ctx app-server token を実行してください。',
        HubFailure.notDone,
      ),
      (503, 'vault_changed') => HubApiException(
        'Mac miniのVaultの場所が、合鍵を作ったときと違います。Mac miniで合鍵を作り直して、つなぎ直してください。',
        HubFailure.notDone,
      ),
      (503, 'vault_unreadable') => HubApiException(
        'Mac miniがVaultのフォルダーを読めません。Mac miniを確かめてください。',
        HubFailure.notDone,
      ),
      (503, 'busy') => HubApiException(
        'Mac miniが処理中です。少し待ってから、もう一度試してください。',
        HubFailure.notDone,
      ),
      (409, 'conflict') => HubApiException(
        '同じ受付IDの別の依頼が、Mac miniにあります。',
        HubFailure.refused,
      ),
      (400, 'invalid') => HubApiException(
        'Mac miniの窓口が、依頼の形を受け付けませんでした。',
        HubFailure.refused,
      ),
      (413, 'too_large') => HubApiException(
        '依頼が大きすぎます。',
        HubFailure.refused,
      ),
      (500, 'failed') => HubApiException(
        'Mac miniの窓口で処理できませんでした。Mac miniの窓口の記録を確かめてください。',
      ),
      _ => HubApiException(
        'Mac miniの窓口につながりません（応答 $status）。URLと、窓口が動いているかを確かめてください。',
      ),
    };
  }
}
