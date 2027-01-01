import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/reflection.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../look/text_width.dart';
import '../notice.dart';
import '../notice_mirror.dart';
import '../withdraw.dart';

/// この端末から保存した依頼か（保存を確かめられていないものも含む）。
bool sentHere(HubController c, IntakeStatus status) =>
    c.ownRequests.containsKey(status.id) || sentUnsure(c, status);

/// 保存を確かめられていない依頼か。
bool sentUnsure(HubController c, IntakeStatus status) =>
    c.pending.any((p) => p.requestId == status.id);

/// 反映の様子の説明。いまどうなっていて、次に何が起きるか。
String reflectionWords(HubController c) {
  final now = c.reflection;
  return now.halt != null
      ? 'Mac miniは動いていますが、反映が途中で止まっています。書いたものは、この端末に残っています。'
      : now.late
      ? 'Mac miniから、${Reflection.span(now.since!)}返事がありません。書いたものは、この端末に残っています。Mac miniと同期が動いているか確かめてください。'
      : now.waiting.any((w) => sentHere(c, w))
      ? 'この端末には保存してあります。Mac miniが次に動いたときに受け取って、反映します。'
      : now.waiting.isNotEmpty
      ? 'ほかの端末で保存したものが、Mac miniの反映を待っています。'
      // 読み直しに失敗しているときや、読み切れていないときは、受け取ったと言い切らない。
      : now.clear &&
            c.pending.isEmpty &&
            c.error == null &&
            c.captureWarning == null &&
            !(c.repository?.snapshot.limitReached ?? true)
      ? '書いたものは、ぜんぶMac miniが受け取っています。'
      : '反映を待っているものはありません。';
}

/// 保存や読み込みが終わるまでは、手動の更新を受け付けない。
bool canRefreshDisplay(HubController c) =>
    c.location != null && !c.loading && !c.saving;

/// 同期や本体の整理を始める操作とは分けて、読み直した結果だけを伝える。
Future<void> refreshDisplay(BuildContext context, HubController c) async {
  // 入力の面を閉じても画面の組み立て直しがないことがあるので、押したときに確かめる。
  if (!canRefreshDisplay(c) || c.composing) return;
  final location = c.location, to = NoticeTarget(context);
  await c.reload();
  // 待っている間にVaultを切り替えた場合は、前のVaultの結果を出さない。
  if (c.location != location || c.loading) return;
  final snapshot = c.repository?.snapshot;
  if (c.error != null || snapshot == null) {
    to.say('表示を更新できませんでした。');
  } else if (location?.handle != 'sample' &&
      c.remote?.status.value.problem != null) {
    to.say('Mac miniから受け取れなかったため、前回の記録を表示しています。');
  } else if (snapshot.limitReached) {
    to.say('読み込みの上限まで表示を更新しました。読めていない記録があります。');
  } else if (snapshot.warnings.isNotEmpty) {
    to.say('読めた記録だけで表示を更新しました。');
  } else {
    to.say('表示を更新しました。');
  }
}

/// 反映待ちがないときも、主な画面から直接読み直せる。
class RefreshDisplayButton extends StatelessWidget {
  const RefreshDisplayButton(this.controller, {super.key});

  final HubController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller, side = SyncButton.iconWidth(HubLook.of(context));
    return IconButton(
      tooltip: c.loading ? '表示を更新しています…' : '表示を更新',
      constraints: BoxConstraints.tight(Size.square(side)),
      onPressed: canRefreshDisplay(c) ? () => refreshDisplay(context, c) : null,
      icon: c.loading
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const HubIcon(HubIcons.refresh, size: 20),
    );
  }
}

/// 反映の様子の短い表示（「反映待ち 2件」など）。押すと、待っているものの一覧を開く。
class SyncButton extends StatelessWidget {
  const SyncButton({
    super.key,
    required this.state,
    required this.onPressed,
    this.failures = true,
    this.iconOnly = false,
    this.labelLines = 1,
    this.selected = false,
  });
  final Reflection state;

