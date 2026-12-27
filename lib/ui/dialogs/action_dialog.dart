import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../parts.dart';
import '../save_checks.dart' show NoticeBox;
import 'contexts_dialog.dart';
import 'schedule_fields.dart';

/// 本人が決めた行動を「次の一手」に、本人が決めたい問いを「未解決」に追加する画面。AIの読み取り（提案など）を行動にするときは、元の行を初期値にする。
class ActionDialog extends StatefulWidget {
  const ActionDialog({
    super.key,
    required this.projects,
    this.from,
    this.allowUnassigned = false,
    this.unassigned = false,
    this.initialProject,
    this.effortChoice = false,
    this.contextChoices,
    this.dueChoice = false,
    this.repeatChoice = false,
    this.weekdayChoice = false,
    this.firmnessChoice = false,
    this.multiple = false,
    this.questionChoice = false,
    this.question = false,
    this.initial,
    this.restored = false,
    this.unassignedLimits = const [],
  }) : assert(
         from == null ||
             (!multiple &&
                 !questionChoice &&
                 !dueChoice &&
                 !repeatChoice &&
                 !firmnessChoice &&
                 !effortChoice &&
                 contextChoices == null),
         'AIの行を行動にするときは、1件だけを追加し、期日・繰り返し・目安・札は選ばせない（元の行のものを本体が写す）',
       );

  /// 最初から入れておく内容（秘密情報の確認から戻ったとき・前に保存できずに残った内容）。選べない値は入れない。
  final ActionDraft? initial;

  /// [initial]が、前に保存できずに残った内容である（戻したことを画面に示す）。
  final bool restored;

  /// プロジェクト未定の行動について、この本体ではできないこと（古い本体。説明に添える）。
  final List<String> unassignedLimits;

  /// 追加と一緒に期日を選べる（対応した本体で、新しく足す行動のとき）。
  final bool dueChoice;

  /// 期日と一緒に定例の繰り返しを選べる（[dueChoice]のときだけ効く）。
  final bool repeatChoice;

  /// 繰り返しに曜日（平日・月水金など）を指定できる（[repeatChoice]のときだけ効く）。
  final bool weekdayChoice;

  /// 期日と一緒に「必ず」「目安」を選べる（[dueChoice]のときだけ効く）。
  final bool firmnessChoice;

  /// 改行で区切って、1行に1件ずつまとめて追加できる（新しく足す行動のとき）。
  final bool multiple;

  /// 「次の一手」と「未解決（決めたいこと）」を切り替えられる（対応した本体で、新しく足す行動のとき。[projects]が要る）。
  final bool questionChoice;

  /// 最初から「未解決（決めたいこと）」を選んでおく（[questionChoice]のときだけ効く）。
  final bool question;

  /// 追加と一緒に手間の目安を選べる（対応した本体で、新しく足す行動のとき）。
  final bool effortChoice;

  /// 追加と一緒に選べる場所・道具の札（語彙）。nullなら札の欄を出さない。
  final List<String>? contextChoices;

  /// 追加先に選べるプロジェクト。1件で[allowUnassigned]でなければ、そのプロジェクトに決まっている。
  final List<HubProject> projects;

  /// 追加先に「プロジェクト未定」も選べる（本体が対応しているとき）。
  final bool allowUnassigned;

  /// 最初から「プロジェクト未定」を選んでおく（[allowUnassigned]のときだけ効く）。
  final bool unassigned;

  /// 最初から選んでおくプロジェクトのID（[projects]にあるときだけ効き、[unassigned]より優先する）。
  final String? initialProject;

