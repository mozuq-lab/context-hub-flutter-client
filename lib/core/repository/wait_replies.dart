part of '../repository.dart';

/// 連絡待ちの「返事が来たかも」（本体が`90_system/wait-replies.json`に書く一覧）の読み取りと、「違う」の依頼の反映。
extension HubRepositoryWaitReplies on HubRepository {
  /// 本体が書く一覧を読む。対応前の本体（`intake-features.json`の`wait_replies`がない）では読まない。
  /// 読めなければ問題として示し、候補を出さない。
  void _readWaitReplies() {
    if (intakeFeatures.waitRepliesMax == null) return;
    const path = waitRepliesPath;
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final read = parseWaitReplies(raw);
      if (read == null) {
        _noteNewer(path);
        return;
      }
      waitReplies = read;
    } catch (_) {
      waitReplies = const [];
      _problem(path);
    }
  }

  /// この項目に今出す「返事が来たかも」。一覧を書いた後で連絡待ちを外した・片付けた項目と、
  /// 「違う」を依頼済みの候補には出さない。[scope]はプロジェクトIDか[unassignedScope]。
  WaitReply? waitReplyFor(String scope, NowItemRef item) {
    // 本体と同じく、AIに任せた・頼まれた項目は対象外。一覧を作った後に印を付け直したら（頼んだ日が違えば）出さない。
    if (!item.waiting || item.resolved || item.delegated || item.promised) {
      return null;
    }
    for (final r in waitReplies) {
      if (r.scope == scope &&
          r.itemKey == item.key &&
          r.since == item.waitingSince &&
          waitReplyDismissRequestIdFor(scope, item.key, r.inputId) == null) {
        return r;
      }
    }
    return null;
  }

  /// 反映を待っている、この候補の「違う」の依頼。
  String? waitReplyDismissRequestIdFor(
    String scope,
    String itemKey,
    String inputId,
  ) => _outstandingWaitReplyDismissals['$scope/$itemKey/$inputId'];

  /// 「違う」の反映状況。本体の一覧からその候補が消えていれば反映済みとする。
  void _waitReplyDismissRequest(IntakeStatus item, Map<String, dynamic> m) {
    final scope = m['project_id'] as String,
        key = m['item_key'] as String,
        input = m['input_id'] as String;
    final shown = waitReplies.any(
      (r) => r.scope == scope && r.itemKey == key && r.inputId == input,
    );
    if (item.state == 'waiting' || (item.state == 'accepted' && shown)) {
      _outstandingWaitReplyDismissals['$scope/$key/$input'] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。「返事が来たかも」の一覧の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '「返事ではない」をMac miniが反映しました。';
    }
  }
}
