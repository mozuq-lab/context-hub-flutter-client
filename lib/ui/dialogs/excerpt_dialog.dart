import 'package:flutter/material.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../parts.dart';
import '../send_written.dart';
import '../undo.dart';

/// 抜き書きの入力（本文から選んだ文・ひとこと・載せるプロジェクト）。
typedef ExcerptInput = ({String quote, String? note, String? project});

/// 記録の本文から抜き書きにする文を選ぶ。本文を選ぶと抜き書きの欄に入る（欄に直接書いてもよい）。
/// 抜き書きは本文にそのまま含まれる文だけを送れる（空白と改行の違いは同じとみなす）。
class ExcerptDialog extends StatefulWidget {
  const ExcerptDialog({
    super.key,
    required this.title,
    required this.text,
    required this.original,
    required this.projects,
    this.ownerTitle,
    this.initial,
    this.quoteMaxChars = excerptQuoteChars,
    this.noteMaxChars = excerptNoteChars,
    this.minLetters = excerptMinLetters,
  });

  /// 記録の見出しと、最新の本文（訂正があれば最新の訂正）・元の本文。
  final String title, text, original;

  /// 載せるプロジェクトとして選べるもの（ID → 名前）。
  final Map<String, String> projects;

  /// 元の記録で本人が指定したプロジェクトの名前（なければnull）。
  final String? ownerTitle;

  /// 最初に入れておく、前に書いた内容（[sendWritten]）。
  final ExcerptInput? initial;
  final int quoteMaxChars, noteMaxChars, minLetters;

  @override
  State<ExcerptDialog> createState() => _ExcerptDialogState();
}

class _ExcerptDialogState extends State<ExcerptDialog> {
  late final quote = TextEditingController(text: widget.initial?.quote ?? ''),
      note = TextEditingController(text: widget.initial?.note ?? '');

  /// 前に選んだプロジェクトが、その後に統合されていたら、選び直す。
  late String? project = widget.projects.containsKey(widget.initial?.project)
      ? widget.initial!.project
      : null;

  @override
  void dispose() {
    quote.dispose();
    note.dispose();
    super.dispose();
  }

  String get quoteValue => normalizeExcerptText(quote.text);
  String? get noteValue =>
      note.text.trim().isEmpty ? null : unicode.nfc(note.text.trim());

  String? get quoteProblem {
    final v = quoteValue;
    if (v.isEmpty) return null;
    if (!validExcerptQuote(
      v,
      max: widget.quoteMaxChars,
      minLetters: widget.minLetters,
    )) {
      return '${widget.quoteMaxChars}文字以内で、字か数字を${widget.minLetters}文字以上含めてください。';
    }
    return quoteIn(widget.text, v) || quoteIn(widget.original, v)
        ? null
        : '本文にそのまま含まれる文を選んでください（言い換えはできません）。';
  }

  String? get noteProblem {
    final v = noteValue;
    return v == null || validExcerptNote(v, widget.noteMaxChars)
        ? null
        : '1行・${widget.noteMaxChars}文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final valid =
        quoteValue.isNotEmpty && quoteProblem == null && noteProblem == null;
    return HubAlertDialog(
      key: const Key('excerpt-dialog'),
      title: const Text('抜き書きにする'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 600,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text('本文から残したい文を選んでください。', style: noteStyle(context)),
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    widget.text.trim(),
                    key: const Key('excerpt-source'),
                    onSelectionChanged: (selection, _) {
                      final text = widget.text.trim();
                      if (selection.isCollapsed ||
                          selection.start < 0 ||
                          selection.end > text.length) {
                        return;
                      }
                      setState(
                        () => quote.text = selection.textInside(text).trim(),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('excerpt-quote'),
                controller: quote,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  counterText:
                      '${quoteValue.runes.length}/${widget.quoteMaxChars}',
                  labelText: '抜き書き',
                  errorText: quoteProblem,
                  errorMaxLines: 3,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('excerpt-note'),
                controller: note,
                decoration: InputDecoration(
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: 'なぜ残すか（任意）',
                  hintText: '例: 見積もりの前提。次の打ち合わせで確かめる',
                  errorText: noteProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String?>(
                key: const Key('excerpt-project'),
                initialValue: project,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '載せるプロジェクト'),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      widget.ownerTitle == null
                          ? '選ばない（どのプロジェクトにも載せない）'
                          : '元の記録のプロジェクト（${widget.ownerTitle}）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final e in widget.projects.entries)
                    DropdownMenuItem<String?>(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => project = v),
              ),
              const SizedBox(height: 12),
              Text(
                '抜き書きは、元の記録の場所と一緒に、プロジェクトの画面に並びます。元の記録は変わりません。AIの読み取りには使いません。',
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
          key: const Key('excerpt-submit'),
          onPressed: valid
              ? () => Navigator.pop<ExcerptInput>(context, (
                  quote: quoteValue,
                  note: noteValue,
                  project: project,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 記録から抜き書きを作る（ひとことは保存の前に秘密情報らしい文字列を確かめる）。[record]は元の記録。
Future<void> pickRecordExcerpt(
  BuildContext context,
  HubController c,
  HubRecord record,
) async {
  final limits = c.repository?.intakeFeatures.excerptLimits,
      noteMax = limits?.noteMaxChars ?? excerptNoteChars;
  if (c.repository == null) return;
  await sendWritten<ExcerptInput>(
    context,
    c,
    name: 'excerpt/${record.sourceId}',
    form: (written) {
      final repo = c.repository!, owner = record.metadata['project'];
      return ExcerptDialog(
        title: record.title,
        text: (repo.correctionChainOf(record.id)?.last ?? record).body,
        original: record.body,
        ownerTitle: owner is String
            ? repo.projects[repo.resolveProject(owner)]?.title
            : null,
        projects: {
          for (final p in repo.projects.values)
            if (p.mergeTarget == null) p.id: p.title,
        },
        initial: written,
        quoteMaxChars: limits?.quoteMaxChars ?? excerptQuoteChars,
        noteMaxChars: noteMax,
        minLetters: limits?.minLetters ?? excerptMinLetters,
      );
    },
    check: (context, input) => checkWords(
      context,
      c,
      input,
      input.note,
      put: (note) => (quote: input.quote, note: note, project: input.project),
      fits: (note) => validExcerptNote(note, noteMax),
      over: '伏せ字にすると$noteMax文字を超えます。ひとことを短くしてください。',
    ),
    send: (input) => c.requestRecordExcerpt(
      record.sourceId,
      input.quote,
      note: input.note,
      project: input.project,
    ),
    saved: (_) => '抜き書きの依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// 抜き書きを外す（確かめてから依頼する）。
Future<void> removeExcerpt(
  BuildContext context,
  HubController c,
  RecordExcerpt excerpt,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => HubAlertDialog(
      key: const Key('excerpt-remove-dialog'),
      title: const Text('抜き書きを外す'),
      onClose: () => Navigator.pop(context, false),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Text(
            '「${excerptLine(excerpt.quote ?? '', 80)}」を抜き書きから外します。元の記録は変わりません。',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('excerpt-remove-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('外す'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await sendRequest(
    context,
    c,
    () => c.removeRecordExcerpt(excerpt.id),
    '抜き書きを外す依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}
