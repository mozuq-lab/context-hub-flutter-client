part of '../../repository.dart';

// メモ・訂正・資料・整理のやり直しの依頼。

/// 本人が次の一手へ直接追加する行動（capture・kind: action）か。本文は1行の本人の言葉。
bool _actionCaptureOf(Map<String, dynamic> m) =>
    m['operation'] == 'capture' && m['kind'] == 'action';

/// 資料として保存するメモ（capture・reference: true）か。
bool _referenceCaptureOf(Map<String, dynamic> m) =>
    m['operation'] == 'capture' && m['reference'] == true;

/// 項目についてのメモ（capture・about_item: 項目キー）の、選んだ項目のキー。ほかの依頼ではnull。
String? _aboutItemOf(Map<String, dynamic> m) =>
    m['operation'] == 'capture' && m['about_item'] is String
    ? m['about_item'] as String
    : null;

/// 本体が受け取った後、原文が届くまで「反映待ち」に残す時間。同期の順番の行き違いを待つ間だけにする
/// （後からVaultで消した・この端末で読めない原文を、いつまでも一覧に出さない）。
const _awaitingInputLimit = Duration(days: 1);

/// 受け取られると「最近のメモ」に並ぶ依頼（メモ・作業要約・行動・訂正）を、原文が届くまで反映待ちの記録として残す。
void _pendingMemo(HubRepository repo, _IntakeRead read) {
  final item = read.item, m = read.m, since = read.awaitingInputSince;
  final synced =
      since == null ||
      repo.snapshot.loadedAt.difference(since) > _awaitingInputLimit;
  if (item.state != 'waiting' && (item.state != 'accepted' || synced)) return;
  // 受け取りの記録より先に原文が届いていれば、もう受け取られている（同じメモを2行にしない）。
  if (repo.inputOfRequest(item.id) != null) return;
  final kind = m['operation'] == 'correct' ? 'correction' : m['kind'];
  if (!const [
    'memo',
    'work-summary',
    'action',
    'correction',
  ].contains(kind)) {
    return;
  }
  repo.pendingMemos.add(
    HubRecord(
      sourceId: item.id,
      path: item.path,
      title: readableTitle(read.doc.body),
      body: read.doc.body,
      kind: kind as String,
      origin: kind == 'work-summary' ? 'ai-self-report' : 'user-note',
      source: '${m['source'] ?? ''}',
      at: item.at,
      status: item.state,
      // 出来事の日付は、原文と同じ形（書いた日時は`recorded_at`）で読めるようにする。
      metadata: {
        ...m,
        if (m['happened_on'] != null) 'recorded_at': m['occurred_at'],
      },
    ),
  );
}

extension HubRepositoryRefused on HubRepository {
  MarkdownDocument? _requestOf(IntakeStatus status) {
    final raw = snapshot.files[status.path];
    try {
      return raw == null ? null : parseMarkdown(raw);
    } catch (_) {
      return null;
    }
  }

  /// 依頼[status]に書いてあった、本人の文の全部（一覧の題には、初めの40〜60字しか入らない）。文のない依頼では空。
  String sentWords(IntakeStatus status) {
    final doc = _requestOf(status);
    if (doc == null) return '';
    final words = _intakeKindByOperation[status.operation]?.words ?? _bodyWords;
    return words(doc.meta, doc).join('\n');
  }

  /// 受け付けられなかった依頼[status]が、「メモを書く」の画面で書き直せるメモか資料なら、その中身。ほかの依頼ではnull。
  RefusedMemo? refusedMemo(IntakeStatus status) {
    final doc = _requestOf(status);
    if (doc == null) return null;
    final m = doc.meta, text = doc.body.trim();
    if (text.isEmpty ||
        m['operation'] != 'capture' ||
        m['kind'] != 'memo' ||
        const ['meta', 'continues', 'about_item'].any((k) => m[k] != null)) {
      return null;
    }
    String? read(Object? value) => value is String ? value : null;
    final written = status.at == null ? null : hubToday(status.at);
    return RefusedMemo(
      requestId: status.id,
      text: text,
      project: read(m['project']),
      happenedOn:
          read(m['happened_on']) ??
          (written != null && written.compareTo(hubToday()) < 0
              ? written
              : null),
      reference: _referenceCaptureOf(m),
      referenceTitle: read(m['reference_title']),
      fileName: switch (m['attachment']) {
        {'name': final String name} => name,
        _ => null,
      },
      noResearch: m['research'] == false,
    );
  }
}

