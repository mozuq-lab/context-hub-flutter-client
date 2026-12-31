import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/decision_checks.dart' show DecisionCheckLimits;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../hub/action_add.dart';
import '../hub/session.dart' show AnswerSent, SettleDraft;
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'decision_check_dialog.dart' show DecisionCheckDateField;

/// 問いを決まったことにするときに、書いたこと・選んだこと。どれもなくてよい。
/// [decided]は自分の言葉で書いた決めたこと、[reason]は決めた理由、[checkOn]は答え合わせの日、
/// [followUp]は、続けて次の一手に足すか。
typedef SettleChoice = ({
  String? decided,
  String? reason,
  String? checkOn,
  bool followUp,
});

/// プロジェクトの「まだ決めていないこと」を、決まったことにする画面。
///
/// 並べた選択肢の1つに決めるとき（[chosen]）は、理由を書ける。選択肢から選ばないときは、本体が対応していれば
/// （[decidedMaxChars]）、決めたことと理由を、自分の言葉で書ける。どちらも、答え合わせの日と、続けて次の一手に足すかを選べる。
/// 書きかけは[draft]に置く。「やめる」で捨て、外側を押すなどして閉じたときは残す。
class SettleDialog extends StatefulWidget {
  const SettleDialog({
    super.key,
    required this.item,
    required this.draft,
    this.chosen,
    this.decidedMaxChars,
    this.reasonMaxChars,
    this.checkLimits,
    this.followUp = false,
    this.problem,
    this.closed = false,
  });
  final NowItemRef item;
  final SettleDraft draft;

  /// 決める選択肢。nullなら、選択肢から選ばずに決まったことにする。
  final ItemOption? chosen;

  /// 決めたこと・決めた理由の文字数の上限。書けないとき（対応前の本体など）はnull。
  final int? decidedMaxChars, reasonMaxChars;

  /// 本体が答え合わせに対応していれば、その上限（答え合わせの日を選べる）。対応前の本体はnull。
  final DecisionCheckLimits? checkLimits;

  /// 「続けて、決めたことを次の一手に足す」を選べるか。
  final bool followUp;

  /// 前に送れなかった理由（書いたことを残したまま、開き直したとき）。
  final String? problem;

  /// 問いが、もう決められなくなっているか（ほかの端末で先に片付けたなど。訳は[problem]）。送るボタンの代わりに、書いた文を
  /// 写すボタンを出す。
  final bool closed;

  @override
  State<SettleDialog> createState() => _SettleDialogState();
}

class _SettleDialogState extends State<SettleDialog> {
  late final SettleDraft draft = widget.draft;

  /// 書いた文を写したか（写せなければfalse、まだ押していなければnull）。
  bool? _copied;

  @override
  void initState() {
    super.initState();
    // 前に開いたときに選んだ日が過ぎていたら、選び直してもらう。
    final on = draft.checkOn;
    if (on != null && on.compareTo(hubToday()) <= 0) draft.checkOn = null;
  }

  void _cancel() {
    draft.clear();
    Navigator.pop(context);
  }

  /// 欄に書いた文。貼り付けた文に入るタブや改行は、空白に置き換える（1行の文には使えず、欄では見分けにくい）。
  static String? _value(TextEditingController c) {
    final v = c.text.replaceAll(_breaks, ' ').trim();
    return v.isEmpty ? null : v;
  }

  static final _breaks = RegExp(r'[\t-\r\u2028\u2029]+');

  /// 送れなくなった問いに書いた文（決めたことと理由）。
  String get _written =>
      [?_value(draft.decided), ?_value(draft.reason)].join('\n');

  Future<void> _copy() async {
    var done = true;
    try {
      await Clipboard.setData(ClipboardData(text: _written));
    } catch (_) {
      done = false;
    }
    if (mounted) setState(() => _copied = done);
  }

  String? get _decidedError {
    final max = widget.decidedMaxChars, v = _value(draft.decided);
    if (max == null) return null;
    if (v == null) {
      // 理由だけは残せない（本体は、決めたことと一緒に受け取る）。
      return _value(draft.reason) == null ? null : '理由を残すときは、決めたことも書いてください。';
    }
    return validDecidedText(v, max) ? null : '1行・$max文字以内で書いてください。';
  }

  String? get _reasonError {
    final max = widget.reasonMaxChars, v = _value(draft.reason);
    return max == null || v == null || validOptionText(v, max)
        ? null
        : '1行・$max文字以内で書いてください。';
  }

