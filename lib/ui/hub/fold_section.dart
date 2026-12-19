import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import 'hub_view.dart';

/// ほぼ同じ行として本体が代表の行へまとめた行の知らせと、「分ける」操作。
/// 本体は、同じ置き場の同じ文面の行と、AIが同じことと判定した言い換えの行を、代表の行へまとめて欄から外す（本体のitem-folds.ts）。
/// 代表の行に「似た行N件をまとめています」と添え、押すとまとめた行を示し、違うものは1件ずつ元の欄へ戻せる。
extension HubFolds on HubViewState {
  /// 代表の行に添える知らせ。まとめた行がなければ空。[scope]はプロジェクトIDか`_unassigned`。
  Widget foldLine(String scope, List<FoldedRow> folds) {
    if (folds.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: Key('folds-${folds.first.intoKey.substring(0, 12)}'),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        onPressed: () => showFolds(scope, folds),
        icon: const Icon(Icons.layers_outlined, size: 15),
        label: Text('似た行${folds.length}件をまとめています'),
      ),
    );
  }

  /// まとめた行の一覧。違うものは「分ける」で元の欄へ戻す（本体が対応していれば）。
  Future<void> showFolds(String scope, List<FoldedRow> folds) async {
    final unfold = repo.intakeFeatures.unfold;
    final chosen = await showDialog<FoldedRow>(
      context: context,
      builder: (dialogContext) => HubAlertDialog(
        title: const Text('まとめた似た行'),
        onClose: () => Navigator.pop(dialogContext),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('閉じる'),
          ),
        ],
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ほぼ同じ内容の行を、この行へまとめています。完了・期日などは、この行に付けてください。違うものは「分ける」で元の欄へ戻せます（戻した行は、以後まとめません）。',
                  style: noteStyle(dialogContext),
                ),
                const SizedBox(height: 8),
                for (final f in folds)
                  Padding(
                    key: Key('fold-${f.key.substring(0, 12)}'),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(f.text),
                        Text(
                          '${f.ai ? 'AIが同じことと判定' : '同じ文面'}${f.section == 'proposal' ? '・提案' : f.section == 'open' ? '・未解決' : ''}',
                          style: Theme.of(dialogContext).textTheme.bodySmall,
                        ),
                        if (repo.unfoldRequestIdFor(scope, f.key) != null)
                          Text('分ける依頼をしました（反映待ち）', style: noteStyle(dialogContext))
                        else if (unfold)
                          TextButton.icon(
                            key: Key('unfold-${f.key.substring(0, 12)}'),
                            onPressed: () => Navigator.pop(dialogContext, f),
                            icon: const Icon(Icons.call_split, size: 15),
                            label: const Text('分ける'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await unfoldRow(scope, chosen.key, chosen.text);
  }

  /// まとめた行（方針の候補は候補ID）を分けて、元の欄へ戻す依頼を送る。
  Future<void> unfoldRow(String scope, String key, String text) async {
    try {
      final result = await c.requestUnfold(scope, key);
      if (mounted) {
        notice(
          context,
          result.saved
              ? '「$text」を分ける依頼を保存しました。Mac miniで処理されると元の欄へ戻ります。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
