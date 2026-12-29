part of '../controller.dart';

/// 記録の抜き書き（record-excerpt）と、プロジェクトの数字（project-metrics・metric-value）の依頼。
extension HubControllerExcerptsMetrics on HubController {
  /// 記録の本文から[quote]を抜き書きにする。[project]は載せるプロジェクト（省くと元の記録で指定したプロジェクト）。
  Future<CaptureResult> requestRecordExcerpt(
    String inputId,
    String quote, {
    String? note,
    String? project,
  }) {
    late ({int quoteMaxChars, int noteMaxChars, int minLetters}) limits;
    // 訂正のIDで頼まれても、元の記録のIDで送る（同じ内容の再試行を同じ操作にするため）。
    late String root;
    final text = normalizeExcerptText(quote);
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.excerpts) {
          throw StateError('Mac miniの本体が抜き書きに対応していません。本体を更新してください。');
        }
        limits = features.excerptLimits!;
        if (!validExcerptQuote(
          text,
          max: limits.quoteMaxChars,
          minLetters: limits.minLetters,
        )) {
          throw StateError(
            '抜き書きは${limits.quoteMaxChars}文字以内で、字か数字を${limits.minLetters}文字以上含めてください。',
          );
        }
        if (note != null && !validExcerptNote(note, limits.noteMaxChars)) {
          throw StateError(
            'ひとことは${limits.noteMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        root = parsed.revisitRootOf(inputId);
        final input = parsed.inputRecord(root);
        if (input == null) {
          throw StateError('記録が見つかりません。同期してから、表示を確認してください。');
        }
        if (input.kind != 'memo' && input.kind != 'work-summary') {
          throw StateError('抜き書きにできるのはメモと、AIの作業の記録だけです。');
        }
        final latest = parsed.correctionChainOf(input.id)?.last ?? input;
        if (!quoteIn(latest.body, text) && !quoteIn(input.body, text)) {
          throw StateError('選んだ文が記録の本文に見つかりません。本文からそのまま選んでください。');
        }
        if (parsed
            .excerptsOf(root)
            .any(
              (e) => collapseSpaces(e.excerpt.quote!) == collapseSpaces(text),
            )) {
          throw StateError('この記録から同じ文を既に抜き書きしています。');
        }
        if (parsed
            .pendingExcerptQuotesFor(root)
            .contains(collapseSpaces(text))) {
          throw StateError('この記録から同じ文を抜き書きする依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        if (project != null && !parsed.projects.containsKey(project)) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        // 元の記録と最新の抜き書きの記録を含め、同じ内容の再試行だけを同じ操作にする。
        return 'record-excerpt/add/$root/${parsed.latestExcerptIdFor(root) ?? '-'}/${digest(jsonEncode([text, note, project]))}';
      },
      (service, parsed, operation) => service.saveRecordExcerpt(
        operation,
        root,
        text,
        note: note,
        project: project,
        quoteMaxChars: limits.quoteMaxChars,
        noteMaxChars: limits.noteMaxChars,
        minLetters: limits.minLetters,
      ),
    );
  }

  /// 抜き書きを外す。元の記録は変えない。
  Future<CaptureResult> removeRecordExcerpt(String excerptId) =>
      _confirmedRequest(
        (parsed) {
          if (!parsed.intakeFeatures.excerpts) {
            throw StateError('Mac miniの本体が抜き書きに対応していません。本体を更新してください。');
          }
          if (parsed.excerptRemovalRequestIdFor(excerptId) != null) {
            throw StateError('この抜き書きを外す依頼が反映待ちです。「反映待ち」で確かめてください。');
          }
          if (!parsed.excerptEntries().entries.any(
            (e) => e.excerpt.id == excerptId,
          )) {
            throw StateError('この抜き書きは既に外されているか、見つかりません。');
          }
          return 'record-excerpt/remove/$excerptId';
        },
        (service, parsed, operation) =>
            service.saveRecordExcerptRemoval(operation, excerptId),
      );

  /// プロジェクトの数字の並びを、確かめた並び（[expectedBase]）に結び付けて置き換える（空ならすべて外す）。
  Future<CaptureResult> requestProjectMetrics(
    String projectId,
    String? expectedBase,
    List<Metric> next,
  ) {
    late ({
      int max,
      int nameMaxChars,
      int unitMaxChars,
      int noteMaxChars,
      num valueMax,
      int changeDays,
      int trendDays,
      int staleDays,
    })
    limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.metrics) {
          throw StateError('Mac miniの本体がプロジェクトの数字に対応していません。本体を更新してください。');
        }
        limits = features.metricLimits!;
        final found = parsed.projects[projectId];
        if (found == null) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        HubController._refuseMerged(parsed, found);
        final current = parsed.metricsOf(projectId);
        if (current?.recordId != expectedBase) {
          throw StateError('数字が別の端末などで変わっています。表示を確認してから操作してください。');
        }
        if (parsed.metricsRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトの数字の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        // 値の依頼が反映される前に数字を外すと、値が断られることがある。
        if ((current?.metrics ?? const <Metric>[]).any(
          (m) => parsed.metricValueRequestIdFor(m.id!) != null,
        )) {
          throw StateError('このプロジェクトの数字の値が反映されるまで待ってから依頼してください。');
        }
        if (next.length > limits.max) {
          throw StateError('数字は1つのプロジェクトに${limits.max}つまでです。');
        }
        if (next.map((m) => metricNameKey(m.name)).toSet().length !=
            next.length) {
          throw StateError('同じ名前の数字が2つあります。名前を変えてください。');
        }
        if (next.any(
          (m) =>
              !validMetricName(m.name, limits.nameMaxChars) ||
              (m.unit != null && !validMetricUnit(m.unit, limits.unitMaxChars)),
        )) {
          throw StateError(
            '数字の名前は${limits.nameMaxChars}文字以内、単位は${limits.unitMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        if (next.any(
          (m) =>
              (m.target != null &&
                  !validMetricNumber(m.target, limits.valueMax)) ||
              (m.targetOn != null &&
                  (m.target == null || !validScheduleDate(m.targetOn))),
        )) {
          throw StateError('目標値を確かめてください（目標日には目標値が必要です）。');
        }
        final known = {for (final m in current?.metrics ?? <Metric>[]) m.id};
        if (next.any((m) => m.id != null && !known.contains(m.id))) {
          throw StateError('選んだ数字がありません。表示を確認してから操作してください。');
        }
        if (listEquals(next, current?.metrics ?? const <Metric>[])) {
          throw StateError(next.isEmpty ? '外す数字はありません。' : '数字は今と同じです。');
        }
        // 変更後の並びと確かめた並びを含め、同じ内容の再試行だけを同じ操作にする。
        return 'project-metrics/$projectId/${expectedBase ?? '-'}/${digest(jsonEncode([for (final m in next) m.toRequest()]))}';
      },
      (service, parsed, operation) => service.saveProjectMetrics(
        operation,
        projectId,
        expectedBase,
        next,
        max: limits.max,
        nameMaxChars: limits.nameMaxChars,
        unitMaxChars: limits.unitMaxChars,
        valueMax: limits.valueMax,
      ),
    );
  }

  /// 数字に[on]の日の値を記録する（同じ日の値は書き直す）。[value]がnullならその日の値を取り消す。
  Future<CaptureResult> requestMetricValue(
    String projectId,
    String metricId,
    String on,
    num? value, {
    String? note,
  }) {
    late int noteMax;
    late num valueMax;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.metrics) {
          throw StateError('Mac miniの本体がプロジェクトの数字に対応していません。本体を更新してください。');
        }
        noteMax = features.metricLimits!.noteMaxChars;
        valueMax = features.metricLimits!.valueMax;
        final found = parsed.projects[projectId];
        if (found == null) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        HubController._refuseMerged(parsed, found);
        final metric = parsed
            .metricsOf(projectId)
            ?.metrics
            .where((m) => m.id == metricId)
            .firstOrNull;
        if (metric == null) {
          throw StateError('選んだ数字がありません。別の端末などで外された可能性があります。表示を確認してください。');
        }
        if (!validScheduleDate(on) || on.compareTo(hubToday()) > 0) {
          throw StateError('先の日付の値は記録できません。今日までの日付を選んでください。');
        }
        if (value != null && !validMetricNumber(value, valueMax)) {
          throw StateError('値は±${metricNumber(valueMax)}以内の数にしてください。');
        }
        if (note != null &&
            (value == null || !validMetricNote(note, noteMax))) {
          throw StateError('ひとことは$noteMax文字以内の1行で、前後に空白を付けずに書いてください。');
        }
        if (parsed.metricsRequestIdFor(projectId) != null ||
            parsed.metricValueRequestIdFor(metricId) != null) {
          throw StateError('この数字の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        final current = parsed.metricValueOn(metricId, on);
        if (value == null && current == null) {
          throw StateError('その日の値は記録されていません。');
        }
        if (value != null &&
            current != null &&
            current.value == value &&
            current.note == note) {
          throw StateError('その日の値は変わっていません。');
        }
        // 最新の値の記録を含め、同じ内容の再試行だけを同じ操作にする。
        return 'metric-value/$projectId/$metricId/$on/${parsed.latestMetricValueIdFor(metricId) ?? '-'}/${digest(jsonEncode([value, note]))}';
      },
      (service, parsed, operation) => service.saveMetricValue(
        operation,
        projectId,
        metricId,
        on,
        value,
        note: note,
        noteMaxChars: noteMax,
        valueMax: valueMax,
      ),
    );
  }
}
