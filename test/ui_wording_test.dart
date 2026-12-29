import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart' show SeenItem;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:context_hub_client/ui/review_view.dart';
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

  test('候補の決め方と、決めた後の様子は、種類ごとに同じ言葉で言う', () {
    ReviewCandidate candidate(
      String kind,
      String status, {
      bool reflected = false,
      bool retired = false,
    }) => ReviewCandidate(
      {'kind': kind, 'retired': retired},
      status: status,
      warnings: const [],
      reflected: reflected,
    );
    for (final (kind, take, taken, drop, dropped) in [
      ('project', 'プロジェクトにする', 'プロジェクトにしました', '作らない', '作らないことにしました'),
      ('knowledge', '知識にする', '知識にしました', '外す', '外しました'),
      ('decision', '方針にする', '方針にしました', '外す', '外しました'),
      ('preference', '方針にする', '方針にしました', '外す', '外しました'),
    ]) {
      final words = reviewWords(kind);
      expect((words.take, words.drop), (take, drop));
      expect(reviewState(candidate(kind, 'pending')), 'まだ決めていません');
      expect(reviewState(candidate(kind, 'approved')), '$taken・反映待ち');
      expect(
        reviewState(candidate(kind, 'approved', reflected: true)),
        '$taken・反映済み',
      );
      expect(
        reviewState(
          candidate(kind, 'approved', reflected: true, retired: true),
        ),
        '$taken・いまは使っていません',
      );
      expect(reviewState(candidate(kind, 'rejected')), dropped);
    }
  });

  test('画面に出す行の文には、本体が付ける区分の語も、強調や改行も付けない', () {
    final item = NowItemRef(
      key: 'a' * 64,
      section: 'next',
      label: actionLabel,
      text: '**表紙**を[作る](https://example.com)\n今日中に',
      inputId: 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
    );
    expect(item.shown, '表紙を作る 今日中に');
    // NOWの行と照らし合わせる文は、本体が書く形のまま。
    expect(item.display, startsWith(actionLabel));

    for (final label in [
      '未確認: ',
      '未解決: ',
      'AI提案: ',
      '提案・判断待ち: ',
      '分類候補task・要確認: ',
      actionLabel,
      questionLabel,
    ]) {
      expect(SeenItem('next', '0', '$label表紙を作る').shown, '表紙を作る');
    }
    // 自分の文の途中や、似た言葉は残す。
    expect(SeenItem('next', '0', '未確認の点: 値段').shown, '未確認の点: 値段');
    expect(SeenItem('next', '0', '値段は未確認: 聞く').shown, '値段は未確認: 聞く');
  });

  test('どの画面も、左の並びの5つのどれかに属する。設定と「反映待ち」には、印を付けない', () {
    expect(
      {
        for (final page in hubPageTitles.keys)
          if (!hubMainPages.contains(hubSectionOf(page))) page,
      },
      {'intake', 'settings'},
    );
    for (final page in hubMainPages) {
      expect(hubSectionOf(page), page);
    }
    expect(hubSectionOf('candidates'), 'review');
    expect(hubSectionOf('someday'), 'next');
    expect(hubSectionOf('weekly'), 'recent');
    expect(hubSectionOf('person:佐藤さん'), 'recent');
    expect(hubSectionOf('project:garden'), 'projects');
    // 1つのものを開く画面にも、題名がある。
    expect(hubPageTitle('person:佐藤さん'), '人');
    expect(hubPageTitle('project:garden'), 'プロジェクト');
    expect(hubPageTitle('知らない画面'), isNull);
  });
}