  @override
  Widget build(BuildContext context) {
    final chosen = widget.chosen,
        decidedMax = widget.decidedMaxChars,
        reasonMax = widget.reasonMaxChars,
        closed = widget.closed,
        others = [
          for (final o in widget.item.options)
            if (o.label != chosen?.label) o.label,
        ].join('・');
    return HubAlertDialog(
      key: Key(chosen == null ? 'resolve-dialog' : 'decision-dialog'),
      title: Text(chosen == null ? '決まったことにする' : '「${chosen.label}」にする'),
      onClose: () => Navigator.pop(context),
      // 端末の「戻る」や枠の外で閉じると、書いたことは残る。
      asks: false,
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.problem case final problem?) ...[
                NoticeBox(
                  problem,
                  key: const Key('settle-problem'),
                  error: true,
                ),
                const SizedBox(height: 12),
              ],
              Text(
                widget.item.shown,
                style: chosen == null ? null : noteStyle(context),
              ),
              if (!closed) ...[
                const SizedBox(height: 8),
                Text(
                  chosen != null
                      ? 'この問いを「${chosen.label}」に決めて、経緯に残します。${others.isEmpty ? '' : '見送った案（$others）も一緒に残ります。'}'
                      : decidedMax != null
                      ? '決めたことを書くと、${others.isEmpty ? '問いと一緒に' : '並べた選択肢（$others）も見送った案として、一緒に'}経緯に残ります。書かなくてもかまいません。'
                      : 'この問いを、片付けたことへ移すよう依頼します。元のメモは変わりません。',
                ),
              ],
              if (decidedMax != null &&
                  (!closed || _value(draft.decided) != null)) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('decided-text'),
                  controller: draft.decided,
                  readOnly: closed,
                  autofocus: !closed,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: '決めたこと（任意）',
                    hintText: '例: 見積もりは2社から取る',
                    counterText:
                        '${_value(draft.decided)?.runes.length ?? 0}/$decidedMax',
                    errorText: _decidedError,
                    errorMaxLines: 2,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              // 理由は、決めたことを書いてから聞く。書いた理由は、決めたことを消しても残す。
              if (reasonMax != null &&
                  (!closed &&
                          (chosen != null || _value(draft.decided) != null) ||
                      _value(draft.reason) != null)) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('decision-reason'),
                  controller: draft.reason,
                  readOnly: closed,
                  autofocus: chosen != null && !closed,
                  decoration: InputDecoration(
                    labelText: '決めた理由（任意）',
                    hintText: '例: 先方の都合に合わせやすいため',
                    counterText:
                        '${_value(draft.reason)?.length ?? 0}/$reasonMax',
                    errorText: _reasonError,
                    errorMaxLines: 2,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (_copied == false) ...[
                const SizedBox(height: 8),
                Text('コピーできませんでした。', style: noteStyle(context)),
              ],
              if (widget.checkLimits case final limits? when !closed) ...[
                const SizedBox(height: 16),
                DecisionCheckDateField(
                  value: draft.checkOn,
                  limits: limits,
                  onChanged: (v) => setState(() => draft.checkOn = v),
                ),
              ],
              if (widget.followUp && !closed)
                CheckboxListTile(
                  key: const Key('resolve-follow-up'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('続けて、決めたことを次の一手に足す'),
                  value: draft.followUp,
                  onChanged: (v) => setState(() => draft.followUp = v ?? false),
                ),
            ],
          ),
        ),
      ),
      actions: closed
          ? [
              if (_written.isNotEmpty)
                TextButton(
                  key: const Key('settle-copy'),
                  onPressed: _copied == true ? null : _copy,
                  child: Text(_copied == true ? 'コピーしました' : '書いた文をコピー'),
                ),
              FilledButton(
                key: const Key('settle-close'),
                onPressed: () => Navigator.pop(context),
                child: const Text('閉じる'),
              ),
            ]
          : [
              TextButton(onPressed: _cancel, child: const Text('やめる')),
              FilledButton(
                key: Key(chosen == null ? 'confirm-action' : 'decision-submit'),
                onPressed: _decidedError != null || _reasonError != null
                    ? null
                    : () => Navigator.pop<SettleChoice>(context, (
                        decided: decidedMax == null
                            ? null
                            : _value(draft.decided),
                        reason: reasonMax == null ? null : _value(draft.reason),
                        checkOn: draft.checkOn,
                        followUp: draft.followUp,
                      )),
                child: Text(chosen == null ? '決まったことにする' : '決める'),
              ),
            ],
    );
  }
}

