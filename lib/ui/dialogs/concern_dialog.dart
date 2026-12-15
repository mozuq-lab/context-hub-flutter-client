import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../hub/action_add.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../../storage/capture_service.dart' show CaptureResult;

/// プロジェクトの懸念の並びを編集する（足す・文や重さ・見直す日を変える・並べ替え・外す）。結果は変更後の並び全体。
/// ここで外した懸念は「起きた」「もう心配ない」の記録を残さずに消える（見直しで閉じるときは[ConcernReviewDialog]を使う）。
class ConcernsDialog extends StatefulWidget {
  const ConcernsDialog({
    super.key,
    required this.projectTitle,
    required this.concerns,
    this.initial,
    this.max = concernsMax,
    this.textMaxChars = concernTextChars,
    this.signMaxChars = concernSignChars,
    this.prepMaxChars = concernPrepChars,
  });
  final String projectTitle;

  /// 今の並び（懸念がなければ空）。
  final List<Concern> concerns;

  /// 最初に入れておく並び（秘密情報の確認から戻ったときの、前に書いた内容）。nullなら[concerns]。
  final List<Concern>? initial;
  final int max, textMaxChars, signMaxChars, prepMaxChars;

  @override
  State<ConcernsDialog> createState() => _ConcernsDialogState();
}

/// 編集中の1つの懸念の欄。
class _ConcernRow {
  /// [c]は欄に入れる内容、[original]は今の並びにある同じ懸念（新しく足す懸念ではnull）。
  _ConcernRow(Concern? c, [Concern? original])
    : original = original ?? (c?.id == null ? null : c),
      weight = c?.weight ?? 'medium',
      text = TextEditingController(text: c?.text ?? ''),
      sign = TextEditingController(text: c?.sign ?? ''),
      prep = TextEditingController(text: c?.prep ?? ''),
      reviewOn = TextEditingController(text: c?.reviewOn ?? '');
  final Concern? original;
  String weight;
  final TextEditingController text, sign, prep, reviewOn;

  void dispose() {
    text.dispose();
    sign.dispose();
    prep.dispose();
    reviewOn.dispose();
  }
}

class _ConcernsDialogState extends State<ConcernsDialog> {
  late final rows = [
    for (final c in widget.initial ?? widget.concerns)
      _ConcernRow(
        c,
        widget.concerns.where((o) => o.id != null && o.id == c.id).firstOrNull,
      ),
  ];

  @override
  void dispose() {
    for (final r in rows) {
      r.dispose();
    }
    super.dispose();
  }

  String? _text(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : normalizeConcernText(v);
  }

  String? textProblem(_ConcernRow r) {
    final v = _text(r.text);
    if (v == null) return '起きたら困ることを入れてください。';
    if (!validConcernText(v, widget.textMaxChars)) {
      return '1行・${widget.textMaxChars}文字以内で入力してください。';
    }
    final key = concernTextKey(v);
    return rows.where((o) {
              final n = _text(o.text);
              return n != null && concernTextKey(n) == key;
            }).length >
            1
        ? '同じ文の懸念があります。'
        : null;
  }

  String? lineProblem(TextEditingController c, int max) {
    final v = _text(c);
    return v == null || validConcernText(v, max)
        ? null
        : '1行・$max文字以内で入力してください。';
  }

  String? reviewOnProblem(_ConcernRow r) {
    final v = r.reviewOn.text.trim();
    if (v.isEmpty) return null;
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください。';
    // 前から付いている日はそのままにできる（過ぎた日でも、見直すまで残る）。
    return v != r.original?.reviewOn && v.compareTo(hubToday()) <= 0
        ? '明日以降の日を選んでください。'
        : null;
  }

  bool get valid => rows.every(
    (r) =>
        textProblem(r) == null &&
        lineProblem(r.sign, widget.signMaxChars) == null &&
        lineProblem(r.prep, widget.prepMaxChars) == null &&
        reviewOnProblem(r) == null,
  );

  List<Concern> get result => [
    for (final r in rows)
      Concern(
        id: r.original?.id,
        text: _text(r.text)!,
        weight: r.weight,
        sign: _text(r.sign),
        prep: _text(r.prep),
        reviewOn: r.reviewOn.text.trim().isEmpty
            ? null
            : r.reviewOn.text.trim(),
        since: r.original?.since,
        reviewedOn: r.original?.reviewedOn,
      ),
  ];

