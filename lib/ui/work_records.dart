part of 'work_support.dart';

/// 資料とメモの検索は端末内で行う。本文から選んだ行だけを、新しい本人項目の出典にできる。
Future<void> showWorkRecords(
  BuildContext context,
  HubController c,
  String? projectId,
  SendWorkCommand send,
) async {
  final repo = c.repository, vault = c.location?.identity;
  if (repo == null || vault == null) return;
  final choice = await showForm<_Choice>(
    context,
    (_) => _Records(repo, projectId),
  );
  if (choice == null || !context.mounted || c.location?.identity != vault) {
    return;
  }
  final memo = choice.memo, line = choice.line;
  if (memo == null || line == null) {
    final to = NoticeTarget(context);
    var saved = false;
    await showForm<void>(
      context,
      (_) => _Entry(
        heading: '資料として保存',
        explanation: 'AIに読ませず資料として保存します。やることや問いは作りません。',
        field: 'work-text',
        label: '資料の本文',
        action: '資料として保存',
        reference: true,
        submit: (text, title, _) async {
          if (c.location?.identity != vault) throw StateError('保存先を確認してください。');
          final result = await c.requestReferenceOnly(
            text,
            title: title.isEmpty ? null : title,
            project: projectId,
          );
          if (!result.saved) throw StateError(uncertainSaveText(result));
          saved = true;
        },
      ),
    );
    if (saved) {
      to.say('資料の依頼を端末に保存しました。Mac miniの受領を待っています。');
    }
    return;
  }
  await showForm<void>(
    context,
    (_) => _Entry(
      heading: '抜粋から追加',
      explanation:
          '出典　${memo.shown.sourceId}\n${line.text}\n\n追加先　${projectId ?? '所属未定'}',
      field: 'work-text',
      initial: clip(line.text, 2000),
      label: '本人の項目',
      action: '',
      excerpt: true,
      submit: (text, _, question) async {
        if (text.isEmpty) throw StateError('追加する内容を入力してください。');
        final current = c.repository;
        final chain = current?.correctionChainOf(memo.root.id);
        if (c.location?.identity != vault ||
            chain?.last.sourceId != memo.shown.sourceId ||
            current?.correctionRequestIdForInput(memo.root.sourceId) != null) {
          throw StateError('原文が変わりました。編集が反映されてから内容を確認してください。');
        }
        await send({
          'action': 'create',
          'kind': question ? 'question' : 'task',
          'text': text,
          'project_id': projectId,
          'source_ref': {
            'input_id': memo.root.sourceId,
            'revision': memo.shown.sourceId,
            'start': line.start,
            'end': line.end,
          },
        });
      },
    ),
  );
}

typedef _Line = ({String text, int start, int end});
typedef _Choice = ({RecentMemo? memo, _Line? line});

/// 本体の出典位置は改行をLFにそろえた後のUnicodeコードポイント。重複した文も選んだ位置を使う。
Iterable<_Line> _lines(String text) sync* {
  var offset = 0;
  for (final raw in text.replaceAll(RegExp(r'\r\n?'), '\n').split('\n')) {
    final line = raw.trim();
    if (line.isNotEmpty) {
      final start = offset + raw.substring(0, raw.indexOf(line)).runes.length;
      yield (text: line, start: start, end: start + line.runes.length);
    }
    offset += raw.runes.length + 1;
  }
}

class _Records extends StatefulWidget {
  const _Records(this.repo, this.project);
  final HubRepository repo;
  final String? project;

  @override
  State<_Records> createState() => _RecordsState();
}

class _RecordsState extends State<_Records> {
  late final repo = widget.repo;
  late final records = repo.recentMemos
      .where(
        (m) =>
            !m.root.pending &&
            !m.shown.pending &&
            const ['memo', 'work-summary'].contains(m.root.kind),
      )
      .toList();
  final search = TextEditingController();
  bool all = false;
  int count = 8;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _open(RecentMemo m) async {
    final line = await showForm<_Line>(context, (_) => _Excerpt(m, repo));
    if (mounted && line != null) Navigator.pop(context, (memo: m, line: line));
  }

