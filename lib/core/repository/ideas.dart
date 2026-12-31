part of '../repository.dart';

/// アイデアの索引と束ねる・別の話にする依頼、記録に聞く（問いと答え）、端末どうしの好み、いま有効な方針、作業記録の下書きの読み取り。
extension HubRepositoryIdeas on HubRepository {
  /// いま有効な方針（本体がAIへ渡している方針と好み）。方針の一覧が未同期・不整合で読めないときはnull。
  ActivePolicies? get activePolicies => _policies.policies;

  /// いま有効な方針を読めない理由。読めたときはnull。
  String? get activePoliciesProblem => _policies.problem;

  /// アイデアの題。訂正のない短いメモ1件から作られたアイデアは、AIの言い換えではなく本人の言葉を題にする。
  /// 本体は新しく整理する短いメモの要約に本人の言葉を使う。それより前に整理されたアイデアも同じ見え方にする。
  String _ownIdeaTitle(String body, List<String> refs, Set<String> corrected) {
    if (refs.length == 1 && !corrected.contains(refs.single)) {
      final input = _inputs[refs.single];
      if (input != null && input.kind == 'memo') {
        final own = shortMemoText(input.body);
        if (own != null) return own;
      }
    }
    return readableTitle(body);
  }

  /// 確認待ちの作業記録の下書き。入力にしたもの・見送ったものは除く。
  void _readGitDrafts() {
    final pattern = RegExp(
      r'^90_system/git-drafts/(GDR-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    // 本体と同じく、同じプロジェクトで下書きIDとhashが一致する入力だけを使用済みとする。
    final used = _inputs.values
        .where((i) => i.metadata['meta'] is Map)
        .map(
          (i) =>
              '${(i.metadata['meta'] as Map)['git_draft']}/${(i.metadata['meta'] as Map)['git_draft_hash']}/${i.metadata['project']}',
        )
        .toSet();
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>, id = j['id'];
        if (j['schema_version'] != 1 ||
            id != match.group(1) ||
            j['project_id'] is! String ||
            j['repo'] is! String ||
            j['text'] is! String ||
            (j['text'] as String).isEmpty ||
            j['commits'] is! List ||
            (j['commits'] as List).isEmpty) {
          throw const FormatException();
        }
        if (used.contains('$id/${digest(e.value)}/${j['project_id']}') ||
            snapshot.files.containsKey(
              '90_system/git-drafts/dismissed/$id.json',
            )) {
          continue;
        }
        final draft = GitDraft(
          id: id as String,
          projectId: j['project_id'],
          repo: j['repo'],
          text: j['text'],
          hash: digest(e.value),
          commitCount: (j['commits'] as List).length,
          createdAt: timestamp(j['created_at']),
        );
        gitDrafts[draft.id] = draft;
        projects[draft.projectId]?.drafts.add(draft);
      } catch (_) {
        _problem(e.key);
      }
    }
    for (final p in projects.values) {
      p.drafts.sort((a, b) => a.id.compareTo(b.id));
    }
  }

  /// 本体が書く似ているアイデアの索引を読む。今読めているアイデアの組・束だけを使う。
  void _readIdeaIndex() {
    const path = '90_system/idea-index.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    final hash = RegExp(r'^[a-f0-9]{64}$');
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['schema_version'] != 1 ||
          j['candidates'] is! List ||
          j['groups'] is! List ||
          j['generated_at'] is! String) {
        throw const FormatException();
      }
      final generated = DateTime.parse(j['generated_at'] as String);
      for (final c in (j['candidates'] as List).cast<Map>()) {
        final ideas = c['ideas'], hashes = c['hashes'], score = c['score'];
        if (ideas is! List ||
            ideas.length != 2 ||
            hashes is! List ||
            hashes.length != 2 ||
            score is! num ||
            !ideas.every((i) => i is String && ideaIdPattern.hasMatch(i)) ||
            !hashes.every((h) => h is String && hash.hasMatch(h)) ||
            (ideas[0] as String).compareTo(ideas[1] as String) >= 0) {
          throw const FormatException();
        }
        if (ideaRecord(ideas[0]) == null || ideaRecord(ideas[1]) == null) {
          continue;
        }
        ideaCandidates.add(
          IdeaCandidate(
            ideas[0],
            ideas[1],
            score.toDouble(),
            hashes[0],
            hashes[1],
          ),
        );
      }
      for (final g in (j['groups'] as List).cast<Map>()) {
        final ideas = g['ideas'], rep = g['representative'], links = g['links'];
        if (ideas is! List ||
            ideas.length < 2 ||
            !ideas.every((i) => i is String && ideaIdPattern.hasMatch(i)) ||
            rep is! String ||
            ideas.first != rep ||
            links is! List ||
            !links.every(
              (l) =>
                  l is List &&
                  l.length == 2 &&
                  ideas.contains(l[0]) &&
                  ideas.contains(l[1]) &&
                  l[0] != l[1],
            )) {
          throw const FormatException();
        }
        final present = List<String>.from(
          ideas,
        ).where((id) => ideaRecord(id) != null).toList();
        if (present.length >= 2) {
          ideaGroups.add(
            IdeaGroup(present.first, present, {
              for (final l in links.cast<List>())
                ideaPairKey(l[0] as String, l[1] as String),
            }),
          );
        }
      }
      _ideaIndexAt = generated;
    } catch (_) {
      ideaCandidates.clear();
      ideaGroups.clear();
      _problem(path);
    }
  }

  /// 束ねる・別の話にする判断の記録（90_system/idea-links）が作られた日時。届いていない・読めない記録はnull。
  DateTime? _ideaLinkCreatedAt(String linkId) {
    final raw = snapshot.files['90_system/idea-links/$linkId.json'];
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map && j['id'] == linkId && j['created_at'] is String
          ? DateTime.parse(j['created_at'] as String)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// アイデアIDの記録。届いていなければnull。
  HubRecord? ideaRecord(String ideaId) {
    final r = records[recordId('20_ideas/$ideaId.md')];
    return r?.kind == 'idea' ? r : null;
  }

  /// このアイデアと似ている、未確認の組。似ている度合いの高い順。しまったアイデアとの組は出さない
  /// （本体も候補から外すが、索引が作り直されるまでの間も出さない）。
  List<IdeaCandidate> similarIdeas(String ideaId) => closedIdea(ideaId)
      ? const []
      : ideaCandidates
            .where((c) => c.has(ideaId) && !closedIdea(c.other(ideaId)))
            .toList();

  /// このアイデアを含む束。束ねていなければnull。
  IdeaGroup? ideaGroupOf(String ideaId) =>
      ideaGroups.where((g) => g.ideas.contains(ideaId)).firstOrNull;

  /// 反映を待っている、この組への判断の依頼。
  String? ideaLinkRequestIdFor(String a, String b) =>
      _outstandingIdeaLinks[ideaPairKey(a, b)];

  /// 反映を待っている、この下書きの見送り・入力化の依頼。
  String? draftRequestIdFor(String draftId) => _outstandingDrafts[draftId];

  /// 問いの受付と答えを結び付ける。答えは受付のaskIdか、答えの記録の受付ID（source_event_id）で探す。
  void _askRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String body,
    String? askId,
    DateTime? receivedAt,
  ) {
    final answer =
        _answers[askId] ??
        _answers.values.where((a) => a.requestId == item.id).firstOrNull;
    if (item.state == 'accepted') {
      // 本体は答えた記録を保存期間の後に片付ける（問いの受付ファイルと受領記録は残る）。
      final expired =
          receivedAt != null &&
          snapshot.loadedAt.difference(receivedAt) >
              const Duration(days: askRetentionDays);
      // 本体の設定で無効にすると、受け付け済みの問いは答え待ちのまま残る（有効に戻すと答える）。
      // 答えの記録が同期される前も同じように示す。
      final askOff = intakeFeatures.askOff;
      item.detail = answer != null
          ? askAnswerStatus(answer, askOff: askOff)
          : expired
          ? '答えは保存期間（$askRetentionDays日）を過ぎたため、本体が片付けました。'
          : askOff
          ? askDisabledWaiting
          : 'Mac miniが受け取り済み。答えは次のAI読み取りのときに作ります。';
    }
    asks.add(
      AskThread(
        question: body.trim(),
        project: m['project'] as String?,
        at: item.at ?? answer?.askedAt ?? DateTime(0),
        request: item,
        answer: answer,
      ),
    );
  }

  /// 「記録に聞く」の答え（`90_system/answers/ASK-*.json`）。形式の合わない記録は問題として示し、使わない。
  void _readAnswers() {
    final name = RegExp(
      r'^90_system/answers/(ASK-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    final evidenceId = inputIdPattern;
    for (final e in _files.entries) {
      final id = name.firstMatch(e.key)?.group(1);
      if (id == null) continue;
      try {
        final j = jsonDecode(e.value);
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final asked = j is Map ? timestamp(j['asked_at']) : null;
        if (j is! Map ||
            j['schema_version'] != 1 ||
            j['id'] != id ||
            !askStatusLabels.containsKey(j['status']) ||
            j['question'] is! String ||
            (j['question'] as String).trim().isEmpty ||
            (j['project'] != null &&
                (j['project'] is! String ||
                    !projectIdPattern.hasMatch(j['project']))) ||
            asked == null ||
            j['sentences'] is! List ||
            j['candidates'] is! List) {
          throw const FormatException();
        }
        final sentences = <AskSentence>[];
        for (final s in j['sentences'] as List) {
          if (s is! Map ||
              s['text'] is! String ||
              (s['text'] as String).isEmpty ||
              s['evidence'] is! List ||
              (s['evidence'] as List).isEmpty) {
            throw const FormatException();
          }
          final evidence = <({String inputId, String quote})>[];
          for (final v in s['evidence'] as List) {
            if (v is! Map ||
                v['input_id'] is! String ||
                !evidenceId.hasMatch(v['input_id']) ||
                v['quote'] is! String ||
                (v['quote'] as String).isEmpty) {
              throw const FormatException();
            }
            evidence.add((
              inputId: v['input_id'] as String,
              quote: v['quote'] as String,
            ));
          }
          sentences.add(AskSentence(s['text'] as String, evidence));
        }
        final candidates = <String>[];
        for (final c in j['candidates'] as List) {
          if (c is! Map ||
              c['input_id'] is! String ||
              !evidenceId.hasMatch(c['input_id'])) {
            throw const FormatException();
          }
          candidates.add(c['input_id'] as String);
        }
        _answers[id] = AskAnswer(
          id: id,
          status: j['status'] as String,
          question: j['question'] as String,
          project: j['project'] as String?,
          requestId: j['source_event_id'] is String
              ? j['source_event_id'] as String
              : null,
          askedAt: asked,
          answeredAt: timestamp(j['answered_at']),
          sentences: sentences,
          candidates: candidates,
          dropped: j['dropped'] is int ? j['dropped'] as int : 0,
          error: j['error'] is String ? j['error'] as String : null,
        );
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// 端末間でそろえる好み。壊れたファイルは問題として示し、どのまとまりも取り込まない。
  void _readSharedPreferences() {
    final raw = snapshot.files[clientPreferencesPath];
    if (raw == null) return;
    Object? j;
    try {
      j = jsonDecode(raw);
      if (newerSchema(j)) {
        _noteNewer(clientPreferencesPath);
        return;
      }
      sharedPreferences.addAll(parseSharedPreferences(j));
    } catch (_) {
      if (sharedDayStart(j) case final day?) sharedPreferences['day'] = day;
      _problem(clientPreferencesPath);
    }
  }

  String _ideaTitle(Object? id) =>
      id is String ? clip(ideaRecord(id)?.title ?? id, 30) : '不明';

  /// 判断の依頼が索引に反映されるまで、同じ組への操作を止める。
  ///
  /// 反映されたかは、索引の今の状態ではなく、依頼で作られた判断の記録より後に索引が
  /// 作られたかで決める。後からCLIや別の端末で逆の判断がされても、反映待ちのまま残さない。
  void _ideaLinkRequest(IntakeStatus item, Map m, String? linkId) {
    final ids = List<String>.from(m['idea_ids'] as List),
        key = ideaPairKey(ids[0], ids[1]);
    if (item.state == 'waiting') {
      _outstandingIdeaLinks[key] = item.id;
      return;
    }
    if (item.state != 'accepted' || linkId == null) return;
    final created = _ideaLinkCreatedAt(linkId), indexed = _ideaIndexAt;
    if (created == null || indexed == null || indexed.isBefore(created)) {
      _outstandingIdeaLinks[key] = item.id;
      item.detail = 'Mac miniが受け取り済み。似ているアイデアの一覧の同期を待っています。';
    }
  }
}
