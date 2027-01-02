part of 'work_items.dart';

const _events = {
  'create': '本人が追加',
  'accept': '採用',
  'edit': '編集',
  'select': '今日に追加',
  'unselect': '今日の選択から外した',
  'link': '関連付け',
  'dismiss': '見送り',
  'restore': '候補に戻した',
  'undo_accept': '採用・関連付けを取り消した',
  'complete': '完了',
  'reopen': '再開',
  'close': '結論なしで終了',
  'hold': '保留',
  'resume': '検討を再開',
  'decide': '結論を記録',
  'reconsider': '再検討',
  'withdraw': '決定を撤回',
};

/// 比較画面から従来の操作を送らないよう、原文は読むだけの画面で開く。
Future<void> showWorkSource(BuildContext context, HubRecord record) =>
    showForm<void>(
      context,
      (ctx) => HubAlertDialog(
        title: Text(record.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        onClose: () => Navigator.pop(ctx),
        content: SizedBox(
          width: 520,
          child: DialogScroll(child: SelectableText(record.body)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );

extension _Sources on _ItemState {
  // 本体の一覧と原文のどちらが先に届いても、古い引用から確定しない。
  ({bool pending, bool old, HubRecord? newer}) correctionFor(WorkRow source) {
    final repo = c.repository;
    final id = source['input_id'], revision = source['revision'];
    final pending = repo?.correctionRequestIdForInput(id) != null;
    final correction = rows('corrections')
        .where((r) => r['input_id'] == id && r['revision'] == revision)
        .firstOrNull;
    final latest = correction?['latest_id'];
    final root = repo?.inputRecord(id);
    final chain = root == null ? null : repo?.correctionChainOf(root.id);
    if (chain != null &&
        chain.last.sourceId != revision &&
        chain.any((entry) => entry.sourceId == revision)) {
      return (pending: pending, old: true, newer: chain.last);
    }
    return (
      pending: pending,
      old: correction != null,
      newer: latest == null ? null : repo?.inputRecord(latest),
    );
  }

  // 新形式で変更した現在の印とは区別し、切り替えた時点で残っていた内容を読むだけにする。
  Iterable<Widget> legacyMarks(WorkRow marks) sync* {
    Iterable<String> values(Object? list) =>
        list is List ? list.whereType<String>() : const [];
    Iterable<WorkRow> records(Object? list) =>
        list is List ? list.whereType<WorkRow>() : const [];
    String join(Iterable<Object?> parts) =>
        parts.whereType<String>().where((p) => p.isNotEmpty).join(' ・ ');
    for (final (key, label) in [
      ('wait', '返事待ち'),
      ('delegation', '委任'),
      ('progress', '取りかかり中'),
      ('promise', '頼まれたこと'),
      ('someday', 'いつかやる'),
    ]) {
      if (marks[key] case final WorkRow m) {
        yield Text(
          join([
            label,
            m['since'],
            m['who'],
            m['person'],
            m['to'],
            m['note'],
            if (m['reviewed'] case final String day) '見直し $day',
          ]),
        );
      }
    }
    if (marks['effort'] case final String effort) {
      yield Text('手間　${itemEffortLabels[effort] ?? effort}');
    }
    if (marks['contexts'] case final List tags) {
      yield Text('場所・道具　${values(tags).join('、')}');
    }
    if (marks['schedule'] case final WorkRow m) {
      if (m['due'] case final String due) {
        yield Text(
          join([
            '期日',
            due,
            switch (m['firmness']) {
              'firm' => '必ず',
              'soft' => '目安',
              _ => null,
            },
          ]),
        );
      }
      if (m['repeat'] != null) {
        try {
          yield Text('繰り返し　${RepeatRule.parse(m['repeat']).label}');
        } on FormatException {
          yield const Text('以前の繰り返しの間隔を読み取れません。');
        }
      }
      if (m['review_after'] case final String day) yield Text('見直す日　$day');
    }
    if (marks['steps'] case final WorkRow steps) {
      for (final (i, text) in values(steps['items']).indexed) {
        final done = steps['done'];
        yield Text('手順${i + 1}　${done is int && i < done ? '済み　' : ''}$text');
      }
    }
    if (marks['agenda'] case final String person) yield Text('次に話す相手　$person');
    if (marks['milestone'] case final String id) yield Text('節目　$id');
    for (final block in records(marks['blocks'])) {
      if (block['text'] case final String text) yield Text('先に済ませること　$text');
    }
    if (marks['question'] case final WorkRow q) {
      yield Text(
        join(['AIからの質問', q['asked_on'], q['text'], ...values(q['choices'])]),
      );
      if (q['answer'] case final String answer) yield Text('答え　$answer');
    }
    if (marks['options'] case {'options': final WorkRow options}) {
      for (final option in records(options['list'])) {
        yield Text(
          join([
            '選択肢',
            option['label'],
            if (option['pros'] case final String pros) '良い点　$pros',
            if (option['cons'] case final String cons) '気になる点　$cons',
          ]),
        );
      }
    }
    for (final (key, label) in [('references', '資料'), ('notes', 'メモ')]) {
      for (final (i, ref) in records(marks[key]).indexed) {
        final id = ref['input_id'] ?? ref['id'];
        final record = id is String ? c.repository?.inputRecord(id) : null;
        if (record != null) {
          yield TextButton(
            onPressed: () => showWorkSource(context, record),
            child: Text(join([label, ref['title'] ?? record.title])),
          );
        } else {
          yield SelectableText(
            join([label, ref['title'], id, ref['url']]),
            key: PageStorageKey(('work-reference', key, i)),
          );
        }
      }
    }
    for (final event in [
      ...records(marks['resolutions']),
      ...records(marks['occurrences']),
    ]) {
      final label = switch (event['action']) {
        'resolve' => event['section'] == 'open' ? '検討を終了' : '作業を完了',
        'reopen' => '再開',
        'exclude' => '外した',
        'done' => '繰り返しの今回分を完了',
        'skip' => '繰り返しの今回分を見送り',
        _ => '旧版の操作',
      };
      yield SelectableText(
        join([
          label,
          if (event['created_at'] case final String at)
            timeLabel(DateTime.tryParse(at)),
          event['text'],
          if (event['due'] case final String due) '$dueの回',
          event['note'],
          event['id'],
        ]),
        key: PageStorageKey(('work-event', event['id'])),
      );
    }
  }

  Iterable<Widget> sources() sync* {
    if (!widget.candidate && row['legacy_marks'] is WorkRow) {
      final marks = row['legacy_marks'] as WorkRow;
      yield KeyedSubtree(
        key: PageStorageKey(('work-legacy-marks', vault, row['item_id'])),
        child: ExpansionTile(
          key: const Key('work-legacy-marks'),
          title: const Text('移行時の印と経緯'),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: legacyMarks(marks).toList(),
        ),
      );
    }
    final refs = widget.candidate
        ? [row['source_ref'] as WorkRow]
        : (row['sources'] as List).cast<WorkRow>();
    final repo = c.repository;
    for (final source in refs) {
      final revision = source['revision'];
      final record = repo?.inputRecord(revision);
      yield const Divider();
      yield Text('出典　${record?.title ?? revision}');
      if (record == null) {
        yield entryNote(context, '原文はまだこの端末に届いていません。');
      } else {
        yield Text(timeLabel(record.at));
        if (record.kind == 'work-summary') {
          yield entryNote(context, 'AIの作業の記録・未検証');
        }
        // 本体と同じく、改行をそろえてからUnicodeコードポイントで切り出す。
        final points = record.body
            .replaceAll(RegExp(r'\r\n?'), '\n')
            .runes
            .toList();
        final int start = source['start'], end = source['end'];
        if (end <= points.length) {
          final quote = String.fromCharCodes(points.sublist(start, end));
          if (!widget.candidate || quote == row['quote']) {
            final before = (start - 32).clamp(0, points.length);
            final after = (end + 32).clamp(0, points.length);
            yield Text(
              '${before > 0 ? '…' : ''}${String.fromCharCodes(points.sublist(before, after))}${after < points.length ? '…' : ''}',
            );
          }
        }
        yield TextButton(
          onPressed: () => showWorkSource(context, record),
          child: const Text('原文を見る'),
        );
      }
      final (:pending, :old, :newer) = correctionFor(source);
      if (pending) yield entryNote(context, '原文の編集を反映中です。');
      if (old) {
        yield entryNote(context, 'この根拠は以前の版です。');
        if (newer != null) {
          yield TextButton(
            onPressed: () => showWorkSource(context, newer),
            child: const Text('編集後の記録を見る'),
          );
        }
      }
    }
    final key = widget.candidate ? 'candidate_id' : 'item_id';
    final history = rows('history').where((event) => event[key] == row[key]);
    if (history.isNotEmpty) {
      yield const Divider();
      yield const Text('これまでの経緯');
      for (final event in history) {
        yield Text(
          '${timeLabel(DateTime.tryParse(event['recorded_at']))}　${_events[event['action']] ?? '変更'}',
        );
      }
    }
  }
}
