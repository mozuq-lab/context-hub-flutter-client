import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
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

/// 「次の一手」の先頭の、1行で書いて足す欄。
///
/// ここで足したものは、プロジェクトを決めない「プロジェクト未定」に載る。期日・手間・プロジェクトを一緒に付けるときと、
/// 何件かをまとめて足すときは、「くわしく足す」でダイアログ（[showActionAdd]）に文を持っていく。
extension HubNextAdd on HubViewState {
  /// この画面から足せるか。[question]なら、未解決（決めたい問い）を足せるか。
  bool canAddNext({required bool question}) {
    final features = repo.intakeFeatures;
    return question
        ? features.actions &&
              features.actionQuestions &&
              repo.actionableProjects.any((p) => !p.merged)
        : canAddAction(c);
  }

  Widget nextAddField({required bool question}) {
    final look = HubLook.of(context),
        over = HubRow.overhang(look),
        blocked = busy || c.composing;
    Widget plus({bool writing = false}) => HubIcon(
      HubIcons.plus,
      size: 20,
      color: writing ? look.acc : look.ring,
    );
    // 未解決はプロジェクトを選んで足すので、1行の欄は出さない。プロジェクト未定に載せられない古い本体でも同じ。
    if (question || !repo.intakeFeatures.unassignedActions) {
      return Padding(
        padding: EdgeInsets.only(left: look.touch ? 0 : 2, right: over),
        child: Row(
          children: [
            SizedBox.fromSize(
              size: look.ringBox,
              child: Center(child: plus()),
            ),
            SizedBox(width: look.touch ? 0 : 4),
            Flexible(
              child: HubLink(
                question ? '未解決を足す' : '次の一手を足す',
                key: Key(question ? 'next-add-question' : 'next-add-action'),
                onPressed: blocked ? null : () => addAction(question: question),
              ),
            ),
          ],
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([nextAddText, nextAddFocus]),
      builder: (context, _) {
        final writing = nextAddFocus.hasFocus,
            filled = nextAddText.text.trim().isNotEmpty;
        final field = TextField(
          key: const Key('next-quick-add'),
          controller: nextAddText,
          focusNode: nextAddFocus,
          readOnly: nextAdding,
          textInputAction: TextInputAction.done,
          style: look.rowStyle.copyWith(
            color: nextAdding ? look.mute : look.ink,
          ),
          decoration: InputDecoration(
            isCollapsed: true,
            filled: false,
            contentPadding: EdgeInsets.symmetric(vertical: look.touch ? 11 : 5),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: '次の一手を足す',
            hintStyle: look.rowStyle.copyWith(color: look.mute),
          ),
          // 既定では確定で入力欄から外れるので、続けて足せるように残す。
          onEditingComplete: () {},
          onSubmitted: (_) => addQuickly(),
        );
        final detail = HubLink(
          'くわしく足す',
          key: const Key('next-add-action'),
          size: look.small,
          semanticLabel: '期日やプロジェクトを付けて、次の一手を足す',
          onPressed: blocked || nextAdding ? null : _addInDetail,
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
                    Semantics(
                      button: true,
                      enabled: !nextAdding,
                      label: filled ? '書いた文を次の一手に足す' : '次の一手を書く',
                      excludeSemantics: true,
                      onTap: nextAdding ? null : () => _plus(filled),
                      child: InkResponse(
                        key: const Key('next-quick-submit'),
                        canRequestFocus: false,
                        radius: look.ringBox.shortestSide / 2,
                        onTap: nextAdding ? null : () => _plus(filled),
                        child: SizedBox.fromSize(
                          size: look.ringBox,
                          child: Center(child: plus(writing: writing)),
                        ),
                      ),
                    ),
                    SizedBox(width: look.touch ? 0 : 4),
                    Expanded(child: field),
                    if (!narrow) ...[const SizedBox(width: 12), detail],
                  ],
                ),
              ),
            ),
            if (narrow)
              Padding(
                padding: EdgeInsets.only(
                  left: look.ringBox.width + (look.touch ? 0 : 6),
                ),
                child: detail,
              ),
          ],
        );
      },
    );
  }

  /// 「＋」を押したとき。書いてあれば足し、なければ書き始める。
  void _plus(bool filled) {
    if (filled) {
      addQuickly();
    } else {
      nextAddFocus.requestFocus();
    }
  }

  /// 欄に書いた1行を、プロジェクト未定の次の一手として足す。保存できるまで、書いた文は欄に残す。
  Future<void> addQuickly() async {
    final text = nextAddText.text.trim();
    if (text.isEmpty || nextAdding) return;
    if (c.pending.isNotEmpty) {
      notice(context, '保存確認待ちの操作があります。保存と反映で確認してから追加してください。');
      return;
    }
    if (!validActionText(text)) {
      notice(
        context,
        text.length > actionTextChars
            ? '次の一手は$actionTextChars文字以内で書いてください。長いものは「メモを追加」に書けます。'
            : '次の一手に使えない文字が入っています。書き直してください。',
      );
      return;
    }
    refresh(() => nextAdding = true);
    try {
      final texts = await checkSecretLinesBeforeSave(context, [
        text,
      ], secrets: repo.secretPolicy);
      if (!mounted || texts == null) return;
      if (!validActionText(texts.single)) {
        notice(context, '伏せ字にすると、文面が$actionTextChars文字を超えます。短くしてください。');
        return;
      }
      // 自動の読み込みなどと重なったら、終わるのを待ってから足す。
      await c.whenIdle();
      if (!mounted) return;
      final result = await c.requestActions(unassignedScope, texts);
      if (!mounted) return;
      if (nextAddText.text.trim() == text) nextAddText.clear();
      if (result.last.saved) {
        requestNotice(
          context,
          c,
          result.last,
          '次の一手への追加を保存しました。Mac miniで処理されるとプロジェクト未定の一覧に反映されます。',
        );
      } else {
        // 保存と反映でその操作を破棄したときに、「くわしく足す」の欄へ戻す。
        c.keepUnconfirmedAction(result.last.operationId, (
          projectId: unassignedScope,
          texts: texts,
          effort: null,
          contexts: null,
          due: null,
          repeat: null,
          firmness: null,
          question: false,
        ));
        notice(context, unsavedNotice);
      }
    } catch (e) {
      if (mounted) {
        notice(context, '${HubController.message(e)} 書いた文は、欄に残してあります。');
      }
    } finally {
      if (mounted) refresh(() => nextAdding = false);
    }
  }

  /// 書いた文を、期日やプロジェクトも選べるダイアログへ持っていく。やめたときは、文を欄に残す。
  Future<void> _addInDetail() async {
    final text = nextAddText.text.trim();
    final taken = await addAction(
      unassigned: true,
      typed: text.isEmpty ? null : text,
    );
    if (mounted && taken && nextAddText.text.trim() == text) {
      nextAddText.clear();
    }
  }
}
