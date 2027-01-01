import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart' show SeenItem;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'package:context_hub_client/ui/views.dart'
    show intakeNextStep, intakeStateLabel, intakeStatusLabel;

void main() {
  test('送ったものは、受け取り待ち → 受け取り済み → 反映済みの順に、うまくいかないものは次にすることを添えて示す', () {
    IntakeStatus sent(String state) =>
        IntakeStatus(id: 'R', path: 'Input/R.md', title: '依頼', state: state);
    expect(intakeStateLabel('waiting'), 'Mac miniの受け取り待ち');
    expect(intakeStateLabel('accepted'), 'Mac miniが受け取り済み');
    expect(intakeStateLabel('organized'), '反映済み');
    for (final state in ['failed', 'rejected', 'conflict']) {
      expect(intakeNextStep(sent(state), removable: true), isNotNull);
    }
    // 次にすることが説明に入っているもの（途中で止まった依頼・新しい形式の受け取り）には、違うことを重ねて言わない。
    final stuck = sent('rejected')..retrying = true;
    expect(intakeStatusLabel(stuck), '途中で止まっています');
    for (final status in [
      stuck,
      sent('unknown'),
      sent('waiting'),
      sent('organized'),
    ]) {
      expect(intakeNextStep(status, removable: true), isNull);
    }
    // 読めなかったメモは、もう一度読んでもらえるなら、そこを案内する。
    expect(
      intakeNextStep(sent('failed'), removable: false),
      contains('「確認」の先頭で、もう一度読んでもらえます'),
    );
    expect(
      intakeNextStep(sent('failed'), removable: false, reread: false),
      isNot(contains('もう一度読んで')),
    );
    // 「片付ける」が出ない依頼（ほかの端末の分）では、この画面の「片付ける」を案内しない。
    expect(
      intakeNextStep(sent('rejected'), removable: true),
      contains('要らなければ、「片付ける」で'),
    );
    expect(
      intakeNextStep(sent('rejected'), removable: false),
      contains('保存した端末で「片付ける」を'),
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
    expect(hubSectionOf('digest'), 'recent');
    expect(hubSectionOf('person:佐藤さん'), 'recent');
    expect(hubSectionOf('project:garden'), 'projects');
    expect(hubSectionOf('shelf:garden'), 'projects');
    expect(hubSectionOf(hubLooseShelf), 'recent');
    // 1つのものを開く画面にも、題名がある。
    expect(hubPageTitle('person:佐藤さん'), '人');
    expect(hubPageTitle('project:garden'), 'プロジェクト');
    expect(hubPageTitle('shelf:garden'), '資料');
    expect(hubPageTitle('知らない画面'), isNull);
  });

  test('前の呼び名を、画面の文字列と使い方の説明に残さない', () {
    const old = [
      '再読込',
      '保存と反映',
      '確認待ち',
      '取り下げ',
      '生成版',
      '連絡待ち',
      '先待ち',
      '停滞',
      '定例',
      '直近7日',
      '望む結果',
      '作業要約',
      'AI推定',
      '記録に聞く',
      '選んで深掘り',
      'やることに確定',
      '誤りとして外',
      '資料棚',
      '別名',
      '元のメモ',
      '元の記録',
      'AIの推定',
      'AIが関連',
      'ブラウザで',
    ];
    // 画面には出さず、本体と同じ書式で書く文（AIに渡す文章と、保存するメモの問答の記録）と、本体の文を見分けるための文。
    const kept = {
      'lib/core/repository.dart': ['作業要約'],
      'lib/core/repository/search.dart': ['AI推定', '望む結果'],
      'lib/core/guided/output.dart': ['選んで深掘り'],
      'lib/ui/review/row_labels.dart': ['再読込'],
    };
    final comment = RegExp(r'(^|\s)//.*$'),
        literals = [
          RegExp(r"'((?:\\.|[^'\\])*)'"),
          RegExp(r'"((?:\\.|[^"\\])*)"'),
        ];
    final left = <String>[];
    void check(String path, int line, String text) {
      for (final word in old) {
        if (text.contains(word) && !(kept[path] ?? const []).contains(word)) {
          left.add('$path:$line $word');
        }
      }
    }

    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final (i, line) in file.readAsLinesSync().indexed) {
        final code = line.replaceFirst(comment, '');
        for (final literal in literals) {
          for (final m in literal.allMatches(code)) {
            check(file.path, i + 1, m[1]!);
          }
        }
      }
    }
    for (final file in Directory('docs/guide').listSync()) {
      if (file is! File) continue;
      for (final (i, line) in file.readAsLinesSync().indexed) {
        check(file.path, i + 1, line);
      }
    }
    expect(left, isEmpty);
  });
}
