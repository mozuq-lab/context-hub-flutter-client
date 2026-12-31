import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/guided_controller.dart';
import '../../core/guided.dart';
import '../../storage/guided_store.dart';
import '../ask_before.dart';
import '../guided/usage.dart';
import '../look/buttons.dart';
import '../look/choices.dart';
import '../look/look.dart';
import '../look/select.dart';
import '../notice_box.dart';
import '../parts.dart';

/// 「AIと考える」の設定（APIキー・モデルと考える深さ・月の上限）を開く。
Future<void> showGuidedSettings(BuildContext context, GuidedController g) =>
    showDialog<void>(
      context: context,
      builder: (_) => GuidedSettingsDialog(controller: g),
    );

/// APIキー・モデルと考える深さ・月の上限の設定と、今月の利用。
///
/// モデルと深さは、選んだらすぐに変える。キーと上限は、書いてから「保存」を押す。操作の結果は、押したところのすぐ下に出す（低い
/// 画面では、面の終わりに出すと見えない）。
class GuidedSettingsDialog extends StatefulWidget {
  const GuidedSettingsDialog({super.key, required this.controller});
  final GuidedController controller;
  @override
  State<GuidedSettingsDialog> createState() => _GuidedSettingsDialogState();
}

/// 操作の結果を出す節。
enum _Part { key, model, limit }

class _GuidedSettingsDialogState extends State<GuidedSettingsDialog> {
  final key = TextEditingController();
  late final limit = TextEditingController(text: '$_limit');
  bool busy = false;

  /// 直前の操作の結果。
  ({_Part part, String text, bool failed})? _told;

  GuidedController get g => widget.controller;

  /// いまの上限。
  int get _limit => g.state?.monthlyLimit ?? GuidedState.defaultLimit;

  @override
  void dispose() {
    key.dispose();
    limit.dispose();
    super.dispose();
  }

  /// [action]は、できなければ訳を返す。できたときは[done]を出す（選んだものが見えていて分かるなら、渡さない）。
  Future<bool> _run(
    _Part part,
    Future<String?> Function() action, [
    String? done,
  ]) async {
    setState(() {
      busy = true;
      _told = null;
    });
    final problem = await action();
    if (!mounted) return false;
    final text = problem ?? done;
    setState(() {
      busy = false;
      _told = text == null
          ? null
          : (part: part, text: text, failed: problem != null);
    });
    return problem == null;
  }

  /// 選んだもの[what]を、端末に残せなかったときの訳。
  static String _notKept(String what) =>
      '端末に設定を残せませんでした。「AIと考える」の画面を開いている間は$whatを使いますが、次に開いたときは前の設定に戻ることがあります。';

  Future<void> _saveKey() async {
    if (busy || key.text.trim().isEmpty) return;
    if (await _run(_Part.key, () => g.setKey(key.text), 'APIキーを保存しました。')) {
      key.clear();
    }
  }

  /// キーは、消すと戻せない（どこにも控えがない）ので、先に聞く。
  Future<void> _deleteKey() async {
    if (!await askBefore(
          context,
          'APIキーを削除',
          'この端末に保管したAPIキーを消します。「AIと考える」をまた使うには、キーを入れ直します。',
          '削除',
        ) ||
        !mounted) {
      return;
    }
    if (await _run(_Part.key, g.deleteKey, 'APIキーを削除しました。')) key.clear();
  }

  /// 書いた上限（書いていなければnull）と、多すぎるか、いまの上限と違うか。
  int? get _typed => int.tryParse(limit.text);
  bool get _tooMany => (_typed ?? 0) > GuidedState.maxLimit;
  bool get _limitReady => _typed != null && !_tooMany && _typed != _limit;

