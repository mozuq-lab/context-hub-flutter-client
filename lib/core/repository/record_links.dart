part of '../repository.dart';

/// メモの [[ ]] リンク（本体が`90_system/record-links.json`に書く一覧）の読み取り。
extension HubRepositoryRecordLinks on HubRepository {
  /// 本体が書く一覧を読む。対応前の本体（ファイルがない）では読まない。読めなければ注意に出し、リンクを出さない。
  void _readRecordLinks() {
    final raw = snapshot.files[recordLinksPath];
    if (raw == null) return;
    try {
      final record = JsonRecord.decode(raw);
      if (newerSchema(record.raw)) {
        _noteNewer(recordLinksPath);
        return;
      }
      recordLinks = RecordLinks.read(record);
    } catch (error) {
      recordLinks = null;
      _problem(recordLinksPath, error);
    }
  }

  /// この記録（訂正があれば元の記録）を [[ ]] で指しているメモ。取得していないメモは除く。
  List<HubRecord> recordBacklinks(String inputId) =>
      _linkSources(recordLinks?.backlinks('input', inputId) ?? const []);

  /// このプロジェクト（統合したプロジェクトは統合先）を [[ ]] で指しているメモ。
  List<HubRecord> projectBacklinks(String projectId) => _linkSources(
    recordLinks?.backlinks('project', resolveProject(projectId)) ?? const [],
  );

  /// この人を [[ ]] で指しているメモ。
  List<HubRecord> personBacklinks(String personId) =>
      _linkSources(recordLinks?.backlinks('person', personId) ?? const []);

  /// このアイデアを [[ ]] で指しているメモ。
  List<HubRecord> ideaBacklinks(String ideaId) =>
      _linkSources(recordLinks?.backlinks('idea', ideaId) ?? const []);

  /// リンクを書いたメモの記録（新しい順。同じメモは1件）。
  List<HubRecord> _linkSources(List<RecordLink> links) {
    final seen = <String>{};
    final out = <HubRecord>[
      for (final l in links)
        if (seen.add(l.from))
          if (_inputs[l.from] case final HubRecord r) r,
    ];
    return out.reversed.toList();
  }
}
