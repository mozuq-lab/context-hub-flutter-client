import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../core/background_check.dart';
import '../core/error_report.dart';
import '../core/repository.dart' show displayTime;
import 'page_titles.dart';
import 'parts.dart';
import 'save_checks.dart' show NoticeBox;

// 不具合の記録（この端末に残した想定外のエラー）の表示と、配布版で画面の一部を組み立てられなかったときの代わりの表示。

/// 画面の種類（`home`・`project`など）の題名。
String errorScreenLabel(String screen) =>
    hubPageTitles[screen] ?? hubDetailPageTitles['$screen:'] ?? '不明な画面';

/// 不具合の記録を示す。報告の文面のコピーと、記録を消す操作を持つ。
Future<void> showErrorLog(BuildContext context, HubController c) =>
    showDialog<void>(
      context: context,
      builder: (_) => _ErrorLogDialog(controller: c),
    );

class _ErrorLogDialog extends StatefulWidget {
  const _ErrorLogDialog({required this.controller});
  final HubController controller;

  @override
  State<_ErrorLogDialog> createState() => _ErrorLogDialogState();
}

class _ErrorLogDialogState extends State<_ErrorLogDialog> {
  HubController get c => widget.controller;
  List<ErrorEntry>? _entries;
  BackgroundCheck? _check;
  String? _message;

  /// アプリを閉じている間の確認の結果を出すか（どちらかの通知を使っているときだけ）。
  bool get _showsCheck =>
      c.attentionNotificationsSupported && (c.attentionNotify || c.dueNotify);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await c.errorLog.read();
    BackgroundCheck? check;
    if (_showsCheck) {
      try {
        check = await c.access.lastBackgroundCheck();
      } catch (_) {
        // 確認の結果を読めなくても、不具合の記録は示す。
      }
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _check = check;
    });
  }

  String get _checkLine => switch (_check) {
    final v? => '${displayTime(v.startedAt)}: ${v.label}',
    null => 'まだ確かめた記録がありません（数時間おきに確かめます）',
  };

  Future<void> _copy() async {
    final text = errorReport(
      _entries ?? const [],
      version: c.errorLog.version,
      os: c.errorLog.os,
      screenLabel: errorScreenLabel,
      time: displayTime,
      notes: [if (_showsCheck) '閉じている間の確認: $_checkLine'],
    );
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _message = 'コピーしました。送る前に、内容を確かめてください。');
    } catch (_) {
      if (mounted) setState(() => _message = 'コピーできませんでした。');
    }
  }

  Future<void> _clear() async {
    final done = await c.errorLog.clear();
    if (!mounted) return;
    setState(() {
      if (done) _entries = const [];
      _message = done ? '記録を消しました。' : '記録を消せませんでした。もう一度試してください。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), entries = _entries;
    return HubAlertDialog(
      key: const Key('error-log-dialog'),
      title: const Text('不具合の記録'),
      onClose: () => Navigator.pop(context),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'アプリで想定外のエラーが起きたときの記録です。この端末の中だけに残し、30日で消えます。'
                'エラーの文とメモの内容は残しません（文にメモの一部が入ることがあるため）。自動では送りません。',
                style: noteStyle(context),
              ),
              if (_message case final message?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: NoticeBox(message, key: const Key('error-log-note')),
                  ),
                ),
              if (_showsCheck && entries != null) ...[
                const SizedBox(height: 16),
                Text('アプリを閉じている間の確認', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  _checkLine,
                  key: const Key('error-log-check'),
                  style: const TextStyle(fontSize: 13, height: 1.6),
                ),
              ],
              const SizedBox(height: 16),
              if (entries == null)
                const Text('読み込んでいます…')
              else if (entries.isEmpty)
                const Text('記録はありません。', key: Key('error-log-empty'))
              else
                for (final e in entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.type, style: theme.textTheme.titleSmall),
                        Text(
                          '${displayTime(e.last)} · ${errorScreenLabel(e.screen)}'
                          '${e.count > 1 ? ' · ${e.count}回' : ''} · 版 ${e.version}',
                          style: noteStyle(context),
                        ),
                        for (final p in e.places)
                          Text(
                            p,
                            style: const TextStyle(fontSize: 12, height: 1.5),
                          ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
        TextButton(
          key: const Key('error-log-clear'),
          onPressed: entries == null || entries.isEmpty ? null : _clear,
          child: const Text('記録を消す'),
        ),
        FilledButton(
          key: const Key('error-log-copy'),
          onPressed: entries == null || (entries.isEmpty && !_showsCheck)
              ? null
              : _copy,
          child: const Text('報告の文面をコピー'),
        ),
      ],
    );
  }
}

/// 画面の一部を組み立てられなかったときに、灰色の面の代わりに出す表示。
///
/// どこに置かれるか分からないので、上にある部品（文字の向き・文字の書式・Material）を当てにせず、大きさも決めない。
/// エラーの内容は出さない。
class ErrorPlaceholder extends StatelessWidget {
  const ErrorPlaceholder({super.key, required this.controller});
  final HubController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // アプリの外枠そのものを組み立てられなかったときは、記録の画面を開けない。
    final canOpen = Navigator.maybeOf(context, rootNavigator: true) != null;
    final text = Text(
      canOpen
          ? 'この部分を表示できませんでした。ここを押すと「不具合の記録」を開きます。'
          : 'この画面を表示できませんでした。アプリを開き直してください。',
      maxLines: 6,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        inherit: false,
        fontSize: 14,
        height: 1.5,
        color: scheme.onErrorContainer,
        textBaseline: TextBaseline.ideographic,
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Semantics(
        button: canOpen,
        child: GestureDetector(
          key: const Key('error-placeholder'),
          behavior: HitTestBehavior.opaque,
          onTap: canOpen ? () => showErrorLog(context, controller) : null,
          child: ColoredBox(
            color: scheme.errorContainer,
            child: Padding(padding: const EdgeInsets.all(8), child: text),
          ),
        ),
      ),
    );
  }
}
