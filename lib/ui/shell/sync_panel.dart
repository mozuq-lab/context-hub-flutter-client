import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/reflection.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../notice_mirror.dart';
import '../withdraw.dart';

/// いまの反映の様子。サンプルを開いている間は、Mac miniがないので遅れを数えない。
Reflection reflectionNow(HubController c) => c.repository == null
    ? const Reflection()
    : Reflection.of(
        c.repository!,
        mine: c.canWithdraw,
        // 読み直している間も、前に確かめた時刻のまま示す（遅れの知らせが、読み直すたびに消えないように）。
        checkedAt: c.location?.handle == 'sample' ? null : c.lastCheckedAt,
      );

/// この端末から保存した依頼か（保存を確かめられていないものも含む）。
bool _own(HubController c, IntakeStatus status) =>
    c.ownRequests.containsKey(status.id) || _unconfirmed(c, status);

/// 保存を確かめられていない依頼か。
bool _unconfirmed(HubController c, IntakeStatus status) =>
    c.pending.any((p) => p.requestId == status.id);

/// 反映の様子の短い表示（「反映待ち 2件」など）。押すと、待っているものの一覧を開く。
class SyncButton extends StatelessWidget {
  const SyncButton({
    super.key,
    required this.state,
    required this.onPressed,
    this.iconOnly = false,
    this.selected = false,
  });
  final Reflection state;

  /// 押したときの処理。押したボタンの位置を渡す（一覧をその近くに出すため）。
  final ValueChanged<BuildContext> onPressed;