  /// 失敗の件数も、ここに出すか（別の行に出しているときはfalse）。
  final bool failures;

  /// 押したときの処理。押したボタンの位置を渡す（一覧をその近くに出すため）。
  final ValueChanged<BuildContext> onPressed;

  /// 印だけを出すか（左の並びを縮めているときと、上の帯が狭いとき）。送ったものの一覧を開いているか。
  final bool iconOnly, selected;

  /// 左の並びでは、更新と設定の印に幅を取るので、長い案内を折り返す。
  final int labelLines;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        trouble = failures ? state.trouble : state.stuck,
        label = failures ? state.label : state.flow,
        color = trouble ? look.shu : look.sub,
        icon = trouble
            ? const AlertMark()
            : HubIcon(
                HubIcons.up,
                size: iconOnly
                    ? 18
                    : look.touch
                    ? 15
                    : 14,
                color: color,
              );
    return Tooltip(
      message: iconOnly ? label : '',
      excludeFromSemantics: true,
      child: Material(
        color: selected ? look.navOn : Colors.transparent,
        borderRadius: BorderRadius.circular(look.r1),
        child: HubTap(
          onTap: () => onPressed(context),
          radius: look.r1,
          label: '反映の様子: $label',
          selected: selected ? true : null,
          child: iconOnly
              ? SizedBox.square(
                  dimension: iconWidth(look),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      icon,
                      if (state.waiting.isNotEmpty && !trouble)
                        Positioned(
                          right: 2,
                          top: 4,
                          child: Badge(
                            label: Text('${state.waiting.length}'),
                            backgroundColor: look.acc,
                            textColor: look.bg,
                          ),
                        ),
                    ],
                  ),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: 10,
                      end: labelLines > 1 ? 2 : 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        icon,
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            label,
                            key: const Key('sync-label'),
                            maxLines: labelLines,
                            overflow: TextOverflow.ellipsis,
                            style: look.numberStyle.copyWith(color: color),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  /// 印だけを出すときの幅。
  static double iconWidth(HubLook look) => look.touch ? 48 : 44;

  /// 印と文字を並べて出すときの幅（上の帯に、題名と一緒に入るかを決める）。
  static double widthOf(BuildContext context, Reflection state) {
    final look = HubLook.of(context);
    return 44 + textWidth(context, state.label, look.numberStyle);
  }
}

/// 待っているものの一覧を開く。[anchor]（押したボタンの位置）を渡すとその上に重ね、渡さなければ下から出る面に出す。
Future<void> showSyncPanel(
  BuildContext context,
  HubController c, {
  Rect? anchor,
  required void Function(String page) onNavigate,
  required VoidCallback onFailures,
}) => showHubPanel(
  context,
  anchor: anchor,
  label: '反映の様子を閉じる',
  builder: (_) =>
      SyncPanel(controller: c, onNavigate: onNavigate, onFailures: onFailures),
);

/// 小さな面を開く。[anchor]を渡すとその上に重ね（Mac）、渡さなければ下から出す（Android）。
Future<void> showHubPanel(
  BuildContext context, {
  required Rect? anchor,
  required String label,
  required WidgetBuilder builder,
}) {
  final look = HubLook.of(context);
  if (anchor == null) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: SafeArea(
          top: false,
          child: NoticeMirror(
            name: 'panel',
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: builder(context),
          ),
        ),
      ),
    );
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: label,
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (context, _, _) => SafeArea(
      child: CustomSingleChildLayout(
        delegate: _AboveButton(anchor, MediaQuery.textScalerOf(context)),
        child: Material(
          key: const Key('hub-panel'),
          color: look.card,
          elevation: 10,
          shadowColor: HubLook.shade.withValues(alpha: .35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(look.r2),
            side: BorderSide(color: look.line2),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: builder(context),
          ),
        ),
      ),
    ),
  );
}