/// メモ・作業要約・行動・資料として保存するメモ。
final _captureKind = _IntakeKind(
  const ['capture'],
  check: (repo, m, doc) {
    // プロジェクトを指定しない行動は、プロジェクト未定の次の一手に載る。
    if (_actionCaptureOf(m)) {
      _require(
        validActionText(doc.body) &&
            (m['project'] == null ||
                (m['project'] is String &&
                    projectIdPattern.hasMatch(m['project']))) &&
            !m.containsKey('tool') &&
            HubRepositoryUnassigned._validActionMeta(m['meta']) &&
            HubRepositoryUnassigned._validActionDone(m) &&
            // 問いはプロジェクトの未解決に載せる（プロジェクト未定に未解決の欄はない）。
            (m['project'] != null ||
                !HubRepositoryUnassigned._questionMeta(m['meta'])),
      );
    }
  },
  title: (repo, read) {
    final m = read.m, doc = read.doc;
    if (_actionCaptureOf(m)) {
      return '${m['done'] == true ? '候補に「もう済んでいる」' : '${HubRepositoryUnassigned._questionMeta(m['meta']) ? 'まだ決めていないこと' : '次の一手'}に足す'}: ${doc.body}（${m['project'] == null ? 'プロジェクト未定' : repo.projects[m['project']]?.title ?? m['project']}）';
    }
    if (_referenceCaptureOf(m)) {
      return '資料として保存: ${m['reference_title'] is String ? m['reference_title'] : readableTitle(doc.body)}${switch (m['attachment']) {
        {'name': final String name} => '（ファイル: $name）',
        _ => '',
      }}';
    }
    return readableTitle(doc.body);
  },
  accept: (repo, read, r, ack, input) {
    if (input == null) {
      read.awaitingInputSince = timestamp(ack['received_at']);
    }
    if (_actionCaptureOf(read.m) ||
        _referenceCaptureOf(read.m) ||
        _aboutItemOf(read.m) != null) {
      final id = r['inputId'];
      _require(id is String && inputIdPattern.hasMatch(id));
      read.capturedInputId = id as String;
    }
  },
  apply: (repo, read, scan) {
    final m = read.m, item = read.item;
    _pendingMemo(repo, read);
    if (_actionCaptureOf(m)) {
      repo._actionRequest(item, m, read.doc.body, read.capturedInputId);
    }
    if (_referenceCaptureOf(m)) {
      repo._captureReferenceRequest(item, read.capturedInputId);
    }
    // 項目についてのメモは、原文が届くまで「メモを保存済み（反映待ち）」として、その項目を押したところに示す。
    if (_aboutItemOf(m) case final key?
        when item.state == 'waiting' ||
            (item.state == 'accepted' &&
                !repo._inputs.containsKey(read.capturedInputId))) {
      repo._pendingItemNotes.putIfAbsent(key, () => []).add(item.id);
    }
    // 調べた結果から資料として保存したメモは、Vaultに届くまで「保存済み（反映待ち）」として示す（同じ下書きを二重に保存しにくくする）。
    final research = m['meta'] is Map ? (m['meta'] as Map)['research_id'] : null;
    if (research is String && ['waiting', 'accepted'].contains(item.state)) {
      repo._pendingResearchSaves[research] = item.id;
    }
    // 下書きから作った入力は、本体に届くまで下書きを使用中として扱う。
    final usedDraft = m['meta'] is Map ? (m['meta'] as Map)['git_draft'] : null;
    if (usedDraft is String &&
        ['waiting', 'accepted'].contains(item.state) &&
        repo.gitDrafts.containsKey(usedDraft)) {
      repo._outstandingDrafts[usedDraft] = item.id;
    }
  },
  record: (_, _) => null,
  refused: (read, error) {
    if (_actionCaptureOf(read.m) && read.m['done'] == true) {
      if (error['reason'] case {'code': 'item-missing'}) {
        read.item.detail =
            'この候補は、もう一覧にありませんでした。先に片付けたか、やることにしたか、「やらない」にしたのかもしれません。読み直して、一覧を確かめてください。';
      }
    }
  },
  reverse: (repo, read) => repo._doneReversal(read),
  words: (m, doc) {
    // 「もう済んでいる」は、本人が文を書かない。
    if (_actionCaptureOf(m) && m['done'] == true) return const [];
    // AIが拾った行を、文を変えずに自分のやることにしただけの依頼は、取り消しても、元の行が候補に戻る。
    final from = !_actionCaptureOf(m)
        ? null
        : HubRepositoryUnassigned._actionSourceOf(m['meta'])?.text;
    return from?.replaceAll(RegExp(r'\s+'), ' ').trim() == doc.body.trim()
        ? const []
        : _bodyWords(m, doc);
  },
);

