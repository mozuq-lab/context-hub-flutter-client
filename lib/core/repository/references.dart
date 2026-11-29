part of '../repository.dart';

/// 資料棚（資料を加える・外す）と人（登録・変更・外す）の読み取り。
extension HubRepositoryReferences on HubRepository {
  /// まだ反映されていない、この人への変更・外す依頼のREQ ID。
  String? personRequestIdFor(String personId) => _outstandingPeople[personId];

  /// 本体が記録した、この人の最新の変更記録ID。
  String? latestPersonChangeId(String personId) {
    final ids =
        _personChanges.values
            .where((c) => c['person_id'] == personId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// 最後に出てきた日の新しい順（まだ出てきていない人は後ろ、名前順）。
  /// 名前・呼び名の重なりを確かめる相手。反映待ちの登録依頼の人も含める（本体は後の依頼を受け付けないため）。
  List<HubPerson> get peopleForOverlap => [
    ...people.values,
    for (final p in pendingPersonAdds)
      HubPerson(
        id: p.personId,
        name: p.name,
        aliases: p.aliases,
        definitionHash: '',
      ),
  ];

  List<HubPerson> get orderedPeople => people.values.toList()
    ..sort((a, b) {
      final at = a.lastSeen, bt = b.lastSeen;
      if (at != null && bt != null && at != bt) return bt.compareTo(at);
      if ((at == null) != (bt == null)) return at == null ? 1 : -1;
      return a.name.compareTo(b.name);
    });

  void _readPersonChanges() {
    final pattern = RegExp(
      r'^90_system/people/(PPL-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['person_id'] is! String ||
            !['add', 'edit', 'remove'].contains(j['action'])) {
          throw const FormatException();
        }
        _personChanges[j['id'] as String] = j;
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// 資料を加える・外す記録（90_system/reference-marks/）の作成時刻と、資料の一覧（90_system/references.json）を読む。
  /// 記録は依頼の反映の確認にだけ使い、資料棚に載るかは本体が書いた一覧に従う（判断の順の規則を本体と二重に持たない）。
  void _readReferences() {
    final pattern = RegExp(
      r'^90_system/reference-marks/(REFM-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final at = timestamp(j['created_at']);
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['input_id'] is! String ||
            !inputIdPattern.hasMatch(j['input_id']) ||
            !const ['add', 'remove'].contains(j['action']) ||
            at == null) {
          throw const FormatException();
        }
        _referenceMarkTimes[j['id'] as String] = at;
      } catch (_) {
        _problem(e.key);
      }
    }
    const path = '90_system/references.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      final generated = timestamp(j['generated_at']);
      if (j['schema_version'] != 1 ||
          generated == null ||
          j['entries'] is! List ||
          j['removed'] is! List) {
        throw const FormatException();
      }
      List<String> strings(Object? v) {
        if (v is! List || !v.every((x) => x is String)) {
          throw const FormatException();
        }
        return List<String>.from(v);
      }

      String? optional(Object? v) {
        if (v != null && v is! String) throw const FormatException();
        return v as String?;
      }

      final entries = <ReferenceEntry>[
        for (final e in j['entries'] as List)
          if (e is Map &&
              e['input_id'] is String &&
              inputIdPattern.hasMatch(e['input_id']) &&
              e['label'] is String &&
              const ['person', 'ai'].contains(e['added_by']) &&
              e['unorganized'] is bool &&
              e['skipped_urls'] is int &&
              e['corrected'] is bool &&
              e['pending_correction'] is bool)
            ReferenceEntry(
              inputId: e['input_id'] as String,
              label: e['label'] as String,
              title: optional(e['title']),
              aiSummary: optional(e['ai_summary']),
              addedByPerson: e['added_by'] == 'person',
              markId: optional(e['mark_id']),
              unorganized: e['unorganized'] as bool,
              failed: e['failed'] == true,
              // URLは本体がhttp・httpsだけを載せる。念のため、それ以外は開かない（載せない）。
              urls: strings(
                e['urls'],
              ).where((u) => RegExp(r'^https?://').hasMatch(u)).toList(),
              skippedUrls: e['skipped_urls'] as int,
              // 添えたファイルは、本体が書く05_filesの場所だけを開く（形が違えば示さない）。
              file: HubFile.fromJson(e['file']),
              projects: strings(e['projects']),
              project: optional(e['project']),
              corrected: e['corrected'] as bool,
              pendingCorrection: e['pending_correction'] as bool,
              occurredAt: timestamp(e['occurred_at']),
            )
          else
            throw const FormatException(),
      ];
      final removed = <RemovedReference>[
        for (final e in j['removed'] as List)
          if (e is Map &&
              e['input_id'] is String &&
              inputIdPattern.hasMatch(e['input_id']) &&
              e['label'] is String)
            RemovedReference(
              inputId: e['input_id'] as String,
              label: e['label'] as String,
              title: optional(e['title']),
              markId: optional(e['mark_id']),
              file: HubFile.fromJson(e['file']),
              projects: strings(e['projects']),
              project: optional(e['project']),
              removedAt: timestamp(e['removed_at']),
              occurredAt: timestamp(e['occurred_at']),
            )
          else
            throw const FormatException(),
      ];
      referenceIndex = ReferenceIndex(
        generatedAt: generated,
        marksThrough: timestamp(j['marks_through']),
        entries: entries,
        removed: removed,
      );
    } catch (_) {
      _problem(path);
    }
  }