  /// AIが読み取った行を行動にするときの元の行。
  final ActionSource? from;
  @override
  State<ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<ActionDialog> {
  /// 行の区切り（貼り付けた文面の改行の種類によらず、1行に1件として分ける）。
  static final _lineBreak = RegExp('\r\n?|\n|\u2028|\u2029');

  bool _selectable(String? id) =>
      id != null &&
      (widget.projects.any((p) => p.id == id) ||
          (id == unassignedScope && widget.allowUnassigned));
  late final text = TextEditingController(
    text:
        widget.initial?.texts.join('\n') ??
        widget.from?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ??
        '',
  );
  late bool question =
      widget.questionChoice && (widget.initial?.question ?? widget.question);
  late String _project = _selectable(widget.initial?.projectId)
      ? widget.initial!.projectId
      : widget.projects.any((p) => p.id == widget.initialProject)
      ? widget.initialProject!
      : widget.allowUnassigned &&
            (widget.unassigned || widget.projects.isEmpty)
      ? unassignedScope
      : widget.projects.first.id;

  /// 追加先。プロジェクト未定に未解決の欄はないので、問いを選んでいる間はプロジェクトに読み替える（次の一手に戻すと元の選択に戻る）。
  String get project => question && _project == unassignedScope
      ? widget.projects.first.id
      : _project;
  late final due = TextEditingController(
    text: widget.dueChoice ? widget.initial?.due ?? '' : '',
  );
  late String? effort = widget.effortChoice ? widget.initial?.effort : null;
  late RepeatRule? repeat = widget.repeatChoice ? widget.initial?.repeat : null;
  late String? firmness = widget.firmnessChoice
      ? widget.initial?.firmness
      : null;
  late List<String> contexts = [
    for (final tag in widget.initial?.contexts ?? const <String>[])
      if (widget.contextChoices?.contains(tag) ?? false) tag,
  ];

  @override
  void dispose() {
    text.dispose();
    due.dispose();
    super.dispose();
  }

  /// 追加する行動。まとめて追加できるときは、空の行を除いた1行に1件（同じ文面の行は1件にする）。
  /// 表から貼り付けた行に入るタブは、空白に置き換える（行動の文面にタブは使えない）。
  List<String> get lines => widget.multiple
      ? {
          for (final line in text.text.split(_lineBreak))
            if (line.replaceAll('\t', ' ').trim().isNotEmpty)
              line.replaceAll('\t', ' ').trim(),
        }.toList()
      : [if (text.text.trim().isNotEmpty) text.text.trim()];

  @override
  Widget build(BuildContext context) {
    final lines = this.lines;
    final allowUnassigned = widget.allowUnassigned && !question;
    final dueOn = widget.dueChoice && due.text.trim().isNotEmpty
        ? due.text.trim()
        : null;
    // 繰り返しは期日があるときだけ付く。期日を消したら繰り返しも外れる。
    // 問いは1回決めれば終わるので、定例にはしない。
    final repeatChoice = widget.repeatChoice && !question,
        nextRepeat = dueOn != null && repeatChoice ? repeat : null;
    final nextFirmness = dueOn != null && widget.firmnessChoice
        ? firmness
        : null;
    final tooMany = lines.length > actionBatchMax,
        valid =
            lines.isNotEmpty &&
            !tooMany &&
            lines.every(validActionText) &&
            (question || contexts.length <= contextTagsMax) &&
            (!widget.dueChoice || scheduleDateProblem(due.text) == null);
    return HubAlertDialog(
      key: const Key('action-dialog'),
      title: Text(
        widget.from != null
            ? 'やることに確定'
            : question
            ? '未解決に追加'
            : '次の一手を追加',
      ),
      onClose: () => Navigator.pop(context),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.restored) ...[
                const NoticeBox(
                  '前に保存できなかった内容を戻しました。「やめる」を押すと、この内容は破棄します。',
                  key: Key('action-restored'),
                ),
                const SizedBox(height: 16),
              ],
              if (widget.questionChoice) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (value, key, label) in const [
                      (false, 'next', '次の一手'),
                      (true, 'open', '未解決（決めたいこと）'),
                    ])
                      ChoiceChip(
                        key: Key('action-section-$key'),
                        label: Text(label),
                        selected: question == value,
                        onSelected: (_) => setState(() => question = value),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (widget.projects.length + (allowUnassigned ? 1 : 0) == 1)
                Text(
                  widget.projects.firstOrNull?.title ?? 'プロジェクト未定',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                )
              else
                DropdownButtonFormField<String>(
                  // 選べる置き場が変わったら、選択を作り直す。
                  key: ValueKey(
                    question ? 'action-project-open' : 'action-project',
                  ),
                  style: fieldTextStyle(context),
                  initialValue: project,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'プロジェクト'),
                  items: [
                    for (final p in widget.projects)
                      DropdownMenuItem(
                        value: p.id,
                        child: Text(p.title, overflow: TextOverflow.ellipsis),
                      ),
                    if (allowUnassigned)
                      const DropdownMenuItem(
                        key: Key('action-project-unassigned'),
                        value: unassignedScope,
                        child: Text('プロジェクト未定'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _project = v ?? _project),
                ),
              if (widget.from case final from?) ...[
                const SizedBox(height: 16),
                Text(
                  '元の行（AIの読み取り）: ${from.text}',
                  key: const Key('action-from'),
                  style: noteStyle(context),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                key: const Key('action-text'),
                controller: text,
                autofocus: true,
                minLines: 1,
                maxLines: widget.multiple ? 6 : 1,
                keyboardType: widget.multiple ? TextInputType.multiline : null,
                decoration: InputDecoration(
                  labelText:
                      '${question ? '決めたいこと' : '次にやること'}（${widget.multiple ? '1行に1件' : '1行'}）',
                  hintText: question ? '例: 会場をどこにするか' : null,
                  helperText: '自分の言葉で書いてください。AIは書き換えません。',
                  // 本体の検査と同じ数え方（UTF-16の単位。絵文字などは2文字と数える）で示す。
                  counterText: lines.length > 1
                      ? '${lines.length}件'
                      : '${lines.firstOrNull?.length ?? 0} / $actionTextChars',
                  errorText: tooMany
                      ? 'まとめて追加できるのは$actionBatchMax件までです。'
                      : lines.every(validActionText)
                      ? null
                      : lines.length > 1
                      ? '1件は$actionTextChars文字以内で入力してください。'
                      : '1行・$actionTextChars文字以内で入力してください。',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (widget.multiple) ...[
                const SizedBox(height: 6),
                // 欄の下の説明に入れると狭い画面で切れるので、別の行で示す。
                Text(
                  '改行すると、行ごとに別の項目として追加します（$actionBatchMax件まで）。',
                  key: const Key('action-multiple-note'),
                  style: noteStyle(context),
                ),
              ],
              if (widget.dueChoice) ...[
                const SizedBox(height: 16),
                ScheduleDateField(
                  keyPrefix: 'action-due',
                  label: '期日（任意）',
                  help: question
                      ? 'いつまでに決めるか。過ぎた・今日・7日以内になるとホームと「次の一手」で知らせます。'
                      : repeatChoice
                      ? '過ぎた・今日・7日以内になると「次の一手」の先頭に出ます。毎日・毎週などの定例は、期日が来た回だけを出します。'
                      : '過ぎた・今日・7日以内になると「次の一手」の先頭に出ます。',
                  controller: due,
                  // 期日を消したら繰り返しの選択も外す（日付を入れ直したときに、前の選択が黙って戻らない）。
                  // 曜日を指定した繰り返しを選んでいれば、新しい期日をその曜日の最初の日に合わせる。
                  onChanged: () => setState(() {
                    final on = due.text.trim(), days = repeat?.weekdays;
                    if (on.isEmpty) {
                      repeat = null;
                      firmness = null;
                    } else if (days != null &&
                        scheduleDateProblem(due.text) == null) {
                      final aligned = alignToWeekdays(on, days);
                      if (aligned != on) due.text = aligned;
                    }
                  }),
                  offsets: scheduleDayOffsets.take(4).toList(),
                ),
                if (repeatChoice) ...[
                  const SizedBox(height: 14),
                  fieldLabel(context, '繰り返し（定例・任意）'),
                  RepeatChips(
                    keyPrefix: 'action-repeat',
                    selected: nextRepeat,
                    enabled: dueOn != null,
                    weekdays: widget.weekdayChoice,
                    anchor: scheduleDateProblem(due.text) == null
                        ? dueOn
                        : null,
                    onChanged: (r) => setState(() {
                      repeat = r;
                      // 曜日を選んだら、期日をその曜日の最初の日に合わせる（平日の定例が土曜から始まらないように）。
                      final days = r?.weekdays, on = dueOn;
                      if (days != null &&
                          on != null &&
                          scheduleDateProblem(due.text) == null) {
                        due.text = alignToWeekdays(on, days);
                      }
                    }),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    repeatHelp(hasDue: dueOn != null, repeat: nextRepeat),
                    key: const Key('action-repeat-help'),
                    style: noteStyle(context),
                  ),
                ],
                if (widget.firmnessChoice) ...[
                  const SizedBox(height: 14),
                  fieldLabel(context, '期日の重み（任意）'),
                  FirmnessChips(
                    keyPrefix: 'action-firmness',
                    selected: nextFirmness,
                    enabled: dueOn != null,
                    onChanged: (f) => setState(() => firmness = f),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    firmnessHelp(hasDue: dueOn != null, firmness: nextFirmness),
                    key: const Key('action-firmness-help'),
                    style: noteStyle(context),
                  ),
                ],
              ],
              if (widget.effortChoice && !question) ...[
                const SizedBox(height: 16),
                fieldLabel(context, '手間の目安（任意）'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in itemEfforts)
                      ChoiceChip(
                        key: Key('action-effort-$e'),
                        label: Text(itemEffortLabels[e]!),
                        selected: effort == e,
                        onSelected: (on) =>
                            setState(() => effort = on ? e : null),
                      ),
                  ],
                ),
              ],
              if (widget.contextChoices case final choices?
                  when choices.isNotEmpty && !question) ...[
                const SizedBox(height: 16),
                fieldLabel(context, '場所・道具の札（任意・いくつでも）'),
                ContextChips(
                  keyPrefix: 'action-context',
                  options: choices,
                  vocabulary: choices,
                  selected: contexts,
                  onChanged: (next) => setState(() => contexts = next),
                ),
                if (contexts.length > contextTagsMax)
                  Text(
                    '札は1つの項目に$contextTagsMax個までです。',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
              const SizedBox(height: 8),
              Text(
                question
                    ? '本人が追加した問いとして、そのまま未解決に載ります。AIは書き換えず、解決か誤りとして外すと報告するまで残ります。載った後は、選択肢を並べて決めたり、見直す日・話す相手・資料を付けたりできます。'
                    : project == unassignedScope
                    ? '${widget.from == null ? '本人が追加した行動として、プロジェクト未定の次の一手に載ります。AIは書き換えず、完了か却下するまで残ります' : '本人が追加した行動としてプロジェクト未定の次の一手に載り、元の行はAIの読み取りの欄から外れます。完了か却下するまで残ります'}${widget.unassignedLimits.isEmpty ? '' : '（${widget.unassignedLimits.join('。')}）'}。'
                    : widget.from == null
                    ? '本人が追加した行動として、そのまま次の一手に載ります。AIは書き換えず、完了か誤りとして外すと報告するまで、新しい作業要約が届いても残ります。Mac miniで処理されると現状に反映されます。'
                    : '本人が追加した行動として次の一手に載り、元の行はAIの読み取りの欄から外れます。完了か誤りとして外すと報告するまで、新しい作業要約が届いても残ります。Mac miniで処理されると現状に反映されます。',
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
          key: const Key('action-submit'),
          onPressed: valid
              ? () => Navigator.pop<ActionDraft>(context, (
                  projectId: project,
                  texts: lines,
                  effort: widget.effortChoice && !question ? effort : null,
                  contexts:
                      widget.contextChoices != null &&
                          !question &&
                          contexts.isNotEmpty
                      ? contexts
                      : null,
                  due: dueOn,
                  repeat: nextRepeat,
                  firmness: nextFirmness,
                  question: question,
                ))
              : null,
          child: Text(
            widget.from != null
                ? '確定する'
                : lines.length > 1
                ? '${lines.length}件を追加する'
                : '追加する',
          ),
        ),
      ],
    );
  }
}
