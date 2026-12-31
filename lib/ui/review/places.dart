part of '../review_view.dart';

/// 方針・知識を使う場所の1つ。[key]は、選んだ場所を覚えておく名前（プロジェクトのID。「すべてのメモ」は空の文字列）。
typedef AdoptionPlace = ({String key, String label, AdoptionTarget target});

/// 候補[item]を使う場所に選べるもの。メモに書かれていたプロジェクトとAIが推測したプロジェクトを先に、すべてのメモを最後に置く。
/// 統合したプロジェクトと、一覧と食い違うプロジェクトは選べない。
List<AdoptionPlace> adoptionPlaces(HubRepository repo, ReviewCandidate item) {
  final review = repo.review;
  String? source(Object? id) =>
      item.projectSuggestions
              .where((s) => s['projectId'] == id)
              .firstOrNull?['source']
          as String?;
  final places = [
    for (final p in review.projects)
      if (repo.projects[p['id']] case final project? when !project.merged)
        if (AdoptionTarget.project(project.id, p['hash'] as String?)
            case final target when review.targetAvailable(target))
          (
            key: project.id,
            label: switch (source(project.id)) {
              null || 'explicit' => project.title,
              _ => '${project.title}（AIの推測）',
            },
            target: target,
          ),
  ];
  return [
    ...places.where((p) => source(p.key) != null),
    ...places.where((p) => source(p.key) == null),
    (key: '', label: 'すべてのメモ', target: AdoptionTarget.global()),
  ];
}

/// 候補[item]を使う場所。本人が選んでいれば（[chosen]は、候補のIDと選んだ場所の[AdoptionPlace.key]）それを、なければメモに
/// 書かれていた場所を使う。どちらもなければ（選んだ場所が使えなくなったときも）null。
AdoptionPlace? adoptionPlaceOf(
  ReviewCandidate item,
  List<AdoptionPlace> places,
  Map<String, String> chosen,
) {
  AdoptionPlace? find(Object? key) =>
      places.where((p) => p.key == key).firstOrNull;
  if (chosen.containsKey(item.id)) return find(chosen[item.id]);
  final suggested = item.suggestedTarget;
  return (suggested?.scope == 'project' ? find(suggested!.projectId) : null) ??
      find(
        item.projectSuggestions
            .where((s) => s['source'] == 'explicit')
            .firstOrNull?['projectId'],
      );
}

/// 使う場所の名前。プロジェクトは名前で示し、分からないとき（未同期など）だけIDで示す。
String placeName(HubController c, AdoptionTarget target) =>
    target.scope == 'global'
    ? 'すべてのメモ'
    : _projectTitle(c, target.projectId) ?? target.projectId!;

/// プロジェクトの名前。分からないときはnull。
String? _projectTitle(HubController c, String? id) {
  final title = c.repository?.projects[id]?.title;
  return title == null || title.trim().isEmpty ? null : title;
}