  Future<void> _saveLimit() async {
    if (busy || !_limitReady) return;
    final n = _typed!;
    await _run(
      _Part.limit,
      () async => await g.setLimit(n) ? null : _notKept('この上限'),
      '月の上限を$n回にしました。',
    );
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), usage = g.usage;
    return HubAlertDialog(
      key: const Key('guided-settings-dialog'),
      title: const Text('AIの設定'),
      onClose: busy ? null : () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '「AIと考える」は、あなたのAPIキーでAnthropicのClaude APIを端末から直接呼び出します。料金はAnthropicの契約に応じてかかります。',
                style: look.noteStyle,
              ),
              ..._section(
                HubSection(
                  'APIキー',
                  key: const Key('guided-key-state'),
                  size: look.row,
                  note: g.hasKey
                      ? '登録済み'
                      : g.keyProblem != null
                      ? '読み出せません'
                      : '未登録',
                ),
                _keyFields(look),
                part: _Part.key,
              ),
              ..._section(HubSection('モデルと、考える深さ（Effort）', size: look.row), [
                _choices(look),
              ], part: _Part.model),
              ..._section(
                HubSection('月の呼び出し上限', size: look.row),
                _limitFields(look),
                part: _Part.limit,
              ),
              if (usage != null)
                ..._section(
                  HubSection(
                    '今月の利用',
                    key: const Key('guided-month'),
                    size: look.row,
                    note: '${usage.calls} / $_limit回',
                  ),
                  [
                    for (final line in [
                      '入力${usage.input}トークン・出力${usage.output}トークン',
                      ...usageLines(usage),
                    ])
                      Text(line, style: look.noteStyle),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('guided-settings-close'),
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
      ],
    );
  }

  /// 見出しと中身。[part]の操作の結果は、中身のすぐ下に出す。
  List<Widget> _section(Widget head, List<Widget> body, {_Part? part}) => [
    const SizedBox(height: 22),
    head,
    const SizedBox(height: 6),
    ...body,
    if (_told case final told? when told.part == part)
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: NoticeBox(
          told.text,
          key: const Key('guided-told'),
          error: told.failed,
          live: true,
        ),
      ),
  ];

  List<Widget> _keyFields(HubLook look) => [
    TextField(
      key: const Key('guided-key'),
      controller: key,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: g.hasKey ? '新しいAPIキー' : 'APIキー',
        hintText: 'sk-ant-…',
      ),
      onSubmitted: (_) => _saveKey(),
    ),
    const SizedBox(height: 6),
    Text(
      'キーはこの端末の安全な保管場所（MacとiPadはキーチェーン、AndroidはKeystoreの鍵で暗号化）に置き、Vault・同期フォルダー・ログには書きません。',
      style: look.noteStyle,
    ),
    const SizedBox(height: 10),
    Wrap(
      spacing: 18,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ListenableBuilder(
          listenable: key,
          builder: (_, _) => FilledButton(
            key: const Key('guided-key-save'),
            onPressed: busy || key.text.trim().isEmpty ? null : _saveKey,
            child: const Text('キーを保存'),
          ),
        ),
        if (g.hasKey)
          HubLink(
            'キーを削除',
            key: const Key('guided-key-delete'),
            onPressed: busy ? null : _deleteKey,
          ),
      ],
    ),
  ];

  Widget _choices(HubLook look) {
    final model = guidedModelChoice(g.state?.model);
    Widget select({
      required String name,
      required String label,
      required String value,
      required List<({String id, String label})> choices,
      required Future<String?> Function(String id) onChanged,
      Key? noteKey,
      String? note,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.textScalerOf(context).scale(240),
          ),
          child: HubSelect<String>(
            key: Key(name),
            label: label,
            value: value,
            expand: true,
            options: [
              for (final it in choices)
                (value: it.id, label: it.label, key: Key('$name-${it.id}')),
            ],
            onChanged: busy || g.state == null
                ? null
                : (id) => _run(_Part.model, () => onChanged(id)),
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(note, key: noteKey, style: look.noteStyle),
          ),
      ],
    );
    Future<String?> effort(String id, {required bool summary}) async =>
        await g.setEffort(id, summary: summary) ? null : _notKept(id);
    return HubGroups([
      (
        label: 'モデル',
        child: select(
          name: 'guided-model',
          label: '問いとまとめを作るモデル',
          value: model.id,
          choices: [for (final m in guidedModels) (id: m.id, label: m.label)],
          onChanged: (id) async => await g.setModel(id)
              ? null
              : _notKept(guidedModelChoice(id).label),
          noteKey: const Key('guided-model-note'),
          note: [
            model.note,
            if (model.fallback)
              '安全上の理由でこのモデルが応答を控えたときは、Anthropic側で別のモデルが代わりに答えることがあります。',
            '実際に応答したモデルはメモに記録します。',
          ].join(),
        ),
      ),
      (
        label: '問い',
        child: select(
          name: 'guided-question-effort',
          label: '問いを作るときの、考える深さ',
          value: g.state?.questionEffort ?? guidedQuestionEffort,
          choices: guidedEfforts,
          onChanged: (id) => effort(id, summary: false),
        ),
      ),
      (
        label: 'まとめ',
        child: select(
          name: 'guided-summary-effort',
          label: 'まとめを書くときの、考える深さ',
          value: g.state?.summaryEffort ?? guidedSummaryEffort,
          choices: guidedEfforts,
          onChanged: (id) => effort(id, summary: true),
          noteKey: const Key('guided-effort-note'),
          note: '深くするほど、答えが返るまでの時間と費用（考える分を含む出力トークン）が増えます。既定は問いがlow、まとめがmediumです。',
        ),
      ),
    ]);
  }

  List<Widget> _limitFields(HubLook look) => [
    Text('上限に達した月は、新しい問いやまとめを作りません。0にすると呼び出しません。', style: look.noteStyle),
    const SizedBox(height: 14),
    ListenableBuilder(
      listenable: limit,
      builder: (context, _) => Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(180),
            child: TextField(
              key: const Key('guided-limit'),
              controller: limit,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: '1か月に呼び出す回数',
                suffixText: '回',
                errorText: _tooMany
                    ? '0〜${GuidedState.maxLimit}回で指定してください。'
                    : null,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _saveLimit(),
            ),
          ),
          OutlinedButton(
            key: const Key('guided-limit-save'),
            onPressed: busy || !_limitReady ? null : _saveLimit,
            child: const Text('上限を保存'),
          ),
        ],
      ),
    ),
  ];
}
