part of '../controller.dart';

/// プロジェクトの懸念（project-concerns）の依頼。
extension HubControllerConcerns on HubController {
  /// プロジェクトの懸念の並びを、確かめた並び（[expectedBase]）に結び付けて置き換える（空ならすべて外す）。
  /// [reviewed]は「まだある」と見直した懸念のID、[closed]は見直しで閉じる懸念（起きた・もう心配ない。[next]には含めない）。
  Future<CaptureResult> requestProjectConcerns(
    String projectId,
    String? expectedBase,
    List<Concern> next, {
    Set<String> reviewed = const {},
    List<({String id, String outcome})> closed = const [],
  }) {
    late ({
      int max,
      int textMaxChars,
      int signMaxChars,
      int prepMaxChars,
      int quietDays,
    })
    limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.concerns) {
          throw StateError('Mac miniの本体がプロジェクトの懸念に対応していません。本体を更新してください。');
        }
        limits = features.concernLimits!;
        final found = parsed.projects[projectId];
        if (found == null) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        HubController._refuseMerged(parsed, found);
        final current = parsed.concernsOf(projectId);
        if (current?.recordId != expectedBase) {
          throw StateError('懸念が別の端末などで変わっています。表示を確認してから操作してください。');
        }
        if (parsed.concernsRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトの懸念の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        if (next.length > limits.max) {
          throw StateError('懸念は1つのプロジェクトに${limits.max}件までです。');
        }
        if (next.map((c) => concernTextKey(c.text)).toSet().length !=
            next.length) {
          throw StateError('同じ文の懸念が2つあります。文を変えてください。');
        }
        if (next.any(
          (c) =>
              !validConcernText(c.text, limits.textMaxChars) ||
              (c.sign != null &&
                  !validConcernText(c.sign, limits.signMaxChars)) ||
              (c.prep != null &&
                  !validConcernText(c.prep, limits.prepMaxChars)),
        )) {
          throw StateError(
            '起きたら困ることは${limits.textMaxChars}文字以内、兆しは${limits.signMaxChars}文字以内、備えは${limits.prepMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        if (next.any(
          (c) => c.reviewOn != null && !validScheduleDate(c.reviewOn),
        )) {
          throw StateError('見直す日を確かめてください。');
        }
        final known = {for (final c in current?.concerns ?? <Concern>[]) c.id};
        if ([
          ...next.where((c) => c.id != null).map((c) => c.id),
          ...closed.map((x) => x.id),
        ].any((id) => !known.contains(id))) {
          throw StateError('選んだ懸念がありません。表示を確認してから操作してください。');
        }
        if (reviewed.any((id) => !next.any((c) => c.id == id))) {
          throw StateError('見直せるのは今ある懸念だけです。');
        }
        final before = current?.concerns ?? const <Concern>[];
        // 置いた日・見直した日は本体が決めるので、本人が変えられる欄だけで比べる。
        final same =
            closed.isEmpty &&
            reviewed.isEmpty &&
            next.length == before.length &&
            [for (final (i, c) in next.indexed) c.sameDraft(before[i])]
                .every((x) => x);
        if (same) {
          throw StateError(next.isEmpty ? '外す懸念はありません。' : '懸念は今と同じです。');
        }
        // 変更後の並びと確かめた並びを含め、同じ内容の再試行だけを同じ操作にする。
        return 'project-concerns/$projectId/${expectedBase ?? '-'}/${digest(jsonEncode([
          for (final c in next) c.toRequest(reviewed: reviewed.contains(c.id)),
          for (final x in closed) {'id': x.id, 'outcome': x.outcome},
        ]))}';
      },
      (service, parsed, operation) => service.saveProjectConcerns(
        operation,
        projectId,
        expectedBase,
        next,
        reviewed: reviewed,
        closed: closed,
        max: limits.max,
        textMaxChars: limits.textMaxChars,
        signMaxChars: limits.signMaxChars,
        prepMaxChars: limits.prepMaxChars,
      ),
    );
  }
}