/// ボタンの左端にそろえて上に出す（上に入りきらず、下のほうが広ければ下に出す）。
/// 入りきらなければ、ウインドウの中に収まるところまでずらす。
class _AboveButton extends SingleChildLayoutDelegate {
  const _AboveButton(this.anchor, this.scaler);
  final Rect anchor;
  final TextScaler scaler;
  static const margin = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.min(
      300 * (scaler.scale(10) / 10).clamp(1.0, 1.6),
      constraints.maxWidth - margin * 2,
    );
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: constraints.maxHeight - margin * 2,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final above = anchor.top - 8 - child.height,
        below = above < margin && size.height - anchor.bottom > anchor.top;
    return Offset(
      anchor.left.clamp(
        margin,
        math.max(margin, size.width - child.width - margin),
      ),
      (below ? anchor.bottom + 8 : above).clamp(
        margin,
        math.max(margin, size.height - child.height - margin),
      ),
    );
  }

  @override
  bool shouldRelayout(_AboveButton old) =>
      old.anchor != anchor || old.scaler != scaler;
}

/// 反映の様子と、待っているものの一覧。1件ずつ取り消せる。
class SyncPanel extends StatefulWidget {
  const SyncPanel({
    super.key,
    required this.controller,
    required this.onNavigate,
    required this.onFailures,
  });
  final HubController controller;
  final void Function(String page) onNavigate;

  /// 「確認」を、失敗を先頭にして開く。
  final VoidCallback onFailures;

  /// 並べる件数。残りは、送ったものの一覧で見る。
  static const shown = 12;

  @override
  State<SyncPanel> createState() => _SyncPanelState();
}

