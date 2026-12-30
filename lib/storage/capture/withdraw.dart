part of '../capture_service.dart';

/// 取り下げようとした依頼を、Mac miniが既に受け取っていた（受付を始めているときを含む）。
class RequestTakenError extends StateError {
  RequestTakenError([super.message = text]);
  static const text =
      'Mac miniが既に受け取っているため、取り消せません。逆の操作（編集・元に戻すなど）をしてください。';
}

/// 取り下げを頼んだが、行われたかどうかを確かめられなかった（返事が届かなかったなど）。依頼は、後で消えたと分かることがある。
/// [cause]は、確かめられなかった理由（元の失敗）。
class WithdrawUnsureError extends StateError {
  WithdrawUnsureError(this.cause) : super('取り消せたか確かめられません。');
  final Object cause;
}

/// この端末が取り下げた（Inputから消した）依頼。受付の記録が後から同期されてきたら「間に合わなかった」と示すために、
/// しばらく端末のアプリ専用領域（`withdrawn.json`）に残す。Vaultには書かない。
class WithdrawnRequest {
  const WithdrawnRequest({
    required this.requestId,
    required this.operationId,
    required this.rootHash,
    required this.title,
    required this.at,
  });
  final String requestId, operationId, rootHash, title;

  /// 取り下げた日時。
  final DateTime at;

  /// 残す題名は200字まで（サロゲートペアを分けない）。
  static String clip(String title) => title.runes.length > 200
      ? String.fromCharCodes(title.runes.take(200))
      : title;

  Map<String, Object> toJson() => {
    'requestId': requestId,
    'operationId': operationId,
    'rootHash': rootHash,
    'title': title,
    'at': at.toUtc().toIso8601String(),
  };

  static WithdrawnRequest? fromJson(Object? value) {
    if (value
        case {
          'requestId': final String requestId,
          'operationId': final String operationId,
          'rootHash': final String rootHash,
          'title': final String title,
          'at': final String at,
        }
        when RegExp(r'^REQ-[a-f0-9]{32}$').hasMatch(requestId) &&
            requestId == 'REQ-${operationId.replaceAll('-', '')}' &&
            RegExp(r'^[a-f0-9]{64}$').hasMatch(rootHash) &&
            DateTime.tryParse(at) != null) {
      return WithdrawnRequest(
        requestId: requestId,
        operationId: operationId,
        rootHash: rootHash,
        title: clip(title),
        at: DateTime.parse(at),
      );
    }
    return null;
  }
}

/// 取り下げた依頼を残す件数と日数。受付の記録が同期されてくるまでの間だけ使う。
const withdrawnKeep = 50, withdrawnKeepDays = 30;

