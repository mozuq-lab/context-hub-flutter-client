part of '../review_candidates.dart';

class ReviewCandidate {
  ReviewCandidate(
    this.data, {
    String? status,
    List<String>? warnings,
    bool? reflected,
    this.staleReject = false,
  }) : status = status ?? data['status'] as String,
       warnings = warnings ?? List<String>.from(data['warnings'] as List),
       reflected = reflected ?? data['reflected'] as bool;
  final Map<String, dynamic> data;
  final String status;
  final List<String> warnings;
  final bool reflected;

  /// 本体が古くなった候補の却下に対応している（intake-featuresの`review_rejects`）。
  final bool staleReject;

  /// 一覧にはあるが、候補の記録がこの端末にそろっていないので、操作できないもの（[warnings]に[unsyncedWarning]が付く）。
  bool get unsynced =>
      status == 'unavailable' && data['status'] != 'unavailable';
  static const unsyncedWarning =
      'この候補の記録がそろっていません（同期の途中か、後から変わったのかもしれません）。同期の後に読み直してください。';
  bool get retired => data['retired'] == true;
  bool get retirable =>
      status == 'approved' &&
      reflected &&
      !retired &&
      kind != 'project' &&
      targetPath != null &&
      dependencies[targetPath] is String;
  // 形の違う値（手で書き換えた一覧など）で画面を止めないよう、文字列のときだけ使う。
  String? get retiredAt => switch (data['retiredAt']) {
    final String at => at,
    _ => null,
  };

  /// 外した答えを取り消したか。同じ中身の候補が、新しいID（[undoneAs]）で、もう一度並ぶ。
  bool get undone => data['undoneAt'] is String;
  String? get undoneAs => switch (data['undoneAs']) {
    final String id => id,
    _ => null,
  };

  /// 前に外して、元に戻した候補か。
  bool get broughtBack => data['undoOf'] is String;

  /// 採用した方針（判断・好み）の見直しの状態。本体が付けた値で、古い本体・参考知識・形式が読めないときはnull。
  PolicyReviewState? get policyReview =>
      PolicyReviewState.parse(data['policyReview']);

  /// 「まだ有効」と確かめられる方針。反映済みで有効なものだけ（本体は内容のhashで確かめる）。
  bool get keepable =>
      retirable &&
      (kind == 'decision' || kind == 'preference') &&
      policyReview != null;

  AdoptionTarget? get adoptedTarget => data['adoptedTarget'] is Map
      ? AdoptionTarget.fromJson(
          Map<String, dynamic>.from(data['adoptedTarget'] as Map),
        )
      : null;
  AdoptionTarget? get suggestedTarget => data['suggestedTarget'] is Map
      ? AdoptionTarget.fromJson(
          Map<String, dynamic>.from(data['suggestedTarget'] as Map),
        )
      : null;
  List<Map<String, dynamic>> get projectSuggestions =>
      (data['projectSuggestions'] as List? ?? [])
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
  String get id => data['id'] as String;
  String get kind => data['kind'] as String;
  String get path => data['path'] as String;
  String get title => data['title'] as String;
  String get claim => data['claim'] as String;
  String get rationale => data['rationale'] as String;
  String get candidateHash => data['candidateHash'] as String;
  String? get confirmationToken => data['confirmationToken'] as String?;
  String? get supersedes => data['supersedes'] as String?;
  String? get targetPath => data['targetPath'] as String?;
  String? get decisionId => data['decisionId'] as String?;
  String? get generatedAt => data['generatedAt'] as String?;
  List<String> get aliases =>
      List<String>.from(data['aliases'] as List? ?? const []);
  List<String> get keywords =>
      List<String>.from(data['keywords'] as List? ?? const []);
  List<String> get inputIds => List<String>.from(data['inputIds'] as List);

  /// プロジェクト案だけ。同じ対象を指す確認待ちの案をまとめたとき、まとめられた側の案に付く代表の案のID。
  String? get duplicateOf => data['duplicateOf'] as String?;

  /// プロジェクト案だけ。代表の案に付く、まとめた案のID。判断済みの案では、同じ判断としてまとめた案のID。
  List<String> get duplicates =>
      List<String>.from(data['duplicates'] as List? ?? const []);

  /// 確認待ちの方針の候補だけ。本体がほぼ同じ内容として代表の候補へまとめた候補に付く、代表の候補のID。対応前の本体ではnull。
  String? get foldedInto => data['foldedInto'] as String?;

  /// 確認待ちの方針の候補だけ。代表の候補に付く、まとめた候補のIDと、AIが同じことと判定したまとめか（falseなら同じ文面）。
  List<({String id, bool ai})> get folded => [
    for (final f in data['folded'] as List? ?? const [])
      if (f is Map && f['id'] is String) (id: f['id'] as String, ai: f['source'] == 'ai'),
  ];

  /// プロジェクト案だけ。代表の案とまとめて判断された案に付く、代表の案のID。
  String? get coveredBy => data['coveredBy'] as String?;

  /// 確認待ちのプロジェクト案だけ。本体が、この案と同じ対象を指すと見なした、既にあるプロジェクトのID。
  /// 採用すると別のプロジェクトになるので、同じものかを本人が確かめる。対応前の本体では空。
  List<String> get similarProjects => status == 'pending'
      ? List<String>.from(data['similarProjects'] as List? ?? const [])
      : const [];
  Map<String, dynamic> get dependencies =>
      Map<String, dynamic>.from(data['dependencies'] as Map);
  bool get actionable => status == 'pending';

  /// 却下できる。確認待ちの候補と、古くなった候補（元のメモの訂正・同じ名前のプロジェクトなどで採用できないもの）。
  /// プロジェクト案は、本人が確かめた内容と結び付ける確認情報がそろっているときだけ。
  bool get rejectable =>
      actionable ||
      (status == 'stale' &&
          staleReject &&
          (kind != 'project' ||
              RegExp(r'^[a-f0-9]{64}$').hasMatch(confirmationToken ?? '')));
  String get label => switch (kind) {
    'project' => 'プロジェクト案',
    'knowledge' => '知識',
    'decision' => '方針',
    'preference' => '好み',
    _ => '要確認',
  };
}
