part of '../record_view.dart';

/// 記録の画面の骨組み（見出し・本文の面・欄の並び・出典）。欄の中身は同じフォルダーのファイルに置く。
extension _RecordScaffold on RecordView {
  Widget _scaffold(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('記録の詳細'),
      actions: [
        if (HubRepository.bundleKinds.contains(record.kind))
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: BasketToggle(
              controller: controller,
              record: record,
              labeled: true,
            ),
          ),
        GuideButton(controller: controller, page: 'record'),
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => memoMenu(context),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView(
          padding: pagePadding(context).copyWith(bottom: 48),
          children: [
            ..._heading(context),
            _body(context),
            ..._panels(context),
            ..._sources(context),
          ],
        ),
      ),
    ),
  );

  /// 題名・入力元と状態・出来事の日付と、記録に付いた注意。
  List<Widget> _heading(BuildContext context) => [
    Text(record.title, style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 8),
    Text(
      '${originLabel(record.origin)} · ${stateLabel(record.status)}',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    if (happenedOf(record) case final h?)
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          '${h.date}のこと（${displayTime(h.recordedAt)}に記録）',
          key: const Key('record-happened'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    const SizedBox(height: 20),
    for (final warning in record.warnings)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: NoticeBox(warning),
      ),
  ];

  /// 本文。1枚の面に載せ、下の操作や出典と分ける。
  Widget _body(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: SafeMarkdown(
        text: record.body,
        sourcePath: record.path,
        controller: controller,
        onRecord: (id) => open(context, id),
        linkFrom: linkFrom,
      ),
    ),
  );

  /// 本文の下に並べる欄。記録の種類ごとに出す欄を選び、本人の操作で変わる欄は描き直す。
  List<Widget> _panels(BuildContext context) => [
    tagPanel(context),
    if (const ['memo', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => memoSplitPanel(context),
      ),
    if (record.kind == 'idea')
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => ideaSomedayPanel(context),
      ),
    if (record.kind == 'idea')
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => ideaPanel(context),
      ),
    if (const [
      'memo',
      'work-summary',
      'action',
      'correction',
    ].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => correctionPanel(context),
      ),
    if (const ['memo', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => aboutItemPanel(context),
      ),
    if (const ['memo', 'work-summary', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => continuationPanel(context),
      ),
    if (const ['memo', 'work-summary', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => retryPanel(context),
      ),
    if (const ['memo', 'correction'].contains(record.kind))
      attachmentPanel(context),
    if (const ['memo', 'work-summary', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => referencePanel(context),
      ),
    if (const ['memo', 'work-summary', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => revisitPanel(context),
      ),
    if (const ['memo', 'work-summary', 'correction'].contains(record.kind))
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => excerptPanel(context),
      ),
    if (const [
      'memo',
      'work-summary',
      'correction',
      'idea',
    ].contains(record.kind))
      backlinkPanel(context),
  ];

  /// 出典・日時と、出典の記録へのリンク。
  List<Widget> _sources(BuildContext context) => [
    sectionTitle(context, '出典・日時', top: 32),
    SelectableText(
      '${record.sourceId}\n${record.path}\n入力元: ${record.source}\n${recordTimeLines(record)}\nMac miniが受け取った時刻: ${timeLabel(record.receivedAt)}\n生成: ${timeLabel(record.generatedAt)}',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.9),
    ),
    for (final id in record.references)
      TextButton(
        onPressed: () => open(context, id),
        child: Text(controller.repository?.records[id]?.title ?? '出典'),
      ),
  ];
}
