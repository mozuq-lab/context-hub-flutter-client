import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ui/review_view.dart' show adoptMeaning;
import 'package:context_hub_client/ui/views.dart'
    show intakeNextStep, intakeStateLabel;

void main() {
  test('保存と反映は、保存済み → Mac miniが受け取り済み → 反映済み／失敗 の段階で示す', () {
    expect(intakeStateLabel('waiting'), startsWith('保存済み'));
    expect(intakeStateLabel('accepted'), startsWith('Mac miniが受け取り済み'));
    expect(intakeStateLabel('organized'), '反映済み');
    for (final state in ['failed', 'rejected', 'conflict']) {
      expect(intakeStateLabel(state), startsWith('失敗'));
      // 失敗には次にすることを添える。
      expect(intakeNextStep(state, removable: true), startsWith('次に: '));
    }
    expect(intakeNextStep('waiting', removable: true), isNull);
    expect(intakeNextStep('organized', removable: true), isNull);
    // 「取り下げる」が出ない依頼（ほかの端末の分）では、この画面の「取り下げる」を案内しない。
    expect(
      intakeNextStep('rejected', removable: true),
      contains('この依頼は「取り消す」で'),
    );
    expect(
      intakeNextStep('rejected', removable: false),
      contains('保存した端末の「取り消す」で'),
    );
  });

  test('方針・知識・プロジェクトにすると起きることを、種類ごとに示す', () {
    expect(adoptMeaning('project'), contains('この名前で新しく作ります'));
    expect(adoptMeaning('knowledge'), contains('AIが参考にします'));
    // 方針は、どこに並び、どこで使われるかまで伝える（test/policy_views_test.dartでも確かめる）。
    for (final kind in ['decision', 'preference']) {
      expect(adoptMeaning(kind), contains('「いま有効な方針」に並びます'));
      expect(adoptMeaning(kind), contains('いつでも使うのをやめられます'));
    }
  });
}
