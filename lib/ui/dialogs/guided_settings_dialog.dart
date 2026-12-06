import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/guided_controller.dart';
import '../../core/guided.dart';
import '../../storage/guided_store.dart';
import '../guided/shared.dart';
import '../parts.dart';
import '../views.dart' show NoticeBox;

/// 選んで深掘りの設定（APIキー・月の上限・モデル・Effort）を開く。
Future<void> showGuidedSettings(BuildContext context, GuidedController g) =>
    showDialog<void>(
      context: context,
      builder: (_) => GuidedSettingsDialog(controller: g),
    );

/// APIキーと月の上限の設定。
class GuidedSettingsDialog extends StatefulWidget {
  const GuidedSettingsDialog({super.key, required this.controller});
  final GuidedController controller;
  @override
  State<GuidedSettingsDialog> createState() => _GuidedSettingsDialogState();
}

class _GuidedSettingsDialogState extends State<GuidedSettingsDialog> {
  final key = TextEditingController();
  late final limit = TextEditingController(
    text:
        '${widget.controller.state?.monthlyLimit ?? GuidedState.defaultLimit}',
  );
  String? message;
  bool failed = false, busy = false;

  @override
  void dispose() {
    key.dispose();
    limit.dispose();
    super.dispose();
  }

  /// [clearKey]は、キーの保存・削除のとき。ほかの設定を保存しても、入力中のキーは消さない。
  Future<void> _run(
    Future<String?> Function() action,
    String done, {
    bool clearKey = false,
  }) async {
    setState(() => busy = true);
    final problem = await action();
    if (!mounted) return;
    setState(() {
      busy = false;
      failed = problem != null;
      message = problem ?? done;
      if (problem == null && clearKey) key.clear();
    });
  }

  Future<void> _saveLimit() async {
    final n = int.tryParse(limit.text);
    if (n == null || n < 0 || n > GuidedState.maxLimit) {
      setState(() {
        failed = true;
        message = '上限は0〜${GuidedState.maxLimit}回で指定してください。';
      });
      return;
    }
    await _run(() async {
      await widget.controller.setLimit(n);
      return null;
    }, '月の上限を$n回にしました。');
  }

  Future<void> _setModel(String id) async {
    final label = guidedModelChoice(id).label;
    await _run(
      () async => await widget.controller.setModel(id)
          ? null
          : '端末に設定を残せませんでした。「質問に答えてまとめる」の画面を開いている間は$labelを使いますが、次に開いたときは前の設定に戻ることがあります。',
      'モデルを$labelにしました。',
    );
  }

  Widget _effortField({
    required String name,
    required String label,
    required String value,
    required bool summary,
  }) => DropdownButtonFormField<String>(
    key: Key(name),
    style: fieldTextStyle(context),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final e in guidedEfforts)
        DropdownMenuItem(
          value: e.id,
          child: Text(e.label, key: Key('$name-${e.id}')),
        ),
    ],
    onChanged: busy || widget.controller.state == null
        ? null
        : (v) {
            if (v == null) return;
            _run(
              () async => await widget.controller.setEffort(v, summary: summary)
                  ? null
                  : '端末に設定を残せませんでした。「質問に答えてまとめる」の画面を開いている間は$vを使いますが、次に開いたときは前の設定に戻ることがあります。',
              '${summary ? 'まとめ' : '問い'}のEffortを$vにしました。',
            );
          },
  );

  @override
  Widget build(BuildContext context) {
    final g = widget.controller, usage = g.usage;
    final model = guidedModelChoice(g.state?.model);
    return HubAlertDialog(
      title: const Text('AIの設定'),
      onClose: busy ? null : () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '「質問に答えてまとめる」は、あなたのAPIキーでAnthropicのClaude APIを端末から直接呼び出します。料金はAnthropicの契約に応じてかかります。',
                style: guidedSmall,
              ),
              const SizedBox(height: 12),
              Text(
                g.hasKey
                    ? 'APIキー: 登録済み'
                    : g.keyProblem != null
                    ? 'APIキー: 読み出せません'
                    : 'APIキー: 未登録',
                key: const Key('guided-key-state'),
              ),
              const SizedBox(height: 8),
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
              ),
              const SizedBox(height: 4),
              const Text(
                'キーはこの端末の安全な保管場所（Macはキーチェーン、AndroidはKeystoreの鍵で暗号化）に置き、Vault・同期フォルダー・ログには書きません。',
                style: guidedSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const Key('guided-key-save'),
                    onPressed: busy
                        ? null
                        : () => _run(
                            () => g.setKey(key.text),
                            'APIキーを保存しました。',
                            clearKey: true,
                          ),
                    child: const Text('キーを保存'),
                  ),
                  if (g.hasKey)
                    TextButton(
                      key: const Key('guided-key-delete'),
                      onPressed: busy
                          ? null
                          : () => _run(
                              g.deleteKey,
                              'APIキーを削除しました。',
                              clearKey: true,
                            ),
                      child: const Text('キーを削除'),
                    ),
                ],
              ),
              const Divider(height: 32),
              Text('モデル', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: const Key('guided-model'),
                style: fieldTextStyle(context),
                initialValue: model.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '問いとまとめを作るモデル'),
                items: [
                  for (final m in guidedModels)
                    DropdownMenuItem(
                      value: m.id,
                      child: Text(m.label, key: Key('guided-model-${m.id}')),
                    ),
                ],
                onChanged: busy || g.state == null
                    ? null
                    : (picked) {
                        if (picked != null) _setModel(picked);
                      },
              ),
              const SizedBox(height: 6),
              Text(
                model.fallback
                    ? '${model.note}安全上の理由でこのモデルが応答を控えたときは、Anthropic側で別のモデルが代わりに答えることがあります。実際に応答したモデルはメモに記録します。'
                    : '${model.note}実際に応答したモデルはメモに記録します。',
                key: const Key('guided-model-note'),
                style: guidedSmall,
              ),
              const SizedBox(height: 16),
              Text(
                'Effort（考える深さ）',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              _effortField(
                name: 'guided-question-effort',
                label: '問いを作るとき',
                value: g.state?.questionEffort ?? guidedQuestionEffort,
                summary: false,
              ),
              const SizedBox(height: 12),
              _effortField(
                name: 'guided-summary-effort',
                label: 'まとめを書くとき',
                value: g.state?.summaryEffort ?? guidedSummaryEffort,
                summary: true,
              ),
              const SizedBox(height: 6),
              const Text(
                '深くするほど、答えが返るまでの時間と費用（考える分を含む出力トークン）が増えます。既定は問いがlow、まとめがmediumです。',
                key: Key('guided-effort-note'),
                style: guidedSmall,
              ),
              const Divider(height: 32),
              TextField(
                key: const Key('guided-limit'),
                controller: limit,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '月の呼び出し上限（回）',
                  helperText: '上限に達した月は、新しい問いやまとめを作りません。0にすると呼び出しません。',
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('guided-limit-save'),
                  onPressed: busy ? null : _saveLimit,
                  child: const Text('上限を保存'),
                ),
              ),
              if (usage != null) ...[
                Text(
                  '今月（${usage.month}）: ${usage.calls}回・入力${usage.input}トークン・出力${usage.output}トークン',
                  style: guidedSmall,
                ),
                for (final line in usageLines(usage))
                  Text(line, style: guidedSmall),
              ],
              if (message != null) ...[
                const SizedBox(height: 12),
                NoticeBox(message!, error: failed),
              ],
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
}