/// 受け付ける前の依頼の取り下げと、取り下げた依頼の記録（`withdrawn.json`）。
extension CaptureServiceWithdraw on CaptureService {
  Future<List<WithdrawnRequest>> _readWithdrawn() async {
    final raw = await access.readState('withdrawn.json');
    if (raw == null) return [];
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['version'] != 1 || j['items'] is! List) return [];
      return [
        for (final v in j['items'] as List) ?WithdrawnRequest.fromJson(v),
      ];
    } catch (_) {
      // 読めなければ空として扱う（取り下げた依頼の「間に合わなかった」の判定ができないだけ）。
      return [];
    }
  }

  Future<void> _writeWithdrawn(List<WithdrawnRequest> items) async {
    final since = DateTime.now().subtract(
      const Duration(days: withdrawnKeepDays),
    );
    final kept = items.where((i) => i.at.isAfter(since)).toList();
    final tail = kept.length > withdrawnKeep
        ? kept.sublist(kept.length - withdrawnKeep)
        : kept;
    await access.writeState(
      'withdrawn.json',
      jsonEncode({
        'version': 1,
        'items': [for (final i in tail) i.toJson()],
      }),
    );
  }

  /// このVaultでこの端末が取り下げた依頼（古い順）。
  Future<List<WithdrawnRequest>> withdrawn() => _serial(() async {
    final root = digest(location.identity),
        since = DateTime.now().subtract(
          const Duration(days: withdrawnKeepDays),
        );
    return [
      for (final i in await _readWithdrawn())
        if (i.rootHash == root && i.at.isAfter(since)) i,
    ];
  });

  /// この端末が保存した、まだ受け付けられていない依頼を取り下げる（Inputの依頼と、添えたファイルを消す）。
  /// 保存を確かめた依頼（journalがsaved）で、ファイルが保存したときのままのときだけ消す。
  /// 受け付けの記録がないことは呼び出し側が読み直して確かめる。同期の行き違いでMac miniが先に受け付けることはあり得る。
  /// 消えたかどうかを確かめられなければ[WithdrawUnsureError]を投げる。
  /// 戻り値は`withdrawn`（消した）か`missing`（既にファイルがなかった）。
  Future<String> withdraw(String operationId, String title) =>
      _withdraw(operationId, title, false);

  /// 本人が取り消した依頼を取り下げる。書き直した依頼を消せなかったら、「取り消し中」のまま残す（取り消したことを忘れると、次の読み込みで
  /// 前の依頼が片付き、取り消し直したときに両方が消える）。
  Future<String> withdrawAsked(String operationId, String title) =>
      _withdraw(operationId, title, true);

  Future<String> _withdraw(String operationId, String title, bool asked) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId)) {
          throw const FormatException('操作IDが不正です。');
        }
        final j = await _journal('$operationId.json');
        if (j['rootHash'] != digest(location.identity)) {
          throw StateError('この依頼は別のVaultに属しています。');
        }
        if (j['state'] != 'saved') {
          throw StateError('保存を確かめていない依頼は取り消せません。先に「反映待ち」で確かめてください。');
        }
        final requestId = j['requestId'] as String;
        final items = await _readWithdrawn();
        // 取り下げを残した後に止まった（ファイルが残った）ときは、残した記録のまま消し直す。
        final again = items.any((i) => i.requestId == requestId);
        if (!again) {
          // 先に取り下げたことを残す（消した後に止まっても、同じ操作IDで保存し直さないように）。
          await _writeWithdrawn([
            ...items,
            WithdrawnRequest(
              requestId: requestId,
              operationId: operationId,
              rootHash: j['rootHash'] as String,
              title: WithdrawnRequest.clip(title),
              at: DateTime.now().toUtc(),
            ),
          ]);
        }
        // 書き直した依頼を取り下げたら、前の依頼を消す続きもやめる（両方が消えて、書いた文がどこにも残らなくなるため）。消せたと
        // 分かる前に外すと、消せなかったときに、書き直して送ったことを忘れる。
        Future<void> unmark() async {
          final marked = {
            for (final mark in CaptureService._rewriteMarks) ?j.remove(mark),
          };
          if (marked.isEmpty) return;
          try {
            await access.writeState('$operationId.json', jsonEncode(j));
          } catch (_) {
            /* 残っても、取り下げの記録があるので続きは行わない。 */
          }
        }

        // 消せなくても、取り下げの記録を残すか。
        final keep = asked && CaptureService._marked(j, 'replaces').isNotEmpty;

        // 消さなかったことにする。
        Future<void> forget() async {
          if (again) return;
          try {
            await _writeWithdrawn(items);
          } catch (_) {
            /* 残っても、同じ依頼を保存し直さないだけ。 */
          }
        }

        final String result;
        try {
          result = await access.withdrawRequest(
            location,
            requestId,
            j['rawHash'] as String,
          );
        } catch (error, stack) {
          // 消せたかどうか分からない（消した後に失敗した・結果が届かなかった）。ファイルが保存したときのまま残っていれば
          // 取り下げの記録を外し、消えていれば取り下げたものとして扱う。確かめられなければ記録を残す（「取り消し中」から取り消し直せる）。
          String? raw;
          var known = false;
          try {
            raw = await access.readRequest(location, requestId);
            known = true;
          } catch (_) {
            /* 確かめられないので記録を残す。 */
          }
          if (known && raw == null) {
            await unmark();
            return 'withdrawn';
          }
          if (known && !keep && digest(raw!) == j['rawHash']) await forget();
          Error.throwWithStackTrace(
            known ? error : WithdrawUnsureError(error),
            stack,
          );
        }
        if (result == 'changed') {
          await forget();
          throw StateError('依頼のファイルが保存したときと変わっているため、取り消しませんでした。');
        }
        if (result == 'started') {
          await forget();
          throw RequestTakenError('Mac miniが既にこの依頼の受付を始めているため、取り消しませんでした。受付の記録が届いたら、逆の操作（編集・元に戻すなど）をしてください。');
        }
        await unmark();
        return result;
      });
}