  String _kind(RecentMemo m) {
    final reference = repo.referenceEntryOf(m.root.sourceId);
    return [
      if (reference != null) reference.addedByPerson ? '資料' : '資料（AIの推測）',
      if (m.root.kind == 'work-summary')
        'AIの作業の記録・未検証'
      else if (reference?.title == null && reference?.aiSummary != null)
        'AI要約・未検証'
      else
        'メモ',
      if (widget.project case final project?
          when repo.projectRelation(m.root, project) == 'estimated')
        '関連はAIの推測',
      if (m.edited) '編集済み',
      compactTime(m.root.at),
    ].join(' ・ ');
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final query = search.text.trim().toLowerCase();
    final shown = records.where((m) {
      final reference = repo.referenceEntryOf(m.root.sourceId);
      if (!all &&
          project != null &&
          repo.projectRelation(m.root, project) == null &&
          reference?.projects.contains(project) != true) {
        return false;
      }
      return query.isEmpty ||
          '${reference?.label ?? ''}\n${m.shown.body}'.toLowerCase().contains(
            query,
          );
    }).toList();
    final supported = repo.intakeFeatures.referenceOnly;
    return HubAlertDialog(
      title: const Text('資料・関連メモ'),
      asks: false,
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 540,
        child: DialogScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('work-search'),
                controller: search,
                onChanged: (_) => setState(() => count = 8),
                decoration: const InputDecoration(
                  labelText: '資料の名前・本文を検索',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              if (project != null)
                CheckboxListTile(
                  value: all,
                  title: const Text('他のプロジェクトも探す'),
                  onChanged: (value) => setState(() {
                    all = value == true;
                    count = 8;
                  }),
                ),
              if (!supported) const Text('資料専用の保存は本体の更新と同期が必要です。'),
              if (shown.isEmpty) const Text('該当する資料やメモはありません。'),
              for (final m in shown.take(count))
                ListTile(
                  key: Key('work-record-${m.root.sourceId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    repo.referenceEntryOf(m.root.sourceId)?.label ??
                        m.shown.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_kind(m)),
                  onTap: () => _open(m),
                ),
              if (shown.length > count)
                TextButton(
                  onPressed: () => setState(() => count += 20),
                  child: Text('さらに表示（残り${shown.length - count}件）'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
        FilledButton(
          key: const Key('work-reference'),
          onPressed: supported
              ? () => Navigator.pop(context, (memo: null, line: null))
              : null,
          child: const Text('資料として保存'),
        ),
      ],
    );
  }
}

class _Excerpt extends StatefulWidget {
  const _Excerpt(this.memo, this.repo);
  final RecentMemo memo;
  final HubRepository repo;

  @override
  State<_Excerpt> createState() => _ExcerptState();
}

class _ExcerptState extends State<_Excerpt> {
  late final lines = _lines(widget.memo.shown.body).toList();
  int count = 20;

  @override
  Widget build(BuildContext context) {
    final memo = widget.memo, repo = widget.repo;
    final shown = memo.shown;
    final open =
        shown.warnings.isEmpty &&
        memo.root.warnings.isEmpty &&
        repo.correctionRequestIdForInput(memo.root.sourceId) == null &&
        repo.correctionChainOf(memo.root.id)?.last.sourceId == shown.sourceId;
    return HubAlertDialog(
      title: const Text('元の文を見る'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 540,
        child: DialogScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${timeLabel(shown.at)}\n${shown.sourceId}'),
              if (memo.root.kind == 'work-summary') const Text('AIの作業の記録・未検証'),
              Text(
                open
                    ? '行を選ぶと、抜粋を出典にして本人の項目を追加できます。'
                    : '最新の本文を確認できません。同期と編集の状況を確認してください。',
              ),
              for (final (i, line) in lines.take(count).indexed)
                ListTile(
                  key: Key('work-excerpt-$i'),
                  title: Text(line.text),
                  contentPadding: EdgeInsets.zero,
                  onTap: open ? () => Navigator.pop(context, line) : null,
                ),
              if (lines.length > count)
                TextButton(
                  onPressed: () => setState(() => count += 20),
                  child: Text('さらに表示（残り${lines.length - count}行）'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('戻る'),
        ),
      ],
    );
  }
}
