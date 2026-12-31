import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'page_titles.dart';
import 'parts.dart';

/// キーボード操作の対応表。画面のショートカット、Macのメニューバー、「キーボード操作」の一覧で共用する。
/// MacとiPadでは⌘、ほかの端末（Androidの物理キーボードなど）ではCtrlを使う。
bool get usesCommandKey =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// マウスとキーボードが主の端末（Mac）か。開いた直後にどこへ止まるかと、一覧を出す位置を決める。
bool get onDesktop => defaultTargetPlatform == TargetPlatform.macOS;

/// 修飾キー（⌘またはCtrl）付きのキー。
SingleActivator primaryKey(LogicalKeyboardKey key, {bool shift = false}) =>
    SingleActivator(
      key,
      meta: usesCommandKey,
      control: !usesCommandKey,
      shift: shift,
      // 押し続けても繰り返さない（文脈のコピーなどを重ねて実行しない）。
      includeRepeats: false,
    );

/// 一覧に出すキーの表記。
String keyLabel(SingleActivator a) {
  final mac = usesCommandKey;
  final name = switch (a.trigger) {
    LogicalKeyboardKey.enter => mac ? 'Return' : 'Enter',
    LogicalKeyboardKey.escape => 'Esc',
    final k => k.keyLabel.toUpperCase(),
  };
  final mods = [
    if (a.control) mac ? '⌃' : 'Ctrl+',
    if (a.shift) mac ? '⇧' : 'Shift+',
    if (a.meta) '⌘',
  ].join();
  return '$mods$name';
}

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
];

/// アプリ全体の操作。
enum HubCommand {
  newMemo('メモを書く'),
  newAction('次の一手を足す'),
  guided('AIと考える'),
  search('記録を探す'),
  reload('読み直す'),
  copyContext('開いているプロジェクトの、AIに渡す文章をコピー'),
  settings('設定'),
  guide('使い方を探す'),
  keyboardHelp('キーボード操作');

  const HubCommand(this.label);
  final String label;

  SingleActivator get activator => switch (this) {
    HubCommand.newMemo => primaryKey(LogicalKeyboardKey.keyN),
    HubCommand.newAction => primaryKey(LogicalKeyboardKey.keyT),
    HubCommand.guided => primaryKey(LogicalKeyboardKey.keyN, shift: true),
    HubCommand.search => primaryKey(LogicalKeyboardKey.keyF),
    HubCommand.reload => primaryKey(LogicalKeyboardKey.keyR),
    HubCommand.copyContext => primaryKey(LogicalKeyboardKey.keyC, shift: true),
    HubCommand.settings => primaryKey(LogicalKeyboardKey.comma),
    HubCommand.guide => primaryKey(LogicalKeyboardKey.keyF, shift: true),
    HubCommand.keyboardHelp => primaryKey(LogicalKeyboardKey.slash),
  };
}

/// 主な画面（[hubMainPages]の順）へ移るキー（⌘1〜⌘5）。
SingleActivator pageActivator(int index) => primaryKey(_digits[index]);

/// 入力フォームで保存するキー（⌘Return / Ctrl+Enter）。
SingleActivator get saveFormActivator => primaryKey(LogicalKeyboardKey.enter);

class HubCommandIntent extends Intent {
  const HubCommandIntent(this.command);
  final HubCommand command;
}

class GoToPageIntent extends Intent {
  const GoToPageIntent(this.page);
  final String page;
}

/// 画面全体で受け付けるショートカット。
Map<ShortcutActivator, Intent> hubShortcuts() => {
  for (final command in HubCommand.values)
    command.activator: HubCommandIntent(command),
  for (final (i, page) in hubMainPages.indexed)
    pageActivator(i): GoToPageIntent(page),
};

/// 「キーボード操作」の一覧。
Future<void> showKeyboardHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) {
    final rows = <(String, String)>[
      for (final command in HubCommand.values)
        if (command != HubCommand.keyboardHelp)
          (keyLabel(command.activator), command.label),
      (
        '${keyLabel(pageActivator(0))}〜${keyLabel(pageActivator(hubMainPages.length - 1))}',
        hubMainPages.map((p) => hubPageTitles[p]).join('・'),
      ),
      ('Tab', '次の部品へ移る。左の並びと主な画面では、まとまりごとに1回止まる'),
      ('↑↓←→', 'まとまりの中の行と丸・右の欄を動く'),
      (
        keyLabel(saveFormActivator),
        '書く・編集の画面で保存する（「やること」では足す、「AIと考える」では次へ進む）',
      ),
      (
        'Esc',
        '主な画面で、開いているところを閉じる（ほかの画面から開いたときは、そこへ戻る）。書く・編集の画面を閉じる（何も書いていないとき）',
      ),
      (keyLabel(HubCommand.keyboardHelp.activator), 'この一覧'),
    ];
    return HubAlertDialog(
      key: const Key('keyboard-help'),
      title: const Text('キーボード操作'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Table(
            columnWidths: const {0: IntrinsicColumnWidth()},
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              for (final (key, label) in rows)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 6, 20, 6),
                      child: Text(
                        key,
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(label),
                  ],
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
    );
  },
);
