import 'dart:convert';
import 'models.dart' show digest;
import 'repository.dart';
import 'review_candidates.dart';

/// 本人の判断を待っているもののうち、端末の通知で知らせるもの。任せたAIからの質問、方針とプロジェクトの候補、コミット履歴の下書き、
/// 手で書き換えて止まったNOW。どれも「確認」の画面で片付ける。
///
/// 似ているアイデアの組と「片付いたかも」は数が増えやすく急がないため、数えない。
class AttentionItem {
  AttentionItem(this.kind, String id, {Iterable<String> members = const []})
    : key = _keyOf(kind, id),
      memberKeys = [for (final member in members) _keyOf(kind, member)];
  static String _keyOf(String kind, String id) =>
      digest('$kind:$id').substring(0, 12);

  /// question（AIからの質問）・candidate（候補）・draft（下書き）・conflict（止まったNOW）。
  final String kind;

  /// 端末に残す鍵。IDそのものではなく短いhashにして、設定ファイルの容量を抑える。
  final String key;

  /// この1件に含めて示しているもの（代表の案にまとめたプロジェクト案）の鍵。
  /// 代表の案がこの端末で読めなくなると、まとめた案は1件ずつ並ぶ。そのときに増えたものとして
  /// 知らせ直さないよう、まとめた案の鍵も一緒に残す。
  final List<String> memberKeys;
}

/// 通知に出す種類の順と呼び名。
const attentionKindLabels = {
  'question': 'AIからの質問',
  'candidate': '候補',
  'draft': 'コミット履歴の下書き',
  'conflict': '更新が止まったまとめ',
};

/// 読込済みの記録から、判断待ちの一覧を作る。
///
/// この端末から依頼済みで反映を待っているものは、もう判断が済んでいるので数えない。
List<AttentionItem> attentionItems(HubRepository repo) {
  final items = <AttentionItem>[];
  // 任せたAIからの質問は、答えるまでAIが進めないので先頭に置く。答えられる本体のときだけ数える。
  if (repo.intakeFeatures.questionAnswers) {
    for (final r in repo.waitingQuestions) {
      items.add(AttentionItem('question', r.item.question!.askId));
    }
  }
  // 同じ対象を指すプロジェクト案は、代表の案の1件として数える（一覧と同じ数え方）。
  for (final c in repo.review.pendingRows) {
    if (repo.review.requestIdFor(c.id) != null) continue;
    items.add(
      AttentionItem(
        'candidate',
        c.id,
        members: [for (final m in repo.review.groupMembers(c)) m.id],
      ),
    );
  }
  for (final p in repo.orderedProjects) {
    for (final d in p.drafts) {
      if (repo.draftRequestIdFor(d.id) != null) continue;
      items.add(AttentionItem('draft', d.id));
    }
    if (p.nowConflict != null && repo.conflictRequestIdFor(p.id) == null) {
      // 止まっている間に手で書き換え直しても、同じ判断待ちとして扱う（知らせ直さない）。
      items.add(AttentionItem('conflict', p.id));
    }
  }
  return items;
}

/// 判断待ちが欠けずに読めているか。
///
/// 同期の途中や読取の失敗では、候補・下書き・NOWが一時的に見えなくなる。
/// そのときに「片付いた」と扱うと、同期が済んだ後で同じものを増えたものとして知らせ直してしまう。
bool attentionComplete(HubRepository repo) =>
    repo.snapshot.recognized &&
    repo.warnings.isEmpty &&
    repo.review.warnings.isEmpty &&
    // 一覧では判断できる候補が、この端末では根拠の未同期などで操作できなくなっていないか。
    !repo.review.items.any(
      (c) => c.status == 'unavailable' && c.data['status'] != 'unavailable',
    );

/// 端末に残す鍵の上限。超える分は覚えず、増えたものとして扱わない。
const attentionMaxKeys = 400;

/// アプリを開いている間に出た（もう知らせなくてよい）判断待ちの記録。端末ごと・開いているVaultの分だけを持ち、Vaultには書かない。
class AttentionState {
  const AttentionState({
    this.identity,
    this.keys = const {},
    this.full = false,
  });

  /// 記録の対象のVault。別のVaultを開いたら記録を作り直す。
  final String? identity;
  final Set<String> keys;