/// 1つのメモを話ごとに分ける・分けるのをやめる・「このままでいい」の依頼（本文は空。分ける範囲で本体が写す）。
final _memoSplitKind = _IntakeKind(
  const ['memo-split'],
  check: (repo, m, doc) {
    final split = m['action'] == 'split', parts = m['parts'];
    _require(
      _confirmedEmpty(m, doc) &&
          memoSplitActions.contains(m['action']) &&
          m['input_id'] is String &&
          inputIdPattern.hasMatch(m['input_id']) &&
          (split
              ? m['text_input_id'] is String &&
                    inputIdPattern.hasMatch(m['text_input_id']) &&
                    _isSha256(m['text_hash']) &&
                    parts is List &&
                    parts.isNotEmpty &&
                    parts.every(
                      (p) =>
                          p is Map &&
                          p['start'] is int &&
                          p['end'] is int &&
                          p['start'] >= 0 &&
                          p['end'] > p['start'] &&
                          (p['project'] == null ||
                              p['project'] is String &&
                                  projectIdPattern.hasMatch(p['project'])),
                    )
              : !m.containsKey('text_input_id') &&
                    !m.containsKey('text_hash') &&
                    !m.containsKey('parts')) &&
          (m['action'] == 'undo'
              ? m['split_id'] is String &&
                    memoSplitIdPattern.hasMatch(m['split_id'])
              : !m.containsKey('split_id')),
    );
  },
  title: (repo, read) {
    final m = read.m,
        memo = repo._inputs[m['input_id']]?.title ?? m['input_id'] as String,
        text = clip(memo.replaceAll(RegExp(r'\s+'), ' '), 60);
    return switch (m['action']) {
      'split' => 'メモを${(m['parts'] as List).length}つに分ける: $text',
      'undo' => '分けるのをやめる: $text',
      _ => '混ざっていてもこのままでいい: $text',
    };
  },
  accept: (repo, read, r, ack, input) {
    _require(r['action'] == read.m['action']);
    read.recordId = _ackRecordId(r, 'splitId', 'MSP');
  },
  resultInput: false,
  apply: (repo, read, scan) =>
      repo._memoSplitRequest(read.item, read.m, read.recordId),
  words: _noWords,
);

/// 元のメモの訂正（全文の置き換え）。
final _correctKind = _IntakeKind(
  const ['correct'],
  check: (repo, m, doc) => _require(
    doc.body.trim().isNotEmpty &&
        m['target_id'] is String &&
        inputIdPattern.hasMatch(m['target_id']),
  ),
  title: (repo, read) => '訂正: ${readableTitle(read.doc.body)}',
  accept: (repo, read, r, ack, input) {
    if (input == null) {
      read.awaitingInputSince = timestamp(ack['received_at']);
    }
    // 本体は同じ対象・同じ本文の既存の訂正を重複として返すことがあるため、出典ではなく受領結果の入力で判断する。
    if (input != null &&
        input.kind == 'correction' &&
        input.metadata['corrects_input_id'] == read.m['target_id']) {
      read.correctionSynced = true;
    }
  },
  apply: (repo, read, scan) {
    final item = read.item;
    _pendingMemo(repo, read);
    // 訂正は、本体が受け付けて訂正原文が同期されるまで反映待ちとする。
    if (item.state == 'waiting' ||
        (item.state == 'accepted' && !read.correctionSynced)) {
      repo._outstandingCorrections[read.m['target_id'] as String] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。訂正原文の同期を待っています。';
      }
    }
  },
);

/// 資料に加える・資料から外す・名前を変える依頼。
final _referenceMarkKind = _IntakeKind(
  const ['reference-mark'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['input_id'] is String &&
        inputIdPattern.hasMatch(m['input_id']) &&
        const ['add', 'remove'].contains(m['action']) &&
        (!m.containsKey('title') ||
            (m['action'] == 'add' &&
                validReferenceTitle(m['title'], max: 1000))),
  ),
  title: (repo, read) {
    final m = read.m;
    return '${m['action'] == 'remove'
        ? '資料から外す依頼'
        : m['title'] is String
        ? '資料の名前の依頼（${m['title']}）'
        : '資料に加える依頼'}: ${repo._referenceTitle(m['input_id'] as String)}';
  },
  resultInput: false,
  accept: (repo, read, r, ack, input) {
    _require(
      r['inputId'] == read.m['input_id'] && r['action'] == read.m['action'],
    );
    read.recordId = _ackRecordId(r, 'markId', 'REFM');
  },
  apply: (repo, read, scan) =>
      repo._referenceRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsIn(m, const ['title']),
);

