part of '../controller.dart';

/// 期間のある目標（goals）の依頼。
extension HubControllerGoals on HubController {
  /// 目標の並びを、確かめた並び（[expectedBase]）に結び付けて置き換える（空ならすべて外す）。
  /// [closed]は閉じる目標（達成・やめると、ひとこと。[next]には含めない）。何も選ばずに外す目標は[next]から除くだけ。
  Future<CaptureResult> requestGoals(
    String? expectedBase,
    List<Goal> next, {
    List<({String id, String outcome, String? note})> closed = const [],
  }) {
    late ({
      int max,
      int titleMaxChars,
      int doneWhenMaxChars,
      int noteMaxChars,
      int projectsMax,
      int spanDaysMax,
      int quietDays,
    })
    limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.goals) {
          throw StateError('Mac miniの本体が期間のある目標に対応していません。本体を更新してください。');
        }
        limits = features.goalLimits!;
        final current = parsed.goals;
        if (current?.recordId != expectedBase) {
          throw StateError('目標が別の端末などで変わっています。表示を確認してから操作してください。');
        }
        if (parsed.goalsRequestId != null) {
          throw StateError('目標の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        if (next.length > limits.max) {
          throw StateError('目標は${limits.max}件までです。');
        }
        if (next.map((g) => goalTitleKey(g.title)).toSet().length !=
            next.length) {
          throw StateError('同じ名前の目標が2つあります。名前を変えてください。');
        }
        if (next.any(
          (g) =>
              !validGoalText(g.title, limits.titleMaxChars) ||
              (g.doneWhen != null &&
                  !validGoalText(g.doneWhen, limits.doneWhenMaxChars)),
        )) {
          throw StateError(
            '目標の名前は${limits.titleMaxChars}文字以内、達成の目安は${limits.doneWhenMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        if (next.any(
          (g) => !validGoalSpan(g.start, g.end, limits.spanDaysMax),
        )) {
          throw StateError(
            '期間は開始日から終了日までにし、${limits.spanDaysMax}日（6か月ほど）以内にしてください。',
          );
        }
        if (next.any(
          (g) =>
              g.projectIds.isEmpty ||
              g.projectIds.length > limits.projectsMax ||
              g.projectIds.toSet().length != g.projectIds.length,
        )) {
          throw StateError('目標にはプロジェクトを1つ以上（${limits.projectsMax}件まで）結んでください。');
        }
        if (closed.any(
          (x) => x.note != null && !validGoalText(x.note, limits.noteMaxChars),
        )) {
          throw StateError(
            'ひとことは${limits.noteMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        final known = {
          for (final g in current?.goals ?? const <Goal>[]) g.id!: g,
        };
        if ([
          ...next.where((g) => g.id != null).map((g) => g.id),
          ...closed.map((x) => x.id),
        ].any((id) => !known.containsKey(id))) {
          throw StateError('選んだ目標がありません。表示を確認してから操作してください。');
        }
        if (closed.any((x) => next.any((g) => g.id == x.id)) ||
            closed.map((x) => x.id).toSet().length != closed.length) {
          throw StateError('同じ目標を2回選んでいます。表示を確認してから操作してください。');
        }
        // 新しく結ぶプロジェクトは、あって進行中で統合されていないものだけ（前から結んでいたものはそのまま残せる。
        // 本体と同じく、統合したプロジェクトは統合先・統合元のどちらのIDでも結んだままとみなす）。
        String target(String id) => parsed.projects[id]?.mergeTarget ?? id;
        for (final g in next) {
          final raw = known[g.id]?.projectIds ?? const <String>[];
          final before = {...raw, ...raw.map(target)};
          for (final id in g.projectIds) {
            if (before.contains(id) || before.contains(target(id))) continue;
            final p = parsed.projects[id];
            if (p == null) {
              throw StateError('結ぼうとしたプロジェクトが見つかりません。表示を確認してから操作してください。');
            }
            if (p.merged || p.lifecycle != 'active') {
              throw StateError('新しく結べるのは進行中のプロジェクトだけです（「${p.title}」）。');
            }
          }
        }
        final before = current?.goals ?? const <Goal>[];
        // 置いた日は本体が決めるので、本人が変えられる欄だけで比べる。
        final same =
            closed.isEmpty &&
            next.length == before.length &&
            [for (final (i, g) in next.indexed) g.sameDraft(before[i])]
                .every((x) => x);
        if (same) {
          throw StateError(next.isEmpty ? '外す目標はありません。' : '目標は今と同じです。');
        }
        // 変更後の並びと確かめた並びを含め、同じ内容の再試行だけを同じ操作にする。
        return 'goals/${expectedBase ?? '-'}/${digest(jsonEncode([
          for (final g in next) g.toRequest(),
          for (final x in closed) {'id': x.id, 'outcome': x.outcome, 'note': x.note},
        ]))}';
      },
      (service, parsed, operation) => service.saveGoals(
        operation,
        expectedBase,
        next,
        closed: closed,
        max: limits.max,
        titleMaxChars: limits.titleMaxChars,
        doneWhenMaxChars: limits.doneWhenMaxChars,
        noteMaxChars: limits.noteMaxChars,
        projectsMax: limits.projectsMax,
        spanDaysMax: limits.spanDaysMax,
      ),
    );
  }
}
