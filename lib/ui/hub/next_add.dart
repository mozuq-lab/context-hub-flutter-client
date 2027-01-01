import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../storage/draft_store.dart' show SentLine;
import '../look/buttons.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/row.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'action_add.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';

/// 1行で足せた後に行うこと（足した依頼のIDと、足した文を渡す）。できなかったことがあれば、案内に続けて出す文を返す。
typedef QuickAdded = Future<String?> Function(String requestId, String text);

/// 1行で書いて足す欄。「次の一手」の先頭・「今日やること」の下・プロジェクトの「次の一手」の終わりに置く。
///
/// プロジェクトの画面で足したものはそのプロジェクトに、ほかの画面で足したものは、プロジェクトを決めない「プロジェクト未定」に載る。
/// 期日・手間・プロジェクトを一緒に付けるときと、何件かをまとめて足すときは、「くわしく足す」でダイアログ（[showActionAdd]）に
/// 文を持っていく。
extension HubNextAdd on HubViewState {
  /// [hint]は、書いていないときの案内。[link]は、欄の右に置く入口（渡さなければ「くわしく足す」。[bare]なら何も置かない）。
  /// [added]は、足せたときに行うこと。[project]は、足す先のプロジェクト（渡さなければプロジェクト未定）。
  Widget quickAddField({
    required String hint,
    Widget? link,
    bool bare = false,
    QuickAdded? added,
    HubProject? project,
  }) {
    final look = HubLook.of(context),
        over = HubRow.overhang(look),
        blocked = busy || c.composing;
    Widget plus({bool writing = false}) =>
        HubIcon(HubIcons.plus, size: 20, color: writing ? look.acc : look.ring);
    // プロジェクト未定に載せられない古い本体では、プロジェクトを選んで足すので、1行の欄は出さない。
    if (project == null && !repo.intakeFeatures.unassignedActions) {
      return plusLine(
        hint,
        key: const Key('next-add-action'),
        onPressed: blocked ? null : () => addAction(),
      );
    }
    final vault = c.location?.identity,
        scope = project?.id ?? unassignedScope,
        drafts = widget.session.quickAdd,
        text = drafts.of(vault, scope);
    return ListenableBuilder(
      listenable: Listenable.merge([text, nextAddFocus, drafts]),
      builder: (context, _) {
        final writing = nextAddFocus.hasFocus,
            filled = text.text.trim().isNotEmpty,
            adding = drafts.saving(vault, scope);
        final field = FieldName(
          hint,
          controller: text,
          child: TextField(
            key: const Key('next-quick-add'),
            controller: text,
            focusNode: nextAddFocus,
            readOnly: adding,
            textInputAction: TextInputAction.done,
            style: look.rowStyle.copyWith(color: adding ? look.mute : look.ink),
            decoration: InputDecoration(
              isCollapsed: true,
              filled: false,
              contentPadding: EdgeInsets.symmetric(
                vertical: look.touch ? 11 : 5,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: hint,
              hintStyle: look.rowStyle.copyWith(color: look.mute),
            ),
            // 既定では確定で入力欄から外れるので、続けて足せるように残す。
            onEditingComplete: () {},
            onSubmitted: (_) => addQuickly(added: added, project: project),
          ),
        );
        final detail = bare
            ? null
            : link ??
                  HubLink(
                    'くわしく足す',
                    key: Key(
                      project == null
                          ? 'next-add-action'
                          : 'project-add-action',
                    ),
                    size: look.small,
                    semanticLabel: project == null
                        ? 'くわしく足す（期日やプロジェクトを付ける）'
                        : 'くわしく足す（期日や手間を付ける）',
                    onPressed: blocked || adding
                        ? null
                        : () => _addInDetail(project),
                  );
        // 文字を大きくしているときは、書くところが狭くならないよう、「くわしく足す」を下に置く。
        final narrow =
            MediaQuery.textScalerOf(context).scale(10) / 10 > 1.3 ||
            MediaQuery.sizeOf(context).width < 340;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: writing ? look.acc : Colors.transparent,
                    width: 1.5,
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.only(left: look.touch ? 0 : 2, right: over),
                child: Row(
                  children: [
                    // キーボードでは、欄で確定すれば足せるので、ここには止まらない。
                    Semantics(
                      container: true,
                      button: true,
                      enabled: !adding,
                      label: filled ? '書いた文を足す' : '文を書く（$hint）',
                      child: InkResponse(
                        key: const Key('next-quick-submit'),
                        canRequestFocus: false,
                        radius: look.ringBox.shortestSide / 2,
                        onTap: adding
                            ? null
                            : () => _plus(filled, added, project),
                        child: ExcludeSemantics(
                          child: SizedBox.fromSize(
                            size: look.ringBox,
                            child: Center(child: plus(writing: writing)),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: look.touch ? 0 : 4),
                    Expanded(
                      child: ArrowsLeaveField(controller: text, child: field),
                    ),
                    if (!narrow && detail != null) ...[
                      const SizedBox(width: 12),
                      detail,
                    ],
                  ],
                ),
              ),
            ),
            if (narrow && detail != null)
              Padding(
                padding: EdgeInsets.only(left: HubRow.textInset(look)),
                child: detail,
              ),
          ],
        );
      },
    );
  }

