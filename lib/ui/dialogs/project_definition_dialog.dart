import 'package:flutter/material.dart';

import '../../core/keyword_hints.dart';
import '../../core/models.dart';
import '../../core/rebase.dart';
import '../../storage/capture_service.dart';
import '../parts.dart';
import '../save_checks.dart';

/// 書き直した定義[next]と、書いたときに見ていたプロジェクト[seen]。
typedef DefinitionEdit = ({HubProject seen, ProjectDefinitionDraft next});

/// [edit]に、もとの定義にはない、書いた文があるか（消しただけならfalse）。
bool definitionWords(DefinitionEdit edit) {
  final (:seen, :next) = edit;
  return next.title != seen.title ||
      (next.outcome?.isNotEmpty ?? false) ||
      [
        for (final (written, before) in [
          (next.aliases, seen.aliases),
          (next.keywords, seen.keywords),
          (next.notDoing ?? const <String>[], seen.notDoing),
        ])
          written.any((line) => !before.contains(line)),
      ].contains(true);
}

/// 書いた定義を、その後に別の端末などで変わった今の定義[now]に合わせる（書き直していない欄は、今の内容にする）。
ProjectDefinitionDraft rebaseDefinition(DefinitionEdit edit, HubProject now) {
  final (:seen, :next) = edit;
  return ProjectDefinitionDraft(
    title: rebaseValue(seen.title, next.title, now.title),
    aliases: rebaseLines(seen.aliases, next.aliases, now.aliases),
    keywords: rebaseLines(seen.keywords, next.keywords, now.keywords),
    outcome: next.rawOutcome,
    outcomeLimits: next.outcomeLimits,
    notDoing: switch (next.notDoing) {
      final lines? => rebaseLines(seen.notDoing, lines, now.notDoing),
      _ => null,
    },
    notDoingLimits: next.notDoingLimits,
  );
}

/// プロジェクトの名前・別名・キーワード（と望む結果）を編集する。別名とキーワードは1行に1つ。結果は[DefinitionEdit]。
/// 望む結果の欄は、本体が対応しているとき（[outcomeLimits]があるとき）だけ出す。
class ProjectDefinitionDialog extends StatefulWidget {
  const ProjectDefinitionDialog({
    super.key,
    required this.project,
    this.initial,
    this.outcomeLimits,
    this.notDoingLimits,
    this.hints = const [],
    this.onDismiss,
  });
  final HubProject project;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら今の定義。
  final ProjectDefinitionDraft? initial;
  final ({int maxChars, int maxLines})? outcomeLimits;

  /// やらないことの上限。本体が対応しているときだけ渡し、そのときだけ欄を出す。
  final ({int maxItems, int maxChars, String exclusionReason})? notDoingLimits;

  /// 本体が拾ったキーワードの候補（手がかりのないメモに繰り返し出る語）。「加える」はキーワードの欄に足すだけで、
  /// 送るのは「変更を依頼」を押したとき。
  final List<KeywordHint> hints;

  /// 「候補にしない」を依頼する（本体が対応しているときだけ渡す）。依頼を保存できたらtrue。
  final Future<bool> Function(String term)? onDismiss;
  @override
  State<ProjectDefinitionDialog> createState() =>
      _ProjectDefinitionDialogState();
}

class _ProjectDefinitionDialogState extends State<ProjectDefinitionDialog> {
  late final _written = widget.initial;
  late final title = TextEditingController(
        text: _written?.title ?? widget.project.title,
      ),
      aliases = TextEditingController(
        text: (_written?.aliases ?? widget.project.aliases).join('\n'),
      ),
      keywords = TextEditingController(
        text: (_written?.keywords ?? widget.project.keywords).join('\n'),
      ),
      outcome = TextEditingController(
        text: _written?.rawOutcome ?? widget.project.outcome ?? '',
      ),
      notDoing = TextEditingController(
        text: (_written?.notDoing ?? widget.project.notDoing).join('\n'),
      );

  /// この画面で「候補にしない」を依頼した語（比べる形）と、依頼中の語。
  final Set<String> _dismissed = {};
  String? _dismissing;

  /// 望む結果は、欄を書き換えたときだけ送る（手で書いた文を、ほかの変更のついでに整えて書き換えない）。
  ProjectDefinitionDraft get draft => ProjectDefinitionDraft(
    title: title.text,
    aliases: aliases.text.split('\n'),
    keywords: keywords.text.split('\n'),
    outcome:
        widget.outcomeLimits == null ||
            outcome.text == (widget.project.outcome ?? '')
        ? null
        : outcome.text,
    outcomeLimits: widget.outcomeLimits,
    // やらないことも、欄を書き換えたときだけ送る。
    notDoing:
        widget.notDoingLimits == null ||
            notDoing.text == widget.project.notDoing.join('\n')
        ? null
        : notDoing.text.split('\n'),
    notDoingLimits: widget.notDoingLimits,
  );

