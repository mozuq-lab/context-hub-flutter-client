import 'dart:convert';

import 'models.dart';
import 'parser.dart';
import 'intake_features.dart';

part 'review_candidates/targets.dart';
part 'review_candidates/candidate.dart';
part 'review_candidates/index.dart';
part 'review_candidates/requests.dart';
part 'review_candidates/groups.dart';

/// 確認待ちの候補（本体の`90_system/review/index.json`）と、保存済みの判断の依頼を読み取る。
///
/// このクラスはフィールド（遅延して求める値を含む）・コンストラクター・静的メンバーだけを持ち、読み取りの中身は
/// `review_candidates/`の`part`ファイルに役目ごとの拡張として置く（`index.dart`: 一覧の読み取りと取り出し、
/// `requests.dart`: 依頼の照合、`groups.dart`: 同じ対象の案の組と名前の重なり）。
class ReviewRepository {
  /// 確認待ち一覧のプロジェクトのうち、定義が未同期か変わっているものを「使う場所」から外したときの注意。
  static const projectsStaleWarning =
      '一部のプロジェクトの定義が、まだ届いていないか、候補の一覧を作った後に変わっています。そのプロジェクトは、まだ「使う場所」に選べません。Mac miniが次に一覧を作り直すと、選べるようになります。';

  ReviewRepository(this.snapshot) {
    _readIndex();
  }

  final List<Map<String, dynamic>> projects = [];
  final List<ReviewCandidate> items = [];
  final List<String> warnings = [];
  final VaultSnapshot snapshot;

  /// 候補を欠けずに読めているか。一覧や根拠が未同期だと、候補が「確認」から消えて見える。
  /// 「使う場所」に選べないプロジェクトがあるだけ（[projectsStaleWarning]）なら、候補は欠けていない。
  late final bool complete =
      warnings.every((w) => w == projectsStaleWarning) &&
      // 一覧では判断できる候補が、この端末では根拠の未同期などで操作できなくなっていないか。
      !items.any(
        (c) => c.status == 'unavailable' && c.data['status'] != 'unavailable',
      );

  /// 一覧を本体が書き出した時刻。本体は1回の処理ごとに書き直すので、最後に反映された時刻として使える。読めなければnull。
  DateTime? generatedAt;

  /// 保存済みの適用停止・「まだ有効」の依頼（Input）のmeta。snapshotは変わらないので、1回だけ読む
  /// （方針の行ごとにInputを読み直すと、依頼のファイルが増えるほど画面の作り直しが遅くなる）。
  late final List<({String path, String raw, Map<String, dynamic> meta})>
  _policyRequests = [
    for (final e in snapshot.files.entries.where(
      (e) => e.key.startsWith('Input/') && e.key.endsWith('.md'),
    ))
      ?ReviewRepositoryRequests._policyRequest(e.key, e.value),
  ];

  /// 候補のID → 候補。読み込んだ後は変わらないので、1回だけ作る。
  late final Map<String, ReviewCandidate> _byId = {
    for (final i in items) i.id: i,
  };

  /// 保存済みの採用・却下の依頼（Input）。snapshotは変わらないので、1回だけ読む。
  late final List<_DecisionRequest> _requests = [
    for (final e in snapshot.files.entries.where(
      (e) => e.key.startsWith('Input/') && e.key.endsWith('.md'),
    ))
      ?_DecisionRequest.read(e.key, e.value, snapshot),
  ];

  /// 候補のID → その候補そのものを対象にした依頼。
  late final Map<Object?, List<_DecisionRequest>> _own = () {
    final map = <Object?, List<_DecisionRequest>>{};
    for (final r in _requests) {
      (map[r.candidateId] ??= []).add(r);
    }
    return map;
  }();

  /// 候補のID → その候補を、代表の案とまとめて判断する依頼（cover_ids）。
  late final Map<Object?, List<_DecisionRequest>> _covering = () {
    final map = <Object?, List<_DecisionRequest>>{};
    for (final r in _requests) {
      for (final id in r.covers.keys) {
        (map[id] ??= []).add(r);
      }
    }
    return map;
  }();

  final Map<String, List<ReviewCandidate>> _groups = {};
  final Map<String, Set<String>> _names = {};

  /// 採用の依頼が反映を待っている、一覧では確認待ちのプロジェクト案（その案の名前と別名でプロジェクトができる）。
  /// ほかの案の採用にまとめられているだけの案は、名前がプロジェクトに加わらないので含めない。
  ///
  /// 一覧（index.json）に書かれた状態で見る。採用の判断記録だけが先に届いた案や、根拠が未同期の案は、
  /// この端末では操作できない案（unavailable）になる。それでも一覧が作り直されるまでは、名前か別名が同じ
  /// 残りの案が確認待ちとして並び続けるので、待つ理由から外さない。
  late final List<ReviewCandidate> _approving = [
    for (final c in items)
      if (c.kind == 'project' &&
          c.data['status'] == 'pending' &&
          (_own[c.id]?.any(
                (r) =>
                    !r.failed &&
                    r.approves &&
                    r.candidateHash == c.candidateHash,
              ) ??
              false))
        c,
  ];

  /// 反映を待っている、まとめた判断の依頼ごとの案（先頭が代表の案、続いてまとめた案）。
  late final List<List<ReviewCandidate>> _grouped = [
    for (final r in _requests)
      if (!r.failed && r.covers.isNotEmpty)
        if (_unchanged(r.candidateId, r.candidateHash) case final lead?)
          [lead, for (final e in r.covers.entries) ?_unchanged(e.key, e.value)],
  ];

  /// 確認待ちの一覧に並べる候補。代表の案にまとめた案と、代表の方針の候補にまとめた似た候補は、代表の行に含めて1件と数える。
  late final List<ReviewCandidate> pendingRows = List.unmodifiable(
    pending.where((i) => groupLead(i) == null && policyLead(i) == null),
  );
}