  /// 資料の名前に秘密情報らしい文字列があるか。名前は資料棚とHOMEにそのまま載るため、本体も断る。
  bool secretInReferenceTitle(String title) =>
      (secretPolicy.usable ? secretPolicy : SecretPolicy.builtin)
          .find(title)
          .isNotEmpty;

  /// このメモ（訂正を除いた元の入力のID）が資料棚に載っていれば、その資料。
  ReferenceEntry? referenceEntryOf(String inputId) => referenceIndex?.entries
      .where((e) => e.inputId == inputId)
      .firstOrNull;

  /// このメモを本人が資料棚から外していれば、その記録。
  RemovedReference? removedReferenceOf(String inputId) => referenceIndex
      ?.removed
      .where((e) => e.inputId == inputId)
      .firstOrNull;

  /// このプロジェクトの資料棚に載る資料（新しい順）。統合元のプロジェクトに結び付いた資料も、統合先の資料として並べる。
  List<ReferenceEntry> referencesFor(String projectId) {
    final ids = {projectId, for (final p in mergedSources(projectId)) p.id};
    return [
      for (final e in referenceIndex?.entries ?? const <ReferenceEntry>[])
        if (e.projects.any(ids.contains)) e,
    ];
  }

  /// このプロジェクトに結び付いていた、本人が外した資料（外した日時の新しい順）。
  List<RemovedReference> removedReferencesFor(String projectId) {
    final ids = {projectId, for (final p in mergedSources(projectId)) p.id};
    return [
      for (final e in referenceIndex?.removed ?? const <RemovedReference>[])
        if (e.projects.any(ids.contains)) e,
    ];
  }

  /// どのプロジェクトにも結び付いていない資料（新しい順）。
  List<ReferenceEntry> get unassignedReferences => [
    for (final e in referenceIndex?.entries ?? const <ReferenceEntry>[])
      if (e.projects.isEmpty) e,
  ];

  /// どのプロジェクトにも結び付いていない、本人が外した資料。
  List<RemovedReference> get unassignedRemovedReferences => [
    for (final e in referenceIndex?.removed ?? const <RemovedReference>[])
      if (e.projects.isEmpty) e,
  ];

  /// 反映を待っている、このメモの資料の依頼（加える・名前を変える・外す・戻す）。
  String? referenceRequestIdFor(String inputId) =>
      _outstandingReferences[inputId];

