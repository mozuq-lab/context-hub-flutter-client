part of '../repository.dart';

/// メモに書いた #タグ。一覧と件数は本体のtags.jsonを読み、記録ごとのタグは読み込んだ記録の本文から本体と同じ規則で拾う。
extension HubRepositoryTags on HubRepository {
  /// 本体が書くタグの一覧（90_system/tags.json）。読めなければ問題として示し、端末で拾ったタグだけを使う。
  void _readTagIndex() {
    const path = '90_system/tags.json';
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      int count(Object? v, {int min = 0}) {
        if (v is! int || v < min) throw const FormatException();
        return v;
      }

      final generated = timestamp(j['generated_at']);
      if (j['schema_version'] != 1 || generated == null || j['tags'] is! List) {
        throw const FormatException();
      }
      tagIndex = TagIndex(
        generatedAt: generated,
        records: count(j['records']),
        omitted: count(j['omitted']),
        tags: [
          for (final t in j['tags'] as List)
            if (t is! Map ||
                t['tag'] is! String ||
                t['key'] is! String ||
                (t['tag'] as String).isEmpty ||
                timestamp(t['last_at']) == null)
              throw const FormatException()
            else
              TagRow(
                tag: t['tag'] as String,
                // 比べる形は端末で作り直す（小文字化の細かな違いがあっても、本文から拾ったタグと同じ形で比べる）。
                key: tagKey(t['tag'] as String),
                count: count(t['count'], min: 1),
                lastAt: timestamp(t['last_at'])!,
              ),
        ],
      );
    } catch (_) {
      tagIndex = null;
      _problem(path);
    }
  }

  /// 記録の本文に書いた #タグ（出てきた順。# は付けない）。本体の一覧・`ctx find --tag`と同じく、元のメモ・作業要約ごとに、
  /// 訂正があれば最新の訂正の本文（秘密情報らしい文字列を伏せたもの）から拾う。元のメモと訂正は同じタグになる。
  /// 本人が足した行動とその訂正、アイデア・知識・NOWでは空。
  List<String> tagsOf(HubRecord r) {
    final chain = correctionChainOf(r.id);
    if (chain == null ||
        !const ['memo', 'work-summary'].contains(chain.first.kind)) {
      return const [];
    }
    return _tagsOf.putIfAbsent(
      chain.first.id,
      () => extractTags(
        redactSecrets(chain.last.body, extra: secretPolicy.extra),
      ),
    );
  }

  /// 選べるタグの一覧。本体の一覧（すべての記録の件数）を先に、本体の一覧にない、読み込んだ記録のタグを後に並べる。
  /// [count]は本体の一覧の件数、ないときは読み込んだ記録で数えた件数。
  List<({String tag, String key, int count})> get tagChoices =>
      _tagChoices ??= _collectTagChoices();

  List<({String tag, String key, int count})> _collectTagChoices() {
    final local = <String, ({String tag, int count, DateTime at})>{};
    for (final r in records.values) {
      // 訂正は元のメモと同じタグなので、元のメモの1件として数える（本体の一覧と同じ）。
      if (r.kind == 'correction' || hiddenBySplit(r.sourceId)) continue;
      for (final tag in tagsOf(r)) {
        final key = tagKey(tag), at = r.at ?? DateTime(0), old = local[key];
        local[key] = (
          tag: old?.tag ?? tag,
          count: (old?.count ?? 0) + 1,
          at: old == null || at.isAfter(old.at) ? at : old.at,
        );
      }
    }
    final index = tagIndex?.tags ?? const <TagRow>[];
    final known = {for (final t in index) t.key};
    final rest = local.entries.where((e) => !known.contains(e.key)).toList()
      ..sort((a, b) => b.value.at.compareTo(a.value.at));
    return [
      for (final t in index) (tag: t.tag, key: t.key, count: t.count),
      for (final e in rest)
        (tag: e.value.tag, key: e.key, count: e.value.count),
    ];
  }
}
