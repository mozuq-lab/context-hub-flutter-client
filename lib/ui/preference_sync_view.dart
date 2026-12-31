import 'package:flutter/material.dart';
import 'parts.dart';
import '../app/controller.dart';
import '../core/preferences.dart';
import 'views.dart' show timeLabel;

/// 好み（ピン留めと並び順・メモのひな形・文脈かごの上限）と今日の3つを、ほかの端末とそろえるかを選ぶ。Vaultごとに選ぶ。
Future<void> showPreferenceSync(BuildContext context, HubController c) async {
  var busy = false;
  String? problem;
  // 「この端末の設定でそろえる」と「Vaultにある設定を使う」で、それぞれ何が替わるか。
  Future<(PreferencePlan, PreferencePlan)> plans() async => (
    await c.preferencePlan(useVault: false),
    await c.preferencePlan(useVault: true),
  );
  var (device, vault) = await plans();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final enabled = c.preferenceSyncEnabled,
            groups = c.preferenceSyncGroups;
        final shared = c.repository?.sharedPreferences ?? const {};
        // 替わるものが同じなら、選ばせない。
        final same = HubControllerPreferences.samePlan(device, vault);
        String names(Iterable<String> groups) =>
            '「${groups.map((g) => preferenceGroupLabels[g]).join('・')}」';
        List<Widget> effects(PreferencePlan plan) {
          final others = plan.sent.where(shared.containsKey);
          return [
            for (final text in [
              if (plan.sent.isNotEmpty)
                'この端末の${names(plan.sent)}を送ります。${others.isEmpty ? '' : 'ほかの端末の${names(others)}は、この端末のものに替わります。'}',
              if (plan.taken.isNotEmpty)
                'Vaultにある${names(plan.taken)}を取り込みます。${plan.replaced.isEmpty ? '' : 'この端末の${names(plan.replaced)}は、Vaultにあるものに替わります。'}',
              if (plan.sent.isEmpty && plan.taken.isEmpty)
                'まだ、そろえるものがありません。どちらかの端末で決めると、もう片方にも出ます。',
            ])
              Text(text, style: const TextStyle(fontSize: 13, height: 1.6)),
          ];
        }

        Future<void> run(Future<void> Function() action) async {
          setState(() {
            busy = true;
            problem = null;
          });
          try {
            await action();
          } catch (e) {
            problem = HubController.message(e);
          }
          (device, vault) = await plans();
          if (context.mounted) setState(() => busy = false);
        }

        return HubAlertDialog(
          key: const Key('preference-sync-dialog'),
          title: const Text('好みを端末間でそろえる'),
          onClose: busy ? null : () => Navigator.pop(context),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: DialogScroll(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${groups.map((g) => preferenceGroupLabels[g]).join('・')}を、同じVaultを使うほかの端末（MacとAndroid）とそろえます。'
                    '変えたときに保存してMac miniへ送り、Mac miniがまとまりごとに新しい方を残します。ほかの端末は読み込んだときに取り込みます。'
                    '既読・ウインドウ・通知・APIキーのような、この端末だけの設定は送りません。',
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  if (groups.contains(todayGroup)) ...[
                    const SizedBox(height: 8),
                    const Text(
                      '今日の3つは、2台で別々に選ぶと、あとから選んだほうの3つになります（1つずつは混ぜません）。',
                      key: Key('preference-sync-today'),
                      style: TextStyle(fontSize: 13, height: 1.6),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (!c.preferenceSyncSupported && !enabled)
                    const Text(
                      'Mac miniの本体が好みの共有に対応していません。本体を更新してください。',
                      key: Key('preference-sync-unsupported'),
                    )
                  else if (enabled) ...[
                    const Text('このVaultでは、ほかの端末とそろえています。'),
                    for (final g in groups)
                      if (shared[g] case final entry?)
                        Text(
                          '${preferenceGroupLabels[g]}: ${timeLabel(entry.updatedAt)}の変更',
                          style: const TextStyle(fontSize: 12),
                        ),
                    if (c.preferenceNotice case final text?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          text,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ] else if (same)
                    ...effects(device)
                  else ...[
                    const Text(
                      'この端末とVaultの両方に、決めたものがあります。どちらにそろえるかを選んでください。',
                      key: Key('preference-sync-choose'),
                      style: TextStyle(fontSize: 13, height: 1.6),
                    ),
                    for (final (name, plan) in [
                      (_useDevice, device),
                      (_useVault, vault),
                    ]) ...[
                      const SizedBox(height: 8),
                      Text(
                        '「$name」を押すと',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      ...effects(plan),
                    ],
                  ],
                  if (problem case final text?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        text,
                        style: TextStyle(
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
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('閉じる'),
            ),
            if (enabled)
              TextButton(
                key: const Key('preference-sync-off'),
                onPressed: busy ? null : () => run(c.disablePreferenceSync),
                child: const Text('そろえるのをやめる'),
              )
            else if (c.preferenceSyncSupported) ...[
              if (!same)
                TextButton(
                  key: const Key('preference-sync-use-vault'),
                  onPressed: busy
                      ? null
                      : () => run(
                          () => c.enablePreferenceSync(
                            useVault: true,
                            shown: vault,
                          ),
                        ),
                  child: const Text(_useVault),
                ),
              FilledButton(
                key: Key(
                  same ? 'preference-sync-start' : 'preference-sync-use-device',
                ),
                onPressed: busy
                    ? null
                    : () => run(
                        () => c.enablePreferenceSync(
                          useVault: false,
                          shown: device,
                        ),
                      ),
                child: Text(same ? 'そろえ始める' : _useDevice),
              ),
            ],
          ],
        );
      },
    ),
  );
}

const _useDevice = 'この端末の設定でそろえる', _useVault = 'Vaultにある設定を使う';