class _SyncPanelState extends State<SyncPanel> {
  /// 取り消すと、下の1件が同じところへ上がってくる。続けて押した2回目は受けない。
  final _hold = PressHold();

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  Future<void> _withdraw(BuildContext context, IntakeStatus status) async {
    if (!_hold.take()) return;
    if (await withdrawOne(context, widget.controller, status) && mounted) {
      _hold.hold();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller,
          look = HubLook.of(context),
          now = c.reflection,
          onNavigate = widget.onNavigate;
      void leave(VoidCallback go) {
        Navigator.pop(context);
        go();
      }

      Widget say(String text, {Key? key, Color? color}) => PhraseText(
        text,
        key: key,
        style: look.noteStyle.copyWith(color: color),
      );
      final waiting = now.waiting.length,
          stuck = now.refused.where((s) => s.retrying).length;
      final parts = <Widget>[
        Semantics(
          header: true,
          child: Text('反映待ち', style: look.sectionStyle(15)),
        ),
        if (c.pending.isNotEmpty)
          HubNote(
            key: const Key('sync-unconfirmed'),
            late: true,
            children: [
              say('保存を確かめられていない操作が${c.pending.length}件あります。', color: look.ink),
              HubLink(
                '確認する',
                key: const Key('sync-pending'),
                size: look.small,
                onPressed: () => leave(() => onNavigate('intake')),
              ),
            ],
          ),
        if (now.failures > 0)
          HubNote(
            key: const Key('sync-failures'),
            late: true,
            children: [
              say(
                [
                  if (stuck < now.refused.length)
                    '受け付けられなかったものが${now.refused.length - stuck}件あります。',
                  if (stuck > 0) '途中で止まっているものが$stuck件あります。',
                  if (now.unread.isNotEmpty)
                    'AIが読めなかったメモが${now.unread.length}件あります。',
                  '「確認」の先頭で、理由と、次にできることを確かめられます。',
                ].join(),
                color: look.ink,
              ),
              HubLink(
                '「確認」を開く',
                key: const Key('sync-review'),
                size: look.small,
                onPressed: () => leave(widget.onFailures),
              ),
            ],
          ),
        if (now.missed > 0)
          HubNote(
            key: const Key('sync-missed'),
            children: [
              say(
                '取り消しが間に合わなかったものが${now.missed}件あります。Mac miniが、先に受け取っていました。',
                color: look.ink,
              ),
              HubLink(
                '確かめる',
                key: const Key('sync-missed-open'),
                size: look.small,
                onPressed: () => leave(() => onNavigate('intake')),
              ),
            ],
          ),
        say(
          reflectionWords(c),
          key: const Key('sync-note'),
          color: now.stuck ? look.shu : null,
        ),
        if (now.halt?.haltReason case final why? when why.trim().isNotEmpty)
          say(
            '理由: ${clip(why.trim().replaceAll(RegExp(r'\s+'), ' '), 200)}',
            key: const Key('sync-halt'),
          ),
        if (now.parts.isNotEmpty)
          say(
            '前に動いたときに、できなかったことがあります: ${now.parts.join('、')}。',
            key: const Key('sync-parts'),
          ),
        // 待っているものがほかにあっても、隠さずに出す。
        if (now.others > 0)
          say(
            'ほかの端末の分など、片付いていないものが${now.others}件、送ったものの一覧にあります。',
            key: const Key('sync-others'),
          ),
        if (now.unreadable > 0)
          say(
            'この版のアプリでは読めない依頼が${now.unreadable}件あります。同期が終わるのを待っても変わらなければ、アプリを更新してください。',
            key: const Key('sync-unreadable'),
          ),
        if (now.last case final last?)
          say('最後の反映は、${compactTime(last)}です。', key: const Key('sync-last')),
        if (waiting > 0)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in now.waiting.take(SyncPanel.shown))
                    _WaitingLine(
                      controller: c,
                      status: s,
                      onWithdraw: () => _withdraw(context, s),
                    ),
                  if (waiting > SyncPanel.shown)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: HubLink(
                        'ほか${waiting - SyncPanel.shown}件',
                        key: const Key('sync-more'),
                        size: look.small,
                        onPressed: () => leave(() => onNavigate('intake')),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (c.remote == null)
          say('「表示を更新」はこの端末のVaultを読み直します。同期やMac miniの処理は始めません。'),
        Wrap(
          spacing: 18,
          children: [
            HubLink(
              c.loading ? '読み込んでいます…' : '表示を更新',
              key: const Key('sync-reload'),
              size: look.small,
              onPressed: canRefreshDisplay(c)
                  ? () => refreshDisplay(context, c)
                  : null,
            ),
            HubLink(
              '送ったものの一覧',
              key: const Key('sync-intake'),
              size: look.small,
              onPressed: () => leave(() => onNavigate('intake')),
            ),
          ],
        ),
      ];
      return Column(
        key: const Key('sync-panel'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, part) in parts.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            part,
          ],
        ],
      );
    },
  );
}

/// 待っているもの1件。この端末から保存したものは、ここで取り消せる。
class _WaitingLine extends StatelessWidget {
  const _WaitingLine({
    required this.controller,
    required this.status,
    required this.onWithdraw,
  });
  final HubController controller;
  final IntakeStatus status;
  final VoidCallback onWithdraw;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context), c = controller;
    final (:text, :kind) = intakeParts(status);
    return Padding(
      key: Key('sync-item-${status.id}'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: look.bodyStyle.copyWith(height: 1.5),
                ),
                Text(
                  [?kind, compactTime(status.at)].join('・'),
                  style: look.noteStyle,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (sentUnsure(c, status))
            Text('保存を確かめていません', style: look.noteStyle)
          else if (c.canWithdraw(status))
            HubLink(
              '取り消す',
              key: Key('sync-withdraw-${status.id}'),
              size: look.small,
              semanticLabel: '取り消す: ${status.title}',
              onPressed: c.loading || c.saving ? null : onWithdraw,
            )
          else if (!sentHere(c, status))
            Text('ほかの端末から', style: look.noteStyle),
        ],
      ),
    );
  }
}
