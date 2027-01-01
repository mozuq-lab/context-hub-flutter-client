import 'package:flutter/material.dart';
import '../core/repository.dart';
import 'dialogs/capture_dialog.dart' show showCapture;
import 'markdown_view.dart';
import 'look/look.dart';
import 'parts.dart';
import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import 'notice.dart';
import 'undo.dart' show unsavedNotice;
import 'views.dart' show checkSecretsBeforeSave, intakeStateLabel, timeLabel;

/// 「調べてまとめる」。依頼を受付ファイルで送り、本体が次のAI読み取りのときに、OpenClawのエージェントでWebを調べ、
/// 依頼に近い記録も踏まえて資料の下書きを書く。下書きはAI生成・未検証で、本人が直して「資料として保存」したときだけメモになる。
class ResearchPanel extends StatefulWidget {
  const ResearchPanel({
    super.key,
    required this.controller,
    required this.onRecord,
  });
  final HubController controller;

  /// 記録（アプリの記録ID）を開く。
  final void Function(String recordId) onRecord;
  @override
  State<ResearchPanel> createState() => _ResearchPanelState();
}

class _ResearchPanelState extends State<ResearchPanel> {
  final question = TextEditingController();
  String? project;
  bool useRecords = true, sending = false;

  HubController get c => widget.controller;

