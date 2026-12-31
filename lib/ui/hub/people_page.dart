import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/people.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart';
import '../markdown_view.dart';
import '../people_view.dart';
import '../save_checks.dart';
import '../undo.dart' show unsavedNotice;
import 'backlink_section.dart';
import 'hub_common.dart';
import 'agenda_section.dart';
import 'promise_delegation_section.dart';
import 'hub_view.dart';

/// 人ごとの見返しの画面と、人の登録・変更・外す。
extension HubPeople on HubViewState {
  /// 1人の画面。本体が作った一覧（SUMMARY.md）を、元の記録へのリンク付きで読む。
  List<Widget> personView(HubPerson person) {
    final page = person.page,
        requested = repo.personRequestIdFor(person.id) != null,
        busy =
            !repo.intakeFeatures.people ||
            c.captureWarning != null ||
            c.loading ||
            c.saving ||
            requested;
    return [
      title(
        label: '人',
        person.name,
        [
          if (person.aliases.isNotEmpty) '呼び名: ${person.aliases.join('、')}',
          if (page != null)
            '生成: ${timeLabel(page.generatedAt)} · 読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
        ].join('\n'),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const Key('person-edit'),
            onPressed: busy ? null : () => editPerson(person),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('名前と呼び名'),
          ),
          OutlinedButton.icon(
            key: const Key('person-remove'),
            onPressed: busy ? null : () => removePerson(person),
            icon: const Icon(Icons.person_remove_outlined, size: 18),
            label: const Text('登録を外す'),
          ),
        ],
      ),
      if (requested)
        const Padding(
          key: Key('person-requested'),
          padding: EdgeInsets.only(top: 12),
          child: NoticeBox('この人への依頼が反映待ちです。Mac miniで処理されると反映されます。'),
        ),
      const SizedBox(height: 16),
      // 頼まれていること（返すもの）は、次に話すことより前に置く（会う前・連絡する前に確かめる）。
      ...promiseSection(person),
      ...agendaSection(person),
      // 本人がメモに [[名前]] と書いたメモ。
      ...backlinkSection(repo.personBacklinks(person.id), tag: 'person'),
      if (page == null)
        const Text(
          'まだ一覧が作られていません。Mac miniで次のAI読み取りが終わり、同期されると表示されます。',
          key: Key('person-page-missing'),
          style: TextStyle(height: 1.7),
        )
      else ...[
        for (final warning in page.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: NoticeBox(warning),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: SafeMarkdown(
              key: const Key('person-body'),
              text: withoutPromiseSection(withoutAgendaSection(page.body)),
              sourcePath: personPagePath(person.id),
              controller: c,
              onRecord: open,
            ),
          ),
        ),
      ],
    ];
  }

  Future<void> addPerson() async {
    final personId = newPersonId();
    final next = await showDialog<PersonDraft>(
      context: context,
      builder: (_) => PersonDialog(people: repo.peopleForOverlap),
    );
    if (next == null || !mounted) return;
    await sendPerson(
      () => c.requestPerson(personId, 'add', draft: next),
      '「${next.name}」の登録を依頼しました。Mac miniで処理されると、次のAI読み取りから一覧が作られます。',
    );
  }

  Future<void> editPerson(HubPerson person) async {
    final next = await showDialog<PersonDraft>(
      context: context,
      builder: (_) =>
          PersonDialog(person: person, people: repo.peopleForOverlap),
    );
    if (next == null || !mounted) return;
    await sendPerson(
      () => c.requestPerson(
        person.id,
        'edit',
        expectedHash: person.definitionHash,
        draft: next,
      ),
      '名前と呼び名の変更を依頼しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> removePerson(HubPerson person) async {
    if (!await confirmAction(
          '${person.name}の登録を外す',
          '人の登録と、この人の一覧（SUMMARY.md）を消すよう依頼します。メモやAIの作業の記録などの記録は消えません。あとでもう一度登録できます。',
          '登録を外す',
        ) ||
        !mounted) {
      return;
    }
    await sendPerson(
      () => c.requestPerson(
        person.id,
        'remove',
        expectedHash: person.definitionHash,
      ),
      '登録を外す依頼をしました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> sendPerson(
    Future<CaptureResult> Function() send,
    String done,
  ) async {
    try {
      final result = await send();
      told.say(result.saved ? done : unsavedNotice);
    } catch (e) {
      tellFailure(e);
    }
  }
}