/// AIが読めなかったメモを、1件だけもう一度読んでもらう依頼。
final _organizeRetryKind = _IntakeKind(
  const ['organize-retry'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['input_id'] is String &&
        inputIdPattern.hasMatch(m['input_id']) &&
        m['attempts'] is int &&
        (m['attempts'] as int) >= 1,
  ),
  title: (repo, read) =>
      'もう一度読んでもらう依頼: ${repo._inputs[read.m['input_id']]?.title ?? read.m['input_id']}',
  resultInput: false,
  accept: (repo, read, r, ack, input) {
    _require(r['inputId'] == read.m['input_id']);
    read.recordId = _ackRecordId(r, 'retryId', 'ORT');
  },
  apply: (repo, read, scan) {
    final item = read.item, inputId = read.m['input_id'] as String;
    if (item.state == 'waiting') {
      repo._outstandingRetries[inputId] = item.id;
    } else if (item.state == 'accepted') {
      final recorded = repo._organizeRetries.any((r) => r.id == read.recordId);
      final status = repo._inputs[inputId]?.status;
      if (!recorded) {
        repo._outstandingRetries[inputId] = item.id;
        item.detail = 'Mac miniが受け取り済み。受け取った記録の同期を待っています。';
      } else if (status == 'organized') {
        item.detail = 'AIが、もう一度読み終えました。';
      } else if (repo.organizeRetryQueued(inputId)) {
        item.detail = 'Mac miniが受け取りました。次に動いたときに、もう一度読みます。';
      } else {
        item.detail = 'もう一度読みましたが、今度も読めませんでした。メモを開くと、理由を確かめられます。';
      }
    }
  },
  words: _noWords,
);

/// メモ1件を、自動読み取りから外す・それをやめる依頼。
final _organizeSkipKind = _IntakeKind(
  const ['organize-skip'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        const {'skip', 'unskip'}.contains(m['action']) &&
        m['input_id'] is String &&
        inputIdPattern.hasMatch(m['input_id']),
  ),
  title: (repo, read) {
    final memo = repo._inputs[read.m['input_id']]?.title ?? read.m['input_id'];
    return read.m['action'] == 'skip' ? '自動読み取りから外す: $memo' : '自動読み取りに戻す: $memo';
  },
  resultInput: false,
  accept: (repo, read, r, ack, input) {
    _require(
      r['inputId'] == read.m['input_id'] && r['action'] == read.m['action'],
    );
    read.recordId = _ackRecordId(r, 'skipId', 'OSK');
  },
  apply: (repo, read, scan) {
    final item = read.item,
        inputId = read.m['input_id'] as String,
        skip = read.m['action'] == 'skip';
    // 反対の依頼が2つあれば、本体と同じく、後から決めたほうが効く。
    void wait() {
      final at = read.m['occurred_at'] as String? ?? '',
          last = repo._outstandingSkips[inputId];
      // 別の端末の古い依頼が後から届いても、本体に残っている新しい判断を上書きしない。
      // 依頼そのものは「反映待ち」に残し、受け取りまで取り消せるようにする。
      final decided = timestamp(at);
      if (decided != null &&
          (repo._organizeSkips.any(
                (r) => r.inputId == inputId && r.decidedAt.isAfter(decided),
              ) ||
              skip &&
                  repo._organizeRetries.any(
                    (r) =>
                        r.inputId == inputId &&
                        (r.decidedAt?.isAfter(decided) ?? false),
                  ))) {
        return;
      }
      if (last == null ||
          !(timestamp(last.at)?.isAfter(decided ?? DateTime(0)) ?? false)) {
        repo._outstandingSkips[inputId] = (
          requestId: item.id,
          skip: skip,
          at: at,
        );
      }
    }

    if (item.state == 'waiting') {
      wait();
      if (skip && repo._inputs[inputId]?.status == 'organized') {
        item.detail = 'AIが、先に読み終えました。この依頼では、何も変わりません。';
      }
    } else if (item.state == 'accepted') {
      final recorded = repo._organizeSkips.any((r) => r.id == read.recordId);
      if (!recorded) {
        wait();
        item.detail = 'Mac miniが受け取り済み。受け取った記録の同期を待っています。';
      } else if (repo._inputs[inputId]?.status == 'organized') {
        item.detail = 'このメモは、AIが読み終えています。';
      } else {
        item.detail = switch (repo.correctionChainOf('input:$inputId')) {
          final chain? when chain.last.sourceId != inputId =>
            '後から編集したので、AIは、編集した後の文を読みます。',
          _ when repo._skipState.skipped.contains(inputId) =>
            'このメモは自動読み取りから外れています。メモを開くと、いつでも戻せます。',
          _
              when repo.failedAttemptsFor(inputId) != null &&
                  !repo.organizeAwaited(inputId) &&
                  repo.organizeAutoRetryAt(inputId) == null =>
            'もう一度読みましたが、今度も読めませんでした。メモを開くと、理由を確かめられます。',
          _ => '次に動いたときに、AIが読みます。',
        };
      }
    }
  },
  words: _noWords,
);

