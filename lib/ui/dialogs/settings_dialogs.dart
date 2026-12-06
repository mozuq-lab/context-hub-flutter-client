import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/home_widget.dart';
import '../../core/load_timing.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';

// 設定の画面から開く、この端末の表示・通知の設定（Androidのホーム画面ウィジェット・確認待ちの通知・期日の通知）と、
// 読み込みにかかった時間の内訳。

/// 設定の行に出す、読み込みにかかった時間のひとこと。
String loadTimingSummary(HubController c) {
  final startup = c.startupLoad, last = c.lastLoad;
  final whole = startup?.wholeMs, latest = last?.totalMs;
  if (whole != null) return '起動時 ${secondsLabel(whole)}';
  if (latest != null) return '最後の読み込み ${secondsLabel(latest)}';
  return 'まだ測っていません';
}

/// 読み込みにかかった時間の内訳を示す。遅いときに、どこで時間がかかっているかを端末で確かめるためのもの。
Future<void> showLoadTiming(BuildContext context, HubController c) {
  final startup = c.startupLoad, last = c.lastLoad, full = c.lastFullRead;
  String clock(DateTime at) {
    final t = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  String total(String label, int? ms) =>
      ms == null ? label : '$label: 合計 ${secondsLabel(ms)}';
  return showDialog<void>(
    context: context,
    builder: (dialog) {
      final theme = Theme.of(dialog);
      Widget section(String title, LoadTiming t) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final line in loadTimingLines(t))
              Text(line, style: const TextStyle(fontSize: 13, height: 1.6)),
          ],
        ),
      );
      return HubAlertDialog(
        key: const Key('load-timing-dialog'),
        title: const Text('読み込みにかかった時間'),
        onClose: () => Navigator.pop(dialog),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'アプリを開いてからの記録です。アプリを終了すると消えます。',
                  style: noteStyle(dialog),
                ),
                if (startup == null && last == null && full == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text('まだ測っていません。'),
                  ),
                if (startup != null)
                  section(total('起動時（${clock(startup.at)}）', startup.wholeMs), startup),
                // 起動時の読込のほかに読み込んでいなければ、同じ内容を2つ並べない。
                if (last != null && !identical(last, startup))
                  section(
                    total('最後の読み込み（${clock(last.at)}）', last.totalMs),
                    last,
                  ),
                if (full != null)
                  section('保存前の確認の読み直し（${clock(full.at)}）', full),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('閉じる'),
          ),
        ],
      );
    },
  );
}

