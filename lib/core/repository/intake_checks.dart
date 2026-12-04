part of '../repository.dart';

/// 受付ファイルの依頼の形の確認と、受付の一覧に出す見出し。
extension HubRepositoryIntakeChecks on HubRepository {
  /// 受付ファイル（`Input/`）の依頼の中身が依頼の種類ごとの形に合うかを確かめる。合わなければ例外を投げ、読めない依頼として扱わせる。
  void _checkIntakeRequest(Map<String, dynamic> m, MarkdownDocument doc) {
    // 依頼の種類の判定（statusChangeなど）は、_readIntake・_checkIntakeRequest・_intakeTitleの3か所で同じに保つ。
    final statusChange = m['operation'] == 'project-status';
    // 本文は休止・完了に添える締めのひとこと（任意）。進行中へ戻す依頼は本文なし。
    final statusNote = normalizeDayNote(doc.body);
    if (statusChange &&
        ((statusNote != null &&
                (m['status'] == 'active' || !validStatusNote(statusNote))) ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['project_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['project_hash']) ||
            !projectLifecycles.contains(m['status']))) {
      throw const FormatException();
    }
    final mergeChange = const [
      'project-merge',
      'project-unmerge',
    ].contains(m['operation']);
    if (mergeChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['project_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['project_hash']) ||
            m['into_id'] is! String ||
            !projectIdPattern.hasMatch(m['into_id']) ||
            m['into_id'] == m['project_id'] ||
            m['into_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['into_hash']))) {
      throw const FormatException();
    }
    final definitionChange = m['operation'] == 'project-definition';
    bool terms(Object? v) =>
        v is List && v.length <= 200 && v.every((t) => t is String);
    if (definitionChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['project_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['project_hash']) ||
            m['title'] is! String ||
            !terms(m['aliases']) ||
            !terms(m['keywords']) ||
            (m.containsKey('outcome') && m['outcome'] is! String))) {
      throw const FormatException();
    }
    final areaChange = m['operation'] == 'project-area';
    if (areaChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['project_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['project_hash']) ||
            !m.containsKey('area') ||
            (m['area'] != null && !validArea(m['area'])))) {
      throw const FormatException();
    }
    final referenceMark = m['operation'] == 'reference-mark';
    if (referenceMark &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['input_id'] is! String ||
            !inputIdPattern.hasMatch(m['input_id']) ||
            !const ['add', 'remove'].contains(m['action']) ||
            (m.containsKey('title') &&
                (m['action'] != 'add' ||
                    !validReferenceTitle(m['title'], max: 1000))))) {
      throw const FormatException();
    }
    final organizeRetry = m['operation'] == 'organize-retry';
    if (organizeRetry &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['input_id'] is! String ||
            !inputIdPattern.hasMatch(m['input_id']) ||
            m['attempts'] is! int ||
            (m['attempts'] as int) < 1)) {
      throw const FormatException();
    }
    final itemStepsChange = m['operation'] == 'item-steps';
    final stepsValueOf = m['steps'];
    if (itemStepsChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('steps') ||
            (stepsValueOf != null &&
                ItemSteps.tryParse(stepsValueOf) == null) ||
            !m.containsKey('expected') ||
            (m['expected'] != null &&
                ItemSteps.tryParse(m['expected']) == null))) {
      throw const FormatException();
    }
    // 先に済ませること。afterは変更後の全体（先の項目の置き場とキー）で、nullは外す依頼。付けられるのはプロジェクトの項目だけ。
    final itemBlocksChange = m['operation'] == 'item-blocks';
    final blocksValueOf = m['after'];
    if (itemBlocksChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('after') ||
            (blocksValueOf != null &&
                (blocksValueOf is! List ||
                    blocksValueOf.isEmpty ||
                    blocksValueOf.length > itemBlocksMax ||
                    !blocksValueOf.every(
                      (a) =>
                          a is Map &&
                          a.length == 2 &&
                          a['project_id'] is String &&
                          (a['project_id'] == unassignedScope ||
                              projectIdPattern.hasMatch(a['project_id'])) &&
                          a['item_key'] is String &&
                          RegExp(r'^[a-f0-9]{64}$').hasMatch(a['item_key']),
                    ))))) {
      throw const FormatException();
    }
    // 1日の締め（本文は明日へのひとこと。なければ空）と、表示中のひとことを消す依頼（本文は空）。
    final dayCloseChange = m['operation'] == 'day-close';
    if (dayCloseChange &&
        (m['confirmed'] != true ||
            (m['action'] == 'close'
                ? !validScheduleDate(m['on']) ||
                      m.containsKey('close_id') ||
                      (normalizeDayNote(doc.body) != null &&
                          !validDayNote(normalizeDayNote(doc.body)))
                : m['action'] != 'dismiss' ||
                      m.containsKey('on') ||
                      m['close_id'] is! String ||
                      !RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$')
                          .hasMatch(m['close_id']) ||
                      doc.body.trim().isNotEmpty))) {
      throw const FormatException();
    }
    final personChange = m['operation'] == 'person-definition';
    if (personChange &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['person_id'] is! String ||
            !personIdPattern.hasMatch(m['person_id']) ||
            !['add', 'edit', 'remove'].contains(m['action']) ||
            (m['action'] == 'add'
                ? m.containsKey('person_hash')
                : m['person_hash'] is! String ||
                      !RegExp(
                        r'^[a-f0-9]{64}$',
                      ).hasMatch(m['person_hash'])) ||
            (m['action'] == 'remove'
                ? m.containsKey('name') || m.containsKey('aliases')
                : m['name'] is! String ||
                      (m.containsKey('aliases') &&
                          !terms(m['aliases']))))) {
      throw const FormatException();
    }
    final itemReport = m['operation'] == 'item-resolution',
        draftDismiss = m['operation'] == 'git-draft-dismiss';
    if (itemReport &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !['resolve', 'reopen', 'exclude'].contains(m['action']) ||
            (m['action'] == 'exclude'
                ? !exclusionReasons.contains(m['reason']) ||
                      (m.containsKey('note') &&
                          !validExclusionNote(m['note']))
                : m.containsKey('reason') || m.containsKey('note')))) {
      throw const FormatException();
    }
    final itemSchedule = m['operation'] == 'item-schedule';
    if (itemSchedule &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('due') ||
            !m.containsKey('review_after') ||
            (m['due'] != null && !validScheduleDate(m['due'])) ||
            (m['review_after'] != null &&
                !validScheduleDate(m['review_after'])) ||
            (m['repeat'] != null &&
                (m['due'] == null || !_validRepeatRequest(m['repeat']))))) {
      throw const FormatException();
    }
    final itemEffort = m['operation'] == 'item-effort';
    if (itemEffort &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('effort') ||
            (m['effort'] != null && !itemEfforts.contains(m['effort'])))) {
      throw const FormatException();
    }
    final itemContexts = m['operation'] == 'item-contexts';
    final contextsValueOf = m['contexts'];
    if (itemContexts &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('contexts') ||
            (contextsValueOf != null &&
                (contextsValueOf is! List ||
                    !validContextTags([
                      for (final t in contextsValueOf)
                        if (t is String) t else '',
                    ]))))) {
      throw const FormatException();
    }
    final itemWait = m['operation'] == 'item-wait';
    final waitValue = m['waiting'];
    if (itemWait &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('waiting') ||
            (waitValue != null &&
                (waitValue is! Map ||
                    !validScheduleDate(waitValue['since']) ||
                    (waitValue['who'] != null &&
                        !validWaitWho(waitValue['who'])) ||
                    waitValue.keys.any(
                      (k) => k != 'since' && k != 'who',
                    ))))) {
      throw const FormatException();
    }
    final itemAgenda = m['operation'] == 'item-agenda';
    final agendaValue = m['person'];
    if (itemAgenda &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('person') ||
            (agendaValue != null &&
                (agendaValue is! String ||
                    !personIdPattern.hasMatch(agendaValue))))) {
      throw const FormatException();
    }
    final itemProgress = m['operation'] == 'item-progress';
    final progressValue = m['progress'], expectedProgress = m['expected'];
    bool progressShape(Object? v) =>
        v == null ||
        (v is Map &&
            validScheduleDate(v['since']) &&
            // ひとことの上限は対応表で変わりうるので、ここでは項目一覧と同じく広めに確かめる。
            (v['note'] == null || validProgressNote(v['note'], 200)) &&
            v.keys.every((k) => k == 'since' || k == 'note'));
    if (itemProgress &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('progress') ||
            !m.containsKey('expected') ||
            !progressShape(progressValue) ||
            !progressShape(expectedProgress))) {
      throw const FormatException();
    }
    final itemSomeday = m['operation'] == 'item-someday';
    final somedayValue = m['someday'];
    if (itemSomeday &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !m.containsKey('someday') ||
            (somedayValue != null &&
                (somedayValue is! Map ||
                    !validScheduleDate(somedayValue['since']) ||
                    (somedayValue['reviewed'] != null &&
                        !validScheduleDate(somedayValue['reviewed'])) ||
                    somedayValue.keys.any(
                      (k) => k != 'since' && k != 'reviewed',
                    ))))) {
      throw const FormatException();
    }
    final somedayReview = m['operation'] == 'someday-review';
    if (somedayReview &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            !const ['idea', 'project'].contains(m['target']) ||
            m['target_id'] is! String ||
            !(m['target'] == 'idea'
                    ? RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$')
                    : projectIdPattern)
                .hasMatch(m['target_id']) ||
            !somedayReviewActions.contains(m['action']) ||
            (m['target'] == 'project' && m['action'] != 'keep') ||
            !validScheduleDate(m['on']))) {
      throw const FormatException();
    }
    // 週次レビューを見直した報告。本文は空で、見直した日だけを送る。
    final weeklyDone = m['operation'] == 'weekly-review';
    if (weeklyDone &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            !validScheduleDate(m['on']))) {
      throw const FormatException();
    }
    final occurrence = m['operation'] == 'item-occurrence';
    if (occurrence &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            (m['project_id'] != unassignedScope &&
                !projectIdPattern.hasMatch(m['project_id'])) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            !occurrenceActions.contains(m['action']) ||
            !validScheduleDate(m['due']))) {
      throw const FormatException();
    }
    final asking = m['operation'] == 'ask';
    if (asking &&
        (doc.body.trim().isEmpty ||
            doc.body.length > askQuestionChars ||
            (m['project'] != null &&
                (m['project'] is! String ||
                    !projectIdPattern.hasMatch(m['project']))))) {
      throw const FormatException();
    }
    final preferring = m['operation'] == 'client-preferences';
    if (preferring &&
        (m['confirmed'] != true || preferenceGroupsOf(doc.body) == null)) {
      throw const FormatException();
    }
    final hintDismiss = m['operation'] == 'item-hint-dismiss';
    if (hintDismiss &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['project_id'] is! String ||
            !projectIdPattern.hasMatch(m['project_id']) ||
            m['item_key'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['item_key']) ||
            m['input_id'] is! String ||
            !inputIdPattern.hasMatch(m['input_id']))) {
      throw const FormatException();
    }
    if (draftDismiss &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['draft_id'] is! String ||
            !RegExp(
              r'^GDR-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(m['draft_id']) ||
            m['draft_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['draft_hash']))) {
      throw const FormatException();
    }
    final ideaLink = m['operation'] == 'idea-link';
    if (ideaLink &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['idea_ids'] is! List ||
            (m['idea_ids'] as List).length != 2 ||
            !(m['idea_ids'] as List).every(
              (i) => i is String && ideaIdPattern.hasMatch(i),
            ) ||
            (m['idea_ids'] as List)[0] == (m['idea_ids'] as List)[1] ||
            m['idea_hashes'] is! List ||
            (m['idea_hashes'] as List).length != 2 ||
            !(m['idea_hashes'] as List).every(
              (h) => h is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(h),
            ) ||
            !ideaLinkActions.contains(m['action']))) {
      throw const FormatException();
    }
    final reacting = m['operation'] == 'insight-reaction';
    if (reacting &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['run_id'] is! String ||
            !HubRepository._insightRunId.hasMatch(m['run_id']) ||
            m['item_key'] is! String ||
            !HubRepository._insightKey.hasMatch(m['item_key']) ||
            !insightReactions.contains(m['reaction']))) {
      throw const FormatException();
    }
    final creation = m['operation'] == 'project-create',
        conflictResolve = m['operation'] == 'conflict-resolve';
    if (creation &&
        (m['confirmed'] != true ||
            m['project_id'] is! String ||
            !newProjectIdPattern.hasMatch(m['project_id']) ||
            m['title'] is! String ||
            (m['title'] as String).isEmpty ||
            m['aliases'] is! List ||
            m['keywords'] is! List ||
            (m['aliases'] as List).any((a) => a is! String) ||
            (m['keywords'] as List).any((k) => k is! String) ||
            (m.containsKey('outcome') && m['outcome'] is! String) ||
            !HubRepositoryUnassigned._validCreationAction(m))) {
      throw const FormatException();
    }
    String? conflictProject;
    if (conflictResolve) {
      final target = m['target'];
      conflictProject = target is String
          ? RegExp(
              r'^10_projects/([a-z0-9][a-z0-9-]{1,40})/NOW\.md$',
            ).firstMatch(target)?.group(1)
          : null;
      if (doc.body.trim().isNotEmpty ||
          m['confirmed'] != true ||
          (conflictProject == null &&
              !['HOME.md', 'REVIEW.md'].contains(target)) ||
          m['target_hash'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['target_hash'])) {
        throw const FormatException();
      }
    }
    final correction = m['operation'] == 'correct';
    if (correction &&
        (doc.body.trim().isEmpty ||
            m['target_id'] is! String ||
            !inputIdPattern.hasMatch(m['target_id']))) {
      throw const FormatException();
    }
    // 本人が次の一手へ直接追加する行動（capture・kind: action）。本文は1行の本人の言葉で、プロジェクトの指定が要る。
    final actionCapture =
        m['operation'] == 'capture' && m['kind'] == 'action';
    // プロジェクトを指定しない行動は、プロジェクト未定の次の一手に載る。
    if (actionCapture &&
        (!validActionText(doc.body) ||
            (m['project'] != null &&
                (m['project'] is! String ||
                    !projectIdPattern.hasMatch(m['project']))) ||
            m.containsKey('tool') ||
            (m['meta'] != null &&
                HubRepositoryUnassigned._actionSourceOf(m['meta']) == null))) {
      throw const FormatException();
    }
    final decision = [
      'project-approve',
      'project-reject',
      'knowledge-approve',
      'knowledge-reject',
    ].contains(m['operation']);
    final keeping = m['operation'] == 'policy-keep';
    if (keeping &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['knowledge_id'] is! String ||
            !RegExp(
              r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(m['knowledge_id']) ||
            m['knowledge_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['knowledge_hash']))) {
      throw const FormatException();
    }
    final retiring = m['operation'] == 'knowledge-retire';
    if (retiring &&
        (doc.body.trim().isNotEmpty ||
            m['confirmed'] != true ||
            m['target_id'] is! String ||
            !RegExp(
              r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$',
            ).hasMatch(m['target_id']) ||
            m['target_hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['target_hash']))) {
      throw const FormatException();
    }
    if (decision) {
      if (m['operation'] == 'knowledge-approve') {
        AdoptionTarget.fromJson({
          'scope': m['scope'],
          if (m['scope'] == 'project') 'projectId': m['project_id'],
          if (m['scope'] == 'project') 'projectHash': m['project_hash'],
        });
      }
      final project = (m['operation'] as String).startsWith('project-');
      if (doc.body.trim().isNotEmpty ||
          m['confirmed'] != true ||
          m['candidate_id'] is! String ||
          !RegExp(
            project
                ? r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$'
                : r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$',
          ).hasMatch(m['candidate_id']) ||
          m['candidate_hash'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(m['candidate_hash']) ||
          (project &&
              (m['confirmation_token'] is! String ||
                  !RegExp(
                    r'^[a-f0-9]{64}$',
                  ).hasMatch(m['confirmation_token'])))) {
        throw const FormatException();
      }
      // 同じ対象を指すプロジェクト案をまとめて判断する依頼は、案のIDと確認した内容のhashを同じ順で持つ。
      final covers = m['cover_ids'], coverHashes = m['cover_hashes'];
      if (covers != null || coverHashes != null) {
        if (!project ||
            covers is! List ||
            coverHashes is! List ||
            covers.isEmpty ||
            covers.length > maxProposalCovers ||
            covers.length != coverHashes.length ||
            covers.toSet().length != covers.length ||
            covers.contains(m['candidate_id']) ||
            !covers.every(
              (c) =>
                  c is String &&
                  RegExp(r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(c),
            ) ||
            !coverHashes.every(
              (h) => h is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(h),
            )) {
          throw const FormatException();
        }
      }
    }
  }

  /// 受付の一覧に出す依頼の見出し。`conflictProject`は現状を戻す依頼の対象のプロジェクト（NOW.mdでなければnull）。
  String _intakeTitle(
    Map<String, dynamic> m,
    MarkdownDocument doc,
    String? conflictProject,
  ) {
    // 依頼の種類の判定（statusChangeなど）は、_readIntake・_checkIntakeRequest・_intakeTitleの3か所で同じに保つ。
    final statusChange = m['operation'] == 'project-status';
    final mergeChange = const [
      'project-merge',
      'project-unmerge',
    ].contains(m['operation']);
    final definitionChange = m['operation'] == 'project-definition';
    final areaChange = m['operation'] == 'project-area';
    final referenceMark = m['operation'] == 'reference-mark';
    final organizeRetry = m['operation'] == 'organize-retry';
    final itemStepsChange = m['operation'] == 'item-steps';
    final stepsValueOf = m['steps'];
    // 先に済ませること。afterは変更後の全体（先の項目の置き場とキー）で、nullは外す依頼。付けられるのはプロジェクトの項目だけ。
    final itemBlocksChange = m['operation'] == 'item-blocks';
    final blocksValueOf = m['after'];
    // 1日の締め（本文は明日へのひとこと。なければ空）と、表示中のひとことを消す依頼（本文は空）。
    final dayCloseChange = m['operation'] == 'day-close';
    final personChange = m['operation'] == 'person-definition';
    final itemReport = m['operation'] == 'item-resolution',
        draftDismiss = m['operation'] == 'git-draft-dismiss';
    final itemSchedule = m['operation'] == 'item-schedule';
    final itemEffort = m['operation'] == 'item-effort';
    final itemContexts = m['operation'] == 'item-contexts';
    final contextsValueOf = m['contexts'];
    final itemWait = m['operation'] == 'item-wait';
    final waitValue = m['waiting'];
    final itemAgenda = m['operation'] == 'item-agenda';
    final agendaValue = m['person'];
    final itemProgress = m['operation'] == 'item-progress';
    final progressValue = m['progress'], expectedProgress = m['expected'];
    final itemSomeday = m['operation'] == 'item-someday';
    final somedayValue = m['someday'];
    final somedayReview = m['operation'] == 'someday-review';
    // 週次レビューを見直した報告。本文は空で、見直した日だけを送る。
    final weeklyDone = m['operation'] == 'weekly-review';
    final occurrence = m['operation'] == 'item-occurrence';
    final asking = m['operation'] == 'ask';
    final preferring = m['operation'] == 'client-preferences';
    final hintDismiss = m['operation'] == 'item-hint-dismiss';
    final ideaLink = m['operation'] == 'idea-link';
    final reacting = m['operation'] == 'insight-reaction';
    final creation = m['operation'] == 'project-create',
        conflictResolve = m['operation'] == 'conflict-resolve';
    final correction = m['operation'] == 'correct';
    // 本人が次の一手へ直接追加する行動（capture・kind: action）。本文は1行の本人の言葉で、プロジェクトの指定が要る。
    final actionCapture =
        m['operation'] == 'capture' && m['kind'] == 'action';
    final decision = [
      'project-approve',
      'project-reject',
      'knowledge-approve',
      'knowledge-reject',
    ].contains(m['operation']);
    final keeping = m['operation'] == 'policy-keep';
    final retiring = m['operation'] == 'knowledge-retire';
    return occurrence
        ? '定例の「${occurrenceActionLabels[m['action']]}」（期日 ${m['due']}）: ${_itemTitle(m['project_id'], m['item_key'])}'
        : asking
        ? '記録に聞く: ${clip(doc.body.trim().replaceAll(RegExp(r'\s+'), ' '), 60)}'
        : preferring
        ? preferenceGroupsOf(doc.body)!.every(vaultPreferenceGroups.contains)
              ? '${preferenceGroupsOf(doc.body)!.map((g) => preferenceGroupLabels[g]).join('・')}を変える'
              : '好みをほかの端末とそろえる（${preferenceGroupsOf(doc.body)!.map((g) => preferenceGroupLabels[g]).join('・')}）'
        : reacting
        ? '今週の気づきへの反応（${insightReactionLabels[m['reaction']] ?? '反応を外す'}）: ${_insightTitle(m['run_id'], m['item_key'])}'
        : ideaLink
        ? '${m['action'] == 'link' ? 'アイデアを束ねる依頼' : 'アイデアを別の話とする依頼'}: ${_ideaTitle((m['idea_ids'] as List)[0])} / ${_ideaTitle((m['idea_ids'] as List)[1])}'
        : creation
        ? '新しいプロジェクトの作成依頼: ${m['title']}'
        : conflictResolve
        ? '現状を生成版に戻す依頼: ${projects[conflictProject]?.title ?? m['target']}'
        : mergeChange
        ? '${m['operation'] == 'project-merge' ? '統合の依頼' : '統合の取り消しの依頼'}: ${projects[m['project_id']]?.title ?? m['project_id']} ${m['operation'] == 'project-merge' ? '→' : '←'} ${projects[m['into_id']]?.title ?? m['into_id']}'
        : statusChange
        ? '状態変更依頼: ${projects[m['project_id']]?.title ?? m['project_id']} → ${projectLifecycleLabels[m['status']]}${normalizeDayNote(doc.body) == null ? '' : '（${clip(normalizeDayNote(doc.body)!.replaceAll('\n', ' / '), 60)}）'}'
        : definitionChange
        ? '${m.containsKey('outcome') ? '呼び名・キーワード・望む結果' : '呼び名とキーワード'}の変更依頼: ${m['title']}'
        : personChange
        ? '${switch (m['action']) {
            'add' => '人の登録依頼',
            'edit' => '人の名前・呼び名の変更依頼',
            _ => '人を外す依頼',
          }}: ${m['name'] ?? people[m['person_id']]?.name ?? m['person_id']}'
        : itemReport
        ? '${m['action'] == 'resolve'
              ? '完了・解決'
              : m['action'] == 'exclude' && m['project_id'] == unassignedScope
              ? '却下'
              : m['action'] == 'exclude'
              ? '誤りとして外す（${exclusionReasonLabels[m['reason']]}）'
              : '未解決に戻す'}報告: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemSchedule
        ? '${m['due'] == null && m['review_after'] == null ? '日付を外す依頼' : '日付の依頼（${[if (m['due'] != null) '期日 ${m['due']}${m['repeat'] is Map ? '・${_repeatLabelOf(m['repeat'])}' : ''}', if (m['review_after'] != null) '見直す日 ${m['review_after']}'].join('・')}）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemEffort
        ? '${m['effort'] == null ? '手間の目安を外す依頼' : '手間の目安の依頼（${itemEffortLabels[m['effort']]}）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemStepsChange
        ? '${switch (ItemSteps.tryParse(stepsValueOf)) {
            null => '手順を外す依頼',
            final next => '手順の依頼（${next.items.length}つのうち${next.done}つ済み）',
          }}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemBlocksChange
        ? '${blocksValueOf == null ? '先に済ませることを外す依頼' : '先に済ませることの依頼（${(blocksValueOf as List).length}件）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : dayCloseChange
        ? m['action'] == 'dismiss'
              ? '明日へのひとことを消す依頼'
              : '1日の締め（${m['on']}）${normalizeDayNote(doc.body) == null ? '' : ': ${clip(normalizeDayNote(doc.body)!.replaceAll('\n', ' / '), 60)}'}'
        : areaChange
        ? '${m['area'] == null ? '領域を外す依頼' : '領域の依頼（${m['area']}）'}: ${projects[m['project_id']]?.title ?? m['project_id']}'
        : organizeRetry
        ? '整理のやり直しの依頼: ${_inputs[m['input_id']]?.title ?? m['input_id']}'
        : referenceMark
        ? '${m['action'] == 'remove' ? '資料棚から外す依頼' : m['title'] is String ? '資料の名前の依頼（${m['title']}）' : '資料に加える依頼'}: ${_referenceTitle(m['input_id'] as String)}'
        : itemContexts
        ? '${contextsValueOf == null ? '場所・道具の札を外す依頼' : '場所・道具の札の依頼（${contextsLabel(List<String>.from(contextsValueOf as List))}）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemWait
        ? '${waitValue == null ? '連絡待ちを外す依頼' : '連絡待ちの依頼（${(waitValue as Map)['who'] == null ? '' : '相手: ${waitValue['who']}・'}頼んだ日 ${waitValue['since']}）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemAgenda
        ? '${agendaValue == null ? '「次に話すこと」から外す依頼' : '「次に話すこと」の依頼（相手: ${people[agendaValue]?.name ?? agendaValue}）'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemProgress
        ? '${progressValue == null ? '取りかかり中をやめる依頼' : expectedProgress == null ? '取りかかり中にする依頼' : 'どこまで進んだかの依頼${(progressValue as Map)['note'] is String ? '（${progressValue['note']}）' : ''}'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : itemSomeday
        ? '${somedayValue == null ? '「いつかやる」から戻す依頼' : (somedayValue as Map)['reviewed'] != null && somedayValue['reviewed'] != somedayValue['since'] ? '「いつかやる」を見直した（そのまま）' : '「いつかやる」へ移す依頼'}: ${_itemTitle(m['project_id'], m['item_key'])}'
        : somedayReview
        ? '${m['target'] == 'project' ? '休止中のプロジェクトを見直した（そのまま）' : switch (m['action']) {
                'add' => 'アイデアを「いつかやる」に置く依頼',
                'keep' => '「いつかやる」のアイデアを見直した（そのまま）',
                // しまう操作に対応する前の本体では、始めた・やめたは「いつかやる」から外すだけ。
                'start' =>
                  intakeFeatures.ideaClose
                      ? 'アイデアを始めた（しまう）'
                      : '「いつかやる」のアイデアを始めた',
                'reopen' => 'しまったアイデアを戻す依頼',
                _ =>
                  intakeFeatures.ideaClose
                      ? 'アイデアをしまう依頼'
                      : '「いつかやる」のアイデアをやめた',
              }}: ${_somedayTargetTitle(m['target'] as String, m['target_id'] as String)}'
        : weeklyDone
        ? '週次レビューを見直した（${m['on']}）'
        : hintDismiss
        ? '「片付いたかも」の見送り: ${_itemTitle(m['project_id'], m['item_key'])}'
        : draftDismiss
        ? '下書きの見送り: ${gitDrafts[m['draft_id']]?.repo ?? m['draft_id']}'
        : retiring
        ? '適用停止依頼: ${m['target_id']}'
        : keeping
        ? '方針を「まだ有効」と確かめた: ${m['knowledge_id']}'
        : decision
        ? '${(m['operation'] as String).endsWith('approve') ? '採用' : '却下'}依頼: ${m['candidate_id']}${m['cover_ids'] is List ? '（同じ対象の案${(m['cover_ids'] as List).length}件をまとめて判断）' : ''}'
        : correction
        ? '訂正: ${readableTitle(doc.body)}'
        : actionCapture
        ? '次の一手への追加: ${doc.body}（${m['project'] == null ? 'プロジェクト未定' : projects[m['project']]?.title ?? m['project']}）'
        : m['operation'] == 'capture' && m['reference'] == true
        ? '資料として保存: ${m['reference_title'] is String ? m['reference_title'] : readableTitle(doc.body)}${switch (m['attachment']) {
            {'name': final String name} => '（ファイル: $name）',
            _ => '',
          }}'
        : readableTitle(doc.body);
  }

  static bool _validRepeatRequest(Object? value) {
    try {
      RepeatRule.parse(value);
      return value is Map && !value.containsKey('day');
    } catch (_) {
      return false;
    }
  }

  static String _repeatLabelOf(Object? value) {
    try {
      return RepeatRule.parse(value).label;
    } catch (_) {
      return '繰り返し';
    }
  }
}
