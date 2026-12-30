import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../remote/remote_vault_access.dart' show RemoteStatus;
import '../labels.dart';
import '../parts.dart';

/// 設定に出す、Mac miniとのつながりの1行。
String remoteSummary(RemoteStatus s) {
  final at = s.contactAt;
  return [
    s.problem == null ? 'Mac miniから受け取った記録を表示しています' : 'いまはMac miniとうまくやり取りできていません',
    if (at != null) '最後に受け取ったのは${timeLabel(at)}',
    if (s.unsent > 0) '送っていないもの ${s.unsent}件',
    if (s.elsewhere > 0) '前につないでいたVaultへ送っていないもの ${s.elsewhere}件（つなぎ直すと送ります）',
  ].join(' · ');
}

/// 画面の上に出す、つながらないとき・受け付けられなかったときの知らせ。なければnull。
String? remoteNote(RemoteStatus s) {
  final waiting = s.unsent - s.refused, at = s.contactAt;
  final parts = [
    if (s.problem case final problem?) ...[
      problem,
      if (at != null) '${timeLabel(at)}に受け取った記録を表示しています。',
      if (waiting > 0) '送っていないもの$waiting件は、つながったときに送ります。',
    ],
    if (s.refused > 0)
      'Mac miniの窓口が受け付けなかったものが${s.refused}件あります（${s.refusal}）。書いた文を控えてから、「送ったものの一覧」で取り消してください。',
    if (s.broken > 0) '端末に残した依頼のうち${s.broken}件が壊れていて、送れません。書いた内容が届いているか確かめてください。',
  ];
  return parts.isEmpty ? null : parts.join('');
}

/// Mac miniの窓口のURLと合鍵を入れて、つなぐ。
Future<void> showConnectRemote(BuildContext context, HubController c) =>
    showDialog<void>(
      context: context,
      builder: (context) => _ConnectDialog(controller: c),
    );

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({required this.controller});
  final HubController controller;

  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  HubController get c => widget.controller;
  late final bool again =
      c.location != null && c.location!.handle != 'sample';
  late final url = TextEditingController(
    text: again ? c.location!.handle : '',
  );
  final token = TextEditingController();
  bool busy = false;
  String? problem;

  @override
  void dispose() {
    url.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await c.connectRemote(url.text, token.text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          problem = HubController.message(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('connect-dialog'),
    title: const Text('Mac miniにつなぐ'),
    onClose: busy ? null : () => Navigator.pop(context),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: DialogScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Mac miniで窓口（ctx app-server）を動かし、この端末とMac miniの両方でTailscaleにつないでおきます。'
              'つなぐと、記録の写しがこの端末に残り、つながらないときも読めます。書いたものは端末に残してから送ります。',
              style: TextStyle(fontSize: 13, height: 1.6),
            ),
            if (c.remote!.status.value.unsent case final n when again && n > 0)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  '送っていないものが$n件あります。別のVaultにつなぐと、元のVaultにつなぎ直すまで送りません。',
                  key: const Key('connect-unsent'),
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('connect-url'),
              controller: url,
              enabled: !busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: '窓口のURL',
                hintText: 'https://mac-mini.example.ts.net',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('connect-token'),
              controller: token,
              enabled: !busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: busy ? null : (_) => connect(),
              decoration: InputDecoration(
                labelText: '合鍵',
                helperText: again
                    ? '同じURLなら、空のままで前に入れた合鍵を使います。'
                    : 'Mac miniで ctx app-server token を実行すると表示されます。',
                helperMaxLines: 3,
              ),
            ),
            if (problem case final text?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  text,
                  key: const Key('connect-problem'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('キャンセル'),
      ),
      FilledButton(
        key: const Key('connect-submit'),
        onPressed: busy ? null : connect,
        child: Text(busy ? 'つないでいます…' : 'つなぐ'),
      ),
    ],
  );
}