/// Androidのホーム画面ウィジェットに何を出すかを選ぶ。
Future<void> showHomeWidgetSettings(
  BuildContext context,
  HubController c,
) async {
  final repo = c.repository;
  if (repo == null) return;
  final projects = repo.actionableProjects;
  var showText = c.homeWidget.showText;
  var project = projects.any((p) => p.id == c.homeWidget.projectId)
      ? c.homeWidget.projectId
      : null;
  final saved = await showDialog<HomeWidgetSettings>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => HubAlertDialog(
        key: const Key('home-widget-dialog'),
        title: const Text('ホーム画面ウィジェットの表示'),
        onClose: () => Navigator.pop(context),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ホーム画面は周りの人からも見えます。既定では件数と読込時刻だけを出します。'
                  '内容はアプリで読み込んだ時点のもので、アプリを開くと更新されます。',
                  style: TextStyle(fontSize: 13, height: 1.6),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const Key('home-widget-text'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('次の一手の本文とプロジェクト名を出す'),
                  subtitle: const Text('3件まで。秘密情報らしい文字列は伏せます'),
                  value: showText,
                  onChanged: (v) => setState(() => showText = v),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  key: const Key('home-widget-project'),
                  style: fieldTextStyle(context),
                  initialValue: project,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '対象のプロジェクト'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('進行中のすべて'),
                    ),
                    for (final p in projects)
                      DropdownMenuItem<String?>(
                        value: p.id,
                        child: Text(p.title, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => project = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: const Key('home-widget-save'),
            onPressed: () => Navigator.pop(
              context,
              HomeWidgetSettings(showText: showText, projectId: project),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  if (saved == null || !context.mounted) return;
  try {
    await c.setHomeWidget(saved);
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}

/// アプリを閉じている間に確認待ちが増えたとき、端末へ通知するかを選ぶ（Androidだけ）。
Future<void> showAttentionSettings(BuildContext context, HubController c) =>
    _showNotificationSettings(
      context,
      name: 'attention',
      title: '確認待ちの通知',
      description:
          'アプリを閉じている間も、数時間おきにこの端末に同期済みのVaultを読み、'
          '確認待ちの候補・作業記録の下書き・更新が止まった現状が増えたときだけ通知します。'
          '通知に出すのは件数と種類だけで、本文は出しません。'
          '読むのは端末内のフォルダーだけで、ネットワークには接続しません。'
          '同期が遅れていると、通知も遅れます。'
          '端末を再起動した後は、アプリを一度開くと確認を再開します。',
      label: '確認待ちが増えたら通知する',
      channel: '確認待ちのお知らせ',
      enabled: c.attentionNotify,
      blocked: c.attentionNotifyBlocked,
      change: c.setAttentionNotify,
    );

/// 期限切れか今日が期日の項目があるとき、端末へ通知するかを選ぶ（Androidだけ）。
Future<void> showDueSettings(BuildContext context, HubController c) =>
    _showNotificationSettings(
      context,
      name: 'due',
      title: '期日の通知',
      description:
          'アプリを閉じている間も、数時間おきにこの端末に同期済みのVaultを読み、'
          '次の一手・未解決に期限切れか今日が期日の項目があれば、1日（日本時間の日付）に1回まで通知します。'
          '数え方は「次の一手」の画面と同じで、完了・解決にした項目、誤りとして外した項目、'
          '連絡待ち・「いつかやる」の項目、見直す日まで休ませている項目は数えません。'
          '見直す日が来ただけの項目と、明日以降の期日は通知しません。'
          '通知に出すのは件数だけで、本文とプロジェクト名は出しません。'
          '夜（22時〜7時）は通知せず、朝以降の確認で知らせます。'
          '読むのは端末内のフォルダーだけで、ネットワークには接続しません。'
          '確認は数時間おきで、端末の省電力の都合で遅れることがあります。時刻どおりに知りたい期日は、カレンダーへ入れてください。'
          '同期が止まっていると、古い内容で数えます。'
          '端末を再起動した後は、アプリを一度開くと確認を再開します。',
      label: '期日が来たら通知する',
      channel: '期日のお知らせ',
      enabled: c.dueNotify,
      blocked: c.dueNotifyBlocked,
      change: c.setDueNotify,
    );

/// アプリを閉じている間の通知の設定画面。[name]は画面の要素の鍵に使う。
Future<void> _showNotificationSettings(
  BuildContext context, {
  required String name,
  required String title,
  required String description,
  required String label,
  required String channel,
  required bool enabled,
  required bool blocked,
  required Future<bool> Function(bool) change,
}) async {
  var busy = false;
  // アプリの通知そのものか、このお知らせの種類だけが、端末の設定で止められている。
  final howTo = '端末の設定で、ContextHub Clientの通知と、その中の「$channel」を許可してください。';
  String? problem = enabled && blocked
      ? '通知が止められているため、いまは通知されません。$howToその後、アプリを開き直してください。'
      : null;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => HubAlertDialog(
        key: Key('$name-dialog'),
        title: Text(title),
        onClose: () => Navigator.pop(context),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: DialogScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  description,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: Key('$name-notify'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(label),
                  value: enabled,
                  onChanged: busy
                      ? null
                      : (v) async {
                          setState(() {
                            busy = true;
                            problem = null;
                          });
                          var ok = false;
                          try {
                            ok = await change(v);
                            if (!ok) {
                              problem =
                                  '通知が止められているため、有効にできません。$howToその後、もう一度お試しください。';
                            }
                          } catch (e) {
                            problem = HubController.message(e);
                          }
                          if (!context.mounted) return;
                          setState(() {
                            busy = false;
                            if (ok) enabled = v;
                          });
                        },
                ),
                if (problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      problem!,
                      key: Key('$name-problem'),
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.error,
                      ),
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
        ],
      ),
    ),
  );
}