  @override
  void dispose() {
    question.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final repo = c.repository;
    if (repo == null) return;
    final max = repo.intakeFeatures.researchMaxChars;
    final text = question.text.trim();
    if (text.isEmpty || text.length > max) {
      notice(context, '調べることは1〜$max文字で入力してください。');
      return;
    }
    // 依頼は受付ファイルとして同期され、AIとWeb検索へも渡る。秘密情報らしい文字列は先に知らせる。
    final checked = await checkSecretsBeforeSave(
      context,
      text,
      secrets: repo.secretPolicy,
    );
    if (checked == null || !mounted) return;
    if (checked.length > max) {
      notice(context, '伏せ字にすると$max文字を超えます。依頼を短くしてください。');
      return;
    }
    final to = NoticeTarget(context);
    setState(() => sending = true);
    try {
      final result = await c.requestResearch(
        checked,
        project,
        useRecords: useRecords,
      );
      if (mounted && result.saved) question.clear();
      to.say(
        result.saved
            ? '依頼を送りました。Mac miniの次のAI読み取りのときに調べ、下書きが同期で届きます。'
            : unsavedNotice,
      );
    } catch (e) {
      to.failure(e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void openInput(String inputId) {
    final record = c.repository?.inputRecord(inputId);
    if (record == null) {
      notice(context, 'この記録はまだこの端末に届いていません。同期の後に読み直してください。');
      return;
    }
    widget.onRecord(record.id);
  }

  Future<void> openUrl(String url) async {
    if (!isWebUrl(url)) {
      notice(context, 'このURLは開けません。');
      return;
    }
    final to = NoticeTarget(context);
    try {
      await c.access.openExternal(url);
    } catch (_) {
      to.say('リンクを開けませんでした。');
    }
  }

  /// 調べ待ちの依頼を取り消す（確かめてから送る）。調べ始めていれば、本体が断る。
  Future<void> cancelResearch(ResearchResult result) async {
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (dialog) => HubAlertDialog(
            title: const Text('調べるのを取り消す'),
            onClose: () => Navigator.pop(dialog, false),
            content: SizedBox(
              width: 520,
              child: DialogScroll(
                child: Text(
                  '「${clip(result.question.replaceAll(RegExp(r'\s+'), ' '), 80)}」を調べないよう依頼しますか。'
                  '${result.fromMemo ? 'メモはそのまま残ります。' : ''}'
                  'Mac miniがもう調べ始めていれば、取り消せません。',
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('やめる'),
              ),
              FilledButton(
                key: const Key('research-cancel-confirm'),
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('取り消す'),
              ),
            ],
          ),
        ) ??
        false;
    if (!ok || !mounted) return;
    final to = NoticeTarget(context);
    try {
      final saved = await c.requestResearchCancel(result.id);
      to.say(
        saved.saved
            ? '取り消しを送りました。Mac miniが受け取ると、調べずに閉じます。'
            : unsavedNotice,
      );
    } catch (e) {
      to.failure(e);
    }
  }

  Future<void> saveAsReference(ResearchResult result) async {
    await showCapture(context, c, research: result);
  }

  String statusOf(ResearchThread thread) {
    final request = thread.request, result = thread.result;
    final off = c.repository?.intakeFeatures.researchOff ?? false;
    if (result != null) return researchStatus(result, researchOff: off);
    if (request == null) return '';
    if (request.state == 'accepted') {
      return request.detail.startsWith('結果は保存期間') ||
              request.detail == researchDisabledWaiting
          ? request.detail
          : '調べ待ち（次のAI読み取りのときに調べます）';
    }
    return intakeStateLabel(request.state);
  }

  Widget sources(ResearchResult r, int index) {
    final scheme = Theme.of(context).colorScheme;
    final cited = r.recordSources.where((s) => s.cited).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (r.webSources.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('出典（AIが挙げたもの。開いて確かめてください）', style: noteStyle(context)),
          for (final s in r.webSources)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('research-source-$index-${s.ref}'),
                onPressed: () => openUrl(s.url),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(
                  '[${s.ref}] ${s.title.trim().isEmpty ? s.url : s.title.trim()}（${Uri.tryParse(s.url)?.host ?? s.url}）',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
        if (r.webUsed == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'AIはWebを調べていません（検索・取得の道具を使った記録がありません）。Webの部分は、AIがもともと知っていることだけで書いた下書きです。',
              key: Key('research-no-web-$index'),
              style: TextStyle(fontSize: 12, color: scheme.error),
            ),
          ),
        if (r.recordsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '記録との突き合わせはできませんでした。Webを調べた結果だけの下書きです。',
              key: Key('research-records-error-$index'),
              style: noteStyle(context),
            ),
          ),
        if (cited.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('下書きで参照した記録', style: noteStyle(context)),
          Wrap(
            spacing: 4,
            children: [
              for (final s in cited)
                TextButton.icon(
                  key: Key('research-record-$index-${s.ref}'),
                  onPressed: () => openInput(s.inputId),
                  icon: const Icon(Icons.article_outlined, size: 15),
                  label: Text(
                    '[${s.ref}] ${c.repository?.inputRecord(s.inputId)?.title ?? s.inputId}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget thread(ResearchThread t, int index) {
    final scheme = Theme.of(context).colorScheme;
    final result = t.result, request = t.request;
    final projectTitle = t.project == null
        ? null
        : c.repository?.projects[t.project]?.title ?? t.project;
    final failed =
        request != null &&
        const ['rejected', 'conflict'].contains(request.state);
    final saved = result == null
        ? null
        : c.repository?.researchSavedAs(result.id);
    final savePending =
        saved == null &&
        result != null &&
        (c.repository?.researchSavePending(result.id) ?? false);
    // 調べ待ちの依頼の取り消し。送った取り消しが断られたときは、理由を示して送り直せるようにする。
    final cancel = result == null ? null : c.repository?.researchCancels[result.id];
    final cancelRefused =
        cancel != null && const ['rejected', 'conflict'].contains(cancel.state);
    final canCancel =
        result != null &&
        result.cancellable &&
        (c.repository?.intakeFeatures.researchCancel ?? false);
    return Card(
      key: Key('research-thread-$index'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t.question,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              [
                timeLabel(t.at),
                if (result?.fromMemo ?? false) 'メモから',
                ?projectTitle,
                if (!t.useRecords) '記録と突き合わせない',
                statusOf(t),
              ].where((s) => s.isNotEmpty).join(' · '),
              style: TextStyle(
                fontSize: 12,
                color:
                    failed ||
                        result?.status == 'failed' &&
                            result?.error != 'cancelled'
                    ? scheme.error
                    : null,
              ),
            ),
            if (failed && request.detail.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  request.detail,
                  style: TextStyle(fontSize: 12, color: scheme.error),
                ),
              ),
            if (canCancel && cancel != null && !cancelRefused)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '取り消しを送りました（Mac miniへの反映待ち）',
                  key: Key('research-cancel-pending-$index'),
                  style: noteStyle(context),
                ),
              )
            else if (canCancel) ...[
              if (cancelRefused && cancel.detail.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    cancel.detail,
                    key: Key('research-cancel-refused-$index'),
                    style: HubLook.of(
                      context,
                    ).noteStyle.copyWith(color: HubLook.of(context).shu),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('research-cancel-$index'),
                  onPressed: c.saving || c.loading
                      ? null
                      : () => cancelResearch(result),
                  child: const Text('調べるのを取り消す'),
                ),
              ),
            ],
            if (result != null && result.done) ...[
              const SizedBox(height: 12),
              const Text(
                'AI生成・未検証の下書きです。出典と元の記録で確かめ、直してから資料として保存してください。',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              if (result.title.trim().isNotEmpty)
                Text(
                  result.title,
                  key: Key('research-title-$index'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              SafeMarkdown(
                key: Key('research-report-$index'),
                text: result.report,
                sourcePath: '90_system/research/${result.id}.json',
                controller: c,
                onRecord: widget.onRecord,
                // 出典は下の一覧（行き先のホストを示す）からだけ開く。本文のリンクで行き先を偽れないようにする。
                links: false,
              ),
              sources(result, index),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: Key('research-save-$index'),
                    onPressed: c.saving || c.loading
                        ? null
                        : () => saveAsReference(result),
                    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                    label: Text(
                      saved == null && !savePending
                          ? '直して資料として保存'
                          : 'もう一度保存する',
                    ),
                  ),
                  if (savePending)
                    Text(
                      '保存済み（Mac miniへの反映待ち）',
                      key: Key('research-save-pending-$index'),
                      style: noteStyle(context),
                    ),
                  if (saved != null)
                    TextButton.icon(
                      key: Key('research-saved-$index'),
                      onPressed: () => openInput(saved),
                      icon: const Icon(Icons.check, size: 15),
                      label: const Text('保存したメモを開く'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = c.repository;
    if (repo == null) return const SizedBox.shrink();
    final features = repo.intakeFeatures;
    final enabled = features.research;
    final max = features.researchMaxChars;
    final projects = repo.orderedProjects.where((p) => !p.merged).toList();
    if (project != null && !projects.any((p) => p.id == project)) {
      project = null;
    }
    final busy = sending || c.saving || c.loading;
    final tools = features.researchTools;
    final how = [
      if (tools.contains('web_search')) '検索',
      if (tools.contains('web_fetch')) 'ページの取得',
      if (tools.contains('browser')) 'ブラウザでページを開くこと',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!enabled)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              features.researchOff
                  ? '「調べてまとめる」はMac miniの本体でオフになっています。使うには、本体の設定でresearch.enabledをtrueにし、OpenClawにWeb検索の提供元を設定してください。これまでの依頼と下書きは下にあります。'
                  : '今は「調べてまとめる」を使えません。Mac miniの本体が古いようです。本体を更新してください。これまでの依頼と下書きは下にあります。',
              key: const Key('research-unavailable'),
            ),
          )
        else ...[
          TextField(
            key: const Key('research-question'),
            controller: question,
            minLines: 2,
            maxLines: 5,
            // 上限は本体と同じくUTF-16の長さで数える。
            inputFormatters: [Utf16LengthLimit(max)],
            buildCounter: utf16Counter(question, max),
            decoration: const InputDecoration(
              labelText: '調べてほしいこと',
              hintText: '例: 家庭用NASのバックアップ方式の選択肢を、費用と手間で比べて',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // 長い名前のプロジェクトでも、画面の幅に収める（選んだ名前は途中で省く）。
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: DropdownButton<String?>(
                  key: const Key('research-project'),
                  isExpanded: true,
                  value: project,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('すべての記録から')),
                    for (final p in projects)
                      DropdownMenuItem(
                        value: p.id,
                        child: Text(
                          p.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: busy || !useRecords
                      ? null
                      : (v) => setState(() => project = v),
                ),
              ),
              FilterChip(
                key: const Key('research-use-records'),
                label: const Text('関係する記録と突き合わせる'),
                selected: useRecords,
                onSelected: busy
                    ? null
                    : (v) => setState(() {
                        useRecords = v;
                        if (!v) project = null;
                      }),
              ),
              FilledButton.icon(
                key: const Key('research-send'),
                onPressed: busy || question.text.trim().isEmpty ? null : send,
                icon: const Icon(Icons.travel_explore, size: 16),
                label: const Text('調べてもらう'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            [
              '依頼を保存し、Mac miniが次のAI読み取りのときに、AIがWebを調べます（${how.isEmpty ? '' : '${how.join('・')}を使います。'}数分かかり、AIとWeb検索の利用料がかかります）。',
              '依頼の文（秘密情報らしい文字列は伏せ字）はWeb検索にも使われます。人の名前や社外秘の内容は書かないでください。',
              if (useRecords)
                'Webを調べた後、依頼に近いメモとAIの作業の記録を伏せ字にし、道具を持たないAIで下書きと突き合わせます（記録はWebを調べるAIには渡しません）。',
              features.references
                  ? '下書きはメモになりません。直して「資料として保存」したときだけ資料棚に載ります。'
                  : '下書きはメモになりません。直して保存したときだけメモになります。',
            ].join(''),
            style: noteStyle(context),
          ),
          const SizedBox(height: 20),
        ],
        if (repo.researches.isEmpty)
          emptyText(context, 'まだ依頼はありません。', key: const Key('research-empty'))
        else
          for (final (i, t) in repo.researches.indexed) thread(t, i),
      ],
    );
  }
}