/// プロジェクトの「まだ決めていないこと」を、決まったことにする依頼をする。[chosen]は、並べた選択肢から選んだもの。
/// 書いた文は、保存の前に秘密情報らしい文字列を確かめ、送れなければ、理由を添えて、書いたことを残したまま開き直す。
///
/// 送れたら、「今回の答え」に残す言葉（「…」に決めた）と、取り消したときに書いたことを戻す操作を返す。やめたらnull。
Future<AnswerSent?> settleQuestion(
  BuildContext context,
  HubController c,
  HubProject project,
  NowItemRef item, {
  required SettleDraft draft,
  ItemOption? chosen,
}) async {
  final repo = c.repository;
  if (repo == null) return null;
  // 聞いている間に画面が作り直されても、続きを知らせられるよう、アプリの土台の文脈で続ける。
  final root = Navigator.of(context, rootNavigator: true).context,
      vault = c.location?.identity,
      features = repo.intakeFeatures,
      writes = features.decided ? features.decidedLimits : null,
      decidedMax = chosen == null ? writes?.maxChars : null,
      reasonMax = chosen == null
          ? writes?.reasonMaxChars
          : features.optionsLimits?.reasonMaxChars ?? decisionReasonChars;
  String? problem;
  var closed = false;
  while (true) {
    if (!root.mounted) return null;
    final why = problem, over = closed;
    final choice = await showDialog<SettleChoice>(
      context: root,
      builder: (_) => SettleDialog(
        item: item,
        draft: draft,
        chosen: chosen,
        decidedMaxChars: decidedMax,
        reasonMaxChars: reasonMax,
        checkLimits: features.decisionChecks
            ? features.decisionCheckLimits
            : null,
        followUp: project.active && features.actions,
        problem: why,
        closed: over,
      ),
    );
    if (!root.mounted) return null;
    if (choice == null) {
      // もう決められない問いは、開き直して続きを書くことができない。
      if (draft.written && !over) notice(root, keptNotice);
      return null;
    }
    problem = null;
    var (:decided, :reason, :checkOn, :followUp) = choice;
    final lines = await checkSecretLinesBeforeSave(root, [
      ?decided,
      ?reason,
    ], secrets: repo.secretPolicy);
    if (!root.mounted) return null;
    if (lines == null) continue;
    if (reason != null) reason = lines.last;
    if (decided != null) decided = lines.first;
    if (decided != null && !validDecidedText(decided, decidedMax!) ||
        reason != null && !validOptionText(reason, reasonMax!)) {
      problem = '伏せ字にすると文字数を超えます。文を短くしてください。';
      continue;
    }
    // 聞いている間にVaultが切り替わっていたら、別のVaultの同じ名前のプロジェクトへ送らない。
    if (vaultSwitched(root, c, vault)) return null;
    final what = chosen?.label ?? decided;
    try {
      final result = await c.requestItemResolution(
        project.id,
        item.key,
        'resolve',
        chosen: chosen?.label,
        decided: decided,
        decisionReason: reason,
        checkOn: checkOn,
      );
      String? back() {
        draft.restore(
          decided: choice.decided,
          reason: choice.reason,
          checkOn: checkOn,
          followUp: followUp,
        );
        return wordsKept;
      }

      final undone = choice.decided == null && reason == null && checkOn == null
          ? null
          : back;
      // 保存できたか確かめられないときは、書いたことを残しておく。
      if (result.saved) draft.clear();
      if (!root.mounted) return null;
      requestNotice(
        root,
        c,
        result,
        what == null
            ? settledNotice(item, 'resolve')
            : '「${clip(what, 40)}」に決めました。反映されると、経緯に残ります。',
        reported: item.shown,
        undone: undone,
      );
      if (!result.saved) return null;
      // 決めたことから書き始める（やることの形に、本人が直す）。書かずにやめても、決まった報告はそのまま。
      // 保存した後の読み直しの間にVaultが切り替わっていたら、別のVaultに足させない。
      if (followUp && c.location?.identity == vault) {
        await showActionAdd(root, c, project: project, initialTexts: [?what]);
      }
      return (
        said: what == null ? null : '「${clip(what, 40)}」に決めた',
        undone: undone,
      );
    } catch (e) {
      final ended = _endedReason(c, project.id, item, chosen);
      closed = ended != null;
      problem = ended ?? HubController.message(e);
    }
  }
}

/// 聞いている間に、問いが決められなくなっていたら、その訳（ほかの端末で先に片付けた・統合した・文や選択肢が変わったなど）。
/// まだ決められるときと、Vaultを読めていないときはnull。
String? _endedReason(
  HubController c,
  String project,
  NowItemRef item,
  ItemOption? chosen,
) {
  final repo = c.repository;
  if (repo == null || c.error != null) return null;
  if (repo.projects[project]?.mergeTarget case final target?) {
    final title = repo.projects[target]?.title ?? target;
    return 'このプロジェクトは「${clip(title, 40)}」に統合されました。この問いは、「${clip(title, 40)}」で決めてください。';
  }
  final now = repo.projects[project]?.nowItems
      .where((i) => i.key == item.key)
      .firstOrNull;
  if (now == null) {
    return 'この問いは、いまの一覧にありません。片付いたか、ほかのプロジェクトへ移ったか、文が変わっています。';
  }
  if (now.resolved) {
    final decided = repo.decidedAs(now);
    return decided == null
        ? 'この問いは、もう片付いています。'
        : 'この問いは、もう「${clip(decided, 40)}」に決まっています。';
  }
  if (repo.itemRequestIdFor(item.key) != null) {
    return 'この問いを片付ける依頼は、もう送ってあります。「反映待ち」で確かめてください。';
  }
  return chosen == null || now.options.any((o) => o.label == chosen.label)
      ? null
      : '「${chosen.label}」は、いまの選択肢にありません。';
}