  /// 「＋」と、押すと足す画面が開く文字の行。
  Widget plusLine(
    String label, {
    required Key key,
    required VoidCallback? onPressed,
  }) {
    final look = HubLook.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: look.touch ? 0 : 2,
        right: HubRow.overhang(look),
      ),
      child: Row(
        children: [
          SizedBox.fromSize(
            size: look.ringBox,
            child: Center(
              child: HubIcon(HubIcons.plus, size: 20, color: look.ring),
            ),
          ),
          SizedBox(width: look.touch ? 0 : 4),
          Flexible(
            child: HubLink(label, key: key, onPressed: onPressed),
          ),
        ],
      ),
    );
  }

  /// 「＋」を押したとき。書いてあれば足し、なければ書き始める。
  void _plus(bool filled, QuickAdded? added, HubProject? project) {
    if (filled) {
      addQuickly(added: added, project: project);
    } else {
      nextAddFocus.requestFocus();
    }
  }

  /// 欄に書いた1行を、[project]（渡さなければプロジェクト未定）の次の一手として足す。保存できるまで、書いた文は欄に残す。
  ///
  /// 保存を待つ間に設定を開くと、この画面はなくなる。書いた文は画面の外（[HubView.session]）にあるので、続きを最後まで行い、
  /// 結果はアプリの土台の文脈で知らせる。
  Future<void> addQuickly({QuickAdded? added, HubProject? project}) async {
    final vault = c.location?.identity,
        scope = project?.id ?? unassignedScope,
        drafts = widget.session.quickAdd;
    final field = drafts.of(vault, scope), text = field.text.trim();
    if (text.isEmpty || drafts.saving(vault, scope)) return;
    if (c.unconfirmed.isNotEmpty) {
      notice(context, '保存できたか確かめていない操作があります。「反映待ち」で確かめてから足してください。');
      return;
    }
    if (!validActionText(text)) {
      notice(
        context,
        text.length > actionTextChars
            ? '次の一手は$actionTextChars文字以内で書いてください。長いものは、「書く」からメモに書けます。'
            : '次の一手に使えない文字が入っています。書き直してください。',
      );
      return;
    }
    final root = Navigator.of(context, rootNavigator: true).context,
        controller = c,
        secrets = repo.secretPolicy;
    // 「書く」に残す行（次に開いたときに、続きとして出る）。
    Future<void> keep(List<String> texts, [List<SentLine> sent = const []]) =>
        controller.keepLines(controller.newLines(vault), (
          projectId: scope,
          texts: texts,
          effort: null,
          contexts: null,
          due: null,
          repeat: null,
          firmness: null,
          question: false,
        ), sent: sent);
    drafts.setSaving(vault, true, scope);
    try {
      final texts = await checkSecretLinesBeforeSave(root, [
        text,
      ], secrets: secrets);
      if (!root.mounted || texts == null) return;
      if (!validActionText(texts.single)) {
        notice(root, '伏せ字にすると、文面が$actionTextChars文字を超えます。短くしてください。');
        return;
      }
      // 自動の読み込みなどと重なったら、終わるのを待ってから足す。
      await controller.whenIdle();
      if (!root.mounted) return;
      bool switched() => controller.location?.identity != vault;
      if (switched()) {
        notice(root, 'Vaultが切り替わったため、まだ足していません。書いた文は、元のVaultの足す欄に残っています。');
        return;
      }
      final result = await controller.requestActions(scope, texts);
      if (!root.mounted) return;
      if (field.text.trim() == text) field.clear();
      String? left;
      if (result.last.saved && !switched()) {
        left = await added?.call(result.last.requestId, texts.single);
        if (!root.mounted) return;
      }
      if (result.last.saved && switched()) {
        // 足したのは切り替える前のVaultなので、いまのVaultの上に「取り消す」は出さない。
        notice(
          root,
          '「${clip(texts.single, 40)}」は、切り替える前のVaultに足しました。取り消すときは、元のVaultを開いて「反映待ち」から取り消してください。',
        );
      } else if (result.last.saved) {
        requestNotice(
          root,
          controller,
          result.last,
          '「${clip(texts.single, 40)}」を足しました。${left ?? 'Mac miniが受け取るまで、「反映待ち」と出ます。'}',
          // 書いた文ごと消えるので、書き直せるよう欄に戻す。次の文を書き始めていたら、そちらはそのままにし、「書く」に残す。
          undone: () async {
            if (field.text.trim().isEmpty) {
              field.text = texts.single;
              return '書いた文は、足す欄に戻しました。';
            }
            await keep(texts);
            return '足す欄には次の文があるので、書いた文は「書く」に残しました。';
          },
        );
      } else {
        // 「反映待ち」でその操作を破棄したら、「書く」に戻す。
        await keep(const [], [
          (operation: result.last.operationId, text: texts.single),
        ]);
        if (!root.mounted) return;
        notice(root, unsavedNotice);
      }
    } catch (e) {
      if (root.mounted) {
        notice(root, '${HubController.message(e)} 書いた文は、足す欄に残してあります。');
      }
    } finally {
      if (root.mounted) drafts.setSaving(vault, false, scope);
    }
  }

  /// 書いた文を、期日やプロジェクトも選べるダイアログへ持っていく。やめたときは、文を欄に残す。
  ///
  /// 保存が終わるまでは、欄からも同じ文を足せないようにする。その間に設定を開いても、足した文を欄に残さず、結果も知らせられるよう、
  /// [addQuickly]と同じくアプリの土台の文脈で続ける。
  Future<void> _addInDetail(HubProject? project) async {
    final vault = c.location?.identity,
        scope = project?.id ?? unassignedScope,
        drafts = widget.session.quickAdd;
    final field = drafts.of(vault, scope), text = field.text.trim();
    final root = Navigator.of(context, rootNavigator: true).context;
    drafts.setSaving(vault, true, scope);
    try {
      final taken = await showActionAdd(
        root,
        c,
        project: project,
        typed: text.isEmpty ? null : text,
      );
      if (root.mounted && taken && field.text.trim() == text) field.clear();
    } finally {
      if (root.mounted) drafts.setSaving(vault, false, scope);
    }
  }
}