  /// 資料の依頼の反映状況。本体が記録を一覧に反映し（一覧の[ReferenceIndex.marksThrough]が記録の作成時刻以降）、
  /// 同期されていれば反映済みとする。一覧で効いている記録が別の記録なら、より新しい判断が優先されたと示す。
  /// 一覧を読めないときは、反映を確かめられないと示し、ほかの操作を止めない。
  void _referenceRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final inputId = m['input_id'] as String;
    if (item.state == 'waiting') {
      _outstandingReferences[inputId] = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    final index = referenceIndex, at = _referenceMarkTimes[recordId];
    if (index == null) {
      item.detail = 'Mac miniが受け取り済み。資料の一覧を読めないため、反映を確かめられません。';
      return;
    }
    final through = index.marksThrough ?? index.generatedAt;
    if (at == null || through.isBefore(at)) {
      _outstandingReferences[inputId] = item.id;
      item.detail = 'Mac miniが受け取り済み。資料棚の同期を待っています。';
      return;
    }
    final current =
        referenceEntryOf(inputId)?.markId ?? removedReferenceOf(inputId)?.markId;
    item.detail = current != null && current != recordId
        ? 'Mac miniが受け取りましたが、より新しい判断が資料棚に効いています。'
        : '資料棚に反映しました。';
  }

  /// 資料として保存したメモの反映状況。保存したメモが資料の一覧（資料棚か外した資料）に載るまで、反映待ちとする。
  void _captureReferenceRequest(IntakeStatus item, String? inputId) {
    if (inputId == null ||
        !['accepted', 'organized', 'failed'].contains(item.state)) {
      return;
    }
    final index = referenceIndex;
    if (index == null) return;
    if (referenceEntryOf(inputId) == null &&
        removedReferenceOf(inputId) == null) {
      _outstandingReferences[inputId] = item.id;
    }
  }

  /// 資料の依頼の表示名（資料の名前・要約か、メモの題）。
  String _referenceTitle(String inputId) => clip(
    referenceEntryOf(inputId)?.label ??
        removedReferenceOf(inputId)?.label ??
        _inputs[inputId]?.title ??
        inputId,
    80,
  );

  /// 定義を書き換える依頼（状態変更・名前と別名・キーワードの変更）の反映状況を、
  /// 本体の変更記録と現在の定義hashから判断する。同じ定義へ戻る変更（休止→再開）でも、古い依頼を未反映と扱わない。
  /// 人の登録・変更・外す依頼の状態。定義が依頼の前のままなら反映待ちとして、同じ人への依頼を重ねない。
  void _personRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? changeId,
  ) {
    final personId = m['person_id'] as String,
        action = m['action'] as String,
        current = people[personId]?.definitionHash,
        record = _personChanges[changeId],
        what = switch (action) {
          'add' => '人の登録',
          'edit' => '名前・呼び名の変更',
          _ => '人を外す操作',
        };
    // 登録は、まだ定義がない間が反映待ち。変更・外すは、確認した定義のままの間が反映待ち。
    final before = action == 'add' ? null : m['person_hash'] as String?;
    var waiting = false;
    if (item.state == 'accepted') {
      if (record == null) {
        waiting = current == before;
        item.detail = waiting
            ? 'Mac miniが受け取り済み。人の定義の同期を待っています。'
            : 'Mac miniが受け取り済み。変更記録の同期を待っています。';
      } else if (current == record['before_hash'] &&
          latestPersonChangeId(personId) == changeId) {
        waiting = true;
        item.detail = 'Mac miniが受け取り済み。人の定義の同期を待っています。';
      } else {
        item.detail = current == record['after_hash']
            ? '$whatをMac miniが反映しました。'
            : '$whatをMac miniが反映しました（その後に別の変更があります）。';
      }
    } else if (item.state == 'waiting') {
      waiting = current == before;
    }
    if (!waiting) return;
    if (action == 'add') {
      pendingPersonAdds.add(
        PendingPersonAdd(
          requestId: item.id,
          personId: personId,
          name: m['name'] as String,
          aliases: [
            for (final a in (m['aliases'] as List?) ?? const []) a as String,
          ],
          state: item.state,
        ),
      );
    } else {
      _outstandingPeople[personId] = item.id;
    }
  }
}