  /// 印だけを出すか（左の並びを縮めているときと、上の帯が狭いとき）。「保存と反映」の画面を開いているか。
  final bool iconOnly, selected;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        color = state.trouble ? look.shu : look.sub,
        icon = state.trouble
            ? Container(
                width: 16,
                height: 16,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: look.shu,
                ),
                child: Text(
                  '!',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontFamily: hubGothic,
                    fontSize: 11,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    color: look.bg,
                  ),
                ),
              )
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
      message: iconOnly ? state.label : '',
      excludeFromSemantics: true,
      child: Material(
        color: selected ? look.navOn : Colors.transparent,
        borderRadius: BorderRadius.circular(look.r1),
        child: HubTap(
          onTap: () => onPressed(context),
          radius: look.r1,
          label: '反映の様子: ${state.label}',
          selected: selected ? true : null,
          child: iconOnly
              ? SizedBox.square(
                  dimension: look.touch ? 48 : 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      icon,
                      if (state.waiting.isNotEmpty && !state.trouble)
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
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        icon,
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            state.label,
                            key: const Key('sync-label'),
                            maxLines: 1,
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

  /// 印と文字を並べて出すときの幅（上の帯に、題名と一緒に入るかを決める）。
  static double widthOf(BuildContext context, Reflection state) {
    final look = HubLook.of(context);
    return 44 + textWidth(context, state.label, look.numberStyle);
  }
}

/// [text]を1行で書いたときの幅（端末の文字の大きさを当てる）。
double textWidth(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// 待っているものの一覧を開く。[anchor]（押したボタンの位置）を渡すとその上に重ね、渡さなければ下から出る面に出す。
Future<void> showSyncPanel(
  BuildContext context,
  HubController c, {
  Rect? anchor,
  required void Function(String page) onNavigate,
  required void Function(HubRecord record) onRecord,
}) => showHubPanel(
  context,
  anchor: anchor,
  label: '反映の様子を閉じる',
  builder: (_) =>
      SyncPanel(controller: c, onNavigate: onNavigate, onRecord: onRecord),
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
class SyncPanel extends StatelessWidget {
  const SyncPanel({
    super.key,
    required this.controller,
    required this.onNavigate,
    required this.onRecord,
  });
  final HubController controller;
  final void Function(String page) onNavigate;
  final void Function(HubRecord record) onRecord;

  /// 一覧に出す件数。残りは「保存と反映」の画面で見る。
  static const shown = 12;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller, look = HubLook.of(context), now = reflectionNow(c);
      void leave(VoidCallback go) {
        Navigator.pop(context);
        go();
      }

      Widget say(String text, {Key? key, Color? color}) => PhraseText(
        text,
        key: key,
        style: look.noteStyle.copyWith(color: color),
      );
      final waiting = now.waiting.length;
      final parts = <Widget>[
        // 前の版で「保存と反映」と呼んでいた画面への入口でもあるので、その名前も添える。
        Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              text: '反映待ち',
              style: look.sectionStyle(15),
              children: [TextSpan(text: '（保存と反映）', style: look.noteStyle)],
            ),
          ),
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
              if (now.refused.isNotEmpty) ...[
                say(
                  '受け付けられなかったものが${now.refused.length}件あります。理由を確かめて、「取り下げる」で片付けられます。',
                  color: look.ink,
                ),
                HubLink(
                  '確認する',
                  key: const Key('sync-refused'),
                  size: look.small,
                  onPressed: () => leave(() => onNavigate('intake')),
                ),
              ],
              if (now.unread.isNotEmpty) ...[
                say(
                  'AIが読めなかったメモが${now.unread.length}件あります。メモを開くと、読み直しを頼めます。',
                  color: look.ink,
                ),
                for (final record in now.unread.take(3))
                  HubLink(
                    record.title,
                    key: Key('sync-unread-${record.sourceId}'),
                    size: look.small,
                    onPressed: () => leave(() => onRecord(record)),
                  ),
              ],
            ],
          ),
        say(
          now.late
              ? 'Mac miniから、${Reflection.span(now.since!)}返事がありません。書いたものは、この端末に残っています。Mac miniと同期が動いているか確かめてください。'
              : now.waiting.any((w) => _own(c, w))
              ? 'この端末には保存してあります。Mac miniが次に動いたときに受け取って、反映します。'
              : waiting > 0
              ? 'ほかの端末で保存したものが、Mac miniの反映を待っています。'
              : now.others > 0
              ? '反映を待っているものはありません。ほかの端末の分など、片付いていないものが${now.others}件、「保存と反映」にあります。'
              : now.unreadable > 0
              ? 'この版のアプリでは読めない依頼が${now.unreadable}件あります。同期が終わるのを待っても変わらなければ、アプリを更新してください。'
              // 読み直しに失敗しているときや、読み切れていないときは、受け取ったと言い切らない。
              : now.clear &&
                    c.pending.isEmpty &&
                    c.error == null &&
                    c.captureWarning == null &&
                    !(c.repository?.snapshot.limitReached ?? true)
              ? '書いたものは、ぜんぶMac miniが受け取っています。'
              : '反映を待っているものはありません。',
          key: const Key('sync-note'),
          color: now.late ? look.shu : null,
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
                  for (final s in now.waiting.take(shown))
                    _WaitingLine(controller: c, status: s),
                  if (waiting > shown)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: HubLink(
                        'ほか${waiting - shown}件',
                        key: const Key('sync-more'),
                        size: look.small,
                        onPressed: () => leave(() => onNavigate('intake')),
                      ),
                    ),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 18,
          children: [
            HubLink(
              c.loading ? '読み込んでいます…' : 'いま読み直す',
              key: const Key('sync-reload'),
              size: look.small,
              onPressed: c.loading || c.saving || c.location == null
                  ? null
                  : () => guarded(context, c.reload),
            ),
            HubLink(
              '保存と反映をくわしく見る',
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
  const _WaitingLine({required this.controller, required this.status});
  final HubController controller;
  final IntakeStatus status;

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
          if (_unconfirmed(c, status))
            Text('保存の確認待ち', style: look.noteStyle)
          else if (c.canWithdraw(status))
            HubLink(
              '取り消す',
              key: Key('sync-withdraw-${status.id}'),
              size: look.small,
              semanticLabel: '取り消す: ${status.title}',
              onPressed: c.loading || c.saving
                  ? null
                  : () => withdrawOne(context, c, status),
            )
          else if (!_own(c, status))
            Text('ほかの端末から', style: look.noteStyle),
        ],
      ),
    );
  }
}