  /// 上限を超えて覚えきれなかった。覚えていない鍵も、もう出たものとして扱う。
  final bool full;

  /// アプリを開いている間に一度も出ていないもの。通知の対象。
  List<AttentionItem> unknown(Iterable<AttentionItem> items) =>
      full ? const [] : items.where((i) => !keys.contains(i.key)).toList();

  /// 読み込んだ判断待ちを記録へ反映する。
  /// [prune]がfalse（判断待ちが欠けて見えているかもしれない）のときは、見つからない鍵を消さない。
  AttentionState sync(
    String identity,
    List<AttentionItem> items, {
    bool prune = true,
  }) {
    // 1件に含めて示しているものは、その1件と一緒に出たものとして覚える。
    final current = {
      for (final item in items) ...[item.key, ...item.memberKeys],
    };
    if (current.length > attentionMaxKeys) {
      return AttentionState(
        identity: identity,
        keys: (current.toList()..sort()).take(attentionMaxKeys).toSet(),
        full: true,
      );
    }
    // いま見つからない鍵は、古い順に、上限に収まる分だけ残す。
    final stale = this.identity != identity || prune
            ? const <String>[]
            : keys.where((k) => !current.contains(k)).toList(),
        room = attentionMaxKeys - current.length;
    return AttentionState(
      identity: identity,
      keys: {
        ...stale.skip(stale.length > room ? stale.length - room : 0),
        ...current,
      },
    );
  }

  Map<String, Object?> toJson() => {
    if (identity != null) 'vault': identity,
    // 前の版は、鍵ごとに画面で見たか（1）を残していた。前の版へ戻しても読めるよう、同じ形で書く。
    'keys': {for (final k in keys) k: 1},
    if (full) 'full': true,
  };

  /// 読めない値は記録なしとして扱う。
  static AttentionState fromJson(Object? value) {
    if (value is! Map || value['vault'] is! String || value['keys'] is! Map) {
      return const AttentionState();
    }
    return AttentionState(
      identity: value['vault'] as String,
      keys: (value['keys'] as Map).keys
          .whereType<String>()
          .where(RegExp(r'^[a-f0-9]{12}$').hasMatch)
          .take(attentionMaxKeys)
          .toSet(),
      full: value['full'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AttentionState &&
      other.identity == identity &&
      other.full == full &&
      other.keys.length == keys.length &&
      other.keys.containsAll(keys);
  @override
  int get hashCode => Object.hash(identity, full, keys.length);
}

/// 端末の設定ファイル（settings.json）の`attention`に残す内容。もう出た判断待ちの記録と、通知を使うかどうか。
class AttentionSettings {
  const AttentionSettings(this.state, this.notify, {this.due = false});
  final AttentionState state;

  /// アプリを閉じている間の「確認することが増えた」の通知を使う（Androidだけ）。
  final bool notify;

  /// アプリを閉じている間の期日の通知を使う（Androidだけ）。[notify]とは別に切り替える。
  final bool due;

  Map<String, Object?> toJson() => {
    ...state.toJson(),
    if (notify) 'notify': true,
    if (due) 'due': true,
  };

  /// 読めない値は、記録なし・通知なしとして扱う。
  static AttentionSettings fromJson(Object? value) => AttentionSettings(
    AttentionState.fromJson(value),
    value is Map && value['notify'] == true,
    due: value is Map && value['due'] == true,
  );
}

/// 端末の通知に出す内容。件数と種類だけで、候補やメモの本文は入れない。
class AttentionNotice {
  const AttentionNotice(this.key, this.title, this.text);

  /// 同じ内容を繰り返し通知しないための鍵。
  final String key;
  final String title, text;
}

/// 通知の文を作る。[items]はアプリを開いている間に出ていない判断待ち。空ならnull。
AttentionNotice? attentionNotice(List<AttentionItem> items) {
  if (items.isEmpty) return null;
  final keys = items.map((i) => i.key).toList()..sort();
  final parts = [
    for (final kind in attentionKindLabels.entries)
      if (items.where((i) => i.kind == kind.key).length case final n when n > 0)
        '${kind.value} $n件',
  ];
  return AttentionNotice(
    digest(jsonEncode(keys)).substring(0, 16),
    '確認することが${items.length}件増えています',
    '${parts.join(' · ')}（この端末に同期済みの内容）',
  );
}
