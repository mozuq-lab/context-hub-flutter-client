part of '../review_candidates.dart';

class AdoptionTarget {
  AdoptionTarget.global()
    : scope = 'global',
      projectId = null,
      projectHash = null;
  AdoptionTarget.project(this.projectId, this.projectHash) : scope = 'project' {
    if (projectId == null ||
        !projectIdPattern.hasMatch(projectId!) ||
        projectHash == null ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(projectHash!)) {
      throw const FormatException('使う場所を読み取れません。');
    }
  }
  factory AdoptionTarget.fromJson(Map<String, dynamic> value) {
    if (value['scope'] == 'global' && value.length == 1) {
      return AdoptionTarget.global();
    }
    if (value['scope'] == 'project' && value.length == 3) {
      return AdoptionTarget.project(
        value['projectId'] as String?,
        value['projectHash'] as String?,
      );
    }
    throw const FormatException('使う場所を読み取れません。');
  }
  final String scope;
  final String? projectId, projectHash;
  Map<String, dynamic> toJson() => {
    'scope': scope,
    if (scope == 'project') 'projectId': projectId,
    if (scope == 'project') 'projectHash': projectHash,
  };
  Map<String, dynamic> get fields => {
    'scope': scope,
    if (scope == 'project') 'project_id': projectId,
    if (scope == 'project') 'project_hash': projectHash,
  };

  /// 使う場所の表示。プロジェクトは名前（[projectTitle]）で示し、名前が分からないときだけIDで示す。
  String label([String? projectTitle]) => scope == 'global'
      ? 'すべての作業（共通）'
      : 'プロジェクト: ${projectTitle ?? projectId}';
}

/// 1回の判断でまとめられるプロジェクト案の上限（本体のPROJECT_COVERS_MAXと同じ）。
const maxProposalCovers = 20;

/// 採用した方針の見直しの状態（本体の候補一覧のpolicyReview）。
class PolicyReviewState {
  const PolicyReviewState({
    required this.due,
    required this.since,
    required this.days,
    required this.reviewDays,
    this.confirmedAt,
  });
  final bool due;

  /// 採用か、最後に「まだ有効」と確かめた日時のうち新しい方。
  final DateTime since;
  final int days, reviewDays;
  final DateTime? confirmedAt;

  static PolicyReviewState? parse(Object? raw) {
    if (raw is! Map) return null;
    final due = raw['due'], days = raw['days'], reviewDays = raw['reviewDays'];
    final since = raw['since'] is String
        ? DateTime.tryParse(raw['since'] as String)
        : null;
    final confirmed = raw['confirmedAt'];
    final confirmedAt = confirmed is String
        ? DateTime.tryParse(confirmed)
        : null;
    if (due is! bool ||
        since == null ||
        days is! int ||
        days < 0 ||
        reviewDays is! int ||
        reviewDays < 1 ||
        (confirmed != null && confirmedAt == null)) {
      return null;
    }
    return PolicyReviewState(
      due: due,
      since: since,
      days: days,
      reviewDays: reviewDays,
      confirmedAt: confirmedAt,
    );
  }
}
