import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../parts.dart';

/// 外す理由と一言。[line]は、「やらないと決めたこと」のときの、当たるやらないことの行。
typedef ExcludeInput = ({String reason, String? note, String? line});

/// AIが読み取った項目を外す理由と一言を選ぶ。完了・解決とは別の報告にする。
/// 自分で足した項目は、理由を選ばずに外す（HubItemActions.excludeItem）。
class ExcludeDialog extends StatefulWidget {
  const ExcludeDialog({
    super.key,
    required this.item,
    required this.owned,
    this.notDoing = const [],
    this.initialReason,
    this.initial,
  });
  final NowItemRef item;

  /// プロジェクトのやらないことの行。本体が「やらないと決めたこと」に対応していて、行があるときだけ渡す（空なら理由を出さない）。
  final List<String> notDoing;

  /// 元のメモが、本人がこのプロジェクトを指定して保存したものか。
  final bool owned;

  /// 最初から選んでおく理由（[exclusionReasons]のどれか）。
  final String? initialReason;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。
  final ExcludeInput? initial;
  @override
  State<ExcludeDialog> createState() => _ExcludeDialogState();
}

class _ExcludeDialogState extends State<ExcludeDialog> {
  /// 「やらないと決めたこと」で選んだ、当たるやらないことの行。
  late String? line = widget.notDoing.contains(widget.initial?.line)
      ? widget.initial?.line
      : null;

  late String? reason = switch (widget.initial?.reason) {
    // 当たる行を選べなくなっていたら、選び直してもらう。
    outOfScopeReason when widget.notDoing.isEmpty => null,
    final reason? => reason,
    _ => widget.initialReason,
  };
  late final note = TextEditingController(text: widget.initial?.note ?? '');

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  String effect(String reason) => switch (reason) {
    'misread' => 'メモはそう言っていない。Mac miniが次のAI読み取りで、このメモを読み直します。',
    'wrong-project' =>
      widget.owned
          ? 'このプロジェクトの話ではない。プロジェクトを指定して保存したメモなので、関連付けは変えず、この項目だけを外します。'
          : 'このプロジェクトの話ではない。AIが推定した関連付けなので、このメモをこのプロジェクトから外し、読み直して関連先を見直します。このメモから出たほかの項目も、このプロジェクトから外れます。',
    outOfScopeReason =>
      'プロジェクトの「やらないこと」に当たる。当たる行を選びます。項目を外すだけで読み直さず、次からのAI読み取りで同じような項目を出さない手がかりにします。',
    _ => '読みは合っているが、今は当てはまらない。項目を外すだけで、読み直しません。',
  };

  @override
  Widget build(BuildContext context) {
    final text = note.text.trim(),
        valid = text.isEmpty || validExclusionNote(text),
        reasons = [
          for (final r in exclusionReasons)
            if (r != outOfScopeReason || widget.notDoing.isNotEmpty) r,
        ],
        lineMissing = reason == outOfScopeReason && line == null;
    return HubAlertDialog(
      key: const Key('exclude-dialog'),
      title: Text(
        widget.item.section == 'open' ? '決めなくてよい' : 'もうやらない',
      ),
      onClose: () => Navigator.pop(context),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              for (final r in reasons)
                ListTile(
                  key: Key('exclude-reason-$r'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    reason == r
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(exclusionReasonLabels[r]!),
                  subtitle: Text(effect(r), style: noteStyle(context)),
                  onTap: () => setState(() => reason = r),
                ),
              if (reason == outOfScopeReason) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 16, top: 4),
                  child: Text(
                    '当たるやらないこと',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final (i, l) in widget.notDoing.indexed)
                  ListTile(
                    key: Key('exclude-not-doing-$i'),
                    contentPadding: const EdgeInsets.only(left: 16),
                    dense: true,
                    leading: Icon(
                      line == l
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 20,
                    ),
                    title: Text(l),
                    onTap: () => setState(() => line = l),
                  ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const Key('exclude-note'),
                controller: note,
                maxLines: 1,
                decoration: InputDecoration(
                  labelText: '一言（任意）',
                  helperText: '例: 検討しただけで、まだ決めていない',
                  // 本体の検査と同じ数え方（UTF-16の単位。絵文字などは2文字と数える）で示す。
                  counterText: '${text.length} / $exclusionNoteChars',
                  errorText: valid
                      ? null
                      : '1行・$exclusionNoteChars文字以内で入力してください。',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Text(
                '「片付けたこと」とは分けて、「外したこと」に残します。元のメモは変わりません。外した項目の文・理由・一言は、同じ読み違いを減らすために、次からAIがメモを読むときに渡します。反映された後も、プロジェクトの画面から元に戻せます。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          // 題の「もうやらない」と紛れないように、「やめる」とは書かない。
          child: const Text('戻る'),
        ),
        FilledButton(
          key: const Key('exclude-submit'),
          onPressed: reason == null || !valid || lineMissing
              ? null
              : () => Navigator.pop(context, (
                  reason: reason!,
                  note: text.isEmpty ? null : text,
                  line: reason == outOfScopeReason ? line : null,
                )),
          child: const Text('外す'),
        ),
      ],
    );
  }
}