  @override
  void initState() {
    super.initState();
    for (final t in [title, aliases, keywords, outcome, notDoing]) {
      t.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    title.dispose();
    aliases.dispose();
    keywords.dispose();
    outcome.dispose();
    notDoing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = draft,
        problem = next.problem,
        unchanged = next.sameAs(widget.project);
    final limits = widget.outcomeLimits;
    return HubAlertDialog(
      title: Text(
        limits == null
            ? '${widget.project.title}の呼び名とキーワード'
            : '${widget.project.title}の定義',
      ),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 560,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'AIはメモをどのプロジェクトに結び付けるかを、名前・別名・キーワードから判断します。メモでよく使う呼び方や、このプロジェクトに特有の言葉を加えてください。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('definition-title'),
                controller: title,
                maxLength: ProjectDefinitionDraft.maxTitleChars,
                decoration: const InputDecoration(labelText: '名前'),
              ),
              TextField(
                key: const Key('definition-aliases'),
                controller: aliases,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: '別名（1行に1つ）',
                  helperText:
                      '${next.aliases.length}/${ProjectDefinitionDraft.maxTerms}件',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('definition-keywords'),
                controller: keywords,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'キーワード（1行に1つ）',
                  helperText:
                      '${next.keywords.length}/${ProjectDefinitionDraft.maxTerms}件',
                ),
              ),
              ..._hintRows(context, next),
              if (limits != null) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('definition-outcome'),
                  controller: outcome,
                  minLines: 2,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: 'どうなったら終わりか（任意）',
                    hintText: 'どうなればこのプロジェクトを完了にできるか',
                    helperText:
                        '${normalizeProjectOutcome(outcome.text).length}/${limits.maxChars}文字・${limits.maxLines}行まで。空にすると外します',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
              if (widget.notDoingLimits case final l?) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('definition-not-doing'),
                  controller: notDoing,
                  minLines: 2,
                  maxLines: 6,
                  decoration: InputDecoration(
                    labelText: 'やらないこと（任意・1行に1つ）',
                    hintText: '例: iOS版は作らない — 端末を持っていない',
                    helperText:
                        '${projectNotDoingLines(notDoing.text.split('\n')).length}/${l.maxItems}件・1件${l.maxChars}文字まで。決めた範囲の外のことで、AIはこれに当たる次の一手を出しません。空にすると外します',
                    helperMaxLines: 3,
                    alignLabelWithHint: true,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (problem != null)
                NoticeBox(problem, error: true)
              else
                Text(
                  '依頼は保存され、Mac miniで処理されると反映されます。プロジェクトを指定せずに保存したメモのうち、まだどのプロジェクトにも結び付いていないものは、次にAIが読み取るときに、新しい名前とキーワードに合わせて見直されます（AIを使います）。${limits == null ? '' : '「どうなったら終わりか」もAIへ渡し、メモの結び付けと次の一手を読む手がかりにします。'}',
                  style: noteStyle(context),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('definition-submit'),
          // 「候補にしない」の保存中は依頼できない（保存中の依頼は断られ、書き換えた欄が失われるため）。
          onPressed: problem != null || unchanged || _dismissing != null
              ? null
              : () => Navigator.pop<DefinitionEdit>(context, (
                  seen: widget.project,
                  next: next,
                )),
          child: const Text('変更を依頼'),
        ),
      ],
    );
  }

  /// キーワードの候補の欄。今の欄（別名・キーワード・名前）に既にある語と、「候補にしない」を依頼した語は出さない。
  List<Widget> _hintRows(BuildContext context, ProjectDefinitionDraft next) {
    final known = {
      for (final t in [next.title, ...next.aliases, ...next.keywords])
        keywordTermKey(t),
    };
    final shown = [
      for (final h in widget.hints)
        if (!known.contains(h.key) && !_dismissed.contains(h.key)) h,
    ];
    if (shown.isEmpty) return const [];
    return [
      const SizedBox(height: 8),
      Text('キーワードの候補', style: Theme.of(context).textTheme.titleSmall),
      Text(
        'このプロジェクトに決めて書いたメモのうち、名前・別名・キーワードが出てこないものに繰り返し出る語です（モデルを使わずに拾っています）。加えると、プロジェクトを決めずに書いたメモをAIが結び付けやすくなります。',
        style: noteStyle(context),
      ),
      for (final h in shown)
        Row(
          key: Key('keyword-hint-${h.key}'),
          children: [
            Expanded(
              child: Text(
                '${h.term}（メモ${h.memos}件${h.others > 0 ? '・ほかのプロジェクト${h.others}件' : ''}）',
              ),
            ),
            TextButton(
              key: Key('keyword-hint-add-${h.key}'),
              onPressed: () {
                final text = keywords.text.trimRight();
                keywords.text = text.isEmpty ? h.term : '$text\n${h.term}';
              },
              child: const Text('加える'),
            ),
            if (widget.onDismiss case final dismiss?)
              TextButton(
                key: Key('keyword-hint-dismiss-${h.key}'),
                onPressed: _dismissing != null
                    ? null
                    : () async {
                        setState(() => _dismissing = h.key);
                        final saved = await dismiss(h.term);
                        if (!mounted) return;
                        setState(() {
                          _dismissing = null;
                          if (saved) _dismissed.add(h.key);
                        });
                      },
                child: const Text('候補にしない'),
              ),
          ],
        ),
    ];
  }
}
