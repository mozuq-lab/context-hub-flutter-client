import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../app/guided_controller.dart';
import '../../core/guided.dart';
import '../../core/models.dart';
import '../../core/option_ideas.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import 'guided_settings_dialog.dart';
import 'options_dialog.dart';

/// 「AIと考える」の設定を使って案を比べる。ここでは依頼を書かず、本人が選んだら編集画面へ渡す。
Future<void> showOptionIdeas(
  BuildContext context,
  HubController hub,
  String scope,
  NowItemRef item, {
  required bool editable,
}) async {
  final vault = hub.location?.identity;
  if (vault == null) return;
  final ideas = await compareOptionIdeas(
    context,
    hub,
    (repo) => ideaInput(repo, scope, item.key),
    editable: editable,
  );
  if (ideas == null || !context.mounted || hub.location?.identity != vault) {
    return;
  }
  final current = hub.repository;
  if (current == null ||
      current.optionsRequestIdFor(item.key) != null ||
      current.itemsOf(scope)?.any((i) => i.key == item.key && !i.resolved) !=
          true) {
    notice(context, '問いの状態が変わりました。表示を更新して確認してください。');
    return;
  }
  await editItemOptions(context, hub, scope, item, suggestions: ideas.choices);
}

/// 表示前と送信直前に、同じ問いから送信内容を読み直す。案を保存する操作は呼び出し元で行う。
Future<OptionIdeas?> compareOptionIdeas(
  BuildContext context,
  HubController hub,
  IdeaInput Function(HubRepository) readInput, {
  required bool editable,
  String? explanation,
}) async {
  final repo = hub.repository;
  if (repo == null) return null;
  final IdeaInput input;
  try {
    input = readInput(repo);
  } on FormatException catch (e) {
    notice(context, e.message);
    return null;
  }
  return showForm<OptionIdeas>(
    context,
    (_) => _OptionIdeasDialog(
      hub: hub,
      readInput: readInput,
      input: input,
      editable: editable,
      explanation: explanation,
    ),
  );
}

class _OptionIdeasDialog extends StatefulWidget {
  const _OptionIdeasDialog({
    required this.hub,
    required this.readInput,
    required this.explanation,
    required this.input,
    required this.editable,
  });
  final HubController hub;
  final IdeaInput Function(HubRepository) readInput;
  final String? explanation;
  final IdeaInput input;
  final bool editable;

  @override
  State<_OptionIdeasDialog> createState() => _OptionIdeasState();
}

class _OptionIdeasState extends State<_OptionIdeasDialog> {
  late final g = GuidedController(widget.hub)..load(forIdeas: true);
  OptionIdeas? ideas;

  @override
  void dispose() {
    g.dispose();
    super.dispose();
  }

  void _close() {
    if (g.busy) g.cancel();
    Navigator.pop(context);
  }

  Future<void> _send() async {
    final result = await g.suggestOptions(widget.readInput, widget.input);
    if (mounted && result != null) setState(() => ideas = result);
  }

  String? get _problem {
    final st = g.state;
    if (st == null) return 'AIの設定を読み込んでいます。';
    if (st.unreadable) return '今月の利用回数を読み出せません。画面を開き直してください。';
    if (!g.hasKey) return g.keyProblem ?? '「AIの設定」でAPIキーを登録してください。';
    if (g.usage!.calls >= st.monthlyLimit) {
      return '今月の呼び出しが上限に達しました。AIの設定で上限を変更できます。';
    }
    return null;
  }

  List<Widget> _preview() => [
    if (g.busy)
      const Text('確認した内容で案を頼んでいます。中止しても料金がかかることがあります。')
    else ...[
      if (g.error case final text?)
        Text(
          text,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_problem case final text?) Text(text),
      if (g.state case final st?)
        Text(
          '「AIと考える」のClaude API（${guidedModelChoice(st.model).label}）を1回呼びます。今月${g.usage!.calls}回、上限${st.monthlyLimit}回。料金はAnthropicの契約と利用量によります。',
        ),
      const SizedBox(height: 12),
      const Text('下の内容だけを送ります。秘密情報の伏せ字に漏れがないか確認してください。添付ファイルや並べた選択肢は送りません。'),
      const SizedBox(height: 8),
      Text('問い\n${widget.input.question}'),
      if (widget.input.memo.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('もとのメモ（最新の本文から最大$guidedContextChars字）\n${widget.input.memo}'),
      ],
    ],
  ];

  List<Widget> _comparison(OptionIdeas result) => [
    const Text('AIの案です。まだ保存も決定もしていません。'),
    const SizedBox(height: 12),
    Text(
      'おすすめは「${result.recommended}」\n${result.reason}',
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    for (final o in result.choices) ...[
      const Divider(height: 28),
      Text(o.label, style: const TextStyle(fontWeight: FontWeight.w600)),
      Text('良い点　${o.pros}'),
      Text('気になる点　${o.cons}'),
    ],
    const SizedBox(height: 12),
    Text(
      widget.explanation ??
          (widget.editable
              ? '案を編集画面に移せます。今ある選択肢は残ります。内容や数を直して「依頼する」を押すまで保存しません。'
              : 'ここでは比較だけできます。選択肢を並べるには、対応する本体と反映待ちのないプロジェクトの問いが必要です。'),
    ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: g,
    builder: (context, _) => HubAlertDialog(
      key: const Key('ideas-dialog'),
      title: Text(ideas == null ? 'AIに案を出してもらう' : '案を比べる'),
      step: ideas ?? g.error,
      onClose: _close,
      content: SizedBox(
        width: 540,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: ideas == null ? _preview() : _comparison(ideas!),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('ideas-close'),
          onPressed: _close,
          child: Text(g.busy ? '中止する' : '閉じる'),
        ),
        if (ideas == null) ...[
          TextButton(
            onPressed: g.ready && !g.busy
                ? () => showGuidedSettings(context, g)
                : null,
            child: const Text('AIの設定'),
          ),
          FilledButton(
            key: const Key('ideas-send'),
            onPressed: g.busy || _problem != null ? null : _send,
            child: const Text('Claudeに送る'),
          ),
        ] else if (widget.editable)
          FilledButton(
            key: const Key('ideas-edit'),
            onPressed: () => Navigator.pop(context, ideas),
            child: const Text('選択肢を編集'),
          ),
      ],
    ),
  );
}
