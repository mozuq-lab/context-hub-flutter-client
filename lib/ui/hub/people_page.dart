import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/people.dart';
import '../../core/person_view.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../people_view.dart';
import '../send_written.dart';
import '../undo.dart' show sendRequest;
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_pane.dart';
import 'record_nav.dart';
import 'record_rows.dart';
import 'records_page.dart';
import 'screen_head.dart';

/// 1人の画面と、人の登録・変更・外す。
extension HubPeople on HubViewState {
  /// はじめに並べる、記録の数と、ほかのもの（やること・プロジェクト）の数。
  static const _first = 10, _few = 7, _records = 'person-records';

  /// 並べるもの。同じ記録の間は、描き直しても集め直さない。
  PersonView _view(HubPerson person) {
    final now = DateTime.now(),
        picked = c.today.keys.toSet(),
        key = (repo, person.id, hubToday(now), picked.join('\n'));
    if (personSeen case (final at, final view)? when at == key) return view;
    final view = PersonView.of(book, person, now: now, picked: picked);
    personSeen = (key, view);
    return view;
  }

  /// 会う前や連絡する前に読み返す画面。頼まれていること・次に話すこと・残っていること・名前の出てくる記録の順に並べる。
  Widget personScreen(HubPerson person, List<Widget> notices) {
    final view = _view(person),
        today = hubToday(),
        shown = view.records.take(listLimit(_records, _first)).toList();
    return columns(
      at: 'person:${person.id}',
      rows: [
        for (final row in [...view.promised, ...view.agenda, ...view.others])
          row.id,
        for (final e in shown) e.id,
      ],
      notices: notices,
      middle: (frame) {
        final look = HubLook.of(context), rows = listView(view.list, frame);
        return [
          pageHead(
            person.name,
            wide: frame.wide,
            place: '人',
            titleKey: const Key('person-title'),
            note: view.lastDay == null
                ? null
                : '最後に出てきたのは${nextWritten(view.lastDay!, today)}',
            noteKey: const Key('person-last'),
          ),
          if (person.aliases.isNotEmpty)
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: PhraseText(
                  '呼び名: ${person.aliases.join('、')}',
                  key: const Key('person-called'),
                  style: look.noteStyle,
                ),
              ),
            ),
          if (repo.personRequestIdFor(person.id) case final id?)
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: waitingLine(
                  'この人の登録の変更は、まだ反映されていません。',
                  key: const Key('person-requested'),
                  requestId: id,
                ),
              ),
            ),
          if (view.promised.isNotEmpty || view.returned.isNotEmpty)
            _promised(view, rows, frame),
          ?_agenda(view, rows),
          if (view.others.isNotEmpty)
            _rows(
              'person-others',
              '残っていること',
              view.others,
              rows,
              note: '名前が出てくるもの',
            ),
          screenPart(_records, [
            nextInset(
              HubSection(
                '名前が出てくる記録',
                key: const Key(_records),
                count: view.records.isEmpty ? null : view.records.length,
              ),
            ),
            if (view.records.isEmpty)
              nextInset(
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: PhraseText(
                    '名前か呼び名の出てくるメモは、まだありません。',
                    key: const Key('person-records-empty'),
                    style: look.noteStyle,
                  ),
                ),
              )
            else
              const SizedBox(height: 6),
          ]),
          ...recordPages(
            'person',
            [for (final e in shown) (entry: e, older: null, summary: null)],
            RecordListing(
              wide: frame.wide,
              tokens: [
                for (final name in [person.name, ...person.aliases])
                  foldName(name),
              ],
              marked: false,
              picked: frame.wide ? nextPicked : null,
            ),
          ),
          ?moreLine(
            _records,
            view.records.length,
            (i) => view.records[i].id,
            key: const Key('person-records-more'),
            title: '名前が出てくる記録の',
            first: _first,
          ),
          if (view.projects.isNotEmpty) _projects(view),
          _about(person),
        ];
      },
      side: recordSide,
    );
  }

  /// やることのまとまり。「いつかやる」へ移したものと、休んでいるプロジェクトのものには、そのことを添える。
  Widget _rows(
    String name,
    String title,
    List<NextRow> list,
    NextView view, {
    String? note,
    List<Widget> below = const [],
  }) => screenPart(name, [
    nextInset(
      HubSection(title, key: Key(name), count: list.length, note: note),
    ),
    const SizedBox(height: 4),
    ...limitedRows(
      name,
      title,
      list,
      limit: _few,
      line: (row, _) => nextRow(
        row,
        view,
        lead: [
          if (row.item?.someday ?? false) 'いつかやる',
          if (row.project?.lifecycle == 'paused') '休んでいるプロジェクト',
        ],
      ),
    ),
    ...below,
  ]);

  /// この人に頼まれていることと、返したこと。
  Widget _promised(PersonView view, NextView rows, ColumnFrame frame) {
    const name = 'person-returned';
    final returned = view.returned,
        fold = returned.isEmpty
            ? null
            : HubFold(
                '返したこと',
                tapKey: const Key(name),
                focusNode: nextLine(name),
                note: '${returned.length}件',
                open:
                    nextOpened.contains(name) ||
                    returned.any((e) => e.id == nextPicked),
                onChanged: (open) => refresh(() {
                  open ? nextOpened.add(name) : nextOpened.remove(name);
                  if (!open && returned.any((e) => e.id == nextPicked)) {
                    nextPicked = null;
                  }
                }),
                children: cutList(
                  '$name-list',
                  '返したこと',
                  returned,
                  limit: _few,
                  indent: true,
                  (e, _) => closedRow(e, frame, key: Key('$name-${e.id}')),
                ),
              );
    return view.promised.isEmpty
        ? screenPart(name, [fold!])
        : _rows(
            'person-promised',
            'この人に頼まれていること',
            view.promised,
            rows,
            below: [?fold],
          );
  }

  /// 次に話すこと。1つもなければ、付け方を添える。
  Widget? _agenda(PersonView view, NextView rows) {
    const name = 'person-agenda', title = '次に話すこと';
    if (view.agenda.isNotEmpty) return _rows(name, title, view.agenda, rows);
    if (!repo.intakeFeatures.agenda) return null;
    return screenPart(name, [
      nextInset(const HubSection(title, key: Key(name))),
      nextInset(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: PhraseText(
            'まだありません。やることの「ほか」で「次に話すことにする」を選ぶと、ここに並びます。',
            key: const Key('person-agenda-empty'),
            style: HubLook.of(context).noteStyle,
          ),
        ),
      ),
    ]);
  }

  /// 記録の置き場のプロジェクト。
  Widget _projects(PersonView view) => screenPart('person-projects', [
    nextInset(const HubSection('関わったプロジェクト', key: Key('person-projects'))),
    const SizedBox(height: 4),
    ...cutList(
      'person-projects',
      '関わったプロジェクト',
      view.projects,
      limit: _few,
      (p, i) => HubLine(
        p.project.title,
        key: Key('person-project-${p.project.id}'),
        note: '${p.count}件',
        ruled: i > 0,
        onPressed: () => widget.onNavigate('project:${p.project.id}'),
      ),
    ),
  ]);

  /// 集め方の説明と、登録を直す・外す操作。
  Widget _about(HubPerson person) {
    final look = HubLook.of(context),
        supported = repo.intakeFeatures.people,
        able = !busy && repo.personRequestIdFor(person.id) == null;
    return screenPart('person-about', [
      nextInset(const HubSection('この人の登録')),
      nextInset(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: PhraseText(
            '名前か呼び名が出てくるものを集めています。同じ名前の別の人や、名前を含む別の語も拾うことがあります。'
            '${supported ? '' : '登録を直したり外したりするには、Mac miniの本体の更新が要ります。'}',
            key: const Key('person-about'),
            style: look.noteStyle,
          ),
        ),
      ),
      if (supported)
        nextInset(
          Wrap(
            spacing: 18,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                key: const Key('person-edit'),
                onPressed: able ? () => editPerson(person) : null,
                child: const Text('名前と呼び名を直す'),
              ),
              HubLink(
                '登録を外す',
                key: const Key('person-remove'),
                onPressed: able ? () => removePerson(person) : null,
              ),
            ],
          ),
        ),
    ]);
  }

  // ---- 登録 ----

  Future<void> addPerson() async {
    final personId = newPersonId();
    await sendWritten<PersonEdit>(
      context,
      c,
      name: 'person/new',
      form: (written) =>
          PersonDialog(initial: written?.next, people: repo.peopleForOverlap),
      send: (edit) => c.requestPerson(personId, 'add', draft: edit.next),
      saved: (edit) =>
          '「${edit.next.name}」の登録を依頼しました。Mac miniで処理されると、この人の画面を開けます。',
    );
  }

  Future<void> editPerson(HubPerson person) async {
    // 開くたびに控える、いまの名前と呼び名（書いている間に、別の端末などで変わっていたら、書いた内容を合わせる）。
    var seen = person;
    await sendWritten<PersonEdit>(
      context,
      c,
      name: 'person/${person.id}',
      form: (written) {
        seen = repo.people[person.id] ?? person;
        return PersonDialog(
          person: seen,
          initial: written == null ? null : rebasePerson(written, seen),
          people: repo.peopleForOverlap,
        );
      },
      // 呼び名を消しただけなら、残す文はない。
      hasWords: (edit) =>
          edit.next.name != edit.seen?.name ||
          edit.next.aliases.any((a) => !edit.seen!.aliases.contains(a)),
      send: (edit) => c.requestPerson(
        person.id,
        'edit',
        expectedHash: seen.definitionHash,
        draft: edit.next,
      ),
      saved: (_) => '名前と呼び名の変更を依頼しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> removePerson(HubPerson person) async {
    if (!await confirmAction(
          '${person.name}の登録を外す',
          '人の登録と、本体が作ったこの人の一覧を消すよう依頼します。メモやAIの作業の記録などは消えません。あとでもう一度登録できます。',
          '登録を外す',
        ) ||
        !mounted) {
      return;
    }
    await sendRequest(
      context,
      c,
      () => c.requestPerson(
        person.id,
        'remove',
        expectedHash: person.definitionHash,
      ),
      '登録を外す依頼をしました。Mac miniで処理されると反映されます。',
    );
  }
}
