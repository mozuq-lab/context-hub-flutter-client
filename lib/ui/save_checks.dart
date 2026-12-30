import 'dart:async';

import 'package:flutter/material.dart';

import '../core/secrets.dart';
import 'parts.dart';
import 'look/buttons.dart';
import 'theme.dart';

/// 秘密情報らしい文字列があれば、保存の前に知らせる。
/// 保存する本文（伏せ字にしたもの、またはそのまま）を返す。戻って直すならnull。
///
/// [secrets]はVaultの伏せ字の規則で、本体の設定で追加した規則も同じく知らせる。
/// 追加規則を確かめられないときも保存は止めず、組み込み規則で知らせる（知らせるだけの補助のため）。
Future<String?> checkSecretsBeforeSave(
  BuildContext context,
  String text, {
  SecretPolicy? secrets,
}) async {
  final rules = _usableRules(secrets), findings = rules.find(text);
  if (findings.isEmpty) return text;
  return switch (await _askAboutSecrets(context, findings)) {
    'redact' => rules.redact(text),
    'keep' => text,
    _ => null,
  };
}

/// 1行に1件の文面（まとめて追加する次の一手）を、行ごとに確かめる。警告は1回だけ出す。
/// 行は別々の入力として保存されるので、1件ずつ追加したときと同じ結果になるよう、検出も伏せ字も行ごとに行う
/// （つないだ文面に当てると、行頭・行末を見る規則が2行目以降を見逃し、行をまたぐ一致で行の数が変わる）。
/// 保存する行（伏せ字にしたもの、またはそのまま。数と順は[lines]と同じ）を返す。戻って直すならnull。
Future<List<String>?> checkSecretLinesBeforeSave(
  BuildContext context,
  List<String> lines, {
  SecretPolicy? secrets,
}) async {
  final rules = _usableRules(secrets),
      findings = [for (final line in lines) ...rules.find(line)];
  if (findings.isEmpty) return lines;
  return switch (await _askAboutSecrets(context, findings)) {
    'redact' => [for (final line in lines) rules.redact(line)],
    'keep' => lines,
    _ => null,
  };
}

SecretPolicy _usableRules(SecretPolicy? secrets) =>
    secrets == null || !secrets.usable ? SecretPolicy.builtin : secrets;

/// 見つかった秘密情報らしい文字列を示して、どうするかを聞く。`redact`（伏せ字にして保存）・`keep`（そのまま保存）・null（戻って直す）。
Future<String?> _askAboutSecrets(
  BuildContext context,
  List<SecretFinding> findings,
) => showDialog<String>(
  context: context,
  builder: (dialog) => HubAlertDialog(
    key: const Key('secret-warning'),
    title: const Text('秘密情報らしい文字列があります'),
    onClose: () => Navigator.pop(dialog),
    content: SizedBox(
      width: 480,
      child: DialogScroll(
        child: Text(
          '${describeSecrets(findings)}に見える文字列があります。\n\n'
          '保存したメモは、同期先のすべての端末とバックアップに残り、後から消せません（編集しても元のメモは残ります）。'
          '読み取り用のAIへは伏せ字にして渡しますが、本当に秘密の値なら「伏せ字にして保存」を選んでください。',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialog),
        child: const Text('戻って直す'),
      ),
      TextButton(
        key: const Key('secret-keep'),
        onPressed: () => Navigator.pop(dialog, 'keep'),
        child: const Text('そのまま保存'),
      ),
      FilledButton(
        key: const Key('secret-redact'),
        onPressed: () => Navigator.pop(dialog, 'redact'),
        child: const Text('伏せ字にして保存'),
      ),
    ],
  ),
);

/// 保存できていない操作（Inputに依頼のファイルがないと確かめられたもの）を、フォームの中で破棄するボタン。
/// 破棄しても書いた内容は残り、新しい操作として送り直せる（フォームを閉じて「反映待ち」で破棄すると、書いた内容を失うことがある）。
/// [kept]は、書いた内容がこの画面に残っているか。書きかけを端末に残さない設定で開き直したときは、残っていない。
class DiscardUnsavedButton extends StatelessWidget {
  const DiscardUnsavedButton({
    super.key,
    required this.onPressed,
    this.kept = true,
  });
  final VoidCallback? onPressed;
  final bool kept;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      key: const Key('discard-unsaved'),
      onPressed: onPressed,
      child: Text(kept ? 'この操作を破棄する（書いた内容は残ります）' : 'この操作を破棄する'),
    ),
  );
}

class NoticeBox extends StatelessWidget {
  const NoticeBox(this.text, {super.key, this.error = false, this.action});
  final String text;
  final bool error;

  /// 知らせの下に置く、手当てをする画面への入口。
  final ({Key key, String label, VoidCallback onPressed})? action;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tone = error ? scheme.error : scheme.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 11, 16, 11),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: dark ? .14 : .07),
        borderRadius: BorderRadius.circular(hubRadiusSmall),
        border: Border.all(color: tone.withValues(alpha: dark ? .3 : .18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              error ? Icons.error_outline : Icons.info_outline,
              size: 17,
              color: tone,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: error ? scheme.error : scheme.onSurface,
                  ),
                ),
                if (action case final action?)
                  HubLink(
                    action.label,
                    key: action.key,
                    size: 13,
                    onPressed: action.onPressed,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