/// 記録の「また読む日」を付ける・外す依頼。
final _recordRevisitKind = _IntakeKind(
  const ['record-revisit'],
  check: (repo, m, doc) {
    final on = m['on'];
    _require(
      _confirmedEmpty(m, doc) &&
          m['input_id'] is String &&
          inputIdPattern.hasMatch(m['input_id']) &&
          m.containsKey('on') &&
          (on == null
              ? const ['read', 'cancelled'].contains(m['reason']) &&
                    !m.containsKey('note')
              : validScheduleDate(on) &&
                    !m.containsKey('reason') &&
                    (!m.containsKey('note') ||
                        validRevisitNote(m['note'], 1000))),
    );
  },
  title: (repo, read) {
    final m = read.m;
    final what = m['on'] != null
        ? '読み返す日の依頼（${m['on']}）'
        : m['reason'] == 'read'
        ? '読み返したことの依頼'
        : '読み返しの予約を外す依頼';
    return '$what: ${repo._inputs[m['input_id']]?.title ?? m['input_id']}';
  },
  resultInput: false,
  accept: (repo, read, r, ack, input) {
    _require(r['inputId'] is String && r['on'] == read.m['on']);
    read.recordId = _ackRecordId(r, 'revisitId', 'RRV');
  },
  apply: (repo, read, scan) =>
      repo._revisitRequest(read.item, read.m, read.recordId),
  words: (m, _) => _wordsIn(m, const ['note']),
);

/// 記録の本文から数文を抜き書きにする・外す依頼。足すときの本文は抜き書きの文、外すときは空。
final _recordExcerptKind = _IntakeKind(
  const ['record-excerpt'],
  check: (repo, m, doc) {
    final add = m['action'] == 'add';
    _require(
      m['confirmed'] == true &&
          (add
              ? m['input_id'] is String &&
                    inputIdPattern.hasMatch(m['input_id']) &&
                    !m.containsKey('excerpt_id') &&
                    validExcerptQuote(doc.body.trim(), max: 1000) &&
                    (!m.containsKey('note') ||
                        validExcerptNote(m['note'], 1000)) &&
                    (!m.containsKey('project') ||
                        m['project'] is String &&
                            projectIdPattern.hasMatch(m['project']))
              : m['action'] == 'remove' &&
                    doc.body.trim().isEmpty &&
                    m['excerpt_id'] is String &&
                    excerptIdPattern.hasMatch(m['excerpt_id']) &&
                    !m.containsKey('input_id') &&
                    !m.containsKey('note') &&
                    !m.containsKey('project')),
    );
  },
  title: (repo, read) {
    final m = read.m;
    if (m['action'] == 'add') {
      return '抜き書きの依頼: ${excerptLine(read.doc.body.trim(), 40)}';
    }
    final e = repo._excerpts
        .where((e) => e.id == m['excerpt_id'])
        .firstOrNull;
    return '抜き書きを外す依頼${e?.quote == null ? '' : ': ${excerptLine(e!.quote!, 40)}'}';
  },
  resultInput: false,
  accept: (repo, read, r, ack, input) {
    _require(r['action'] == read.m['action'] && r['inputId'] is String);
    read.recordId = _ackRecordId(r, 'excerptId', 'EXC');
    if (read.m['action'] == 'remove') {
      _require(read.recordId == read.m['excerpt_id']);
    }
  },
  apply: (repo, read, scan) =>
      repo._excerptRequest(
        read.item,
        read.m,
        read.recordId,
        read.doc.body.trim(),
      ),
  words: (m, _) => _wordsIn(m, const ['note']),
);