  bool get changed {
    if (!valid) return true;
    final next = result;
    if (next.length != widget.concerns.length) return true;
    for (var i = 0; i < next.length; i++) {
      if (!next[i].sameDraft(widget.concerns[i])) return true;
    }
    return false;
  }

  Widget _field(
    Key key,
    TextEditingController controller,
    String label,
    String hint,
    int max,
    String? problem,
  ) => TextField(
    key: key,
    controller: controller,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      // 本体と同じく、絵文字などはUTF-16の長さで数える（maxLengthは見た目の文字数で数えるため使わない）。
      counterText: '${controller.text.trim().length}/$max',
      errorText: problem,
      errorMaxLines: 2,
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _row(int index) {
    final r = rows[index];
    final tag = r.original?.id ?? 'new-$index';
    return Card(
      key: Key('concern-row-$tag'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    Key('concern-text-$index'),
                    r.text,
                    '起きたら困ること',
                    '例: 印刷所の締切に原稿が間に合わない',
                    widget.textMaxChars,
                    textProblem(r),
                  ),
                ),
                IconButton(
                  tooltip: '上へ',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: index == 0
                      ? null
                      : () => setState(
                          () => rows.insert(index - 1, rows.removeAt(index)),
                        ),
                ),
                IconButton(
                  key: Key('concern-remove-$index'),
                  tooltip: '外す',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () =>
                      setState(() => rows.removeAt(index).dispose()),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _field(
                    Key('concern-sign-$index'),
                    r.sign,
                    '兆し（任意）',
                    '何が見えたら危ないか。例: 第3章が月末に終わっていない',
                    widget.signMaxChars,
                    lineProblem(r.sign, widget.signMaxChars),
                  ),
                  _field(
                    Key('concern-prep-$index'),
                    r.prep,
                    '備え（任意）',
                    '起きたらどうするか。例: 印刷所に1週間の延長を相談する',
                    widget.prepMaxChars,
                    lineProblem(r.prep, widget.prepMaxChars),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SegmentedButton<String>(
                        key: Key('concern-weight-$index'),
                        showSelectedIcon: false,
                        segments: [
                          for (final w in concernWeights)
                            ButtonSegment(
                              value: w,
                              label: Text('重さ${concernWeightLabels[w]}'),
                            ),
                        ],
                        selected: {r.weight},
                        onSelectionChanged: (v) =>
                            setState(() => r.weight = v.first),
                      ),
                      SizedBox(
                        width: 200,
                        child: TextField(
                          key: Key('concern-review-on-$index'),
                          controller: r.reviewOn,
                          decoration: InputDecoration(
                            labelText: '見直す日（任意）',
                            hintText: 'YYYY-MM-DD',
                            errorText: reviewOnProblem(r),
                            errorMaxLines: 2,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final removed = widget.concerns
        .where((c) => !rows.any((r) => r.original?.id == c.id))
        .toList();
    return HubAlertDialog(
      key: const Key('concerns-dialog'),
      title: const Text('プロジェクトの懸念'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 640,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.projectTitle,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'まだ起きていないが、起きたら困ることを${widget.max}件まで置けます。見直す日が来るとホームと週次レビューに出ます。懸念は本人だけが置き、AIは作りません。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < rows.length; i++) _row(i),
              if (rows.length < widget.max)
                TextButton.icon(
                  key: const Key('concern-add'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('懸念を足す'),
                  onPressed: () => setState(() => rows.add(_ConcernRow(null))),
                ),
              if (removed.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '外す懸念: ${removed.map((c) => c.text).join('、')}（起きた・もう心配ないの記録は残りません。結果を残すなら、見直しから閉じてください）',
                    key: const Key('concerns-removed'),
                    style: noteStyle(context),
                  ),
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
          key: const Key('concerns-submit'),
          onPressed: valid && changed
              ? () => Navigator.pop(context, result)
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 懸念の見直しの結果。[outcome]は`still`（まだある）・`occurred`（起きた）・`cleared`（もう心配ない）。
/// [nextOn]は「まだある」のときの次に見直す日（nullなら見直す日を外す）。
typedef ConcernReview = ({String outcome, String? nextOn});

/// 1つの懸念を見直す（まだある・起きた・もう心配ない）。
class ConcernReviewDialog extends StatefulWidget {
  const ConcernReviewDialog({
    super.key,
    required this.projectTitle,
    required this.concern,
  });
  final String projectTitle;
  final Concern concern;

  @override
  State<ConcernReviewDialog> createState() => _ConcernReviewDialogState();
}

class _ConcernReviewDialogState extends State<ConcernReviewDialog> {
  late final next = TextEditingController(
    text: addScheduleDays(hubToday(), 30),
  );

  @override
  void dispose() {
    next.dispose();
    super.dispose();
  }

  String? get nextProblem {
    final v = next.text.trim();
    if (v.isEmpty) return null;
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
    return v.compareTo(hubToday()) <= 0 ? '明日以降の日を選んでください。' : null;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.concern;
    final value = next.text.trim();
    return HubAlertDialog(
      key: const Key('concern-review-dialog'),
      title: const Text('懸念を見直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.projectTitle, style: noteStyle(context)),
              const SizedBox(height: 4),
              Text(c.text, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                [
                  '重さ${concernWeightLabels[c.weight]}',
                  if (c.reviewOn != null) '見直す日 ${c.reviewOn}',
                  '最後に見直した日 ${c.lastLooked}',
                ].join('・'),
                style: noteStyle(context),
              ),
              if (c.sign != null) Text('兆し: ${c.sign}'),
              if (c.prep != null) Text('備え: ${c.prep}'),
              const SizedBox(height: 16),
              Text('まだある', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              TextField(
                key: const Key('concern-review-next'),
                controller: next,
                decoration: InputDecoration(
                  labelText: '次に見直す日（空なら見直す日を外す）',
                  hintText: 'YYYY-MM-DD',
                  errorText: nextProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (label, days) in const [
                    ('1週間後', 7),
                    ('2週間後', 14),
                    ('1か月後', 30),
                    ('3か月後', 90),
                  ])
                    ActionChip(
                      key: Key('concern-review-next-$days'),
                      label: Text(label),
                      onPressed: () => setState(
                        () => next.text = addScheduleDays(hubToday(), days),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: const Key('concern-review-still'),
                  onPressed: nextProblem == null
                      ? () => Navigator.pop(context, (
                          outcome: 'still',
                          nextOn: value.isEmpty ? null : value,
                        ))
                      : null,
                  child: const Text('まだある'),
                ),
              ),
              const Divider(height: 24),
              Text(
                '起きたときは懸念を閉じ、${c.prep == null ? '' : '備えを次の一手に足すかを続けて選べます。'}心配がなくなったときも閉じます。閉じた懸念は経緯に残ります。',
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
        OutlinedButton(
          key: const Key('concern-review-cleared'),
          onPressed: () =>
              Navigator.pop(context, (outcome: 'cleared', nextOn: null)),
          child: const Text('もう心配ない'),
        ),
        OutlinedButton(
          key: const Key('concern-review-occurred'),
          onPressed: () =>
              Navigator.pop(context, (outcome: 'occurred', nextOn: null)),
          child: const Text('起きた'),
        ),
      ],
    );
  }
}

/// 依頼の結果を知らせる。保存できたかを返す。
Future<bool> _sendConcerns(
  BuildContext context,
  Future<CaptureResult> Function() send,
  String saved,
) async {
  try {
    final result = await send();
    if (context.mounted) {
      notice(
        context,
        result.saved ? saved : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
    return result.saved;
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
    return false;
  }
}

/// 足した・変えた懸念の文・兆し・備えに秘密情報らしい文字列があれば、保存の前に知らせる（伏せ字にもできる）。
/// 保存する並び（変えていない懸念はそのまま）を返す。戻って直す・伏せ字で文字数を超えたならnull。
Future<List<Concern>?> _checkConcernSecrets(
  BuildContext context,
  HubRepository repo,
  List<Concern> next,
  List<Concern> before,
  ({int textMaxChars, int signMaxChars, int prepMaxChars}) limits,
) async {
  bool same(Concern c) => before.any((b) => b.id != null && c.sameDraft(b));
  final lines = <String>[
    for (final c in next)
      if (!same(c)) ...[c.text, ?c.sign, ?c.prep],
  ];
  if (lines.isEmpty) return next;
  final checked = await checkSecretLinesBeforeSave(
    context,
    lines,
    secrets: repo.secretPolicy,
  );
  if (checked == null || !context.mounted) return null;
  var i = 0;
  final result = [
    for (final c in next)
      if (same(c))
        c
      else
        Concern(
          id: c.id,
          text: checked[i++],
          sign: c.sign == null ? null : checked[i++],
          prep: c.prep == null ? null : checked[i++],
          weight: c.weight,
          reviewOn: c.reviewOn,
          since: c.since,
          reviewedOn: c.reviewedOn,
        ),
  ];
  if (result.any(
    (c) =>
        !validConcernText(c.text, limits.textMaxChars) ||
        (c.sign != null && !validConcernText(c.sign, limits.signMaxChars)) ||
        (c.prep != null && !validConcernText(c.prep, limits.prepMaxChars)),
  )) {
    notice(context, '伏せ字にすると文字数を超えます。文を短くしてください。');
    return null;
  }
  return result;
}

/// プロジェクトの懸念を編集して依頼する。
Future<void> editProjectConcerns(
  BuildContext context,
  HubController c,
  HubProject project,
) async {
  final repo = c.repository;
  final limits = repo?.intakeFeatures.concernLimits;
  if (repo == null || limits == null) return;
  final list = repo.concernsOf(project.id);
  final before = list?.concerns ?? const <Concern>[];
  List<Concern>? initial;
  late List<Concern> next;
  // 秘密情報の確認で「戻って直す」を選んだ・伏せ字で文字数を超えたときは、書いた内容のまま開き直す。
  while (true) {
    final value = await showDialog<List<Concern>>(
      context: context,
      // 書きかけの懸念を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => ConcernsDialog(
        projectTitle: project.title,
        concerns: before,
        initial: initial,
        max: limits.max,
        textMaxChars: limits.textMaxChars,
        signMaxChars: limits.signMaxChars,
        prepMaxChars: limits.prepMaxChars,
      ),
    );
    if (value == null || !context.mounted) return;
    final checked = await _checkConcernSecrets(context, repo, value, before, (
      textMaxChars: limits.textMaxChars,
      signMaxChars: limits.signMaxChars,
      prepMaxChars: limits.prepMaxChars,
    ));
    if (!context.mounted) return;
    if (checked == null) {
      initial = value;
      continue;
    }
    next = checked;
    break;
  }
  await _sendConcerns(
    context,
    () => c.requestProjectConcerns(project.id, list?.recordId, next),
    '懸念の依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// 1つの懸念を見直して依頼する。「起きた」で備えがあれば、続けて備えを次の一手に足すかを聞く（進行中のプロジェクトだけ）。
Future<void> reviewProjectConcern(
  BuildContext context,
  HubController c,
  HubProject project,
  Concern concern,
) async {
  final repo = c.repository;
  if (repo == null) return;
  final list = repo.concernsOf(project.id);
  if (list == null || !list.concerns.any((x) => x.id == concern.id)) {
    notice(context, '選んだ懸念がありません。表示を確認してから操作してください。');
    return;
  }
  final review = await showDialog<ConcernReview>(
    context: context,
    builder: (_) =>
        ConcernReviewDialog(projectTitle: project.title, concern: concern),
  );
  if (review == null || !context.mounted) return;
  final id = concern.id!;
  final still = review.outcome == 'still';
  final next = [
    for (final x in list.concerns)
      if (x.id != id)
        x
      else if (still)
        x.copyWith(
          reviewOn: review.nextOn,
          clearReviewOn: review.nextOn == null,
        ),
  ];
  final saved = await _sendConcerns(
    context,
    () => c.requestProjectConcerns(
      project.id,
      list.recordId,
      next,
      reviewed: still ? {id} : const {},
      closed: still ? const [] : [(id: id, outcome: review.outcome)],
    ),
    still
        ? '見直したことを保存しました。Mac miniで処理されると反映されます。'
        : '懸念を閉じる依頼を保存しました。Mac miniで処理されると反映されます。',
  );
  final prep = concern.prep;
  if (!saved ||
      review.outcome != 'occurred' ||
      prep == null ||
      !project.active ||
      !context.mounted) {
    return;
  }
  final add = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      key: const Key('concern-prep-action'),
      title: const Text('備えを次の一手に足しますか'),
      onClose: () => Navigator.pop(dialog),
      content: SizedBox(
        width: 480,
        child: Text('「$prep」を${project.title}の次の一手に足します。追加の画面で文を直せます。'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('足さない'),
        ),
        FilledButton(
          key: const Key('concern-prep-action-add'),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('次の一手に足す'),
        ),
      ],
    ),
  );
  if (add != true || !context.mounted) return;
  await showActionAdd(context, c, project: project, initialTexts: [prep]);
}
