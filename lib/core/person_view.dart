import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'next_list.dart';
import 'people.dart';
import 'record_list.dart';
import 'repository.dart';

// 1人の画面に並べるもの。頼まれていること・次に話すこと・名前の出てくる項目と記録を、いまの記録から集める。画面の部品は使わない。
//
// 本体も同じものを一覧（SUMMARY.md）に書くが、書くのはAIの読み取りのときだけなので、アプリでは記録から組み立てる。
// 1つの行は、1か所にだけ出す。

/// 1人の画面に並べるもの。
class PersonView {
  const PersonView._({
    required this.promised,
    required this.returned,
    required this.agenda,
    required this.others,
    required this.records,
    required this.projects,
    required this.list,
  });

  /// その人に頼まれていること（本体のHOMEと同じく、期日の近い順）と、返したこと（新しい順）。
  final List<NextRow> promised;
  final List<RecordEntry> returned;

  /// 次に話すこと。
  final List<NextRow> agenda;

  /// ほかに、名前か呼び名の出てくる項目（その人の返事を待っているものが先）。
  final List<NextRow> others;

  /// 名前か呼び名の出てくる、メモ・AIの作業の記録・片付けたこと・決めたこと（新しい順）。
  final List<RecordEntry> records;

  /// [records]の置き場のプロジェクトと、その件数（多い順）。
  final List<({HubProject project, int count})> projects;

  /// 行を描くのに使う、もとの一覧。
  final NextList list;

  /// 記録に、最後に名前が出てきた日。
  String? get lastDay => records.map((e) => e.day).nonNulls.firstOrNull;

  /// [picked]は[nextMarked]と同じ。
  factory PersonView.of(
    RecordBook book,
    HubPerson person, {
    required DateTime now,
    Set<String> picked = const {},
  }) {
    final repo = book.repo,
        lists = [
          for (final section in const ['next', 'open'])
            nextListOf(repo, section: section, now: now, picked: picked),
        ];
    NextRow row(({String scope, NowItemRef item}) at) =>
        nextRowOf(repo, at.scope, at.item);
    final promised = [
          for (final at in sortedPromised(repo.promisedItems(person.id)))
            row(at),
        ],
        agenda = [for (final at in repo.agendaFor(person.id)) row(at)],
        shown = {
          for (final r in [...promised, ...agenda]) r.id,
        };

    bool named(NextRow r) =>
        mentionsPerson(r.text, person) ||
        (r.item?.waiting ?? false) &&
            mentionsPerson(r.item!.waitingWho ?? '', person);
    // 「次の一手」と「まだ決めていないこと」の一覧に並ばないもの（休んでいるプロジェクトの項目と「いつかやる」）も探す。
    bool aside(String lifecycle, NowItemRef i) =>
        (lifecycle == 'paused' || i.someday) && ownItem(repo, i, picked);
    final found = <NextRow>[
      for (final list in lists)
        for (final r in list.rows)
          if (!r.candidate && !r.reading) r,
      for (final p in repo.orderedProjects)
        if (!p.merged && p.lifecycle != 'done')
          for (final i in p.nowItems)
            if (aside(p.lifecycle, i)) nextRowOf(repo, p.id, i),
      for (final i in repo.unassignedItems)
        if (!i.resolved && aside('active', i))
          nextRowOf(repo, unassignedScope, i),
    ].where((r) => named(r) && shown.add(r.id)).toList();
    bool waiting(NextRow r) => r.item?.waiting ?? false;

    // [[ ]] で指したメモは、いまの名前が出てこなくても入れる（名前を直した後など）。
    final linked = {
      for (final r in repo.personBacklinks(person.id)) r.sourceId,
    };
    final records = [
      for (final e in book.entries)
        if (e.inTab(RecordTab.all))
          if (linked.contains(e.memo?.root.sourceId) ||
              mentionsPerson(_words(e), person))
            e,
    ];
    final counts = <String, int>{};
    for (final id in records.expand((e) => e.places.toSet())) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return PersonView._(
      promised: promised,
      returned: [
        for (final d in repo.returnedTo(person.id)) ?book.find('done:${d.id}'),
      ],
      agenda: agenda,
      others: [...found.where(waiting), ...found.where((r) => !waiting(r))],
      records: records,
      projects: [
        for (final n in {...counts.values}.toList()..sort((a, b) => b - a))
          for (final p in repo.orderedProjects)
            if (counts[p.id] == n) (project: p, count: n),
      ],
      list: lists.first,
    );
  }

  /// 名前を探す文。メモでは、編集していれば、いまの文。
  static String _words(RecordEntry e) => e.memo != null
      ? e.memo!.shown.body
      : e.done?.searchText ?? [e.text, ?e.question].join('\n');
}

/// 頼まれたことを、本体のHOMEと同じ順（期日の早い順。期日のないものは後ろで、頼まれた日の古い順）に並べる。
List<({String scope, NowItemRef item})> sortedPromised(
  List<({String scope, NowItemRef item})> rows,
) => [...rows]
  ..sort((a, b) {
    final due = (a.item.due ?? '9999').compareTo(b.item.due ?? '9999');
    if (due != 0) return due;
    final since = a.item.promiseSince!.compareTo(b.item.promiseSince!);
    return since != 0 ? since : a.scope.compareTo(b.scope);
  });
